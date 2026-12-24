// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

// A document read back from its text, each statement becoming a feature.
// A body is written whole, `Name = body(…) { … }`, and built whole: what
// is in its braces is done in the order written, each statement to the
// body as the one before left it, and names no solid. Outside braces the
// order written is kept where nothing says otherwise, and each statement
// is read after what it names: a body it names something of is finished
// first, all its braces (`readHistory`). What is made from a body for it
// to go on with, a datum off one of its faces or a tool sketched on it, is
// written in its braces, the tool as a body there.
//
// Text may have been written by hand, so more is accepted than is written:
// units on numbers, `var` or not, sketch geometry under any name, a circle
// by its radius, and positions that only roughly satisfy the constraints —
// each sketch is handed to the solver once, and where the constraints put
// the geometry somewhere else, that is where it goes.

/// The arguments of one call, ticked off as they are read so that one
/// nobody asked for can be reported instead of ignored.
struct Arguments {
    let call: ScriptCall
    private var used = Set<Int>()

    init(_ call: ScriptCall) { self.call = call }

    /// The `index`th argument written without a label.
    mutating func positional(_ index: Int = 0) -> ScriptValue? {
        let bare = call.arguments.indices.filter { call.arguments[$0].label == nil }
        guard index < bare.count else { return nil }
        used.insert(bare[index])
        return call.arguments[bare[index]].value
    }

    mutating func labeled(_ label: String) -> ScriptValue? {
        guard let index = call.arguments.firstIndex(where: { $0.label == label }) else { return nil }
        used.insert(index)
        return call.arguments[index].value
    }

    mutating func required(_ label: String) throws -> ScriptValue {
        guard let value = labeled(label) else {
            throw ScriptError(line: call.line, "'\(call.name)' needs '\(label) = …'.")
        }
        return value
    }

    mutating func first() throws -> ScriptValue {
        guard let value = positional(0) else {
            throw ScriptError(line: call.line, "'\(call.name)' needs something to work on as its first argument.")
        }
        return value
    }

    /// What a fixture, a load or heat is on: each argument written without
    /// a label, a part, with the `faces = […]` written after it, if any.
    /// All of them are taken as read.
    mutating func loaded() throws -> [(part: ScriptValue, faces: ScriptValue?)] {
        var found = [(part: ScriptValue, faces: ScriptValue?)]()
        for (index, argument) in call.arguments.enumerated() {
            if argument.label == nil {
                found.append((argument.value, nil))
            } else if argument.label == "faces" {
                guard !found.isEmpty, found[found.count - 1].faces == nil else {
                    throw ScriptError(
                        line: argument.value.line,
                        "'faces = […]' comes after the part they are faces of: \(call.name)(Bracket, faces = [Pad.end], Plate)."
                    )
                }
                found[found.count - 1].faces = argument.value
            } else {
                continue
            }
            used.insert(index)
        }
        return found
    }

    /// Refuses a call that says more than one of `ways`, each an argument
    /// written: only one of them could be kept.
    func saysOne(of ways: [String], _ what: String) throws {
        let said = call.arguments.filter { argument in
            argument.label.map(ways.contains) ?? false
        }
        guard said.count > 1, let first = said[0].label, let second = said[1].label else { return }
        if first == second { throw ScriptError(line: said[1].value.line, "'\(first)' is said twice in '\(call.name)': say it once.") }
        throw ScriptError(line: said[1].value.line, "\(what), and this says both '\(first)' and '\(second)'.")
    }

    func finish() throws {
        for (index, argument) in call.arguments.enumerated() where !used.contains(index) {
            if let label = argument.label, call.arguments.indices.contains(where: { $0 != index && call.arguments[$0].label == label }) {
                throw ScriptError(line: argument.value.line, "'\(label)' is said twice in '\(call.name)': say it once.")
            }
            let what = argument.label.map { "an argument '\($0)'" } ?? "that many arguments"
            throw ScriptError(line: argument.value.line, "'\(call.name)' does not take \(what).")
        }
    }
}

extension Arguments {
    /// Refuses what is said of a second side where it is symmetric, the
    /// same each way: there is none, and it would not be written again.
    mutating func refuseSecondSide(_ labels: [String]) throws {
        for label in labels {
            guard let value = labeled(label) else { continue }
            throw ScriptError(line: value.line, "Symmetric, it goes the same each way and has no second side: take out 'symmetric' or '\(label)'.")
        }
    }
}

extension Feature.Extrude.Extent {
    /// The word it is written as, `extent = toFirst`, where that is all
    /// there is to it: a length and what it goes up to by name are not.
    var word: String? {
        switch self {
        case .throughAll: "throughAll"
        case .toFirst: "toFirst"
        case .toLast: "toLast"
        case .toShape: "toShape"
        case .length, .toFace, .toPlane: nil
        }
    }

    /// The one of `extents` that `label = word` says.
    fileprivate static func said(_ value: ScriptValue, _ label: String, of extents: [Self]) throws -> Self {
        let word = try OptionWord.word(value, label, extents.compactMap(\.word))
        return extents.first { $0.word == word }!
    }
}

/// The two forms an argument's value takes. A word the notation itself
/// defines, one of a fixed list, is written bare, in camel case:
/// `boundary = surfaces`. A name something else defines (a material, a
/// standard and its sizes and classes, a color, a scale, a file) or free
/// text is written in quotes: `material = "aluminum"`. Each argument
/// takes one of the two, and the other is refused, naming the argument
/// and saying which it wants.
enum OptionWord {
    /// `label = word`, one of `words`.
    static func word(_ value: ScriptValue, _ label: String, _ words: [String]) throws -> String {
        if case let .path(path) = value.kind, path.count == 1, words.contains(path[0]) { return path[0] }
        let list = words.count < 3 ? words.joined(separator: " or ") : "one of " + words.joined(separator: ", ")
        throw ScriptError(line: value.line, "'\(label)' is \(list), written without quotes.")
    }

    /// `label = word`, one of an option's cases, by their raw values,
    /// leaving out those `except` says.
    static func word<Option: CaseIterable & RawRepresentable>(
        _ value: ScriptValue, _ label: String, _ type: Option.Type = Option.self, except: (Option) -> Bool = { _ in false }
    ) throws -> Option where Option.RawValue == String {
        let options = Option.allCases.filter { !except($0) }
        let said = try word(value, label, options.map(\.rawValue))
        return options.first { $0.rawValue == said }!
    }

    /// `label = "text"`: a name something else defines, or free text.
    static func text(_ value: ScriptValue, _ label: String, example: String = "…") throws -> String {
        guard case let .string(text) = value.kind else {
            throw ScriptError(line: value.line, "'\(label)' is written in quotes: \(label) = \"\(example)\".")
        }
        return text
    }

    /// The same of what something is called, which is one line.
    static func title(_ value: ScriptValue, _ label: String) throws -> String {
        let said = try text(value, label)
        guard said.isOneLine else {
            throw ScriptError(line: value.line, "'\(label)' is one line, with no line breaks, tabs or other control characters in it.")
        }
        return said
    }
}

/// The fields of an object in braces, `{ diameter = 6, angle = 90deg }`,
/// ticked off as they are read, as a call's arguments are: one nobody
/// asked for is refused, and says what the object takes.
struct Fields {
    let value: ScriptValue
    /// What the object is, as a message names it: `countersink`.
    let what: String
    private let fields: [(key: String, value: ScriptValue)]
    private var used = Set<Int>()
    private var asked = [String]()

    /// The object `value` is, or a refusal saying what was expected.
    init(_ value: ScriptValue, _ what: String, expected: String) throws {
        guard case let .object(fields) = value.kind else {
            throw ScriptError(line: value.line, "Expected \(expected).")
        }
        (self.value, self.what, self.fields) = (value, what, fields)
    }

    /// Whether it says `key`, read or not.
    func says(_ key: String) -> Bool { fields.contains { $0.key == key } }

    mutating func take(_ key: String) -> ScriptValue? {
        if !asked.contains(key) { asked.append(key) }
        guard let index = fields.firstIndex(where: { $0.key == key }) else { return nil }
        used.insert(index)
        return fields[index].value
    }

    mutating func required(_ key: String) throws -> ScriptValue {
        guard let found = take(key) else {
            throw ScriptError(line: value.line, "'\(what)' needs '\(key) = …' in its braces.")
        }
        return found
    }

    /// Every field, each taken as read: for an object whose keys are
    /// names of the document's own, as an instance's overrides are.
    mutating func all() -> [(key: String, value: ScriptValue)] {
        used = Set(fields.indices)
        return fields
    }

    func finish() throws {
        for (index, field) in fields.enumerated() where !used.contains(index) {
            throw ScriptError(
                line: field.value.line, "'\(what)' has no '\(field.key)': it takes " + asked.joined(separator: ", ") + "."
            )
        }
    }
}

/// What a number that is neither a length nor an angle stands for, and the
/// unit it is kept and written in. A number written with no unit is in
/// that unit. One written with a unit is converted to it by Calcium, where
/// the quantity has a unit Calcium knows, and refused where the unit is not
/// one of its kind; a quantity with no such unit takes none.
struct Quantity {
    /// As a message names it: "a force".
    var name: String
    /// Its unit, as a message says it, and nil for a plain number.
    var unit: String?
    /// Calcium's name for that unit, where a number may be written in
    /// another of its kind and converted; and how one is, for a message.
    var calcium: String?
    var example: String?

    static let direction = Quantity(name: "a direction")
    static let force = Quantity(name: "a force", unit: "N", calcium: "N", example: "1kN or 2lbf")
    static let pressure = Quantity(name: "a pressure", unit: "MPa", calcium: "MPa", example: "200kPa or 40psi")
    static let power = Quantity(name: "a power", unit: "W", calcium: "W", example: "2kW")
    static let temperature = Quantity(name: "a temperature", unit: "°C", calcium: "degC", example: "300K or 70degF")
    /// A film coefficient, and a contact's resistance, whose units cannot
    /// be written after a number.
    static let film = Quantity(name: "a film coefficient", unit: "W/(m²·K)", calcium: "W/(m^2*K)")
    static let contact = Quantity(name: "a contact resistance", unit: "m²·K/W", calcium: "m^2*K/W")
    /// Not in the document's unit of length: a gravity is m/s² whatever
    /// the model is drawn in.
    static let acceleration = Quantity(name: "an acceleration", unit: "m/s²", calcium: "m/s^2")
    static let frequency = Quantity(name: "a frequency", unit: "Hz", calcium: "Hz", example: "2kHz")
    /// A time, in ms.
    static let time = Quantity(name: "a time", unit: "ms", calcium: "ms", example: "1.5s")
    static let wavelength = Quantity(name: "a wavelength", unit: "nm", calcium: "nm", example: "0.55um")
    static let roughness = Quantity(name: "a roughness", unit: "µm", calcium: "um", example: "800nm")
    /// What a shock or a vibration is measured in, multiples of standard
    /// gravity, which Calcium's `g`, a gram, is not: a plain number.
    static let gravities = Quantity(name: "an acceleration in g", unit: "g")
    static let spectralDensity = Quantity(name: "a spectral density", unit: "g²/Hz")

    init(name: String, unit: String? = nil, calcium: String? = nil, example: String? = nil) {
        (self.name, self.unit, self.calcium, self.example) = (name, unit, calcium, example)
    }

    /// As it is said that a number is in it: "in N".
    var said: String { unit.map { "in \($0)" } ?? "a plain number" }
}

/// A body as the text declares it: `Bracket = body(…) { … }`. None of it is
/// kept as a thing of its own. A body is its first solid and what is built
/// onto that, so once its braces are read its name and where it stands go
/// to the feature it starts from (`ScriptReader.finishBodies`).
struct BodyScope {
    var name: String
    var placement = Placement.identity
    var part: UUID?
    /// The body it is in, where it is a solid made in another and left
    /// apart from it: the one whose braces it is declared in. It stands
    /// where that one does.
    var within: Int?
    var line: Int
    /// The feature it starts from, and the body as it stands: the last
    /// feature that made or changed its solid. One that starts from the
    /// solid of another, `from = Plate`, stands as that solid to begin with.
    var base: UUID?
    var tip: UUID?
    /// What is written in its braces and is not built onto its solid: a
    /// sketch, a datum, a solid left apart.
    var others = [UUID]()
    /// The instances written in its braces, and the patterns that place
    /// copies of a body: those it uses up, as the tools of its booleans,
    /// each given in its coordinates.
    var instances = [(id: UUID, name: String, line: Int)]()
    /// Its own named values, `values { … }` in its braces.
    var values: String?
    /// How it is drawn and gives off heat, and what it is made of, by name,
    /// where its statement says: `body(color = "#c0c4cc", material = "Steel")`.
    var look = BodyLook()
    var material: (name: String, line: Int)?
}

struct ScriptReader {
    var features = [Feature]()
    /// The drawings read so far: see DrawingScript.swift.
    var drawings = [Drawing]()
    /// What the text calls things, each in the braces it is written in,
    /// and the braces the statement being read is in: see ScriptNames.swift.
    var tree = NameTree()
    var here = 0
    /// The names the features' faces carry in the kernel, each one
    /// feature's: see NameScopes.swift.
    var kernels = Set<String>()
    /// The document's unit: what a number written without one is in, in
    /// every file of the package, as `model.cadmium` says it.
    var lengthUnit = LengthUnit.millimeter
    /// Millimeters to one of a number written without a unit.
    var unit: Double { lengthUnit.millimeters }
    var settles = true
    /// The document's named values, when the text itself carries them, in
    /// a block, and the line the block is on.
    var values: String?
    var valuesLine = 1
    /// What the text says is exported, and its renders; and its bills of
    /// materials, with what is said of their items.
    var exports = ExportSettings()
    var boms = BOMSettings()
    /// What the text calls each bill of materials and each render, which
    /// is what `export(…)` names it by: a bill by what it is called, a
    /// render by its id.
    var bomNames = [String: String]()
    var renderNames = [String: UUID]()
    /// Each thing said to be exported, with where it was said. They are
    /// found once everything is read: a line may name what a later file has.
    var exported = [(name: String, isDrawing: Bool, format: DrawingFormat?, line: Int, path: String?)]()
    /// The document's own materials, each with where it was said: worked
    /// out once everything is read (`finishMaterials`), since one may be
    /// derived from another in a file read after it.
    var materials = [(material: DocumentMaterial, line: Int, path: String?)]()
    /// The features said to be made of a material that is not the app's,
    /// to be found among the document's once those are read.
    var madeOf = [(feature: UUID, name: String, line: Int)]()
    /// The features whose own statements say how a body is drawn or what
    /// it is made of, with the first such word and its line: only the
    /// feature a body starts from may (`refuseSettingsOffBodies`).
    var saidOfBody = [UUID: (label: String, line: Int)]()
    /// The file of the package being read, and nil for a text that is in
    /// none; and whether it is the one that holds the history.
    var path: String?
    var isModel = true
    /// The other files of the package that hold features, in the order
    /// their statements were taken into the history, and the file each
    /// feature was read from: see `takeHistory`.
    var historyFiles = [String]()
    var readFrom = [UUID: String]()
    /// The order the parts in no other come in, where it is said:
    /// `parts([Lid, Rig])`.
    var partsOrder = [UUID]()
    /// How far apart the lines of two files are counted.
    static let lineSpan = 10_000_000
    /// Which file each thing was read from: see `DocumentLayout`.
    var layout = DocumentLayout()
    /// The bodies the history declares, `Bracket = body(…) { … }`, in the
    /// order they are written, and the one whose braces the statement
    /// being read is in. See `readHistory`.
    var scopes = [BodyScope]()
    var scope: Int?
    /// The other files of the document's package, by their paths in it.
    var files = [String: Data]()
    /// Each STEP file read so far, by its path: the pieces of one file share
    /// one text, and are not each a copy of megabytes of it.
    var stepTexts = [String: String]()

    // MARK: Values

    /// A number written with a unit, in `target`, as Calcium converts it:
    /// whatever unit Calcium knows, `in`, `inch`, `ft`, `g/cm^3`,
    /// `W/(m^2*K)`, `degF`. Nil where Calcium does not know the unit, or
    /// it is not of the target's kind: `kN` is not a pressure. One written
    /// in the target itself is as it is written. There is no other
    /// reading of a unit in the app.
    static func converted(_ number: Double, _ unit: String, to target: String) -> Double? {
        if unit == target { return number }
        let said = "\(ScriptNumber.exact(number)) \(unit)"
        // What comes to a plain number is no unit, but a constant or a
        // factor of Calcium's: `5pi`, `2e`.
        guard (try? Calculator.value(of: said)) == nil,
              let value = try? Calculator.value(of: said, unit: target), value.isFinite else { return nil }
        return value
    }

    /// A length in millimeters: one written with no unit in the
    /// document's, and one with a unit converted by Calcium, each to a
    /// millionth of a millimeter (`millimeters`).
    func length(_ value: ScriptValue) throws -> Double {
        guard case let .number(number, unit) = value.kind else {
            throw ScriptError(line: value.line, "Expected a length.")
        }
        guard let unit else { return Self.millimeters(number, per: self.unit) }
        return try Self.millimeters(number, unit, line: value.line)
    }

    /// `number` of `unit`, a unit of length, in millimeters to a millionth
    /// of one.
    static func millimeters(_ number: Double, _ unit: String, line: Int) throws -> Double {
        let length = try exactMillimeters(number, unit, line: line)
        return unit == "mm" ? length : (length * 1e6).rounded() / 1e6
    }

    /// `number` of `unit`, a unit of length, in millimeters as Calcium
    /// converts it, not rounded.
    static func exactMillimeters(_ number: Double, _ unit: String, line: Int) throws -> Double {
        guard let length = converted(number, unit, to: "mm") else {
            throw ScriptError(line: line, "'\(unit)' is not a unit of length.")
        }
        return length
    }

    /// A length kept as it was worked out, a camera's or a section's: as
    /// `length`, but not rounded to a millionth of a millimeter, so what
    /// `ScriptNumber.exactLength` writes comes back as exactly what it was.
    func exactLength(_ value: ScriptValue) throws -> Double {
        guard case let .number(number, unit) = value.kind else {
            throw ScriptError(line: value.line, "Expected a length.")
        }
        guard let unit else { return number * self.unit }
        return try Self.exactMillimeters(number, unit, line: value.line)
    }

    /// So many such lengths in a list: a camera's target.
    func exactLengths(_ value: ScriptValue, count: Int) throws -> [Double] {
        let items = try list(value)
        guard items.count == count else {
            throw ScriptError(line: value.line, "Expected \(count) numbers in [ ].")
        }
        return try items.map(exactLength)
    }

    /// A length written in a unit `scale` millimeters long, in millimeters
    /// to a millionth of one, as a length written in millimeters is: so the
    /// figures a document is written in in any unit come back as just what
    /// they would in millimeters, and nothing worked out from them moves.
    static func millimeters(_ number: Double, per scale: Double) -> Double {
        scale == 1 ? number : (number * scale * 1e6).rounded() / 1e6
    }

    /// What a size may be out by: one size, the same either way, or
    /// `[over, under]`, each read by `size`.
    func tolerance(_ value: ScriptValue, _ size: (ScriptValue) throws -> Double) throws -> SizeTolerance {
        let sizes: [Double]
        if case let .list(items) = value.kind { sizes = try items.map(size) } else { sizes = [try size(value)] }
        guard (1...2).contains(sizes.count), sizes.allSatisfy({ $0 >= 0 }) else {
            throw ScriptError(line: value.line, "A tolerance is one size, or [over, under], each without a sign.")
        }
        return SizeTolerance(upper: sizes[0], lower: sizes.last ?? sizes[0])
    }

    func degrees(_ value: ScriptValue) throws -> Double {
        guard case let .number(number, unit) = value.kind else {
            throw ScriptError(line: value.line, "Expected an angle.")
        }
        guard let unit else { return number }
        guard let degrees = Self.converted(number, unit, to: "deg") else {
            throw ScriptError(line: value.line, "'\(unit)' is not a unit of angle.")
        }
        return degrees
    }

    func bool(_ value: ScriptValue?) throws -> Bool {
        guard let value else { return false }
        guard case let .bool(flag) = value.kind else {
            throw ScriptError(line: value.line, "Expected true or false.")
        }
        return flag
    }

    func string(_ value: ScriptValue) throws -> String {
        guard case let .string(text) = value.kind else {
            throw ScriptError(line: value.line, "Expected text in quotes.")
        }
        return text
    }

    /// Text in quotes, said as `label`, which a refusal names.
    func string(_ value: ScriptValue, _ label: String, example: String = "…") throws -> String {
        try OptionWord.text(value, label, example: example)
    }

    /// A profile feature's `regions = [[e1, e2, e3, e4], [right(e1), e5]]`:
    /// each region the curves round its outside, by their names, with
    /// `right(…)` round one it lies on the right of; none when not said,
    /// for the whole sketch.
    func regions(_ value: ScriptValue?) throws -> [SketchRegionID] {
        guard let value else { return [] }
        let example = "[e1, e2, right(e5)]"
        return try list(value).map { item in
            guard case let .list(said) = item.kind, !said.isEmpty else {
                throw ScriptError(line: item.line, "A region is the curves round it, by their names: \(example).")
            }
            var sides = [SketchRegionID.Side]()
            var ordinal = 1
            for (index, each) in said.enumerated() {
                switch each.kind {
                case let .path(path) where path.count == 1:
                    sides.append(SketchRegionID.Side(path[0], isLeft: true))
                case let .call(call) where call.name == "right":
                    var arguments = Arguments(call)
                    guard case let .path(path) = try arguments.first().kind, path.count == 1 else {
                        throw ScriptError(line: each.line, "right(…) takes a curve of the sketch by its name: right(e5).")
                    }
                    try arguments.finish()
                    sides.append(SketchRegionID.Side(path[0], isLeft: false))
                case .number where index == said.count - 1 && index > 0:
                    // Which of the regions alike in their sides, counted
                    // from 1, left to right and then bottom to top.
                    ordinal = try whole(each, 2...99_999, "Which of the regions alike is a whole number, 2 or more.")
                default:
                    throw ScriptError(line: each.line, "A region is the curves round it, by their names: \(example).")
                }
            }
            return SketchRegionID(sides: sides, ordinal: ordinal)
        }
    }

    func list(_ value: ScriptValue) throws -> [ScriptValue] {
        guard case let .list(items) = value.kind else {
            throw ScriptError(line: value.line, "Expected a list in [ ].")
        }
        return items
    }

    /// So many numbers in a list: lengths, or with `quantity` numbers of that.
    func numbers(_ value: ScriptValue, count: Int, _ quantity: Quantity? = nil) throws -> [Double] {
        let items = try list(value)
        guard items.count == count else {
            throw ScriptError(line: value.line, "Expected \(count) numbers in [ ].")
        }
        return try items.map { item in try quantity.map { try self.quantity(item, $0) } ?? length(item) }
    }

    func point(_ value: ScriptValue) throws -> SIMD2<Double> {
        let n = try numbers(value, count: 2)
        return SIMD2(n[0], n[1])
    }

    /// Three lengths, a place; or with `quantity` three numbers of that,
    /// as a direction's or a force's are.
    func vector(_ value: ScriptValue, _ quantity: Quantity? = nil) throws -> SIMD3<Double> {
        let n = try numbers(value, count: 3, quantity)
        return SIMD3(n[0], n[1], n[2])
    }

    /// A number of `quantity`, in its unit: one written with no unit is in
    /// it, and one written with a unit of its kind is converted to it. Any
    /// other unit is refused, as is a unit on a plain number.
    func quantity(_ value: ScriptValue, _ quantity: Quantity) throws -> Double {
        guard case let .number(number, unit) = value.kind else {
            throw ScriptError(line: value.line, "Expected \(quantity.name), \(quantity.said).")
        }
        guard let unit, unit != quantity.calcium, unit != quantity.unit else { return number }
        guard let target = quantity.calcium else {
            throw ScriptError(
                line: value.line,
                "\(quantity.name.prefix(1).uppercased() + quantity.name.dropFirst()) is \(quantity.said), written with no unit: "
                    + "not '\(ScriptNumber.text(number))\(unit)'."
            )
        }
        guard let converted = Self.converted(number, unit, to: target) else {
            let other = quantity.example.map { ", or with a unit of its kind, as \($0)" } ?? ""
            throw ScriptError(
                line: value.line,
                "'\(unit)' is not a unit of \(quantity.name.split(separator: " ").dropFirst().joined(separator: " ")): "
                    + "\(quantity.name) is written \(quantity.said)\(other)."
            )
        }
        return converted
    }

    /// A number `read` reads, refused outside `range`: what is written is
    /// what is kept, and nothing is moved into range without a word.
    func within(
        _ value: ScriptValue, _ range: ClosedRange<Double>, _ refusal: String, _ read: (ScriptValue) throws -> Double
    ) throws -> Double {
        let number = try read(value)
        guard range.contains(number) else { throw ScriptError(line: value.line, refusal) }
        return number
    }

    /// A whole number with no unit, refused outside `range`.
    func whole(_ value: ScriptValue, _ range: ClosedRange<Int>, _ refusal: String) throws -> Int {
        let number = try self.number(value)
        guard number == number.rounded(), number >= Double(range.lowerBound), number <= Double(range.upperBound) else {
            throw ScriptError(line: value.line, refusal)
        }
        return Int(number)
    }

    /// A time in ms: a plain number, or one in a unit of time.
    func milliseconds(_ value: ScriptValue) throws -> Double {
        try quantity(value, .time)
    }

    /// A table of (frequency, value) pairs, rising in frequency: a shock's
    /// response spectrum or a vibration's spectral density, each value of
    /// `quantity`.
    func table(_ value: ScriptValue, _ what: String, _ quantity: Quantity) throws -> [SIMD2<Double>] {
        let rows = try list(value).map { row -> SIMD2<Double> in
            let pair = try list(row)
            guard pair.count == 2 else { throw ScriptError(line: row.line, "Expected 2 numbers in [ ]: [Hz, value].") }
            return SIMD2(try self.quantity(pair[0], .frequency), try self.quantity(pair[1], quantity))
        }
        guard rows.count >= 2, rows.allSatisfy({ $0.x > 0 && $0.y >= 0 }),
              zip(rows, rows.dropFirst()).allSatisfy({ $0.x < $1.x }) else {
            throw ScriptError(line: value.line, "\(what) is two [Hz, value] pairs or more, rising in Hz, each value 0 or more.")
        }
        return rows
    }

    /// What a study of how the parts move says of what moves them.
    func dynamics(_ study: inout Feature.StructuralStudy, _ arguments: inout Arguments) throws {
        let analysis = study.analysis
        if analysis.isModal, let value = arguments.labeled("modeCount") {
            let allowed = Feature.StructuralStudy.modeCounts
            study.modeCount = try whole(
                value, allowed, "A study finds from \(allowed.lowerBound) to \(allowed.upperBound) modes, a whole number."
            )
        }
        if analysis == .modes, let value = arguments.labeled("mode") {
            study.mode = try whole(value, 1...Int.max, "The mode shown is counted from 1, a whole number.")
        }
        if analysis == .shock || analysis == .vibration, let value = arguments.labeled("direction") {
            study.direction = try vector(value, .direction)
        }
        if analysis == .shock || analysis == .vibration || analysis == .modes, let value = arguments.labeled("damping") {
            study.damping = try within(value, 0...0.5, "A damping is a share of critical, from 0 to 0.5.", number)
        }
        if analysis == .shock || analysis == .vibration || analysis == .modes, let value = arguments.labeled("temperature") {
            study.temperature = try within(value, -273.15...1000, "A study's temperature is from -273.15 °C to 1000 °C.") {
                try quantity($0, .temperature)
            }
        }
        if analysis == .shock {
            if let value = arguments.labeled("pulse") {
                study.pulse = try OptionWord.word(value, "pulse")
            }
            if let value = arguments.labeled("peak") { study.peak = try quantity(value, .gravities) }
            if let value = arguments.labeled("duration") {
                study.duration = try within(value, 1e-3...Double.greatestFiniteMagnitude, "A pulse lasts 0.001 ms or more.", milliseconds)
            }
            if let value = arguments.labeled("spectrum") { study.spectrum = try table(value, "A shock response spectrum", .gravities) }
        }
        if analysis == .vibration, let value = arguments.labeled("psd") {
            study.psd = try table(value, "A spectral density", .spectralDensity)
        }
        if analysis == .drop {
            if let value = arguments.labeled("height") {
                study.height = try within(value, 0...Double.greatestFiniteMagnitude, "A drop's height is 0 or more.", length)
            }
            if let value = arguments.labeled("down") { study.down = try vector(value, .direction) }
        }
        if analysis == .shock || analysis == .drop, let value = arguments.labeled("time") {
            study.time = try within(value, 0...Double.greatestFiniteMagnitude, "A time is 0 or more.", milliseconds)
        }
        if let value = arguments.labeled("animates") { study.animates = try bool(value) }
    }

    /// A number with no unit: a count, which need not be whole.
    func number(_ value: ScriptValue) throws -> Double {
        guard case let .number(number, nil) = value.kind else {
            throw ScriptError(line: value.line, "Expected a number with no unit.")
        }
        return number
    }

    /// The line a revolution or a helix turns about: the sketch's X or Y,
    /// or `{ origin, direction }` in the document's coordinates.
    func axis(_ value: ScriptValue) throws -> Feature.Revolve.Axis {
        switch value.kind {
        case .path(["X"]): return .sketchX
        case .path(["Y"]): return .sketchY
        case .path:
            return .datum(try datumFeature(value, [.axis], as: "an axis"))
        case .object:
            var fields = try Fields(value, "axis", expected: "{ origin = […], direction = […] }")
            let line = Feature.Revolve.Axis.line(
                origin: try vector(try fields.required("origin")), direction: try vector(try fields.required("direction"), .direction)
            )
            try fields.finish()
            return line
        default:
            throw ScriptError(line: value.line, "Expected an axis: X, Y, a datum axis or { origin, direction }.")
        }
    }

    /// A plane given outright, `{ origin = […], normal = […] }`: where an
    /// extrusion starts or ends.
    func startPlane(_ value: ScriptValue) throws -> Feature.Extrude.StartPlane {
        var fields = try Fields(value, "plane", expected: "{ origin = […], normal = […] }")
        let plane = Feature.Extrude.StartPlane(
            origin: try vector(try fields.required("origin")), normal: try vector(try fields.required("normal"), .direction)
        )
        try fields.finish()
        return plane
    }

    /// An earlier feature, by name.
    ///
    /// It is named as it is where it is written in the braces this is
    /// said in or those round them, and through what holds it from
    /// anywhere else: `Lid.Extrude` (ScriptNames.swift).
    func feature(_ value: ScriptValue) throws -> UUID {
        let index: Int
        let said: String
        switch value.kind {
        case let .entry(entry):
            (index, said) = (entry, tree.entries[entry].name)
        case let .path(path) where !path.isEmpty:
            said = NameTree.shown(path)
            let names = NameTree.names(path)
            let first = names.first ?? said
            let (found, rest) = tree.resolve(path, from: here)
            switch found {
            case let .entry(entry) where rest.isEmpty:
                index = entry
            case .entry:
                throw ScriptError(
                    line: value.line,
                    names.count == rest.count + 1 ? "Expected the name of a feature."
                        : "There is no feature named '\(said)': '\(NameTree.shown(path.dropLast(rest.count)))' has no '\(rest.first ?? "")' in it."
                )
            case .beyond:
                throw ScriptError(line: value.line, beyond(path))
            case .elsewhere:
                throw ScriptError(line: value.line, elsewhere(path))
            case .none:
                throw ScriptError(line: value.line, "There is no feature named '\(first)'.")
            }
        default:
            throw ScriptError(line: value.line, "Expected the name of a feature.")
        }
        let entry = tree.entries[index]
        guard entry.kernel != nil else {
            throw ScriptError(
                line: value.line,
                "'\(said)' is a body. What is named is a statement in its braces: the last of them is the body as it ends up."
            )
        }
        guard let id = entry.id else {
            throw ScriptError(
                line: value.line,
                "'\(said)' is made after this, and by nothing that can be read before it. "
                    + "In a body's braces each statement comes after what it names."
            )
        }
        return id
    }

    /// What is said of a name that nothing has where it is said, nor in
    /// the braces round that, though something elsewhere does: how each
    /// of those is named from outside what holds it.
    func elsewhere(_ path: [String]) -> String {
        let name = NameTree.names(path).first ?? ""
        let paths = (tree.called[name] ?? []).map { tree.whole($0).map(ScriptName.text).joined(separator: ".") }
        let shown = paths.prefix(3).joined(separator: ", ") + (paths.count > 3 ? ", …" : "")
        let ups = path.prefix { $0 == NameTree.outward }.count
        let place = ups == 0 ? "here" : "\(ups) level\(ups == 1 ? "" : "s") up from here"
        return "There is no '\(name)' \(place). A name is said through what holds it from outside that: \(shown)."
    }

    /// What is said of a path that starts further out than the document.
    func beyond(_ path: [String]) -> String {
        var (levels, at) = (0, here)
        while let round = tree.scopes[at].parent { (levels, at) = (levels + 1, round) }
        let most = levels == 0 ? "this is written in the document itself, with nothing round it"
            : "there \(levels == 1 ? "is" : "are") only \(levels) level\(levels == 1 ? "" : "s") to go up from here"
        return "'\(NameTree.shown(path))' goes up too far: \(most)."
    }

    /// Whether a path is all of it the name of something, with nothing of
    /// that thing said after it: a feature or a body, and not a face.
    func names(_ value: ScriptValue) -> Bool {
        guard case let .path(path) = value.kind, case let (.entry, rest) = tree.resolve(path, from: here) else { return false }
        return rest.isEmpty
    }

    /// The body a path names, among `scopes`, where it names one.
    func body(_ value: ScriptValue) -> Int? {
        guard case let .path(path) = value.kind, case let (.entry(index), rest) = tree.resolve(path, from: here), rest.isEmpty
        else { return nil }
        return tree.entries[index].body
    }

    /// A part a study, a fixture, a load or heat names: an earlier feature,
    /// or a body by its own name, which is its solid as it ends up.
    func part(_ value: ScriptValue) throws -> UUID {
        if let body = body(value), let tip = scopes[body].tip { return tip }
        return try feature(value)
    }

    /// What a fixture, a load or heat is on, as its arguments say it.
    ///
    /// The faces are the part's own, and are said as in its braces where
    /// it has them: `fixture(Bracket, faces = [Plate.start])`.
    func loaded(_ arguments: inout Arguments) throws -> [Feature.Loaded] {
        try arguments.loaded().map { written in
            let on = try part(written.part)
            guard let faces = written.faces else { return Feature.Loaded(part: on, faces: []) }
            var inside = self
            if let scope = opened(by: written.part) { inside.here = scope }
            return Feature.Loaded(part: on, faces: try inside.list(faces).map(inside.face))
        }
    }

    /// The braces of the body or the part `value` names, where it names one
    /// that has them; and for a statement in a body's braces, which names
    /// the body as it then is, those braces.
    func opened(by value: ScriptValue) -> Int? {
        guard case let .path(path) = value.kind, case let (.entry(index), rest) = tree.resolve(path, from: here), rest.isEmpty
        else { return nil }
        return tree.entries[index].opens ?? tree.entries[index].scope
    }

    /// The parts a study is of, `of = [Bracket, Plate]`; none for all of them.
    func studied(_ arguments: inout Arguments) throws -> [UUID] {
        guard let value = arguments.labeled("of") else { return [] }
        var parts = [UUID]()
        for item in try list(value) {
            let id = try part(item)
            if !parts.contains(id) { parts.append(id) }
        }
        return parts
    }

    /// An earlier datum, by name, of one of `kinds`.
    func datumFeature(_ value: ScriptValue, _ kinds: Set<Feature.Datum.Kind>, as what: String) throws -> UUID {
        let id = try feature(value)
        guard let datum = features.first(where: { $0.id == id })?.datum else {
            throw ScriptError(line: value.line, "That is not a datum: make \(what) with datum\(kinds.first!.title)(…).")
        }
        guard kinds.contains(datum.kind) else { throw ScriptError(line: value.line, "That datum is not \(what).") }
        return id
    }

    /// Whether `value` names an earlier datum.
    func namesDatum(_ value: ScriptValue) -> Bool {
        guard case let .path(path) = value.kind, case let (.entry(index), rest) = tree.resolve(path, from: here), rest.isEmpty,
              let id = tree.entries[index].id
        else { return false }
        return features.contains { $0.id == id && $0.isDatum }
    }

    /// The datum plane a sketch lies on, where `value` names one: `Plane1`,
    /// `offsetPlane(Plane1, offset = 2)` or `facePlane(Plane1, …)`.
    func datumAttachment(_ value: ScriptValue) throws -> Feature.DatumAttachment? {
        switch value.kind {
        case .path where namesDatum(value):
            return Feature.DatumAttachment(datum: try datumFeature(value, [.plane], as: "a plane"))
        case let .call(call) where call.name == "offsetPlane" || call.name == "facePlane":
            var arguments = Arguments(call)
            guard let first = arguments.positional(0), var found = try datumAttachment(first) else { return nil }
            if call.name == "offsetPlane" {
                found.offset += try length(try arguments.required("offset"))
            } else {
                found.placement = try placement(&arguments)
            }
            try arguments.finish()
            return found
        default:
            return nil
        }
    }

    /// One thing a datum is made from: a face, an edge, a corner, another
    /// datum, or an origin plane, axis or the origin itself.
    func datumReference(_ value: ScriptValue) throws -> Feature.Datum.Reference {
        switch value.kind {
        case .path where namesDatum(value):
            return .datum(try feature(value))
        case let .path(path) where path.count == 1:
            if let origin = Feature.Datum.Origin(rawValue: path[0]) { return .origin(origin) }
            throw ScriptError(line: value.line, "'\(path[0])' is neither a datum before this nor XY, XZ, YZ, X, Y, Z or ORIGIN.")
        case let .call(call) where call.name == "edge":
            return .edge(try edge(value))
        case let .call(call) where call.name == "vertex":
            return .vertex(try vertex(call))
        default:
            return .face(try face(value))
        }
    }

    /// A mate between two things, `mateTouching([Lid.start, Base.end])`
    /// and the rest: its two ends, and what its kind has besides.
    func mate(_ call: ScriptCall, _ arguments: inout Arguments) throws -> Feature.Mate {
        guard let mateKind = Feature.Mate.Kind.allCases.first(where: { $0.scriptName == call.name }) else {
            throw ScriptError(line: call.line, "There is no mate called '\(call.name)'.")
        }
        let ends = try list(try arguments.first())
        guard ends.count == 2 else {
            throw ScriptError(line: call.line, "A mate is between two things: [what is held, what it is held to].")
        }
        var mate: Feature.Mate
        switch mateKind {
        case .locked:
            // The two things by name, as `anchored` has its one, and
            // how the first stands by the second where that is said.
            func thing(_ value: ScriptValue) throws -> UUID {
                if let body = self.body(value), let base = scopes[body].base { return base }
                return try self.feature(value)
            }
            mate = .locked(try thing(ends[0]), to: try thing(ends[1]))
            let (position, axis, angle) = (arguments.labeled("position"), arguments.labeled("axis"), arguments.labeled("angle"))
            if position != nil || axis != nil || angle != nil {
                var relative = Placement.identity
                if let position { relative.position = try vector(position) }
                if let axis { relative.axis = try vector(axis, .direction) }
                if let angle { relative.angle = try degrees(angle) }
                mate.relative = relative
            }
        case .width:
            // What it holds between is two faces, and what is held
            // two faces or one thing by itself.
            func pair(_ value: ScriptValue) throws -> (Feature.Mate.Reference, Feature.Mate.Reference?) {
                guard case let .list(items) = value.kind else { return (try mateReference(value), nil) }
                guard items.count == 2 else {
                    throw ScriptError(line: value.line, "Two faces: [one, the other].")
                }
                return (try mateReference(items[0]), try mateReference(items[1]))
            }
            let (held, between) = (try pair(ends[0]), try pair(ends[1]))
            guard let other = between.1 else {
                throw ScriptError(line: call.line, "A width holds between two faces: [what is held, [one face, the other]].")
            }
            mate = Feature.Mate(kind: .width, held: held.0, target: between.0)
            mate.heldPair = held.1
            mate.targetPair = other
        default:
            mate = Feature.Mate(kind: mateKind, held: try mateReference(ends[0]), target: try mateReference(ends[1]))
        }
        if mateKind == .symmetric {
            mate.about = try mateReference(try arguments.required("about"))
        }
        if mateKind.takesDistance, let value = arguments.labeled(mateKind.distanceTitle.lowercased()) {
            mate.distance = try length(value)
        }
        if mateKind.takesAngle, let value = arguments.labeled("angle") { mate.angle = try degrees(value) }
        if mateKind.takesFlip, let value = arguments.labeled("flipped") { mate.isFlipped = try bool(value) }
        return mate
    }

    /// One end of a mate: what a datum is made from, or a thing's own
    /// origin, `origin(Lid, XY)`, or something an instance shows,
    /// `through(Instance, Base.end)`.
    func mateReference(_ value: ScriptValue) throws -> Feature.Mate.Reference {
        if case let .call(call) = value.kind, call.name == "origin" {
            var arguments = Arguments(call)
            let of = try feature(try arguments.first())
            guard let which = arguments.positional(1), case let .path(path) = which.kind, path.count == 1,
                  let origin = Feature.Datum.Origin(rawValue: path[0]) else {
                throw ScriptError(line: value.line, "origin takes a thing and one of XY, XZ, YZ, X, Y, Z or ORIGIN.")
            }
            try arguments.finish()
            return Feature.Mate.Reference(.origin(origin), of: of)
        }
        if case let .call(call) = value.kind, call.name == "through" {
            var arguments = Arguments(call)
            let instance = try feature(try arguments.first())
            guard features.contains(where: { $0.id == instance && $0.isInstance }) else {
                throw ScriptError(line: value.line, "through takes an instance and what of it.")
            }
            guard let inner = arguments.positional(1) else {
                throw ScriptError(line: value.line, "through takes an instance and what of it.")
            }
            try arguments.finish()
            var reference = try mateReference(inner)
            reference.through.insert(instance, at: 0)
            return reference
        }
        return Feature.Mate.Reference(try datumReference(value))
    }

    /// What a polar pattern turns about where that is something of the
    /// model: a round face or an edge, `Pad.e0`, `face(…)` or
    /// `edge(a, b)`, or a piece of a sketch, `Sketch.e3`.
    /// Nil for anything else, which is a line's numbers.
    func patternAxis(_ value: ScriptValue) throws -> Feature.PolarPattern.AxisReference? {
        switch value.kind {
        case let .call(call) where call.name == "edge":
            return .edge(try edge(value))
        case let .call(call) where call.name == "face":
            return .face(try face(value))
        case let .path(path) where path.count >= 2:
            if case let (.entry(index), rest) = tree.resolve(path, from: here), rest.count == 1, let piece = rest.first,
               let id = tree.entries[index].id, features.contains(where: { $0.id == id && $0.isSketch }) {
                // A piece no longer in the sketch is said to be lost where
                // the pattern is built, as a face that is gone is.
                return .sketch(id, piece: piece)
            }
            return .face(try face(value))
        default:
            return nil
        }
    }

    /// A sketch, or a binder of one, which is swept as the sketch.
    func sketchFeature(_ value: ScriptValue) throws -> UUID {
        let id = try feature(value)
        guard Feature.Binder.sketch(id, lookup: { id in features.first { $0.id == id } }) != nil else {
            throw ScriptError(line: value.line, "That is not a sketch.")
        }
        return id
    }

    /// How a move or a binder carries its solid: `by = [dx, dy, dz]`, after
    /// a turn, `axis = Z, angle = 90deg`, about `about = [x, y, z]` or the
    /// origin; or `from = [x, y, z], to = [x, y, z]`, which puts the one
    /// on the other, after a turn about `from`.
    func motion(_ arguments: inout Arguments) throws -> Feature.Motion {
        var motion = Feature.Motion()
        func point(_ value: ScriptValue) throws -> SIMD3<Double> {
            if case let .path(path) = value.kind, path == ["ORIGIN"] { return .zero }
            return try vector(value)
        }
        let by = arguments.labeled("by"), about = arguments.labeled("about")
        let from = arguments.labeled("from"), to = arguments.labeled("to")
        if let axis = arguments.labeled("axis") {
            // With no angle to turn by about it, it would turn nothing and
            // go unsaid.
            guard arguments.call.arguments.contains(where: { $0.label == "angle" }) else {
                throw ScriptError(line: axis.line, "'axis' is what 'angle' turns about: say the angle with it, axis = Z, angle = 90deg.")
            }
            if case let .path(path) = axis.kind, path.count == 1, let index = ["X", "Y", "Z"].firstIndex(of: path[0]) {
                motion.axis = SIMD3((0..<3).map { $0 == index ? 1 : 0 })
            } else if case .list = axis.kind {
                motion.axis = try vector(axis, .direction)
            } else {
                throw ScriptError(line: axis.line, "'axis' is X, Y, Z or a direction: axis = Z, or axis = [0, 0, 1].")
            }
        }
        if let angle = arguments.labeled("angle") { motion.angle = try degrees(angle) }
        if let said = from ?? to {
            guard let from, let to else {
                throw ScriptError(line: said.line, "A move from a point is to another: from = [0, 0, 0], to = [10, 0, 0].")
            }
            if let other = by ?? about {
                throw ScriptError(
                    line: other.line,
                    "A move that puts 'from' on 'to' turns about 'from', and goes as far as it takes: no 'by' or 'about' besides."
                )
            }
            (motion.from, motion.to) = (try point(from), try point(to))
            return motion
        }
        if let by { motion.by = try vector(by) }
        if let about {
            guard motion.turns else {
                throw ScriptError(line: about.line, "'about' is the point a turn goes about: give 'axis' and 'angle' with it.")
            }
            motion.about = try point(about)
        }
        return motion
    }

    func placement(_ arguments: inout Arguments) throws -> Placement {
        var placement = Placement.identity
        if let position = arguments.labeled("position") { placement.position = try vector(position) }
        if let axis = arguments.labeled("axis") {
            // With no angle to turn by about it, it would turn nothing and
            // go unsaid.
            guard arguments.call.arguments.contains(where: { $0.label == "angle" }) else {
                throw ScriptError(line: axis.line, "'axis' is what 'angle' turns about: say the angle with it, axis = [0, 0, 1], angle = 90deg.")
            }
            placement.axis = try vector(axis, .direction)
        }
        if let angle = arguments.labeled("angle") { placement.angle = try degrees(angle) }
        return placement
    }

    /// The face a sketch is attached to, where `value` names one rather
    /// than a plane: `Pad.end`, or `offsetPlane(Pad.end, offset = 2)`.
    func attachment(_ value: ScriptValue) throws -> Feature.Sketch.Attachment? {
        switch value.kind {
        case let .path(path) where path.count > 1:
            return Feature.Sketch.Attachment(face: FaceReference(try faceName(value)))
        case let .call(call) where call.name == "face":
            return Feature.Sketch.Attachment(face: try face(value))
        case let .call(call) where call.name == "offsetPlane":
            var arguments = Arguments(call)
            guard var found = try attachment(try arguments.first()) else { return nil }
            found.offset += try length(try arguments.required("offset"))
            try arguments.finish()
            return found
        case let .call(call) where call.name == "facePlane":
            // Somewhere of its own in the face's frame.
            var arguments = Arguments(call)
            guard var found = try attachment(try arguments.first()) else {
                throw ScriptError(line: value.line, "facePlane takes a face's name, like Pad.end.")
            }
            found.placement = try placement(&arguments)
            try arguments.finish()
            return found
        default:
            return nil
        }
    }

    func plane(_ value: ScriptValue) throws -> Placement {
        switch value.kind {
        case let .path(path) where path.count == 1:
            guard let named = ScriptPlane(rawValue: path[0]) else {
                throw ScriptError(line: value.line, "'\(path[0])' is not a plane. There are XY, XZ and YZ.")
            }
            return named.placement
        case let .call(call) where call.name == "offsetPlane":
            var arguments = Arguments(call)
            var placement = try plane(try arguments.first())
            placement.position += placement.zAxis * (try length(try arguments.required("offset")))
            try arguments.finish()
            return placement
        case .object:
            var fields = try Fields(value, "plane", expected: "{ origin, xAxis, yAxis }")
            if fields.says("axis") || fields.says("angle") {
                // By the turn it is XY turned by, as one is written whose
                // axis or angle follows a formula.
                var placement = Placement.identity
                placement.position = try vector(try fields.required("origin"))
                if let axis = fields.take("axis") {
                    guard fields.says("angle") else {
                        throw ScriptError(line: axis.line, "'axis' is what 'angle' turns about: say the angle with it, axis = [0, 0, 1], angle = 90deg.")
                    }
                    placement.axis = try vector(axis, .direction)
                }
                if let angle = fields.take("angle") { placement.angle = try degrees(angle) }
                try fields.finish()
                return placement
            }
            let origin = try vector(try fields.required("origin"))
            let x = simd_normalize(try vector(try fields.required("xAxis"), .direction))
            let towardY = try vector(try fields.required("yAxis"), .direction)
            try fields.finish()
            let y = simd_normalize(towardY - simd_dot(towardY, x) * x)
            guard x.x.isFinite, y.x.isFinite else {
                throw ScriptError(line: value.line, "A plane's xAxis and yAxis must point in different directions.")
            }
            let rotation = simd_quatd(simd_double3x3(columns: (x, y, simd_cross(x, y))))
            return Placement(position: origin, rotation: rotation)
        default:
            throw ScriptError(
                line: value.line,
                "Expected a plane: XY, XZ, YZ, a flat face like Pad.end, offsetPlane(XY, offset = …), "
                    + "facePlane(Pad.end, position = …, axis = …, angle = …) "
                    + "or { origin, xAxis, yAxis }."
            )
        }
    }

    // MARK: Features

    mutating func read(_ file: ScriptFile) throws {
        for attribute in file.attributes {
            var arguments = Arguments(attribute)
            switch attribute.name {
            case "settings":
                // The document's, said once for all its files.
                guard isModel else {
                    throw ScriptError(
                        line: attribute.line,
                        "The document's settings are said in \(DocumentPackage.modelFile), and hold for every file of it."
                    )
                }
                if let value = arguments.labeled("defaultLengthUnit") {
                    lengthUnit = try OptionWord.word(value, "defaultLengthUnit", LengthUnit.self)
                }
            case "cadmium":
                // A newer one was refused before anything was read
                // (`Cadmium.refuseNewer`).
                if let value = arguments.labeled("version") { _ = try Cadmium.versionSaid(value) }
            default:
                throw ScriptError(
                    line: attribute.line,
                    "There is no attribute '@\(attribute.name)': a file's are @cadmium(version = \(Cadmium.version)) and @settings(defaultLengthUnit = mm)."
                )
            }
            try arguments.finish()
        }
        // The features of a file that is not the model's were read with
        // the history (`takeHistory`).
        try readHistory(isModel ? file.statements : file.statements.filter(Self.isSaid))
    }

    /// Reads one statement, whatever it is: a feature of the history, or
    /// one of the things said about it, which are no features and may be
    /// in any file of the package.
    private mutating func readAny(_ statement: ScriptStatement) throws {
        let call = statement.call
        here = statement.home
        if let scope {
            switch call.name {
            case "values" where !call.arguments.contains(where: { $0.label == "of" }):
                // The body's own values, which need not say whose they are.
                guard let text = call.text else {
                    throw ScriptError(line: call.line, "Expected values { … }: the values in braces, a line each.")
                }
                guard scopes[scope].values == nil else {
                    throw ScriptError(line: call.line, "'\(scopes[scope].name)' has its values already.")
                }
                try Arguments(call).finish()
                scopes[scope].values = text
                return
            case "values":
                throw ScriptError(line: statement.line, "The values in a body's braces are that body's, and say no 'of'.")
            case "drawing", "bom", "render", "item", "export", "updateExports", "parts", "material":
                throw ScriptError(line: statement.line, "'\(call.name)' is no part of a body: it is written outside the braces.")
            default:
                break
            }
        }
        if ["drawing", "bom", "render", "item", "material", "export", "parts", "updateExports"].contains(call.name) {
            if let stray = statement.allFormulas.first {
                throw ScriptError(line: stray.line, Self.noFormula(at: stray.path, of: call.name))
            }
            if let stray = statement.allTolerances.first {
                throw ScriptError(line: stray.line, Self.noTolerance(at: stray.path, of: call.name))
            }
            try Self.noStrayVariable(in: statement)
            if call.name != "drawing" { try Self.noBraces(statement) }
        }
        switch (call.name, statement.name) {
        case ("drawing", _):
            try readDrawing(statement)
            if let drawing = drawings.last { note(.drawing(drawing.id), standard: drawing.standardPath) }
        case ("values", nil):
            try readValues(call)
        case ("bom", _):
            try readBOM(statement)
        case ("render", _):
            try readRender(statement)
        case ("item", nil):
            try readItem(call)
        case ("material", nil):
            try readMaterial(call)
        case ("export", nil):
            var arguments = Arguments(call)
            // What a drawing is exported as, where that is not a PDF.
            let format: DrawingFormat? = try arguments.labeled("format").map { try OptionWord.word($0, "format") }
            // A drawing called `step` is exported as `export(drawing = step)`.
            if let drawing = arguments.labeled("drawing") {
                exported.append((try word(drawing, "the name of a drawing"), true, format, call.line, path))
            } else {
                let what = try word(
                    try arguments.first(),
                    "what is exported: step, fcstd, threemf, or the name of a drawing, a bill of materials or a render"
                )
                exported.append((what, false, format, call.line, path))
            }
            try arguments.finish()
        case ("parts", nil):
            // The order of the parts that are files of their own, where
            // it is not the order of their files.
            var arguments = Arguments(call)
            partsOrder = try list(try arguments.first()).map(feature)
            try arguments.finish()
        case ("updateExports", nil):
            var arguments = Arguments(call)
            exports.updatesOnClose = try bool(arguments.labeled("onClose"))
            exports.keepsUpdated = try bool(arguments.labeled("onChange"))
            try arguments.finish()
            note(.updating, standard: DocumentPackage.exportsFile)
        default:
            let before = features.count
            try read(statement)
            if statement.line > Self.lineSpan, historyFiles.indices.contains(statement.line / Self.lineSpan - 1) {
                for feature in features[before...] { readFrom[feature.id] = historyFiles[statement.line / Self.lineSpan - 1] }
            }
        }
    }

    /// Reads the history: each statement after what it names, and
    /// otherwise in the order written. A body is one statement, braces
    /// and all, so what names something of it comes after all of it; and
    /// in its braces the order is the one written.
    ///
    /// Bodies that each need something of another cannot each be read
    /// whole before the other. They are read in turns, a statement at a
    /// time (`readInTurns`), and each is still the body it is declared as.
    private mutating func readHistory(_ written: [ScriptStatement]) throws {
        let statements = try Self.outOfParts(isModel ? try named(written, in: 0) : written, in: nil)
        if isModel { nameKernels() }
        func isBody(_ statement: ScriptStatement) -> Bool { statement.call.name == "body" && isModel }
        // The statement each thing named is made by, and each in a body's
        // braces by the body's: the one to have been read by whatever
        // names it.
        var unit = [Int: Int]()
        func note(_ statement: ScriptStatement, _ index: Int) {
            if let entry = statement.entry { unit[entry] = index }
            guard isBody(statement) else { return }
            for inner in statement.call.body ?? [] { note(inner, index) }
        }
        // The bodies, in the order written: a name one has is taken
        // before anything is read.
        var opened = [[Int]: Int]()
        func open(_ statement: ScriptStatement, at path: [Int]) {
            scopes.append(BodyScope(name: statement.name ?? "", line: statement.line))
            opened[path] = scopes.count - 1
            if let entry = statement.entry { tree.entries[entry].body = scopes.count - 1 }
        }
        for (index, statement) in statements.enumerated() {
            note(statement, index)
            guard isBody(statement) else { continue }
            open(statement, at: [index])
            for (place, inner) in (statement.call.body ?? []).enumerated() where isBody(inner) { open(inner, at: [index, place]) }
        }
        /// What a statement uses, a body's being what all its braces do.
        func uses(_ statement: ScriptStatement) -> Set<Int> {
            guard isBody(statement) else { return used(by: statement) }
            var found = used(by: statement, braces: false)
            for inner in statement.call.body ?? [] { found.formUnion(uses(inner)) }
            return found
        }
        let needs = statements.indices.map { index in
            Array(Set(uses(statements[index]).compactMap { unit[$0] })).filter { $0 != index }.sorted()
        }
        let found = NeedOrder.sorted(statements.count, needs: { needs[$0] })
        var ringOf = [Int: Int]()
        for (number, ring) in found.rings.enumerated() {
            for index in ring { ringOf[index] = number }
        }
        var inTurns = Set<Int>()
        for index in found.order {
            if let number = ringOf[index], isModel {
                guard inTurns.insert(number).inserted else { continue }
                try readInTurns(found.rings[number].map { (at: $0, statement: statements[$0]) }, opened)
            } else if isBody(statements[index]) {
                try readBlock(statements[index], at: [index], in: nil, opened)
            } else {
                try readAny(statements[index])
            }
        }
        if isModel { try finishBodies() }
    }

    /// A part's braces hold what is in it: `Fixture = part() { … }`, bodies,
    /// datums, instances, mates and parts alike. Each statement there is
    /// read as one of the history's that is in the part, in the order
    /// written, so that what is in two parts and needs something of the
    /// other is still read after what it names. A part with nothing in it
    /// has no braces. `values { … }` there are the part's own.
    /// The studies that have braces, and what is written in them.
    private static let studies = Dictionary(
        uniqueKeysWithValues: Feature.StructuralStudy.Analysis.allCases.map { ($0.statement, $0.conditions) } + [("thermal", ["heat"])]
    )

    /// What a study is solved with, of whatever study.
    private static let conditions = Set(studies.values.joined())

    private static func outOfParts(_ statements: [ScriptStatement], in part: ScriptValue.Kind?) throws -> [ScriptStatement] {
        var out = [ScriptStatement]()
        for statement in statements {
            var head = statement
            if let part, statement.call.name == "values" {
                // The part's own values, which need not say whose they are.
                if let said = statement.call.arguments.first(where: { $0.label == "of" }) {
                    throw ScriptError(line: said.value.line, "The values in a part's braces are that part's, and say no 'of'.")
                }
                head.call.arguments.append(ScriptArgument(label: "of", value: ScriptValue(kind: part, line: statement.line)))
            } else if statement.call.name == "values", let said = statement.call.arguments.first(where: { $0.label == "of" }) {
                // Whose values they are is said by whose braces they are in.
                throw ScriptError(
                    line: said.value.line, "A part's values are written in the part's braces: Fixture = part() { values { … } }."
                )
            } else if let said = statement.call.arguments.first(where: { $0.label == "in" }) {
                // Which part a thing is in is said by whose braces it is
                // written in, and no other way.
                throw ScriptError(
                    line: said.value.line,
                    part == nil ? "What is in a part is written in the part's braces: Fixture = part() { … }."
                        : "What is in a part's braces is in that part, and says no 'in'."
                )
            } else if let part {
                head.call.arguments.append(ScriptArgument(label: "in", value: ScriptValue(kind: part, line: statement.line)))
            }
            // What a study is solved with is written in the study's braces.
            if Self.conditions.contains(statement.call.name) {
                let study = statement.call.name == "heat" ? "thermal" : "stress"
                throw ScriptError(
                    line: statement.line,
                    "'\(statement.call.name)' is written in the braces of the study it is solved in: Study = \(study)() { … }."
                )
            }
            // A study's braces hold what it is solved with: each is read
            // as a statement of the history's that says its study.
            if Self.studies[statement.call.name] != nil, let inner = statement.call.body {
                guard let name = statement.name, !name.isEmpty else {
                    throw ScriptError(line: statement.line, "A study with braces is given a name: Study = \(statement.call.name)() { … }.")
                }
                head.call.body = nil
                out.append(head)
                for var held in inner {
                    guard Self.studies[statement.call.name]?.contains(held.call.name) == true else {
                        let allowed = Self.studies[statement.call.name] ?? []
                        throw ScriptError(
                            line: held.line,
                            allowed.isEmpty
                                ? "A \(statement.call.name) study is solved with nothing in braces: nothing holds the parts as they fall."
                                : "'\(held.call.name)' is not what a \(statement.call.name) study is solved with: in its braces are "
                                + allowed.map { "\($0)()" }.joined(separator: " and ") + "."
                        )
                    }
                    if let said = held.call.arguments.first(where: { $0.label == "study" || $0.label == "in" }) {
                        throw ScriptError(line: said.value.line, "What is in a study's braces is in that study, and says no '\(said.label ?? "")'.")
                    }
                    if let part {
                        held.call.arguments.append(ScriptArgument(label: "in", value: ScriptValue(kind: part, line: held.line)))
                    }
                    // The study itself, whatever else is called what it is.
                    held.call.arguments.append(
                        ScriptArgument(label: "study", value: ScriptValue(kind: statement.entry.map { .entry($0) } ?? .path([name]), line: held.line))
                    )
                    out.append(held)
                }
                continue
            }
            guard statement.call.name == "part", let inner = statement.call.body else {
                out.append(head)
                continue
            }
            guard let name = statement.name, !name.isEmpty else {
                throw ScriptError(line: statement.line, "A part with braces is given a name: Fixture = part() { … }.")
            }
            head.call.body = nil
            out.append(head)
            // The part itself, whatever else is called what it is.
            out += try outOfParts(inner, in: statement.entry.map { .entry($0) } ?? .path([name]))
        }
        return out
    }

    /// Reads statements that each need something of another, bodies for
    /// the most part, in turns: a statement at a time, each body as far as
    /// it goes before it needs what another has not made yet
    /// (`NeedOrder.inTurns`). In a body's braces the order is still the
    /// one written: each statement comes after the one before it, and
    /// after a body declared before it there has been begun.
    ///
    /// What is read is then put in the order written, each body's
    /// statements together, which is where the order they are built in is
    /// worked out from (`DocumentContents.inBodyOrder`): the same from
    /// this text as from the history it was written from. Where no order
    /// reads them, they are read as written, and the one that names what
    /// is not there yet says so.
    private mutating func readInTurns(_ ring: [(at: Int, statement: ScriptStatement)], _ opened: [[Int]: Int]) throws {
        struct Step {
            var statement: ScriptStatement
            /// The body it opens, where it is the head of one, and the one
            /// that body is in.
            var opens: Int?
            var outer: Int?
            /// The body whose braces it is a statement in.
            var scope: Int?
            /// What it uses, among the names, and the statement written
            /// before it in its braces, or the body's head.
            var uses = Set<Int>()
            var before: Int?
        }
        var steps = [Step]()
        var units = [[Int]]()
        var makes = [Int: Int]()
        /// A body's head and what is in its braces, as steps: the place
        /// of the head.
        func open(_ statement: ScriptStatement, at path: [Int], in outer: Int?, after before: Int?) throws -> Int? {
            guard let index = opened[path] else { return nil }
            var head = statement
            head.call.body = nil
            let step = Step(statement: head, opens: index, outer: outer, uses: used(by: head, braces: false), before: before)
            let place = steps.count
            steps.append(step)
            var last = place
            for (number, inner) in (statement.call.body ?? []).enumerated() {
                if inner.call.name == "body" {
                    guard outer == nil else {
                        throw ScriptError(line: inner.line, "A body in another has none in it: it is written in the outer one's braces.")
                    }
                    // What follows a body declared here waits for it to
                    // be begun, not for all of it.
                    if let made = try open(inner, at: path + [number], in: index, after: last) { last = made }
                } else {
                    if let entry = inner.entry { makes[entry] = steps.count }
                    steps.append(Step(statement: inner, scope: index, uses: used(by: inner), before: last))
                    last = steps.count - 1
                }
            }
            return place
        }
        for (at, statement) in ring {
            let first = steps.count
            if statement.call.name == "body" {
                _ = try open(statement, at: [at], in: nil, after: nil)
            } else {
                if let entry = statement.entry { makes[entry] = steps.count }
                steps.append(Step(statement: statement, uses: used(by: statement)))
            }
            units.append(Array(first ..< steps.count))
        }
        let order = NeedOrder.inTurns(units) { place in
            steps[place].uses.compactMap { makes[$0] } + [steps[place].before].compactMap { $0 }
        }.order
        let start = features.count
        var madeBy = [Int]()
        for place in order {
            let step = steps[place]
            if let index = step.opens {
                try readBody(step.statement, index, in: step.outer)
            } else {
                scope = step.scope
                defer { scope = nil }
                try readAny(step.statement)
            }
            madeBy += [Int](repeating: place, count: features.count - start - madeBy.count)
        }
        // As written: each body's statements together.
        let made = Array(features[start...])
        let written = made.indices.sorted { (madeBy[$0], $0) < (madeBy[$1], $1) }
        features.replaceSubrange(start..., with: written.map { made[$0] })
    }

    /// Reads a body and what is in its braces, in the order written. A
    /// body declared there is in this one: a solid made in it and left
    /// apart, with what is done to that in braces of its own.
    private mutating func readBlock(_ statement: ScriptStatement, at path: [Int], in outer: Int?, _ opened: [[Int]: Int]) throws {
        guard let index = opened[path] else { return }
        var head = statement
        head.call.body = nil
        try readBody(head, index, in: outer)
        for (place, inner) in (statement.call.body ?? []).enumerated() {
            if inner.call.name == "body" {
                guard outer == nil else {
                    throw ScriptError(line: inner.line, "A body in another has none in it: it is written in the outer one's braces.")
                }
                try readBlock(inner, at: path + [place], in: index, opened)
            } else {
                scope = index
                defer { scope = nil }
                try readAny(inner)
            }
        }
    }

    /// Every path a call names something by, and everything the reader
    /// said for it: what may have to be read before it.
    static func paths(in call: ScriptCall, into found: inout [ScriptValue.Kind]) {
        for argument in call.arguments { paths(in: argument.value, into: &found) }
        for inner in call.body ?? [] {
            paths(in: inner.call, into: &found)
        }
    }

    static func paths(in value: ScriptValue, into found: inout [ScriptValue.Kind]) {
        switch value.kind {
        case .path, .entry:
            found.append(value.kind)
        case let .list(values):
            for value in values { paths(in: value, into: &found) }
        case let .object(fields):
            for field in fields { paths(in: field.value, into: &found) }
        case let .call(call):
            paths(in: call, into: &found)
        case .number, .string, .bool:
            break
        }
    }

    /// What a statement uses of what the history names, said where the
    /// statement is written: in its arguments, and with `braces` in what
    /// its own braces hold, a sketch's lines and constraints. What a
    /// sketch calls its own lines is not the history's.
    func used(by statement: ScriptStatement, braces: Bool = true) -> Set<Int> {
        var said = [ScriptValue.Kind]()
        for argument in statement.call.arguments { Self.paths(in: argument.value, into: &said) }
        if braces {
            for inner in statement.call.body ?? [] {
                Self.paths(in: inner.call, into: &said)
            }
        }
        let own = braces ? Set((statement.call.body ?? []).compactMap(\.name)) : []
        var found = Set<Int>()
        for kind in said {
            switch kind {
            case let .entry(entry):
                found.insert(entry)
            case let .path(path):
                guard let first = path.first, !own.contains(first) else { continue }
                if case let .entry(entry) = tree.resolve(path, from: statement.home).found { found.insert(entry) }
            default:
                break
            }
        }
        return found
    }

    /// Goes through the history as it is written and gives each statement
    /// the braces it is in, and each thing named a place among the names
    /// there (`NameTree`): a body's braces, a part's and a study's are
    /// each a place names are their own in.
    private mutating func named(_ statements: [ScriptStatement], in scope: Int) throws -> [ScriptStatement] {
        var out = statements
        for index in out.indices {
            out[index].home = scope
            let call = out[index].call
            guard !Self.isSaid(out[index]) else { continue }
            let holds = call.name == "body" || call.name == "part" || (Self.studies[call.name] != nil && call.body != nil)
            var opens: Int?
            if let name = out[index].name, !name.isEmpty {
                try Self.refuseOrigin(name, line: out[index].line)
                guard Feature.cleanName(name) == name else {
                    throw ScriptError(
                        line: out[index].line,
                        "'\(name)' cannot be a name: a name has no space at either end, and does not end in '~' and a number."
                    )
                }
                var entry = NameTree.Entry(name: name, scope: scope, line: out[index].line)
                // A body is no feature, and nothing's faces carry its name.
                if call.name != "body" { entry.kernel = name }
                if holds { entry.opens = tree.open(in: scope) }
                guard let made = tree.declare(entry) else {
                    let other = tree.scopes[scope].names[name].map { tree.entries[$0] }
                    throw ScriptError(
                        line: out[index].line,
                        entry.kernel != nil && other?.kernel != nil ? "There is already a feature named '\(name)'."
                            : "There is already something named '\(name)'."
                    )
                }
                out[index].entry = made
                opens = entry.opens
            }
            guard let inner = call.body else { continue }
            if holds { out[index].call.body = try named(inner, in: opens ?? tree.open(in: scope)) }
        }
        return out
    }

    /// Gives each feature the text names the name its faces carry in the
    /// kernel, which no other has: the one it is written under where that
    /// is free, in the order written, and otherwise that with a mark and a
    /// number, which nothing is made of (NameScopes.swift).
    private mutating func nameKernels() {
        for index in tree.entries.indices where tree.entries[index].kernel != nil {
            let kernel = DocumentContents.kernelName(tree.entries[index].name, taken: kernels)
            kernels.insert(kernel)
            tree.entries[index].kernel = kernel
        }
    }

    /// `Bracket = body(position = [20, 0, 0], axis = [0, 0, 1], angle = 90deg,
    /// in = Fixture) { … }`: what a body is called, where it stands in its
    /// part, and the part. One declared in the braces of `outer` is in
    /// that body, and so in its part and where it stands.
    private mutating func readBody(_ statement: ScriptStatement, _ index: Int, in outer: Int?) throws {
        if let stray = statement.call.formulas.first {
            throw ScriptError(line: stray.line, Self.noFormula(at: stray.path, of: statement.call.name))
        }
        if let stray = statement.call.tolerances.first {
            throw ScriptError(line: stray.line, Self.noTolerance(at: stray.path, of: statement.call.name))
        }
        try Self.noStrayVariable(in: statement)
        var arguments = Arguments(statement.call)
        guard let name = statement.name, !name.isEmpty else {
            throw ScriptError(line: statement.line, "A body is given a name: Bracket = body() { … }.")
        }
        here = statement.home
        // Nothing written beside it has its name, which was seen to as
        // the names were gone through; nor, outside every part, has a
        // drawing, a bill of materials or a render.
        guard here != 0 || isFreeOutside(name) else {
            throw ScriptError(line: statement.line, "There is already something named '\(name)'.")
        }
        scopes[index].placement = try placement(&arguments)
        if let value = arguments.labeled("from") { scopes[index].tip = try feature(value) }
        let said = try look(&arguments)
        scopes[index].look = said.look
        scopes[index].material = said.material
        if let outer {
            // In a body: a solid made there and left apart from it.
            guard scopes[index].placement.isIdentity else {
                throw ScriptError(line: statement.line, "A body in another stands where that one does, and has no position of its own.")
            }
            if let value = arguments.labeled("in") {
                throw ScriptError(line: value.line, "A body in another is in that one's part, and says none of its own.")
            }
            scopes[index].within = outer
            scopes[index].part = scopes[outer].part
        } else if let value = arguments.labeled("in") {
            // The part whose braces it is in, which the reader says.
            let part = try feature(value)
            guard features.first(where: { $0.id == part })?.isPart == true else {
                throw ScriptError(line: value.line, "'in' names a part, made with part().")
            }
            scopes[index].part = part
        }
        try arguments.finish()
    }

    /// What a body says of how it is drawn and gives off heat, and what it
    /// is made of, by name: `color`, `opacity`, `emissivity`, `film` and
    /// `material`, on the body's statement, or on the one statement a body
    /// with no braces is.
    private func look(_ arguments: inout Arguments, opacity readsOpacity: Bool = true, film readsFilm: Bool = true) throws
        -> (look: BodyLook, material: (name: String, line: Int)?) {
        var look = BodyLook()
        if let value = arguments.labeled("color") { look.color = try color(value) }
        if readsOpacity, let value = arguments.labeled("opacity") {
            guard case let .number(number, nil) = value.kind, (0...1).contains(number) else {
                throw ScriptError(line: value.line, "An opacity is a plain number from 0 to 1.")
            }
            look.opacity = number
        }
        var material: (String, Int)?
        if let value = arguments.labeled("material") { material = (try string(value, "material", example: "aluminum"), value.line) }
        if let value = arguments.labeled("emissivity") {
            guard case let .number(number, nil) = value.kind, (0...1).contains(number) else {
                throw ScriptError(line: value.line, "An emissivity is a plain number from 0 to 1.")
            }
            look.emissivity = number
        }
        if readsFilm, let value = arguments.labeled("film") {
            look.film = try within(value, 0...Double.greatestFiniteMagnitude, "A film coefficient is 0 or more, in W/(m²·K).") {
                try quantity($0, .film)
            }
        }
        return (look, material)
    }

    /// Refuses what a body is drawn as or made of where anything but the
    /// feature the body starts from says it: it is the body's, said once.
    func refuseSettingsOffBodies() throws {
        guard !saidOfBody.isEmpty else { return }
        for body in DocumentContents(features: features).bodies {
            for id in body.features where id != body.base {
                guard let (label, line) = saidOfBody[id] else { continue }
                throw ScriptError(line: line, "'\(label)' is the body's, and is said where the body starts, or on body().")
            }
        }
    }

    /// What a body's statement says of how it looks and what it is made
    /// of, on the feature it starts from.
    private mutating func say(_ body: BodyScope, on feature: inout Feature) {
        feature.look = feature.look.over(body.look)
        if let (name, line) = body.material {
            if let material = PartMaterial(rawValue: name) {
                feature.material = material
            } else {
                madeOf.append((feature.id, name, line))
            }
        }
    }

    /// Gives each body its name and where it stands, on the feature it
    /// starts from — a body is that feature and what is built onto its
    /// solid — and says of whatever else its braces hold that it is in it.
    private mutating func finishBodies() throws {
        let at = Dictionary(features.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        for body in scopes {
            guard let base = body.base, let index = at[base] else {
                // Nothing in its braces makes a solid yet: a body all the
                // same, with what is drawn in it (`Feature.EmptyBody`). One
                // declared in another body's braces is refused, as it was.
                guard body.base == nil, body.within == nil else {
                    throw ScriptError(
                        line: body.line,
                        "'\(body.name)' has no solid in it yet: a body is its first solid and what is built onto that."
                    )
                }
                // Its feature is named for it, by a name no feature has.
                let kernel = DocumentContents.kernelName(body.name, taken: kernels)
                kernels.insert(kernel)
                var empty = Feature(name: kernel, kind: .emptyBody(Feature.EmptyBody()))
                empty.bodyName = body.name
                say(body, on: &empty)
                if !body.placement.isIdentity { empty.bodyPlacement = body.placement }
                if let values = body.values, !values.isEmpty { empty.bodyValues = values }
                empty.container = body.part
                features.append(empty)
                for other in body.others {
                    if let index = at[other] { features[index].inBody = empty.id }
                }
                continue
            }
            features[index].bodyName = body.name
            var first = features[index]
            say(body, on: &first)
            features[index] = first
            if !body.placement.isIdentity { features[index].bodyPlacement = body.placement }
            if let values = body.values, !values.isEmpty { features[index].bodyValues = values }
            for other in body.others {
                if let index = at[other] { features[index].inBody = base }
            }
            if let outer = body.within { features[index].inBody = scopes[outer].base }
        }
        // An instance in a body's braces, or a pattern there that places
        // copies of a body, is one the body uses up, which is what puts
        // it in the body and in its coordinates (`bodyMembership`). Any
        // other stands in its part, and is written there.
        guard scopes.contains(where: { !$0.instances.isEmpty }) else { return }
        let membership = DocumentContents(features: features).bodyMembership
        for body in scopes {
            // A solid left apart in a body is in that body.
            var outer = body
            while let within = outer.within { outer = scopes[within] }
            for instance in body.instances where outer.base == nil || membership[instance.id] != outer.base {
                throw ScriptError(
                    line: instance.line,
                    "'\(instance.name)' is used by nothing in '\(body.name)': an instance in a body's braces, or a pattern "
                        + "of a body, is one the body uses up, in a cut, a union or an intersect there. Any other is written "
                        + "outside the braces."
                )
            }
        }
    }

    /// Notes the file a thing was read from, where that is not `standard`,
    /// the one a thing of its kind is put in: it is written back there.
    private mutating func note(_ item: DocumentLayout.Item, standard: String?) {
        guard let path, path != standard else { return }
        layout.homes[item] = path
    }

    /// The name a statement gives a bill of materials or a render: one
    /// that nothing else in the document has.
    private func freshName(_ statement: ScriptStatement, _ needs: String) throws -> String {
        guard let name = statement.name, !name.isEmpty else { throw ScriptError(line: statement.line, needs) }
        try Self.refuseOrigin(name, line: statement.line)
        // Nor a word `export(…)` has a meaning of its own for.
        guard isFree(name), !Exported.words.contains(name) else {
            throw ScriptError(line: statement.line, "There is already something named '\(name)'.")
        }
        return name
    }

    /// Whether nothing read so far is called `name`.
    /// XY, XZ, YZ, X, Y, Z and ORIGIN are the model's own planes, axes and
    /// origin wherever they are said, and name nothing else.
    static func refuseOrigin(_ name: String, line: Int) throws {
        guard Feature.Datum.Origin(rawValue: name) == nil else {
            throw ScriptError(line: line, "'\(name)' is the model's own: XY, XZ, YZ, X, Y, Z and ORIGIN name nothing else.")
        }
    }

    func isFree(_ name: String) -> Bool {
        tree.scopes[0].names[name] == nil && isFreeOutside(name)
    }

    /// Whether none of what is said about the history is called `name`: no
    /// drawing, bill of materials or render, which are named beside what
    /// is in no part.
    func isFreeOutside(_ name: String) -> Bool {
        !drawings.contains { $0.name == name } && bomNames[name] == nil && renderNames[name] == nil
    }

    /// `values { … }`, the document's named values, or those of the part
    /// whose braces they are in, which the reader says with `of`: Calcium
    /// in a block, as it is written. A package keeps them in files of
    /// their own unless they were put here; a document that is one file
    /// has them all this way.
    private mutating func readValues(_ call: ScriptCall) throws {
        var arguments = Arguments(call)
        guard let text = call.text else {
            throw ScriptError(line: call.line, "Expected values { … }: the values in braces, a line each.")
        }
        if let value = arguments.labeled("of") {
            let id = try feature(value)
            guard let index = features.firstIndex(where: { $0.id == id }), case var .part(part) = features[index].kind else {
                throw ScriptError(line: value.line, "'of' names a part, made with part().")
            }
            guard part.values.isEmpty else {
                throw ScriptError(line: call.line, "'\(features[index].name)' has its values already.")
            }
            part.values = text
            features[index].kind = .part(part)
            note(.feature(id), standard: nil)
        } else {
            guard values == nil else {
                throw ScriptError(line: call.line, "The document's values are said once.")
            }
            values = text
            valuesLine = call.line
            note(.values, standard: nil)
        }
        try arguments.finish()
    }

    /// `[made, purchased, hardware]`, or some of them.
    private func categories(_ value: ScriptValue, _ label: String) throws -> Set<BOMCategory> {
        Set(try list(value).map { try OptionWord.word($0, label) })
    }

    /// Reads `Parts = bom(of = Fixture, categories = [hardware], build = 10)`.
    private mutating func readBOM(_ statement: ScriptStatement) throws {
        var arguments = Arguments(statement.call)
        let name = try freshName(statement, "A bill of materials needs a name: Parts = bom().")
        var bom = BillOfMaterials(name: name)
        guard boms.list(named: bom.name) == nil else {
            throw ScriptError(line: statement.line, "There is already a bill of materials called '\(bom.name)'.")
        }
        // The part is named and not looked for: a list of a part that is
        // gone says so itself, where it is shown.
        if let value = arguments.labeled("of") {
            // By the name no other feature has, where the part is there.
            if case let .path(path) = value.kind, case let (.entry(index), rest) = tree.resolve(path, from: 0), rest.isEmpty,
               let kernel = tree.entries[index].kernel {
                bom.scope = kernel
            } else {
                bom.scope = try word(value, "the name of a part")
            }
        }
        if let value = arguments.labeled("categories") { bom.categories = try categories(value, "categories") }
        if let value = arguments.labeled("filter") { bom.filter = try string(value, "filter") }
        if let value = arguments.labeled("build") {
            bom.buildQuantity = try whole(value, 1...Int.max, "A build is how many are made: a whole number, 1 or more.")
        }
        if let value = arguments.labeled("layout") {
            bom.layout = try OptionWord.word(value, "layout")
        }
        if let value = arguments.labeled("margin") {
            bom.marginPercent = try within(value, 0...Double.greatestFiniteMagnitude, "A margin is a percentage, 0 or more.", number)
        }
        if let value = arguments.labeled("marginMinimum") {
            bom.marginMinimum = try whole(value, 0...Int.max, "A margin's least is how many more, a whole number, 0 or more.")
        }
        if let value = arguments.labeled("marginOn") { bom.marginCategories = try categories(value, "marginOn") }
        if let value = arguments.labeled("cost") { bom.showsCost = try bool(value) }
        if let value = arguments.labeled("mergeCopies") { bom.mergesCopies = try bool(value) }
        if let value = arguments.labeled("includeHidden") { bom.countsHidden = try bool(value) }
        try arguments.finish()
        boms.lists.append(bom)
        bomNames[name] = bom.name
        note(.bom(bom.id), standard: DocumentPackage.bomFile)
    }

    /// Reads `item(Pad, partNumber = "TL-1001", cost = 12.5)`: what is said
    /// of one item of the bills of materials, by the item's key
    /// (`BOMItem.key`), which is a feature's name where it can be and is
    /// in quotes where it cannot — a fastener's, or a variant's.
    private mutating func readItem(_ call: ScriptCall) throws {
        var arguments = Arguments(call)
        let first = try arguments.first()
        /// The feature a path names, by the name no other has: a body's
        /// first, where it names the body. The path as it is written, for
        /// one that is gone.
        func kernel(_ path: [String]) -> String {
            if case let (.entry(index), rest) = tree.resolve(path, from: 0), rest.isEmpty {
                if let kernel = tree.entries[index].kernel { return kernel }
                if let body = tree.entries[index].body, let base = scopes[body].base,
                   let first = features.first(where: { $0.id == base }) {
                    return first.name
                }
            }
            return Self.gone(path)
        }
        var key: String
        switch first.kind {
        case let .string(text) where text.hasPrefix(BOMItem.fastenerPrefix):
            key = text
        case let .path(path) where !path.isEmpty:
            key = kernel(path)
        default:
            throw ScriptError(
                line: first.line,
                "An item is named by its body, item(Bracket, …), and a fastener's by its key in quotes."
            )
        }
        // What an instance makes of the body with values of its own.
        if let value = arguments.labeled("variant") { key += "{" + (try string(value, "variant")) + "}" }
        guard boms.items[key] == nil else {
            throw ScriptError(line: call.line, "What is said of '\(key)' is said once.")
        }
        var info = BOMItemInfo()
        if let value = arguments.labeled("category") { info.category = try categories(ScriptValue(kind: .list([value]), line: value.line), "category").first }
        info.isExcluded = try bool(arguments.labeled("excluded"))
        if let value = arguments.labeled("partNumber") { info.partNumber = try string(value, "partNumber") }
        if let value = arguments.labeled("description") { info.description = try string(value, "description") }
        if let value = arguments.labeled("vendor") { info.vendor = try string(value, "vendor") }
        if let value = arguments.labeled("cost") { info.unitCost = try number(value) }
        if let value = arguments.labeled("currency") { info.currency = try string(value, "currency") }
        if let value = arguments.labeled("pack") {
            // A pack of one is none.
            let size = try whole(value, 1...Int.max, "A pack is how many come in one: a whole number, 1 or more.")
            info.packSize = size > 1 ? size : nil
        }
        try arguments.finish()
        if !info.isEmpty { boms.items[key] = info }
        note(.item(key), standard: DocumentPackage.bomFile)
    }

    /// The two faces of a lens: `front = 11.653, frontConic = -0.541,
    /// frontAspheric = [-7.5e-6, …]`, and so for `back`.
    private func lensFaces(
        _ arguments: inout Arguments, front: Feature.LensFace, back: Feature.LensFace
    ) throws -> (Feature.LensFace, Feature.LensFace) {
        var faces = [front, back]
        for (index, name) in ["front", "back"].enumerated() {
            if let value = arguments.labeled(name) { faces[index].radius = try length(value) }
            if let value = arguments.labeled(name + "Conic") { faces[index].conic = try number(value) }
            if let value = arguments.labeled(name + "Aspheric") {
                let terms = try list(value)
                guard terms.count <= Feature.LensFace.mostTerms else {
                    throw ScriptError(
                        line: value.line, "A face has at most \(Feature.LensFace.mostTerms) aspheric terms: what h^4, h^6 and on to h^16 are times."
                    )
                }
                faces[index].aspheric = try terms.map(number)
            }
        }
        return (faces[0], faces[1])
    }

    /// Reads `material("Black Anodized", base = "aluminum", emissivity =
    /// 0.85)`: a material of the document's own, by its name, with what it
    /// is derived from and only what it says itself. One with no base
    /// says its group and every figure. See DocumentMaterial.swift.
    private mutating func readMaterial(_ call: ScriptCall) throws {
        var arguments = Arguments(call)
        guard let first = arguments.positional(), case let .string(name) = first.kind else {
            throw ScriptError(line: call.line, "A material is named in quotes: material(\"Invar\", base = \"steel\", thermalExpansion = 1.2).")
        }
        guard name.isOneLine else {
            throw ScriptError(line: first.line, "A material's name is one line, with no line breaks, tabs or other control characters in it.")
        }
        var material = DocumentMaterial(name: name.trimmingCharacters(in: .whitespaces))
        if let value = arguments.labeled("base") { material.base = try string(value, "base").trimmingCharacters(in: .whitespaces) }
        if let value = arguments.labeled("group") { material.group = MaterialGroup.spelled(try OptionWord.title(value, "group")) }
        if let value = arguments.labeled("grade") { material.grade = try string(value, "grade") }
        if let value = arguments.labeled("color") { material.color = try color(value) }
        if let value = arguments.labeled("metal") { material.isMetal = try bool(value) }
        if let value = arguments.labeled("brittle") { material.isBrittle = try bool(value) }
        for figure in DocumentMaterial.Figure.allCases {
            guard let value = arguments.labeled(figure.rawValue) else { continue }
            // In its unit, or another of its kind: 200GPa.
            let unit = figure.unit.isEmpty ? nil : figure.unit
            let calcium = unit.map {
                $0.replacingOccurrences(of: "³", with: "^3").replacingOccurrences(of: "·", with: "*").replacingOccurrences(of: "µ", with: "u")
            }
            material.figures[figure] = try quantity(value, Quantity(name: "a material's \(figure.rawValue)", unit: unit, calcium: calcium))
        }
        if let value = arguments.labeled("sellmeier") {
            material.sellmeier = try list(value).map { term in
                let pair = try list(term).map(number)
                guard pair.count == 2 else {
                    throw ScriptError(line: term.line, "A Sellmeier term is [B, C], with C in square micrometers.")
                }
                return SIMD2(pair[0], pair[1])
            }
        }
        if let value = arguments.labeled("transmits") {
            let ends = try list(value).map { try quantity($0, .wavelength) }
            guard ends.count == 2, ends[0] >= 0, ends[0] < ends[1] else {
                throw ScriptError(line: value.line, "What a material passes is from one wavelength to a longer one: [1200, 9000].")
            }
            material.transmits = ends[0]...ends[1]
        }
        if let value = arguments.labeled("note") { material.note = try string(value, "note") }
        try arguments.finish()
        materials.append((material, call.line, path))
        note(.material(material.id), standard: material.standardPath)
    }

    /// Works the document's own materials out, now that all of them are
    /// read, and gives each feature made of one the material it names. A
    /// name that is neither the app's nor the document's is a mistake:
    /// most likely a file gone from the package's Materials folder.
    mutating func finishMaterials() throws {
        let (found, problems) = DocumentMaterial.resolved(materials.map(\.material))
        if let problem = problems.first, let said = materials.first(where: { $0.material.id == problem.id }) {
            let place = said.path.flatMap { $0 == DocumentPackage.modelFile ? nil : "In \($0): " } ?? ""
            throw ScriptError(line: said.line, place + problem.message)
        }
        var named = [String: PartMaterial]()
        for (material, _, _) in materials { named[PartMaterial.folded(material.name)] = found[material.id] }
        var places = [UUID: Int]()
        for (index, feature) in features.enumerated() { places[feature.id] = index }
        for (feature, name, line) in madeOf {
            guard let material = named[PartMaterial.folded(name)] else {
                throw ScriptError(
                    line: line,
                    "'\(name)' is not a material: it is none of the app's, and the document has no material of that name "
                        + "in its \(DocumentPackage.materialsFolder) folder. The app's are: "
                        + PartMaterial.allCases.map(\.scriptName).joined(separator: ", ") + "."
                )
            }
            if let index = places[feature] { features[index].material = material }
        }
        madeOf = []
    }

    /// Reads `Hero = render(azimuth = 45deg, elevation = 35.264deg, size =
    /// [2048, 2048])`: a picture of the model, by the camera it is taken
    /// from. It is exported when an `export(Hero)` says so.
    private mutating func readRender(_ statement: ScriptStatement) throws {
        var arguments = Arguments(statement.call)
        let name = try freshName(statement, "A render needs a name: Hero = render(azimuth = 45deg, elevation = 35deg).")
        func angle(_ label: String) throws -> Float? {
            try arguments.labeled(label).map { ScriptNumber.radians(try degrees($0)) }
        }
        var render = ExportRender(
            name: name,
            azimuth: try angle("azimuth") ?? 0.785398, elevation: try angle("elevation") ?? 0.615480
        )
        render.isEnabled = false
        if let roll = try angle("roll") { render.roll = roll }
        if let value = arguments.labeled("zoom") {
            render.zoom = Float(try within(value, Double.leastNonzeroMagnitude...Double.greatestFiniteMagnitude, "A zoom is more than 0.", number))
        }
        if let value = arguments.labeled("target") {
            render.target = try exactLengths(value, count: 3).map { Float($0) }
        }
        render.fitRadius = try arguments.labeled("fitRadius").map { Float(try exactLength($0)) }
        if try bool(arguments.labeled("orthographic")) { render.projection = "orthographic" }
        if let value = arguments.labeled("style") { render.style = try OptionWord.word(value, "style", ExportRender.styles) }
        render.isRayTraced = try bool(arguments.labeled("rayTraced"))
        render.isLight = !(try bool(arguments.labeled("dark")))
        if let value = arguments.labeled("size") {
            let size = try list(value)
            let refusal = "A picture's size is [across, down], in pixels: whole numbers from 16 to 8192."
            guard size.count == 2 else { throw ScriptError(line: value.line, refusal) }
            render.width = try whole(size[0], 16...8192, refusal)
            render.height = try whole(size[1], 16...8192, refusal)
        }
        if let value = arguments.labeled("fieldOfView") {
            render.fieldOfView = Float(try within(value, 0.5...150, "A field of view is from 0.5° to 150°.", degrees))
        }
        render.isLocked = try bool(arguments.labeled("locked"))
        render.isFreeform = try bool(arguments.labeled("freeform"))
        try arguments.finish()
        exports.renders.append(render)
        renderNames[name] = render.id
        note(.render(render.id), standard: DocumentPackage.exportsFile)
    }

    /// Finds what each `export(…)` names, now that everything is read:
    /// `step`, `fcstd` and `threemf` are the model's, and any other word is a drawing,
    /// a bill of materials or a render.
    mutating func finishExports() throws {
        for (name, isDrawing, format, line, path) in exported {
            let key: String
            let place = path.flatMap { $0 == DocumentPackage.modelFile ? nil : "In \($0): " } ?? ""
            var isOfDrawing = false
            if name == Exported.step, !isDrawing {
                exports.step = true
                key = name
            } else if name == Exported.fcstd, !isDrawing {
                exports.fcstd = true
                key = name
            } else if name == Exported.threeMF, !isDrawing {
                exports.threeMF = true
                key = name
            } else if let drawing = drawings.first(where: { $0.name == name }) {
                exports.drawings.insert(name)
                if let format, format != .pdf { exports.drawingFormats[name] = format }
                isOfDrawing = true
                key = Exported.key(drawing.id)
            } else if !isDrawing, let bom = bomNames[name].flatMap({ boms.list(named: $0) }) {
                exports.boms.insert(bom.name)
                key = Exported.key(bom.id)
            } else if !isDrawing, let id = renderNames[name],
                      let index = exports.renders.firstIndex(where: { $0.id == id }) {
                exports.renders[index].isEnabled = true
                key = Exported.key(id)
            } else {
                throw ScriptError(
                    line: line, place + "There is no drawing, bill of materials or render named '\(name)' to export."
                )
            }
            if let format, !isOfDrawing {
                throw ScriptError(
                    line: line, place + "'format = \(format.rawValue)' is for a drawing, and '\(name)' is not one."
                )
            }
            if let path, path != DocumentPackage.exportsFile { layout.homes[.export(key)] = path }
        }
        exported = []
    }

    /// Whether a statement is one of the things said about the history —
    /// a drawing, the values, a bill of materials and its items, a render,
    /// what is exported — and no feature of it.
    static func isSaid(_ statement: ScriptStatement) -> Bool {
        switch (statement.call.name, statement.name) {
        case ("drawing", _), ("bom", _), ("render", _): return true
        case ("values", nil), ("item", nil), ("export", nil), ("updateExports", nil), ("parts", nil): return true
        case ("material", nil): return true
        default: return false
        }
    }

    /// The features the other files of Cadmium hold, to be read with the
    /// model's as one history: a part in a file of its own may use what
    /// is in another's, and each statement is read after what it names
    /// whichever file that is in. Their lines are counted on from a
    /// number of the file's own (`lineSpan`), which is how a mistake is
    /// told to be that file's and each feature the file it was read from.
    mutating func takeHistory() throws -> [ScriptStatement] {
        var taken = [ScriptStatement]()
        for path in files.keys.sorted(by: DocumentPackage.readsBefore)
        where Cadmium.isFile(path) && path != DocumentPackage.modelFile && !Cadmium.isApart(path) {
            guard let text = files[path].flatMap({ String(data: $0, encoding: .utf8) }) else { continue }
            let file: ScriptFile
            do {
                file = try ScriptParser.parse(text)
            } catch let error as ScriptError {
                throw ScriptError(line: error.line, "In \(path): \(error.message)")
            }
            let features = file.statements.filter { !Self.isSaid($0) }
            guard !features.isEmpty else { continue }
            historyFiles.append(path)
            taken += features.map { $0.shifted(by: historyFiles.count * Self.lineSpan) }
        }
        return taken
    }

    /// A mistake in a file taken into the history, said as that file's.
    func placed(_ error: ScriptError) -> ScriptError {
        let file = error.line / Self.lineSpan - 1
        guard error.line > Self.lineSpan, historyFiles.indices.contains(file) else { return error }
        return ScriptError(line: error.line % Self.lineSpan, "In \(historyFiles[file]): \(error.message)")
    }

    /// Reads the other files of Cadmium a package has, by their paths.
    /// What they say about the history is read after all of it, and may
    /// name anything in it; their features were read with it.
    /// Nothing hidden is the document's, nor is another document kept
    /// inside this one's package.
    mutating func readFragments() throws {
        defer {
            path = files.isEmpty ? nil : DocumentPackage.modelFile
            isModel = true
        }
        for path in files.keys.sorted(by: DocumentPackage.readsBefore)
        where Cadmium.isFile(path) && path != DocumentPackage.modelFile && !Cadmium.isApart(path) {
            guard let text = files[path].flatMap({ String(data: $0, encoding: .utf8) }) else {
                throw ScriptError(line: 1, "'\(path)' is not text.")
            }
            self.path = path
            isModel = false
            do {
                try read(try ScriptParser.parse(text))
            } catch let error as ScriptError {
                // The line is one of this file's, not of the history's.
                throw ScriptError(line: error.line, "In \(path): \(error.message)")
            }
        }
    }

    /// Refuses braces after a statement that holds nothing in them, which
    /// would go unread.
    static func noBraces(_ statement: ScriptStatement) throws {
        guard statement.call.body != nil else { return }
        throw ScriptError(line: statement.line, "'\(statement.call.name)' holds nothing in braces: what is in them would not be read.")
    }

    /// Refuses `var` before a number nothing works out: written with no
    /// formula after it, it would be read as the number alone. Only what
    /// `worked` lets through says it of itself, as a threaded hole's
    /// diameter that its thread gives; in a sketch, where every position
    /// is free for the solver, the word is KCL's and is not looked at.
    static func noStrayVariable(in statement: ScriptStatement, worked: Set<[ScriptStep]> = []) throws {
        if let stray = statement.call.numbers.first(where: {
            $0.value.isVariable && $0.value.formula == nil && !worked.contains($0.path)
        }) {
            throw ScriptError(
                line: stray.value.line,
                "'var' before '\(stray.path.shown)' of '\(statement.call.name)' says it is worked out, and nothing after it says from what: "
                    + "write the number alone, or var 10 <= width / 2."
            )
        }
        guard statement.call.name != "sketch" else { return }
        for inner in statement.call.body ?? [] { try noStrayVariable(in: inner) }
    }

    /// What is said of a formula written on something no formula drives.
    static func noFormula(at path: [ScriptStep], of function: String, among numbers: [FeatureNumber] = []) -> String {
        let can = numbers.compactMap { $0.paths.first?.shown }
        let which = can.isEmpty ? "" : " Those it can are " + can.joined(separator: ", ") + "."
        return "What is written as '\(path.shown)' of '\(function)' cannot follow a formula: "
            + "'var 10 <= width / 2' is written in place of one of a feature's own numbers, or a dimension's." + which
    }

    /// What to say of a tolerance written on what takes none.
    static func noTolerance(at path: [ScriptStep], of function: String, among numbers: [FeatureNumber] = []) -> String {
        let can = numbers.compactMap { $0.paths.first?.shown }
        let which = can.isEmpty ? "" : " Those it can are " + can.joined(separator: ", ") + "."
        return "What is written as '\(path.shown)' of '\(function)' takes no tolerance: "
            + "'10 ± 0.1' is written in place of one of a feature's own numbers, or a dimension's." + which
    }

    private mutating func read(_ statement: ScriptStatement) throws {
        let call = statement.call
        var arguments = Arguments(call)
        /// The file of the package it reads, and where one for a feature
        /// of its kind is put: see `note`.
        var kept: (path: String, folder: String, fileExtension: String)?
        if call.body != nil, call.name != "sketch" {
            throw ScriptError(line: call.line, "Only a sketch has a block in { }.")
        }
        /// The body whose braces this statement is in.
        let inside = scope
        /// `union = false`: what it makes is left a solid of its own.
        let apart = try arguments.labeled("union").map { try !bool($0) } ?? false
        /// The body as it stands, for what is written in its braces and
        /// works on it.
        func standing() throws -> UUID {
            guard let inside else {
                throw ScriptError(
                    line: call.line,
                    "'\(call.name)' works on a body, and is written in that body's braces: Name = body() { … }."
                )
            }
            guard let tip = scopes[inside].tip else {
                throw ScriptError(
                    line: call.line,
                    "'\(call.name)' has no solid to work on yet: the first statement in a body's braces makes one, "
                        + "or the body says the solid it starts from, body(from = Solid)."
                )
            }
            return tip
        }
        /// The solid a statement changes: the body as it stands, which
        /// goes unnamed.
        func acted() throws -> UUID {
            let tip = try standing()
            if let named = arguments.positional() {
                throw ScriptError(
                    line: named.line,
                    "In a body's braces '\(call.name)' works on the body as it stands, and names no solid."
                )
            }
            return tip
        }
        /// What a swept sketch does. In a body's braces it joins the body
        /// as it stands, or under a name that ends in Cut is taken out of
        /// it; the first there is the body, and with `union = false` it is
        /// left a solid of its own. Outside any braces it is one.
        func swept() throws -> (SolidOperation, UUID?) {
            if call.name.hasSuffix("Cut") {
                guard !apart else {
                    throw ScriptError(line: call.line, "'\(call.name)' is taken out of the body, and cannot be left apart from it.")
                }
                return (.cut, try standing())
            }
            guard let inside, let tip = scopes[inside].tip, !apart else { return (.new, nil) }
            return (.add, tip)
        }
        /// What a pattern of bodies repeats (PatternBodies.swift): outside
        /// a body's braces, or first in them, the body named first, by one
        /// of its features or by its own name, which stands for the body as
        /// it ends up. Nil for a pattern in a body, of what that body has:
        /// the features in a list, or with none the body whole. One in a
        /// body's braces that names a body, and not in a list, is a
        /// pattern of that body all the same, made there for the body to
        /// use up: `Row = linearPattern(Pin, …)`, then `cut(Row)`.
        func repeatedBody() throws -> UUID? {
            if let inside, scopes[inside].tip != nil {
                let bare = call.arguments.first { $0.label == nil }?.value
                guard case .path? = bare?.kind else { return nil }
            }
            guard let first = arguments.positional() else {
                throw ScriptError(
                    line: call.line,
                    "Outside a body's braces '\(call.name)' repeats a body, named first: \(call.name)(Arm, …)."
                )
            }
            guard case .path = first.kind else {
                throw ScriptError(
                    line: first.line,
                    "Outside a body's braces '\(call.name)' repeats a body, named first: \(call.name)(Arm, …). "
                        + "Features are repeated in their body's braces."
                )
            }
            if let body = body(first), let base = scopes[body].base { return base }
            let named = try self.feature(first)
            // What has no solid to show again is never what one repeats.
            if let refusal = features.first(where: { $0.id == named })?.whyNotRepeated {
                throw ScriptError(line: first.line, refusal)
            }
            return named
        }
        /// What a Mirrored or a pattern repeats: the features in a list,
        /// onto the body as it stands; or with none, that body whole.
        func repeated() throws -> (target: UUID, sources: [UUID]) {
            let tip = try standing()
            guard let first = arguments.positional() else { return (tip, []) }
            guard case .list = first.kind else {
                throw ScriptError(
                    line: first.line,
                    "In a body's braces '\(call.name)' repeats the features in a list, \(call.name)([Pocket], …), or with none the body whole."
                )
            }
            let sources = try list(first).map(self.feature)
            guard !sources.isEmpty else {
                throw ScriptError(line: first.line, "'\(call.name)' needs the features to repeat, \(call.name)([Pocket], …).")
            }
            return (tip, sources)
        }

        let kind: Feature.Kind
        // What numbers written in its braces follow, by the names its
        // formulas are kept under: a sketch pattern's spacing.
        var followedInBraces = [String: String]()
        switch call.name {
        case "box":
            var box = Feature.Box()
            if let value = arguments.labeled("length") { box.length = try length(value) }
            if let value = arguments.labeled("width") { box.width = try length(value) }
            if let value = arguments.labeled("height") { box.height = try length(value) }
            box.placement = try placement(&arguments)
            kind = .box(box)
        case "cylinder":
            var cylinder = Feature.Cylinder()
            if let value = arguments.labeled("radius") { cylinder.radius = try length(value) }
            if let value = arguments.labeled("height") { cylinder.height = try length(value) }
            cylinder.placement = try placement(&arguments)
            kind = .cylinder(cylinder)
        case "sphere":
            var sphere = Feature.Sphere()
            if let value = arguments.labeled("radius") { sphere.radius = try length(value) }
            sphere.placement = try placement(&arguments)
            kind = .sphere(sphere)
        case "cone":
            var cone = Feature.Cone()
            if let value = arguments.labeled("bottomRadius") { cone.bottomRadius = try length(value) }
            if let value = arguments.labeled("topRadius") { cone.topRadius = try length(value) }
            if let value = arguments.labeled("height") { cone.height = try length(value) }
            cone.placement = try placement(&arguments)
            kind = .cone(cone)
        case "torus":
            var torus = Feature.Torus()
            if let value = arguments.labeled("majorRadius") { torus.majorRadius = try length(value) }
            if let value = arguments.labeled("minorRadius") { torus.minorRadius = try length(value) }
            torus.placement = try placement(&arguments)
            kind = .torus(torus)
        case "wedge":
            var wedge = Feature.Wedge()
            let bounds: [(String, WritableKeyPath<Feature.Wedge, Double>)] = [
                ("xMin", \.xMin), ("yMin", \.yMin), ("zMin", \.zMin), ("xMax", \.xMax), ("yMax", \.yMax),
                ("zMax", \.zMax), ("x2Min", \.x2Min), ("z2Min", \.z2Min), ("x2Max", \.x2Max), ("z2Max", \.z2Max),
            ]
            for (label, path) in bounds {
                if let value = arguments.labeled(label) { wedge[keyPath: path] = try length(value) }
            }
            wedge.placement = try placement(&arguments)
            kind = .wedge(wedge)
        case "ellipsoid":
            var ellipsoid = Feature.Ellipsoid()
            if let value = arguments.labeled("xRadius") { ellipsoid.xRadius = try length(value) }
            if let value = arguments.labeled("yRadius") { ellipsoid.yRadius = try length(value) }
            if let value = arguments.labeled("zRadius") { ellipsoid.zRadius = try length(value) }
            ellipsoid.placement = try placement(&arguments)
            kind = .ellipsoid(ellipsoid)
        case "tetrahedron", "octahedron", "dodecahedron", "icosahedron":
            // One of the regular solids, by the length of its edge.
            guard let shape = Feature.Polyhedron.Shape(rawValue: call.name) else {
                throw ScriptError(line: call.line, "Unknown function '\(call.name)'.")
            }
            var solid = Feature.Polyhedron(shape)
            if let value = arguments.labeled("edge") { solid.edge = try length(value) }
            solid.placement = try placement(&arguments)
            kind = .polyhedron(solid)
        case "fastener":
            // fastener("ISO4762", size = "M6", length = 20, …): the standard
            // by FreeCAD's name for it, which must be one there is a table
            // for, as the size must be one of its sizes.
            let named = try arguments.first()
            var fastener = Feature.Fastener(standard: try string(named))
            guard let standard = FastenerCatalog.standard(fastener.standard) else {
                throw ScriptError(
                    line: named.line,
                    "There is no table for the standard '\(fastener.standard)': it is one of \(FastenerCatalog.standards.map(\.id).joined(separator: ", "))."
                )
            }
            fastener.standard = standard.id
            let size = try arguments.required("size")
            fastener.size = try string(size, "size", example: "M4x0.7")
            guard standard.size(fastener.size) != nil else {
                throw ScriptError(
                    line: size.line,
                    "\(standard.code) has no size '\(fastener.size)': it has \(standard.sizes.map(\.name).joined(separator: ", "))."
                )
            }
            if let value = arguments.labeled("length") {
                fastener.length = try length(value)
            } else if standard.shape.hasLength {
                throw ScriptError(line: call.line, "A screw needs 'length = …'.")
            }
            fastener.isThreadModeled = try bool(arguments.labeled("modeledThread"))
            fastener.isLeftHanded = try bool(arguments.labeled("leftHanded"))
            if let solid = arguments.labeled("on") {
                // On an edge of that solid, as it is by now.
                let id = try feature(solid)
                guard let named = features.first(where: { $0.id == id })?.name else {
                    throw ScriptError(line: solid.line, "There is no feature for it to sit on.")
                }
                var seat = Feature.Fastener.Seat(solid: named, edge: try edge(try arguments.required("seat")))
                if let value = arguments.labeled("offset") { seat.offset = try length(value) }
                seat.isFlipped = try bool(arguments.labeled("flipped"))
                if let value = arguments.labeled("turn") { seat.angle = try degrees(value) }
                fastener.seat = seat
            } else if let seat = arguments.labeled("seat") {
                throw ScriptError(line: seat.line, "A seat is an edge of a solid: say which with 'on = …'.")
            }
            fastener.placement = try placement(&arguments)
            kind = .fastener(fastener)
        case "fasten":
            // fasten(Holes, head = hex, length = 30, washer = true, nut = { … }):
            // a screw in every hole a Hole feature drilled, the size they
            // are for, with what goes with it (HoleFasteners.swift).
            let named = try arguments.first()
            let id = try feature(named)
            guard let drilled = features.first(where: { $0.id == id }), case let .hole(hole) = drilled.kind else {
                throw ScriptError(line: named.line, "'fasten' goes in the holes of a Hole feature: fasten(Hole, length = 20).")
            }
            var fastener = Feature.Fastener()
            let head = arguments.labeled("head"), drive = arguments.labeled("drive"), standard = arguments.labeled("standard")
            if let standard, head != nil || drive != nil {
                throw ScriptError(line: standard.line, "A screw is said by its head and drive or by its standard, not both.")
            }
            if let standard {
                let id = try string(standard, "standard")
                guard let found = FastenerCatalog.standard(id), Feature.Fastener.goesInHoles(found) else {
                    let fit = FastenerCatalog.standards.filter(Feature.Fastener.goesInHoles).map(\.id)
                    throw ScriptError(line: standard.line, "There is no table for what goes in a hole to '\(id)': it is one of \(fit.joined(separator: ", ")).")
                }
                fastener.standard = found.id
            } else {
                var said = FastenerHead.socket
                if let head {
                    guard let named = FastenerHead(rawValue: try word(head, "a head")) else {
                        throw ScriptError(line: head.line, "A head is \(FastenerHead.allCases.map(\.rawValue).joined(separator: ", ")).")
                    }
                    said = named
                }
                // Holes for an inch screw take the head's inch standard.
                let inch = hole.isInch
                fastener.standard = said.standard(inch: inch)
                if let drive {
                    guard let turned = FastenerStandard.Drive(rawValue: try word(drive, "a drive")), let made = said.standard(drive: turned, inch: inch) else {
                        let drives = said.drives(inch: inch).map(\.rawValue).joined(separator: ", ")
                        throw ScriptError(line: drive.line, "A\(inch ? "n inch" : "") \(said.title.lowercased()) screw's drive is \(drives).")
                    }
                    fastener.standard = made
                }
            }
            let found = FastenerCatalog.standard(fastener.standard)
            if let value = arguments.labeled("length") {
                guard found?.shape.hasLength ?? true else {
                    throw ScriptError(line: value.line, "\(found?.code ?? fastener.standard) has no length of its own.")
                }
                fastener.length = try length(value)
            } else if found?.shape.hasLength ?? true {
                throw ScriptError(line: call.line, "'fasten' needs 'length = …'.")
            }
            fastener.isThreadModeled = try bool(arguments.labeled("modeledThread"))
            fastener.isLeftHanded = try bool(arguments.labeled("leftHanded"))
            var holes = Feature.Fastener.InHoles(hole: drilled.name)
            // A plain washer is true, the usual one under the head, or the
            // standard of another.
            func washer(_ value: ScriptValue?, usual: String) throws -> (Bool, String?) {
                guard let value else { return (false, nil) }
                if case let .bool(on) = value.kind { return (on, nil) }
                let id = try string(value)
                guard let found = FastenerCatalog.standard(id), found.shape == .washer else {
                    let plain = FastenerCatalog.standards(.washer).filter { $0.shape == .washer }.map(\.id)
                    throw ScriptError(line: value.line, "A washer is true, or one of \(plain.joined(separator: ", ")).")
                }
                return (true, found.id == usual ? nil : found.id)
            }
            let usual = found.map(Feature.Fastener.washerStandard(under:)) ?? Feature.Fastener.washerStandard
            let usualUnderNut = found.map(Feature.Fastener.nutWasherStandard(for:)) ?? Feature.Fastener.washerStandard
            (holes.washer, holes.washerStandard) = try washer(arguments.labeled("washer"), usual: usual)
            holes.lockWasher = try bool(arguments.labeled("lockWasher"))
            if let value = arguments.labeled("offset") { holes.offset = try length(value) }
            if let value = arguments.labeled("nut") {
                func standard(_ said: ScriptValue) throws -> String {
                    let id = try string(said)
                    guard let found = FastenerCatalog.standard(id), found.shape.kind == .nut else {
                        let nuts = FastenerCatalog.standards(.nut).map(\.id)
                        throw ScriptError(line: said.line, "There is no table for a nut to '\(id)': it is one of \(nuts.joined(separator: ", ")).")
                    }
                    return found.id
                }
                switch value.kind {
                case let .bool(on):
                    holes.nut = on ? Feature.Fastener.Nut() : nil
                case .string:
                    holes.nut = Feature.Fastener.Nut()
                    holes.nut?.standard = try standard(value)
                case .object:
                    var fields = try Fields(value, "nut", expected: "a nut")
                    var nut = Feature.Fastener.Nut()
                    if let said = fields.take("standard") { nut.standard = try standard(said) }
                    if let said = fields.take("washer") { (nut.washer, nut.washerStandard) = try washer(said, usual: usualUnderNut) }
                    if let said = fields.take("lockWasher") { nut.lockWasher = try bool(said) }
                    if let said = fields.take("depth") { nut.depth = try length(said) }
                    try fields.finish()
                    holes.nut = nut
                default:
                    throw ScriptError(line: value.line, "A nut is true, its standard, \"ISO4032\", or { standard = \"ISO4032\", washer = true, lockWasher = true, depth = … }.")
                }
                if holes.nut != nil, !hole.takesNut {
                    throw ScriptError(line: value.line, hole.depth != nil
                        ? "\(drilled.name) is blind: there is no far side for a nut."
                        : "\(drilled.name) is tapped: it is the nut, and there is none on its far side.")
                }
            }
            if let found {
                if holes.washer || holes.lockWasher, found.shape.isCountersunk {
                    throw ScriptError(line: call.line, "A countersunk head sits in its countersink: there is no washer under it.")
                }
                if let size = Feature.Fastener.size(of: found, for: hole) {
                    fastener.size = size.name
                    // The usual nut for the screw is left unsaid.
                    if holes.nut?.standard == Feature.Fastener.nutStandard(for: found, size: size) { holes.nut?.standard = nil }
                }
            }
            if let found, holes.washer || holes.lockWasher, !Feature.Fastener.hasWashers(found) {
                throw ScriptError(line: call.line, "\(found.code) has no head for a washer to go under.")
            }
            if let found, holes.nut != nil, !Feature.Fastener.comesThrough(found) {
                throw ScriptError(line: call.line, "Nothing of \(found.code) comes out of the far side for a nut.")
            }
            fastener.holes = holes
            kind = .fastener(fastener)
        case "sketch":
            var sketch = Feature.Sketch()
            if let value = arguments.labeled("on") {
                // On a face, the plane is the face's once the history is
                // built; on a datum plane, the datum's.
                if let on = try datumAttachment(value) {
                    sketch.datum = on
                } else if let attachment = try attachment(value) {
                    sketch.attachment = attachment
                } else {
                    sketch.plane = try plane(value)
                }
            }
            // On the other side of what it lies on (Flip Sides).
            if try bool(arguments.labeled("flipped")) { sketch.flipSides() }
            try read(call.body ?? [], into: &sketch, following: &followedInBraces)
            kind = .sketch(sketch)
        case "extrude", "extrudeCut":
            var extrude = Feature.Extrude(sketch: try sketchFeature(try arguments.first()))
            try arguments.saysOne(
                of: ["length", "to", "extent"],
                "An extrusion goes one way: a length, up to something, or an extent"
            )
            try arguments.saysOne(of: ["lengthBehind", "toBehind", "extentBehind"], "An extrusion's second side goes one way")
            if let value = arguments.labeled("length") {
                extrude.extent = .length(try length(value))
            } else if let value = arguments.labeled("to") {
                // A face of a solid, a datum plane, or a plane given outright.
                if case .object = value.kind {
                    extrude.extent = .toPlane
                    extrude.endPlane = try startPlane(value)
                } else if namesDatum(value) {
                    extrude.extent = .toPlane
                    extrude.endDatum = try datumFeature(value, [.plane], as: "a plane")
                } else {
                    extrude.extent = .toFace(try face(value))
                }
            } else if let value = arguments.labeled("extent") {
                extrude.extent = try .said(value, "extent", of: [.throughAll, .toFirst, .toLast, .toShape])
            } else if call.name == "extrudeCut" {
                // A cut goes into the solid its sketch lies on, and through.
                extrude.extent = .throughAll
            } else {
                throw ScriptError(
                    line: call.line,
                    "'extrude' needs 'length = …', 'to = Solid.face' or 'extent = …', which is throughAll, toFirst, toLast or toShape."
                )
            }
            if let value = arguments.labeled("offset") {
                guard extrude.extent.takesOffset else {
                    throw ScriptError(line: value.line, "An offset is for an extrusion up to a face.")
                }
                extrude.offset = try length(value)
            }
            if let value = arguments.labeled("lengthBehind") { extrude.lengthBehind = try length(value) }
            // The second side, where it goes to something other than a length.
            if let value = arguments.labeled("toBehind") {
                if case .object = value.kind {
                    extrude.extentBehind = .toPlane
                    extrude.behindPlane = try startPlane(value)
                } else if namesDatum(value) {
                    extrude.extentBehind = .toPlane
                    extrude.behindDatum = try datumFeature(value, [.plane], as: "a plane")
                } else {
                    extrude.extentBehind = .toFace(try face(value))
                }
            } else if let value = arguments.labeled("extentBehind") {
                extrude.extentBehind = try .said(value, "extentBehind", of: [.throughAll, .toFirst, .toLast])
            }
            if let value = arguments.labeled("offsetBehind") {
                guard extrude.extentBehind?.isUpTo == true else {
                    throw ScriptError(line: value.line, "'offsetBehind' is for a second side up to a face: 'toBehind = Solid.face', 'extentBehind = toFirst' or 'extentBehind = toLast'.")
                }
                extrude.offsetBehind = try length(value)
            }
            // Where it starts in place of its sketch's plane: a datum
            // plane, a plane given outright, or a face of a solid.
            if let value = arguments.labeled("start") {
                if case .object = value.kind {
                    extrude.startPlane = try startPlane(value)
                } else if namesDatum(value) {
                    extrude.startDatum = try datumFeature(value, [.plane], as: "a plane")
                } else if case let .path(path) = value.kind, path.count == 1 {
                    throw ScriptError(
                        line: value.line,
                        "It starts at a face, 'start = Solid.face', a datum plane, or '{ origin = […], normal = […] }'."
                    )
                } else {
                    extrude.startFace = try face(value)
                }
            }
            if let value = arguments.labeled("startOffset") { extrude.startOffset = try length(value) }
            extrude.isSymmetric = try bool(arguments.labeled("symmetric"))
            if extrude.isSymmetric {
                try arguments.refuseSecondSide(["lengthBehind", "toBehind", "extentBehind", "offsetBehind", "taperBehind"])
            }
            extrude.isReversed = try arguments.labeled("reversed").map { try bool($0) } ?? (call.name == "extrudeCut")
            if let value = arguments.labeled("taper") { extrude.taper = try degrees(value) }
            if let value = arguments.labeled("taperBehind") { extrude.taperBehind = try degrees(value) }
            if let value = arguments.labeled("direction") {
                if case .path = value.kind {
                    extrude.directionDatum = try datumFeature(value, [.axis, .plane], as: "an axis or a plane")
                } else {
                    extrude.direction = try vector(value, .direction)
                }
            }
            extrude.isLengthAlongDirection = try bool(arguments.labeled("alongDirection"))
            if extrude.isLengthAlongDirection, extrude.direction == nil, extrude.directionDatum == nil {
                throw ScriptError(line: call.line, "'alongDirection' measures along a 'direction', and none is given.")
            }
            extrude.regions = try regions(arguments.labeled("regions"))
            (extrude.operation, extrude.target) = try swept()
            kind = .extrude(extrude)
        case "revolve", "revolveCut":
            var revolve = Feature.Revolve(sketch: try sketchFeature(try arguments.first()))
            if let value = arguments.labeled("axis") { revolve.axis = try axis(value) }
            if let value = arguments.labeled("angle") { revolve.angle = try degrees(value) }
            try arguments.saysOne(of: ["angle", "to", "extent"], "A revolution turns through an angle or up to one thing")
            if let value = arguments.labeled("to") {
                revolve.upTo = .face(try face(value))
            } else if let value = arguments.labeled("extent") {
                revolve.upTo = try OptionWord.word(value, "extent", ["toFirst", "toLast"]) == "toFirst" ? .first : .last
            }
            if let value = arguments.labeled("angleBehind") { revolve.angleBehind = try degrees(value) }
            revolve.isSymmetric = try bool(arguments.labeled("symmetric"))
            if revolve.isSymmetric { try arguments.refuseSecondSide(["angleBehind"]) }
            revolve.isReversed = try bool(arguments.labeled("reversed"))
            revolve.regions = try regions(arguments.labeled("regions"))
            (revolve.operation, revolve.target) = try swept()
            kind = .revolve(revolve)
        case "helix", "helixCut":
            var helix = Feature.Helix(sketch: try sketchFeature(try arguments.first()))
            if let value = arguments.labeled("axis") { helix.axis = try axis(value) }
            helix.pitch = try length(try arguments.required("pitch"))
            helix.turns = try number(try arguments.required("turns"))
            helix.isLeftHanded = try bool(arguments.labeled("leftHanded"))
            helix.isReversed = try bool(arguments.labeled("reversed"))
            if let value = arguments.labeled("growth") { helix.growth = try length(value) }
            helix.regions = try regions(arguments.labeled("regions"))
            (helix.operation, helix.target) = try swept()
            kind = .helix(helix)
        case "hole":
            let sketch = try sketchFeature(try arguments.first())
            var hole = Feature.Hole(sketch: sketch, target: try standing())
            try arguments.saysOne(of: ["extent", "depth"], "A hole goes through all or to a depth")
            if let value = arguments.labeled("extent") {
                _ = try OptionWord.word(value, "extent", ["throughAll"])
                hole.depth = nil
            } else if let value = arguments.labeled("depth") {
                hole.depth = try length(value)
            } else {
                throw ScriptError(line: call.line, "'hole' needs 'depth = …' or 'extent = throughAll'.")
            }
            // Measured from where it goes into the body, not its sketch.
            if let value = arguments.labeled("start") {
                _ = try OptionWord.word(value, "start", ["entry"])
                hole.startsAtEntry = true
            }
            if let value = arguments.labeled("point") { hole.point = try degrees(value) }
            // Its depth said to its point's tip, as FreeCAD's DrillForDepth
            // says it; taken back to where the point begins once its
            // diameter is known, below.
            hole.isDepthToTip = try bool(arguments.labeled("depthToTip"))
            if hole.isDepthToTip, hole.depth == nil || hole.point == nil {
                throw ScriptError(line: call.line, "'depthToTip' says a blind hole's depth to the tip of its point: it goes with depth and point.")
            }
            var mouths = 0
            /// A mouth's fields: its diameter, and its depth or its angle
            /// or both, as `keys` says.
            func mouth(_ value: ScriptValue, _ name: String, _ keys: [String]) throws -> (diameter: Double, depth: Double, angle: Double) {
                var fields = try Fields(
                    value, name, expected: "\(name) = { diameter = …, " + keys.map { "\($0) = …" }.joined(separator: ", ") + " }"
                )
                let diameter = try length(try fields.required("diameter"))
                let depth = keys.contains("depth") ? try length(try fields.required("depth")) : 0
                let angle = keys.contains("angle") ? try degrees(try fields.required("angle")) : 0
                try fields.finish()
                mouths += 1
                return (diameter, depth, angle)
            }
            if let value = arguments.labeled("counterbore") {
                let said = try mouth(value, "counterbore", ["depth"])
                hole.mouth = .counterbore(diameter: said.diameter, depth: said.depth)
            }
            if let value = arguments.labeled("countersink") {
                let said = try mouth(value, "countersink", ["angle"])
                hole.mouth = .countersink(diameter: said.diameter, angle: said.angle)
            }
            if let value = arguments.labeled("counterdrill") {
                let said = try mouth(value, "counterdrill", ["depth", "angle"])
                hole.mouth = .counterdrill(diameter: said.diameter, depth: said.depth, angle: said.angle)
            }
            guard mouths < 2 else {
                throw ScriptError(line: call.line, "A hole has one of counterbore, countersink and counterdrill at its mouth.")
            }
            if let value = arguments.labeled("taper") { hole.taper = try degrees(value) }
            hole.isReversed = try bool(arguments.labeled("reversed"))
            if let value = arguments.labeled("thread") {
                var fields = try Fields(value, "thread", expected: "a thread: { size = \"M6x1\", class = \"6H\", depth = … or tapped }")
                var thread = HoleThread(size: try string(try fields.required("size"), "size", example: "M4x0.7"))
                if let said = fields.take("class") { thread.tolerance = try string(said, "class", example: "6H") }
                // As deep as a tap reaches, DIN 76's runout short of the
                // hole's depth, or a length; left out, as deep as the hole.
                if let said = fields.take("depth") {
                    if case let .path(path) = said.kind, path == ["tapped"] {
                        thread.isTapped = true
                    } else {
                        thread.depth = try length(said)
                    }
                }
                thread.isLeftHanded = try bool(fields.take("leftHanded"))
                thread.isModeled = try bool(fields.take("modeled"))
                try fields.finish()
                hole.thread = thread
            }
            // A clearance hole names the screw that goes through it by its
            // thread's size, and is not threaded.
            if let value = arguments.labeled("clearance") {
                var fields = try Fields(value, "clearance", expected: "the screw a clearance hole is for: { size = \"M6x1\", fit = … }")
                guard hole.thread == nil else {
                    throw ScriptError(line: value.line, "A hole is tapped for a screw, 'thread', or lets one through, 'clearance', not both.")
                }
                var clearance = Feature.Hole.Clearance(size: try string(try fields.required("size"), "size", example: "M6x1"))
                if let fit = fields.take("fit") {
                    guard let named = ClearanceClass.named(try word(fit, "fine, medium or coarse")) else {
                        throw ScriptError(line: fit.line, "A clearance hole's fit is fine, medium or coarse (close, normal or loose).")
                    }
                    clearance.fit = named
                }
                try fields.finish()
                hole.clearance = clearance
            }
            // A hole made to take a pin, an insert, a shoulder or a ring
            // names it, as a tapped one names its thread.
            if let value = arguments.labeled("takes") {
                var fields = try Fields(value, "takes", expected: "what a hole takes: { standard = \"ISO8734\", size = \"6\" }")
                guard hole.thread == nil, hole.clearance == nil else {
                    throw ScriptError(line: value.line, "A hole made to take a pin, an insert, a shoulder or a wood screw is not threaded, nor for a machine screw to go through.")
                }
                let takes = Feature.Hole.Takes(
                    standard: try string(try fields.required("standard")), size: try string(try fields.required("size"))
                )
                try fields.finish()
                guard let (found, row) = takes.resolved else {
                    throw ScriptError(line: value.line, "There is no table here for \(takes.standard) \(takes.size).")
                }
                // A wood screw's is its pilot where it is blind, and right
                // through, the clearance for its shank.
                guard found.shape.takesOwnHole || found.isWood else {
                    throw ScriptError(line: value.line, "\(found.code) goes through a clearance hole or into a tapped one, not into a hole of its own.")
                }
                hole.takes = Feature.Hole.Takes(standard: found.id, size: row.name)
            }
            // Its diameter is its thread's or its screw's, unless it says
            // its own; a `var` diameter is only what that works out to.
            let standard = hole.standardDiameter
            let said = try arguments.labeled("diameter").map { (value: $0, size: try length($0)) }
            if let said, !(said.value.isVariable && standard != nil) {
                hole.diameter = said.size
            } else if let standard {
                hole.diameter = standard
            } else {
                throw ScriptError(line: call.line, hole.thread == nil && hole.clearance == nil && hole.takes == nil
                    ? "'hole' needs 'diameter = …', or a thread whose size gives it."
                    : "There is no table here for a hole of this size: give it 'diameter = …'.")
            }
            if hole.isDepthToTip, let depth = hole.depth {
                guard depth - hole.pointLength > 1e-9 else {
                    throw ScriptError(line: call.line, "Its point is longer than its depth to the tip.")
                }
                hole.depth = depth - hole.pointLength
            }
            kind = .hole(hole)
        case "union", "intersect", "cut":
            // The body as it stands, and the solid named or the list of
            // them.
            let target = try standing()
            guard let named = arguments.positional(0) else {
                throw ScriptError(line: call.line, "'\(call.name)' takes the solid it works with: \(call.name)(Solid).")
            }
            let tools: [UUID]
            if case .list = named.kind { tools = try list(named).map(feature) } else { tools = [try feature(named)] }
            guard !tools.isEmpty else {
                throw ScriptError(line: named.line, "'\(call.name)' takes the solid it works with: \(call.name)(Solid).")
            }
            let operation: BooleanOperation = switch call.name {
            case "union": .union
            case "intersect": .intersect
            default: .cut
            }
            kind = .boolean(Feature.Boolean(operation: operation, target: target, tools: tools))
        case "fillet", "chamfer":
            let target = try acted()
            let size = try length(try arguments.required(call.name == "fillet" ? "radius" : "length"))
            // Whole faces, `faces = [Pad.end]`, which is every edge round
            // them; edges one by one, `edges = […]`; or both.
            let faces = try arguments.labeled("faces").map { try list($0).map(face) } ?? []
            let listed = arguments.labeled("edges")
            guard listed != nil || !faces.isEmpty else {
                throw ScriptError(line: call.line, "'\(call.name)' needs 'faces = …' or 'edges = …'.")
            }
            let edges = try listed.map { try list($0).map(edge) } ?? []
            var blend = Feature.Blend(target: target, edges: edges, faces: faces, size: size)
            let word = call.name == "fillet" ? "Radius" : "Length"
            if let value = arguments.labeled(call.name == "fillet" ? "radii" : "lengths") {
                guard faces.isEmpty else {
                    throw ScriptError(line: value.line, "A \(word.lowercased()) for each edge is of edges listed in 'edges', not of whole faces.")
                }
                let sizes = try list(value).map(length)
                guard sizes.count == edges.count else {
                    throw ScriptError(line: value.line, "Give a \(word.lowercased()) for each of its \(edges.count) edges.")
                }
                blend.sizes = sizes
            }
            if let value = arguments.labeled("end\(word)") {
                guard edges.count == 1, faces.isEmpty else {
                    throw ScriptError(line: value.line, "A \(word.lowercased()) that runs along its edge is of one edge.")
                }
                blend.endSize = try length(value)
            }
            if call.name == "fillet" {
                if let value = arguments.labeled("rho") {
                    let rho = try number(value)
                    guard rho > 0, rho < 1 else { throw ScriptError(line: value.line, "A conic fillet's rho is between 0 and 1.") }
                    blend.rho = rho
                }
                if let value = arguments.labeled("middleRadius") { blend.middleRadius = try length(value) }
                if let value = arguments.labeled("setback") { blend.setback = try length(value) }
            } else if let value = arguments.labeled("endSecondLength") {
                blend.endSecondSize = try length(value)
            }
            if call.name == "chamfer" {
                if let value = arguments.labeled("secondLength") { blend.secondSize = try length(value) }
                if let value = arguments.labeled("angle") {
                    guard blend.secondSize == nil else {
                        throw ScriptError(line: value.line, "A chamfer has a second length or an angle, not both.")
                    }
                    blend.angle = try degrees(value)
                }
            }
            kind = call.name == "fillet" ? .fillet(blend) : .chamfer(blend)
        case "sheet":
            var sheet = Feature.Sheet(
                sketch: try sketchFeature(try arguments.first()),
                thickness: try length(try arguments.required("thickness"))
            )
            sheet.isSymmetric = try bool(arguments.labeled("symmetric"))
            sheet.isReversed = try bool(arguments.labeled("reversed"))
            kind = .sheet(sheet)
        case "bend":
            let target = try acted()
            var bend = Feature.Bend(target: target, edge: try edge(try arguments.required("edge")))
            if let value = arguments.labeled("angle") { bend.angle = try degrees(value) }
            if let value = arguments.labeled("radius") { bend.radius = try length(value) }
            if let value = arguments.labeled("length") { bend.length = try length(value) }
            if let value = arguments.labeled("lengthTo") {
                bend.lengthTo = try OptionWord.word(value, "lengthTo")
            }
            if let value = arguments.labeled("position") {
                // One set off the edge has an offset instead.
                bend.position = try OptionWord.word(value, "position", except: { $0 == .offset })
            }
            if let value = arguments.labeled("offset") {
                guard arguments.labeled("position") == nil else {
                    throw ScriptError(line: value.line, "A wall is set by its position or by an offset, not both.")
                }
                bend.position = .offset
                bend.offset = try length(value)
            }
            if let value = arguments.labeled("gap") {
                let gap = try numbers(value, count: 2)
                (bend.gapStart, bend.gapEnd) = (gap[0], gap[1])
            }
            if let value = arguments.labeled("extend") {
                let extend = try numbers(value, count: 2)
                (bend.extendStart, bend.extendEnd) = (extend[0], extend[1])
            }
            if let value = arguments.labeled("relief") {
                let relief = try numbers(value, count: 2)
                guard relief.allSatisfy({ $0 >= 0 }) else {
                    throw ScriptError(line: value.line, "A relief's width and depth are not negative.")
                }
                (bend.reliefWidth, bend.reliefDepth) = (relief[0], relief[1])
            }
            if let value = arguments.labeled("reliefFactor") {
                guard case let .number(number, nil) = value.kind, number >= 0 else {
                    throw ScriptError(line: value.line, "A relief factor is a plain number, the times of the thickness.")
                }
                bend.reliefFactor = number
            }
            if let value = arguments.labeled("reliefShape") {
                bend.reliefShape = try OptionWord.word(value, "reliefShape")
            }
            if let value = arguments.labeled("reliefLeastGap") { bend.reliefLeastGap = try length(value) }
            if let value = arguments.labeled("miter") {
                let miter = try list(value).map(degrees)
                guard miter.count == 2 else { throw ScriptError(line: value.line, "Expected 2 angles in [ ].") }
                guard miter.allSatisfy({ abs($0) <= 80 }) else {
                    throw ScriptError(line: value.line, "A wall's end is mitered no more than 80° from square.")
                }
                (bend.miterStart, bend.miterEnd) = (miter[0], miter[1])
            }
            kind = .bend(bend)
        case "unfold":
            var unfold = Feature.Unfold(face: try face(try arguments.required("face")))
            if let value = arguments.labeled("kFactor") {
                guard case let .number(number, nil) = value.kind, number >= 0, number <= 1 else {
                    throw ScriptError(line: value.line, "A K-factor is a plain number from 0 to 1.")
                }
                unfold.kFactor = number
            }
            kind = .unfold(unfold)
        case "shell":
            let target = try acted()
            var shell = Feature.Shell(
                target: target, faces: try arguments.labeled("faces").map { try list($0).map(face) } ?? [],
                thickness: try length(try arguments.required("thickness"))
            )
            shell.isOutward = try bool(arguments.labeled("outward"))
            shell.isRounded = try bool(arguments.labeled("rounded"))
            kind = .shell(shell)
        case "offset":
            let target = try acted()
            kind = .offset(Feature.Offset(target: target, distance: try length(try arguments.required("distance"))))
        case "thicken", "moveFaces":
            // What is thickened is a solid of its own, made of the faces
            // of the one it names, or of the body's as it stands.
            let target: UUID
            if call.name == "thicken", let named = arguments.positional() {
                target = try feature(named)
            } else {
                target = try acted()
            }
            let faces = try list(try arguments.required("faces")).map(face)
            guard !faces.isEmpty else {
                throw ScriptError(
                    line: call.line,
                    call.name == "thicken" ? "'thicken' makes a slab of faces: thicken(Pad, faces = [Pad.end], thickness = 2)."
                        : "'moveFaces' moves faces: moveFaces(faces = [Pad.end], distance = 2)."
                )
            }
            if call.name == "thicken" {
                kind = .thicken(Feature.Thicken(target: target, faces: faces, thickness: try length(try arguments.required("thickness"))))
            } else {
                kind = .moveFaces(Feature.MoveFaces(target: target, faces: faces, distance: try length(try arguments.required("distance"))))
            }
        case "fullRound":
            let target = try acted()
            let faces = try list(try arguments.required("faces")).map(face)
            guard faces.count == 3 else {
                throw ScriptError(line: call.line, "'fullRound' takes three faces, the middle one and one either side: fullRound(faces = [Rib.side_0, Rib.end, Rib.side_2]).")
            }
            kind = .fullRound(Feature.FullRound(target: target, faces: faces))
        case "defeature":
            let target = try acted()
            let faces = try list(try arguments.required("faces")).map(face)
            guard !faces.isEmpty else {
                throw ScriptError(line: call.line, "'defeature' takes off faces: defeature(faces = [Pocket.floor]).")
            }
            kind = .defeature(Feature.Defeature(target: target, faces: faces))
        case "surface":
            let target = try acted()
            var finish = SurfaceFinish()
            if let value = arguments.labeled("texture") {
                finish.texture = try OptionWord.word(value, "texture")
            }
            if let value = arguments.labeled("ra") {
                finish.roughness = try within(value, 0...Double.greatestFiniteMagnitude, "A roughness is 0 or more, in µm: ra = 0.8.") {
                    try quantity($0, .roughness)
                }
            }
            if let value = arguments.labeled("scratchDig") { finish.scratchDig = try string(value, "scratchDig") }
            if let value = arguments.labeled("flatness") { finish.flatness = try string(value, "flatness") }
            if let value = arguments.labeled("coating") {
                finish.coating = try OptionWord.word(value, "coating")
            }
            if let value = arguments.labeled("wavelength") { finish.wavelength = try string(value, "wavelength") }
            if let value = arguments.labeled("angle") { finish.angle = try degrees(value) }
            if let value = arguments.labeled("reflectance") { finish.reflectance = try string(value, "reflectance") }
            if let value = arguments.labeled("spec") { finish.spec = try string(value, "spec") }
            if let value = arguments.labeled("note") { finish.note = try string(value, "note") }
            kind = .surface(Feature.Surface(
                target: target, faces: try arguments.labeled("faces").map { try list($0).map(face) } ?? [],
                finish: finish
            ))
        case "draft":
            let target = try acted()
            var draft = Feature.Draft(
                target: target, faces: try list(try arguments.required("faces")).map(face),
                angle: try degrees(try arguments.required("angle"))
            )
            if let value = arguments.labeled("origin") { draft.origin = try vector(value) }
            if let value = arguments.labeled("pull") { draft.pull = try vector(value, .direction) }
            draft.isParted = try bool(arguments.labeled("parted"))
            kind = .draft(draft)
        case "thread":
            // A thread on a cylindrical face, said as a hole's thread is:
            // its size and class, how long (the whole face where it does
            // not say), where it starts, its hand, and modeled or only
            // said.
            let target = try acted()
            var thread = Feature.Thread(
                target: target, face: try face(try arguments.required("face")),
                thread: HoleThread(size: try string(try arguments.required("size"), "size", example: "M4x0.7"))
            )
            if let said = arguments.labeled("class") { thread.thread.tolerance = try string(said, "class", example: "6H") }
            if let said = arguments.labeled("length") {
                let long = try length(said)
                guard long > 0 else { throw ScriptError(line: said.line, "A thread's length is more than nothing; left out, it runs the whole face.") }
                thread.length = long
            }
            if let said = arguments.labeled("offset") {
                thread.offset = try length(said)
                guard thread.offset >= 0 else { throw ScriptError(line: said.line, "A thread's offset is how far along the face it starts: not less than nothing.") }
            }
            thread.thread.isLeftHanded = try bool(arguments.labeled("leftHanded"))
            thread.thread.isModeled = try bool(arguments.labeled("modeled"))
            thread.isReversed = try bool(arguments.labeled("reversed"))
            kind = .thread(thread)
        case "sweep", "sweepCut":
            var sweep = Feature.Sweep(
                profile: try sketchFeature(try arguments.first()),
                path: try sketchFeature(try arguments.required("path"))
            )
            sweep.regions = try regions(arguments.labeled("regions"))
            if let value = arguments.labeled("twist") { sweep.twist = try degrees(value) }
            (sweep.operation, sweep.target) = try swept()
            kind = .sweep(sweep)
        case "loft", "loftCut":
            var loft = Feature.Loft(sections: try list(try arguments.first()).map(sketchFeature))
            guard loft.sections.count >= 2 else {
                throw ScriptError(line: call.line, "'loft' needs two or more sketches: loft([Bottom, Top]).")
            }
            loft.isRuled = try bool(arguments.labeled("ruled"))
            if let value = arguments.labeled("apex") { loft.apex = try vector(value) }
            loft.isDevelopable = try bool(arguments.labeled("developable"))
            (loft.operation, loft.target) = try swept()
            kind = .loft(loft)
        case "move":
            let target = try acted()
            kind = .move(Feature.Move(target: target, motion: try motion(&arguments)))
        case "bind":
            let source = try feature(try arguments.first())
            kind = .binder(Feature.Binder(source: source, motion: try motion(&arguments)))
        case "mirror":
            let body = try repeatedBody()
            var mirror = Feature.Mirror(target: try body ?? acted())
            mirror.isApart = body != nil
            if let value = arguments.labeled("plane") { mirror.planeDatum = try datumFeature(value, [.plane], as: "a plane") }
            if let value = arguments.labeled("origin") { mirror.origin = try vector(value) }
            if let value = arguments.labeled("normal") { mirror.normal = try vector(value, .direction) }
            kind = .mirror(mirror)
        case "mirrorFeatures":
            let (target, sources) = try repeated()
            var mirrored = Feature.Mirrored(target: target, sources: sources)
            mirrored.isWholeSolid = sources.isEmpty
            if let value = arguments.labeled("plane") { mirrored.planeDatum = try datumFeature(value, [.plane], as: "a plane") }
            if let value = arguments.labeled("origin") { mirrored.origin = try vector(value) }
            if let value = arguments.labeled("normal") { mirrored.normal = try vector(value, .direction) }
            kind = .mirrored(mirrored)
        case "linearPattern", "circularPattern":
            let body = try repeatedBody()
            let (target, sources) = try body.map { ($0, [UUID]()) } ?? repeated()
            func count(_ label: String) throws -> Int {
                let value = try arguments.required(label)
                guard case let .number(number, nil) = value.kind, number >= 1, number == number.rounded() else {
                    throw ScriptError(line: value.line, "Expected how many, as a whole number.")
                }
                return Int(number)
            }
            if call.name == "linearPattern" {
                /// A run of copies: how far apart, one spacing or each.
                func run(_ suffix: String) throws -> Feature.LinearPattern.Run {
                    let axis = try arguments.required("axis" + suffix)
                    let datum = namesDatum(axis) ? try datumFeature(axis, [.axis, .plane], as: "an axis or a plane") : nil
                    var run = Feature.LinearPattern.Run(
                        direction: datum == nil ? try vector(axis, .direction) : SIMD3(1, 0, 0), spacing: 10,
                        count: try count("instances" + suffix)
                    )
                    run.directionDatum = datum
                    if let value = arguments.labeled("spacings" + suffix) {
                        let spacings = try list(value).map(length)
                        guard spacings.count == run.count - 1 else {
                            throw ScriptError(line: value.line, "Expected \(run.count - 1) spacings, one before each copy.")
                        }
                        run.spacings = spacings
                        run.spacing = spacings.first ?? run.spacing
                    } else {
                        run.spacing = try length(try arguments.required("spacing" + suffix))
                    }
                    return run
                }
                var pattern = Feature.LinearPattern(target: target, sources: sources)
                pattern.isWholeSolid = sources.isEmpty
                pattern.isApart = body != nil
                pattern.first = try run("")
                if arguments.call.arguments.contains(where: { $0.label == "instances2" }) {
                    pattern.second = try run("2")
                }
                kind = .linearPattern(pattern)
            } else {
                var pattern = Feature.PolarPattern(target: target, sources: sources)
                pattern.isWholeSolid = sources.isEmpty
                pattern.isApart = body != nil
                pattern.count = try count("instances")
                if let value = arguments.labeled("axis") {
                    if namesDatum(value) {
                        pattern.axisDatum = try datumFeature(value, [.axis], as: "an axis")
                    } else if let reference = try patternAxis(value) {
                        pattern.axisReference = reference
                    } else {
                        pattern.axis = try vector(value, .direction)
                    }
                }
                if let value = arguments.labeled("center") { pattern.origin = try vector(value) }
                // Of a line given by numbers, the other way is the line
                // pointed the other way.
                pattern.isReversed = try bool(arguments.labeled("reversed"))
                if pattern.isReversed, pattern.axisDatum == nil, pattern.axisReference == nil {
                    pattern.axis = -pattern.axis
                    pattern.isReversed = false
                }
                if let value = arguments.labeled("angles") {
                    let angles = try list(value).map(degrees)
                    guard angles.count == pattern.count - 1 else {
                        throw ScriptError(line: value.line, "Expected \(pattern.count - 1) angles, one before each copy.")
                    }
                    pattern.angles = angles
                } else if let value = arguments.labeled("angle") {
                    // The whole of it, as a sketch's circular pattern says
                    // it: a full turn unless it says.
                    pattern.angle = try degrees(value)
                }
                kind = .polarPattern(pattern)
            }
        case "datumPlane", "datumAxis", "datumPoint":
            let datumKind: Feature.Datum.Kind = call.name == "datumPlane" ? .plane : call.name == "datumAxis" ? .axis : .point
            let first = try arguments.first()
            var datum = Feature.Datum(kind: datumKind, references: try list(first).map(datumReference))
            if let value = arguments.labeled("offset") { datum.offset = try length(value) }
            if let value = arguments.labeled("angle") { datum.angle = try degrees(value) }
            datum.isFlipped = try bool(arguments.labeled("flipped"))
            if let value = arguments.labeled("method") {
                guard case let .path(path) = value.kind, path.count == 1, let method = Feature.Datum.Method(rawValue: path[0]) else {
                    throw ScriptError(
                        line: value.line,
                        "Expected a way to make it: " + Feature.Datum.Method.allCases.map(\.rawValue).joined(separator: ", ") + "."
                    )
                }
                datum.method = method
            }
            if let value = arguments.labeled("size") { datum.size = try length(value) }
            kind = .datum(datum)
        case "mateTouching", "mateFlush", "mateCoaxial", "mateInserted", "mateTangent", "matePoint", "mateParallel",
             "mateDistance", "mateAngle", "mateWidth", "mateSymmetric", "mateLocked":
            // Read apart from here: what is read here is read on a small
            // stack, and this is already the largest thing on it.
            kind = .mate(try mate(call, &arguments))
        case "anchored":
            // The one thing it keeps where it stands, by name: a body by
            // its own, which stands for the body as it ends up, or by one
            // of its features.
            let first = try arguments.first()
            if let body = body(first), let base = scopes[body].base {
                kind = .mate(.anchored(base))
            } else {
                kind = .mate(.anchored(try feature(first)))
            }
        case "scaledPattern":
            let body = try repeatedBody()
            let (target, sources) = try body.map { ($0, [UUID]()) } ?? repeated()
            var pattern = Feature.ScaledPattern(target: target, sources: sources)
            pattern.isWholeSolid = sources.isEmpty
            pattern.isApart = body != nil
            let instances = try arguments.required("instances")
            guard case let .number(count, nil) = instances.kind, count >= 2, count == count.rounded() else {
                throw ScriptError(line: instances.line, "Expected how many, counting the original, as a whole number from 2.")
            }
            pattern.count = Int(count)
            let factor = try arguments.required("factor")
            guard case let .number(number, nil) = factor.kind, number > 0 else {
                throw ScriptError(line: factor.line, "'factor' is how many times larger the last copy is: a plain number above 0.")
            }
            pattern.factor = number
            kind = .scaledPattern(pattern)
        case "lightSource":
            var source = Feature.LightSource()
            if let value = arguments.labeled("shape") {
                source.shape = try OptionWord.word(value, "shape")
            }
            // A bar's own arguments are only a bar's, and a point's and
            // a beam's are not: either is refused rather than passed over.
            if source.shape == .bar {
                let refusal = "A far field is from 0 to \(Int(Feature.LightSource.widestFarField))°, the whole width at half the maximum."
                let widths = 0...Feature.LightSource.widestFarField
                if let value = arguments.labeled("fastAngle") { source.fastAngle = try within(value, widths, refusal, degrees) }
                if let value = arguments.labeled("slowAngle") { source.slowAngle = try within(value, widths, refusal, degrees) }
                if let value = arguments.labeled("stripe") {
                    source.stripe = try within(value, 0...Double.greatestFiniteMagnitude, "A stripe is 0 wide, a point, or more.", length)
                }
                if let value = arguments.labeled("slowOrder") {
                    source.slowOrder = try within(
                        value, Feature.LightSource.slowOrders,
                        "'slowOrder' is from 2, the Gaussian of a single mode, to 20, nearly a top hat.", number
                    )
                }
                if let value = arguments.labeled("emitters") {
                    source.emitters = try whole(
                        value, 1...Feature.LightSource.mostEmitters,
                        "A bar has a whole number of emitters, from 1 to \(Feature.LightSource.mostEmitters)."
                    )
                    // Said with how many there are, and not by itself.
                    if let value = arguments.labeled("pitch") {
                        source.pitch = try within(value, 0...Double.greatestFiniteMagnitude, "A pitch is 0 or more.", length)
                    }
                }
            }
            if source.shape != .bar, let value = arguments.labeled("halfAngle") {
                // `fill`: as wide as the first lens on its axis.
                if case .number = value.kind {
                    source.halfAngle = try degrees(value)
                } else {
                    _ = try OptionWord.word(value, "halfAngle", ["fill"])
                    source.fillsLens = true
                }
            }
            if source.shape != .bar, let value = arguments.labeled("radius") { source.radius = try length(value) }
            if let value = arguments.labeled("rays") {
                source.rays = try whole(value, 1...Int.max, "A light source sends a whole number of rays, 1 or more.")
            }
            if let value = arguments.labeled("pattern") { source.pattern = try OptionWord.word(value, "pattern") }
            // Only what is random has one of many to choose.
            if source.pattern == .random, let value = arguments.labeled("seed") {
                source.seed = try whole(value, 1...1_000_000_000, "A seed is a whole number, 1 or more.")
            }
            if let value = arguments.labeled("wavelength") {
                // One wavelength, or a list of them.
                let items: [ScriptValue]
                if case let .list(list) = value.kind { items = list } else { items = [value] }
                source.wavelengths = try items.map { item in
                    try within(item, Double.leastNonzeroMagnitude...Double.greatestFiniteMagnitude, "A wavelength is more than 0.") {
                        try quantity($0, .wavelength)
                    }
                }
                if source.wavelengths.isEmpty { throw ScriptError(line: value.line, "A light source needs a wavelength.") }
            }
            if let value = arguments.labeled("surroundingIndex") { source.surroundingIndex = try number(value) }
            source.placement = try placement(&arguments)
            kind = .source(source)
        case "lens":
            var lens = Feature.Lens()
            (lens.front, lens.back) = try lensFaces(&arguments, front: lens.front, back: lens.back)
            if let value = arguments.labeled("thickness") { lens.thickness = try length(value) }
            if let value = arguments.labeled("diameter") { lens.diameter = try length(value) }
            lens.placement = try placement(&arguments)
            kind = .lens(lens)
        case "cylinderLens":
            var lens = Feature.CylinderLens()
            (lens.front, lens.back) = try lensFaces(&arguments, front: lens.front, back: lens.back)
            if let value = arguments.labeled("thickness") { lens.thickness = try length(value) }
            if let value = arguments.labeled("height") { lens.height = try length(value) }
            if let value = arguments.labeled("length") { lens.length = try length(value) }
            if let value = arguments.labeled("along") { lens.along = try OptionWord.word(value, "along") }
            lens.placement = try placement(&arguments)
            kind = .cylinderLens(lens)
        case "detector":
            var detector = Feature.Detector()
            if let value = arguments.labeled("width") { detector.width = try length(value) }
            if let value = arguments.labeled("height") { detector.height = try length(value) }
            if let value = arguments.labeled("focus") {
                // Left out, it stays where it is placed.
                _ = try OptionWord.word(value, "focus", ["follow"])
                detector.followsFocus = true
            }
            detector.placement = try placement(&arguments)
            kind = .detector(detector)
        case "thermal":
            var study = Feature.ThermalStudy()
            if let value = arguments.labeled("medium") {
                let name = try string(value, "medium", example: "air")
                guard let medium = Medium(rawValue: name) else {
                    throw ScriptError(
                        line: value.line,
                        "'\(name)' is not a medium. There are: " + Medium.allCases.map(\.rawValue).joined(separator: ", ") + "."
                    )
                }
                study.medium = medium
            }
            if let value = arguments.labeled("boundary") {
                study.boundary = try OptionWord.word(value, "boundary")
            }
            let anything = 0...Double.greatestFiniteMagnitude
            if let value = arguments.labeled("ambient") { study.ambient = try quantity(value, .temperature) }
            if let value = arguments.labeled("film") {
                study.h = try within(value, anything, "A film coefficient is 0 or more.") { try quantity($0, .film) }
            }
            if let value = arguments.labeled("margin") { study.margin = try within(value, anything, "A margin is 0 or more.", length) }
            if let value = arguments.labeled("resolution") {
                let allowed = Feature.ThermalStudy.resolutions
                study.resolution = try whole(
                    value, allowed, "A thermal study's resolution is a whole number from \(allowed.lowerBound) to \(allowed.upperBound)."
                )
            }
            if let value = arguments.labeled("contactResistance") {
                study.contact = try within(value, anything, "A contact resistance is 0 or more.") { try quantity($0, .contact) }
            }
            study.radiation = try bool(arguments.labeled("radiation"))
            if let value = arguments.labeled("slice") {
                study.slice = SectionPlane.Axis(plane: try OptionWord.word(value, "slice", SectionPlane.Axis.planes))
            }
            if let value = arguments.labeled("offset") { study.slicePosition = try length(value) }
            study.view = try studyView(&arguments)
            study.parts = try studied(&arguments)
            kind = .thermal(study)
        case "part":
            var part = Feature.Part(placement: try placement(&arguments))
            // Its values: a file of the package. Those written here are a
            // block in its braces, `values { … }`: see `readValues`.
            if let value = arguments.labeled("values") {
                guard case let .string(path) = value.kind else {
                    throw ScriptError(
                        line: value.line,
                        "Expected values = \"Values/Part.calcium\", a file; values written here are values { … } in the part's braces."
                    )
                }
                guard let text = DocumentPackage.file(path, in: files).flatMap({ String(data: $0, encoding: .utf8) }) else {
                    throw ScriptError(line: value.line, "There is no file '\(path)' in the document.")
                }
                part.values = text
                kept = (path, DocumentPackage.valuesFolder, "calcium")
            }
            kind = .part(part)
        case "instance":
            var instance = Feature.Instance(of: try feature(try arguments.first()))
            instance.placement = try placement(&arguments)
            instance.isRelative = try bool(arguments.labeled("relative"))
            if let value = arguments.labeled("overrides") {
                // By the names of the values of what it shows, any of them.
                var fields = try Fields(value, "overrides", expected: "overrides = { width = \"30\" }")
                for field in fields.all() { instance.overrides[field.key] = try string(field.value) }
            }
            kind = .instance(instance)
        case "heat":
            let on = try loaded(&arguments)
            func said(_ label: String, _ quantity: Quantity) throws -> Double? {
                try arguments.labeled(label).map { try self.quantity($0, quantity) }
            }
            switch (try said("power", .power), try said("temperature", .temperature), try said("film", .film)) {
            case let (watts?, nil, nil): kind = .heat(Feature.Heat(on: on, load: .power(watts)))
            case let (nil, held?, nil): kind = .heat(Feature.Heat(on: on, load: .temperature(held)))
            case let (nil, nil, h?) where h >= 0: kind = .heat(Feature.Heat(on: on, load: .film(h)))
            default:
                throw ScriptError(
                    line: call.line,
                    "'heat' needs one of 'power = …', in watts, 'temperature = …', in °C, and 'film = …', in W/(m²·K), 0 or more."
                )
            }
        case "stress", "modes", "shock", "vibration", "drop":
            let analysis = Feature.StructuralStudy.Analysis(statement: call.name) ?? .stress
            var study = Feature.StructuralStudy(analysis)
            if analysis != .stress { try dynamics(&study, &arguments) }
            if let value = arguments.labeled("resolution") {
                let allowed = Feature.StructuralStudy.resolutions
                study.resolution = try whole(
                    value, allowed, "A study's resolution is a whole number from \(allowed.lowerBound) to \(allowed.upperBound)."
                )
            }
            if analysis == .stress, let value = arguments.labeled("acceleration") { study.acceleration = try vector(value, .acceleration) }
            if let value = arguments.labeled("show") {
                study.quantity = try OptionWord.word(value, "show", except: { !analysis.quantities.contains($0) })
            }
            if let value = arguments.labeled("exaggeration") {
                study.exaggeration = try within(value, 0...Double.greatestFiniteMagnitude, "An exaggeration is 0 or more.", number)
            }
            if let value = arguments.labeled("deformed") { study.deformed = try bool(value) }
            if let value = arguments.labeled("markYield") { study.marksYield = try bool(value) }
            // Less than one would let a part yield and call it safe.
            if let value = arguments.labeled("safetyFactor") {
                study.safetyFactor = try within(value, 1...Double.greatestFiniteMagnitude, "A safety factor is 1 or more.", number)
            }
            if let value = arguments.labeled("ghost") { study.ghost = try bool(value) }
            if let value = arguments.labeled("isosurface") { study.isosurface = try bool(value) }
            if let value = arguments.labeled("highest") {
                let shares = Feature.StructuralStudy.highestShares
                study.highest = try within(
                    value, shares, "'highest' is the share of the part shown, from \(ScriptNumber.text(shares.lowerBound)) to 1.", number
                )
            }
            if analysis == .stress {
                if let value = arguments.labeled("contact") {
                    study.contact = try OptionWord.word(value, "contact")
                }
                if let value = arguments.labeled("temperatures") { study.heat = try feature(value) }
                if let value = arguments.labeled("stressFreeAt") { study.stressFreeAt = try quantity(value, .temperature) }
            }
            study.view = try studyView(&arguments)
            study.parts = try studied(&arguments)
            kind = .structural(.study(study))
        case "contact":
            guard let first = arguments.positional(0), let second = arguments.positional(1) else {
                throw ScriptError(line: call.line, "'contact' is between two parts: contact(Window, Holder, kind = frictionless).")
            }
            var contact = Feature.Contact(parts: [try part(first), try part(second)])
            if let value = arguments.labeled("kind") {
                contact.kind = try OptionWord.word(value, "kind")
            }
            kind = .structural(.contact(contact))
        case "fixture":
            var fixture = Feature.Fixture(on: try loaded(&arguments))
            if let value = arguments.labeled("kind") {
                fixture.kind = try OptionWord.word(value, "kind")
            }
            kind = .structural(.fixture(fixture))
        case "load":
            let on = try loaded(&arguments)
            switch (arguments.labeled("force"), arguments.labeled("pressure")) {
            case let (force?, nil):
                kind = .structural(.load(Feature.Load(on: on, kind: .force(try vector(force, .force)))))
            case let (nil, pressure?):
                kind = .structural(.load(Feature.Load(on: on, kind: .pressure(try quantity(pressure, .pressure)))))
            default:
                throw ScriptError(
                    line: call.line, "'load' needs one of 'force = [x, y, z]', in newtons, and 'pressure = …', in MPa."
                )
            }
        case "decal":
            // On the body as it stands, in a body's braces, unless it
            // names what it is on.
            let on: UUID
            if let named = arguments.positional() { on = try feature(named) } else { on = try standing() }
            let face = try face(try arguments.required("face"))
            let data: Data
            let source: ScriptValue
            if let file = arguments.labeled("image") {
                let path = try string(file)
                guard let found = DocumentPackage.file(path, in: files) else {
                    throw ScriptError(line: file.line, "There is no file '\(path)' in the document.")
                }
                (data, source) = (found, file)
            } else if let text = arguments.labeled("data") {
                guard let decoded = Data(base64Encoded: try string(text)) else {
                    throw ScriptError(line: text.line, "A decal's data is its picture's file in base64.")
                }
                (data, source) = (decoded, text)
            } else {
                throw ScriptError(line: call.line, "'decal' needs a picture: decal(Solid, face = Solid.top, image = \"Decals/logo.png\").")
            }
            guard let image = DecalImage(data: data) else {
                throw ScriptError(line: source.line, "A decal's picture is a PNG or a JPEG, and that is neither.")
            }
            if case let .string(path) = source.kind, arguments.call.arguments.contains(where: { $0.label == "image" }) {
                kept = (path, DocumentPackage.decalsFolder, image.fileExtension)
            }
            var decal = Feature.Decal(on: on, face: face, image: image)
            if let value = arguments.labeled("width") { decal.width = try length(value) }
            guard decal.width > 0 else {
                throw ScriptError(line: call.line, "A decal's width is more than nothing.")
            }
            if let value = arguments.labeled("offset") { decal.offset = try point(value) }
            if let value = arguments.labeled("rotation") { decal.rotation = try degrees(value) }
            if let value = arguments.labeled("opacity") {
                guard case let .number(number, nil) = value.kind, (0...1).contains(number) else {
                    throw ScriptError(line: value.line, "An opacity is a plain number from 0 to 1.")
                }
                decal.opacity = number
            }
            kind = .decal(decal)
        case "note", "caveat":
            guard let said = arguments.positional(), case let .string(text) = said.kind else {
                throw ScriptError(line: call.line, "'\(call.name)' says something, in quotes: \(call.name)(\"From 6 mm stock.\").")
            }
            kind = .note(Feature.Note(text, isCaveat: call.name == "caveat"))
        case "importStep":
            // The solid a stored shape stands in place of, and uses up.
            var replacing: UUID?
            if let value = arguments.labeled("replacing"), try bool(value) { replacing = try standing() }
            // The one solid of the file it is, where it is not all of them.
            let piece = try arguments.labeled("piece").map(string)
            // What the feature a stored shape stands in for was made from.
            let madeFrom = try arguments.labeled("madeFrom").map { try list($0).map(sketchFeature) } ?? []
            if let file = arguments.positional() {
                let path = try string(file)
                kept = (path, DocumentPackage.importsFolder, "step")
                if let text = stepTexts[path] {
                    kind = .step(Feature.StepImport(text: text, replacing: replacing, piece: piece, madeFrom: madeFrom))
                } else {
                    guard let data = DocumentPackage.file(path, in: files) else {
                        throw ScriptError(line: file.line, "There is no file '\(path)' in the document.")
                    }
                    guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
                        throw ScriptError(line: file.line, "'\(path)' is not text.")
                    }
                    stepTexts[path] = text
                    kind = .step(Feature.StepImport(text: text, replacing: replacing, piece: piece, madeFrom: madeFrom))
                }
            } else if let text = arguments.labeled("text") {
                kind = .step(Feature.StepImport(text: try string(text), replacing: replacing, piece: piece, madeFrom: madeFrom))
            } else if let earlier = arguments.labeled("sameFileAs") {
                // Another piece of a file an earlier import wrote out.
                let id = try feature(earlier)
                guard case let .step(step)? = features.first(where: { $0.id == id })?.kind else {
                    throw ScriptError(line: earlier.line, "'sameFileAs' names an earlier importStep.")
                }
                kind = .step(Feature.StepImport(text: step.text, replacing: replacing, piece: piece, madeFrom: madeFrom))
            } else {
                throw ScriptError(line: call.line, "'importStep' needs a file: importStep(\"Imports/part.step\").")
            }
        case "importMesh":
            // The file's unit, where the statement says; a file with none
            // of its own is in the document's.
            var given: LengthUnit?
            if let value = arguments.labeled("unit") { given = try OptionWord.word(value, "unit", LengthUnit.self) }
            if let file = arguments.positional() {
                let path = try string(file)
                let ending = (path as NSString).pathExtension
                guard let format = MeshFileFormat(fileExtension: ending) else {
                    throw ScriptError(line: file.line, "'importMesh' reads an STL, an OBJ or a 3MF file: '\(path)' is none.")
                }
                guard let data = DocumentPackage.file(path, in: files) else {
                    throw ScriptError(line: file.line, "There is no file '\(path)' in the document.")
                }
                kept = (path, DocumentPackage.importsFolder, format.fileExtension)
                let unit = given ?? (format != .threeMF && lengthUnit != .millimeter ? lengthUnit : nil)
                kind = .mesh(Feature.MeshImport(data: data, format: format, unit: unit))
            } else if let text = arguments.labeled("data") {
                guard let data = Data(base64Encoded: try string(text)) else {
                    throw ScriptError(line: text.line, "A mesh's data is its file in base64.")
                }
                // A word, `threemf` for a 3MF, as `export(threemf)` says it.
                guard let value = arguments.labeled("format") else {
                    throw ScriptError(line: call.line, "A mesh given as data says its format: format = stl, obj or threemf.")
                }
                let format = MeshFileFormat(word: try OptionWord.word(value, "format", MeshFileFormat.allCases.map(\.word)))!
                let unit = given ?? (format != .threeMF && lengthUnit != .millimeter ? lengthUnit : nil)
                kind = .mesh(Feature.MeshImport(data: data, format: format, unit: unit))
            } else {
                throw ScriptError(line: call.line, "'importMesh' needs a file: importMesh(\"Imports/part.stl\").")
            }
        default:
            throw ScriptError(line: call.line, "There is no feature called '\(call.name)'.")
        }

        // What it is written as, and the name its faces carry, which is
        // that unless a feature written before it has it. One given no
        // name is called what it is, as nothing written beside it is.
        let entry: Int
        if let named = statement.entry {
            entry = named
        } else {
            let beside = tree.scopes[here].names
            let written = DocumentContents.numbered(call.name) { beside[$0] != nil || (here == 0 && !isFreeOutside($0)) }
            let kernel = DocumentContents.kernelName(written, taken: kernels)
            guard let made = tree.declare(NameTree.Entry(name: written, scope: here, kernel: kernel, line: statement.line)) else {
                throw ScriptError(line: statement.line, "'\(written)' cannot name a feature.")
            }
            kernels.insert(kernel)
            entry = made
        }
        let written = tree.entries[entry].name
        let name = tree.entries[entry].kernel ?? written
        guard !written.isEmpty else {
            throw ScriptError(line: statement.line, "'\(written)' cannot name a feature.")
        }
        guard here != 0 || isFreeOutside(written) else {
            throw ScriptError(line: statement.line, "There is already something named '\(written)'.")
        }
        var feature = Feature(name: name, kind: kind)
        feature.formulas = followedInBraces
        // The file it reads, where that is not the one a feature of its
        // name is given: it is written back there.
        if let kept, path != nil,
           kept.path != DocumentPackage.standardPath(in: kept.folder, named: written, extension: kept.fileExtension) {
            layout.homes[.feature(feature.id)] = kept.path
        }
        if let value = arguments.labeled("in") {
            guard inside == nil else {
                throw ScriptError(line: value.line, "What is in a body's braces is in the body's part: the body is in the part's braces.")
            }
            let part = try self.feature(value)
            guard features.first(where: { $0.id == part })?.isPart == true else {
                throw ScriptError(line: value.line, "'in' names a part, made with part().")
            }
            feature.container = part
        }
        if let value = arguments.labeled("study") {
            // The study whose braces it is in, or the one it names.
            let study = try self.feature(value)
            guard let named = features.first(where: { $0.id == study }), feature.isCondition(of: named) else {
                throw ScriptError(
                    line: value.line, "'study' names the study it is solved in: a fixture's or a load's a stress(), heat's a thermal()."
                )
            }
            feature.inStudy = study
        }
        if feature.container == nil, let inside, feature.target == nil {
            // What starts something in a body is in the body's part.
            feature.container = scopes[inside].part
        }
        feature.isHidden = try bool(arguments.labeled("hidden"))
        if let value = arguments.labeled("shown") {
            // Only a sketch is used up and still worth seeing: a solid
            // built on is in what was built.
            guard feature.isSketch else {
                throw ScriptError(line: value.line, "'shown' is a sketch's: it keeps the sketch drawn once something is built from it.")
            }
            feature.isShown = try bool(value)
        }
        feature.isSuppressed = try bool(arguments.labeled("suppressed"))
        // A decal's opacity is the picture's, read with the rest of it.
        // A heat study's or a heat load's film is its own, not a look's.
        let said = try look(&arguments, opacity: !feature.isDecal, film: !["thermal", "heat"].contains(call.name))
        feature.look = said.look
        if !said.look.isEmpty || said.material != nil {
            let labels = ["color", "opacity", "material", "emissivity", "film"]
            if let first = call.arguments.first(where: { $0.label.map(labels.contains) == true }) {
                saidOfBody[feature.id] = (first.label ?? "", first.value.line)
            }
        }
        if let (name, line) = said.material {
            if let material = PartMaterial(rawValue: name) {
                feature.material = material
            } else {
                // One of the document's own, which may not be read yet.
                madeOf.append((feature.id, name, line))
            }
        }
        // What its numbers follow, each written on the number it drives:
        // radius = var 30 <= holes / 2.
        // Of its own numbers; what is in a sketch's braces is the sketch's.
        try Self.noStrayVariable(in: statement, worked: call.name == "hole" ? [[.label("diameter")]] : [])
        let followed = call.formulas
        if !followed.isEmpty {
            let numbers = feature.numbers
            for formula in followed {
                guard let number = numbers.first(where: { $0.paths.contains(formula.path) }) else {
                    throw ScriptError(line: formula.line, Self.noFormula(at: formula.path, of: call.name, among: numbers))
                }
                feature.formulas[number.key] = formula.text
            }
        }
        // What they may be out by, each written after the number it is
        // of and in that number's own unit: length = 10 ± 0.1.
        let out = call.tolerances
        if !out.isEmpty {
            let numbers = feature.numbers
            for written in out {
                guard let number = numbers.first(where: { $0.paths.contains(written.path) }) else {
                    throw ScriptError(line: written.line, Self.noTolerance(at: written.path, of: call.name, among: numbers))
                }
                feature.tolerances[number.key] = switch number.unit {
                case "mm": try tolerance(written.value, length)
                case "°": try tolerance(written.value, degrees)
                default: try tolerance(written.value, self.number)
                }
            }
        }
        try arguments.finish()
        // What shows solids again makes none of its own to leave apart.
        let makes = feature.startsSolid && feature.target == nil && !feature.showsAgain
        if apart, !makes {
            throw ScriptError(line: statement.line, "'union = false' is said of what makes a solid, which it leaves a solid of its own.")
        }
        if let inside {
            switch feature.kind {
            case .part, .mate, .thermal, .heat, .structural, .source, .detector:
                throw ScriptError(line: statement.line, "'\(call.name)' is no part of a body: it is written outside the braces.")
            case .instance:
                // One the body uses up, a boolean's tool: seen to once
                // all of it is read (`finishBodies`).
                scopes[inside].instances.append((feature.id, name, statement.line))
            default:
                // And a pattern of bodies that places copies, likewise.
                if feature.placesCopies { scopes[inside].instances.append((feature.id, name, statement.line)) }
            }
            if makes, !apart, scopes[inside].tip != nil {
                throw ScriptError(
                    line: statement.line,
                    "'\(call.name)' makes a solid of its own, and the body has one: say 'union = false', "
                        + "then join it with union(\(ScriptName.text(written))) or take it away with cut(\(ScriptName.text(written)))."
                )
            }
            // What makes or changes the body's solid is the body as it
            // now stands. Anything else is in the body by being written
            // in its braces.
            if feature.target != nil || (makes && !apart) {
                if let (label, line) = saidOfBody[feature.id] {
                    let body = ScriptName.text(scopes[inside].name)
                    throw ScriptError(line: line, "'\(label)' is the body's, and is said on its statement: \(body) = body(\(label) = …) { … }.")
                }
                if scopes[inside].base == nil { scopes[inside].base = feature.id }
                scopes[inside].tip = feature.id
            } else if !feature.showsAgain {
                // An instance, or a pattern that places copies of a body,
                // is in the body by being used up by it, and nothing need
                // say so.
                scopes[inside].others.append(feature.id)
            }
        }
        tree.entries[entry].id = feature.id
        features.append(feature)
    }

    /// A face's name, which is the feature that made it and what that
    /// feature called it: `Pad.e3`, or in quotes where a name is not plain.
    ///
    /// The feature is named as any is, from where this is said: `Pad.e3`
    /// in the braces `Pad` is written in, `Lid.Pad.e3` from outside the
    /// body `Lid`. What it comes to is the name the face carries in the
    /// kernel, its feature by the name no other has. A name that is no
    /// feature's is kept as it is written: a face that is gone, which
    /// says so where it is built.
    func faceName(_ value: ScriptValue) throws -> String {
        guard case let .path(path) = value.kind, NameTree.names(path).count > 1 else {
            throw ScriptError(line: value.line, "Expected a face's name, like Pad.e3.")
        }
        let (found, rest) = tree.resolve(path, from: here)
        switch found {
        case let .entry(index):
            // A body or a part has no faces: what comes after its name is
            // something in its braces.
            if tree.entries[index].opens != nil, let next = rest.first {
                let held = NameTree.shown(path.dropLast(rest.count))
                throw ScriptError(line: value.line, "There is no '\(next)' in '\(held)'.")
            }
            if let kernel = tree.entries[index].kernel, !rest.isEmpty { return kernel + "." + rest.joined(separator: ".") }
        case .beyond:
            throw ScriptError(line: value.line, beyond(path))
        case .elsewhere:
            throw ScriptError(line: value.line, elsewhere(path))
        case .none:
            break
        }
        return Self.gone(path)
    }

    /// The kernel's name for a face, or a feature, of a feature that is
    /// gone, by the path something still names it by.
    private static func gone(_ path: [String]) -> String {
        let names = NameTree.names(path)
        return ([DocumentContents.kernelName(names.first ?? "", taken: [])] + names.dropFirst()).joined(separator: ".")
    }

    /// A face: by its name, `Pad.e3`, which is every face carrying the
    /// name, or as `face(Pad.e3, Shell.inner, original = true, beside =
    /// [Slot.e2], near = [x, y, z])`, by every name it carries and what
    /// tells it from the others that carry them.
    func face(_ value: ScriptValue) throws -> FaceReference {
        guard case let .call(call) = value.kind, call.name == "face" else {
            return FaceReference(try faceName(value))
        }
        var arguments = Arguments(call)
        var names = [String]()
        while let name = arguments.positional(names.count) { names.append(try faceName(name)) }
        guard !names.isEmpty else {
            throw ScriptError(line: value.line, "Expected face(Pad.e3, …): the names the face carries.")
        }
        let disambiguator = FaceReference.Disambiguator(
            isOriginal: try bool(arguments.labeled("original")),
            beside: try arguments.labeled("beside").map { try list($0).map(faceName) } ?? [],
            near: try arguments.labeled("near").map { try vector($0) }
        )
        try arguments.finish()
        return FaceReference(names: names, disambiguator: disambiguator)
    }

    /// Where two faces meet: `edge(Pad.e0, Pad.end)`.
    func edge(_ value: ScriptValue) throws -> EdgeReference {
        guard case let .call(call) = value.kind, call.name == "edge" else {
            throw ScriptError(line: value.line, "Expected an edge, where two faces meet: edge(Pad.e0, Pad.end).")
        }
        var arguments = Arguments(call)
        guard let a = arguments.positional(0), let b = arguments.positional(1) else {
            throw ScriptError(line: value.line, "An edge is where two faces meet: edge(Pad.e0, Pad.end).")
        }
        let faces = [try face(a), try face(b)]
        let exact = try arguments.labeled("exact").map { try bool($0) } ?? true
        try arguments.finish()
        return EdgeReference(a: faces[0], b: faces[1], exact: exact)
    }

    private func color(_ value: ScriptValue) throws -> SIMD3<Float> {
        if case let .string(text) = value.kind {
            let hex = String(text.dropFirst())
            guard text.hasPrefix("#"), hex.count == 6, let packed = UInt32(hex, radix: 16) else {
                throw ScriptError(line: value.line, "Expected a color like \"#3478f6\".")
            }
            return SIMD3(
                Float((packed >> 16) & 0xff) / 255, Float((packed >> 8) & 0xff) / 255, Float(packed & 0xff) / 255
            )
        }
        let parts = try list(value).map { try within($0, 0...1, "A color is \"#3478f6\", or [red, green, blue], each from 0 to 1.", number) }
        guard parts.count == 3 else { throw ScriptError(line: value.line, "A color is \"#3478f6\", or [red, green, blue], each from 0 to 1.") }
        return SIMD3(Float(parts[0]), Float(parts[1]), Float(parts[2]))
    }

    // MARK: Sketches

    private static let geometryFunctions: Set<String> = ["line", "arc", "circle", "point", "spline", "bspline", "ellipse", "other"]
    /// What is written as one statement and is several pieces held together
    /// by constraints, as the tool of that name draws it.
    private static let shapeFunctions: Set<String> = ["polygon", "rectangle"]
    /// The name a shape's piece is found under: `hex.side2`.
    private static func part(_ part: String, of shape: String) -> String { shape + "." + part }

    /// A sketch's mirrors and patterns (SketchPattern.swift).
    private static let patternFunctions: Set<String> = ["mirror", "linearPattern", "circularPattern"]

    /// What a piece says it is a copy of, by the names written, until the
    /// operations have been read.
    private struct WrittenCopy {
        var pattern: String
        var source: String
        var instance: SketchPattern.Instance
        var line: Int
    }

    private static let constraintTypes: [String: SketchConstraintKind] = [
        "horizontal": .horizontal, "vertical": .vertical, "parallel": .parallel,
        "perpendicular": .perpendicular, "tangent": .tangent, "equalLength": .equal,
        "equalRadius": .equal, "symmetric": .symmetric, "fixed": .block,
        "distance": .distance, "horizontalDistance": .distanceX, "verticalDistance": .distanceY,
        "angle": .angle, "radius": .radius, "diameter": .diameter,
    ]

    /// The lengths of a sketch's linear pattern that follow a formula, by
    /// the argument each is written as: both spacings, and a fill's margin.
    private static let patternLengths: [[ScriptStep]: String] = [
        [.label("spacing")]: "spacing", [.label("spacing"), .index(0)]: "spacing",
        [.label("spacing"), .index(1)]: "rowSpacing", [.label("margin")]: "margin",
    ]

    private func read(
        _ body: [ScriptStatement], into sketch: inout Feature.Sketch, following formulas: inout [String: String]
    ) throws {
        // Only a dimension's value follows a formula, and a pattern's
        // spacing: what is drawn is where the constraints put it.
        for statement in body
        where Self.geometryFunctions.contains(statement.call.name) || Self.patternFunctions.contains(statement.call.name)
            || Self.shapeFunctions.contains(statement.call.name) || statement.call.name == "equation" {
            let follows = statement.call.name == "linearPattern"
            if let stray = statement.allFormulas.first(where: { !follows || Self.patternLengths[$0.path] == nil }) {
                throw ScriptError(line: stray.line, Self.noFormula(at: stray.path, of: statement.call.name))
            }
            if let stray = statement.allTolerances.first {
                throw ScriptError(line: stray.line, Self.noTolerance(at: stray.path, of: statement.call.name))
            }
        }
        for statement in body {
            try Self.noBraces(statement)
            let named = Self.geometryFunctions.contains(statement.call.name) || Self.patternFunctions.contains(statement.call.name)
                || Self.shapeFunctions.contains(statement.call.name)
            if !named, let name = statement.name {
                throw ScriptError(
                    line: statement.line,
                    "A constraint is not named by '\(name) =': its name, if it has one, is \(statement.call.name)(…, name = \"\(name)\")."
                )
            }
        }
        // Geometry first, wherever it is written, so that a constraint can
        // name a piece drawn below it.
        var pieces = [SketchGeometry]()
        var positions = [String: Int]()
        var tags = Set<Int>()
        var untagged = [Int]()
        // The operations' numbers first, by their names, which copies name
        // them by: `p3` is number 3.
        var patternIDs = [String: Int]()
        var unnumbered = [String]()
        for statement in body where Self.patternFunctions.contains(statement.call.name) {
            guard let name = statement.name else {
                throw ScriptError(line: statement.line, "A \(statement.call.name) needs a name: p0 = \(statement.call.name)(…).")
            }
            guard ScriptName.isWord(name), !SketchGeometry.reservedNames.contains(name) else {
                throw ScriptError(line: statement.line, "A \(statement.call.name) cannot be called '\(name)': call it something else.")
            }
            guard patternIDs[name] == nil, !unnumbered.contains(name) else {
                throw ScriptError(line: statement.line, "'\(name)' is already the name of something in this sketch.")
            }
            if let first = name.first, "mp".contains(first), let id = Int(name.dropFirst()), id >= 0, "\(first)\(id)" == name,
               !patternIDs.values.contains(id) {
                patternIDs[name] = id
            } else {
                unnumbered.append(name)
            }
        }
        for name in unnumbered { patternIDs[name] = (patternIDs.values.max() ?? -1) + 1 }
        var written = [Int: WrittenCopy]()
        // What holds each shape together, before what the text says of it.
        var shaped = [SketchConstraintSpec]()
        var made = [ReadShape]()
        for statement in body
        where Self.geometryFunctions.contains(statement.call.name) || Self.shapeFunctions.contains(statement.call.name) {
            if Self.shapeFunctions.contains(statement.call.name) {
                try shape(
                    statement, pieces: &pieces, positions: &positions, untagged: &untagged, held: &shaped, made: &made,
                    patterns: patternIDs
                )
                continue
            }
            var copy: WrittenCopy?
            var piece = try geometry(statement.call, copy: &copy)
            piece.id = pieces.count
            if let copy { written[pieces.count] = copy }
            let name = try pieceName(statement)
            guard positions[name] == nil, patternIDs[name] == nil, !made.contains(where: { $0.name == name }) else {
                throw ScriptError(line: statement.line, "'\(name)' is already the name of something in this sketch.")
            }
            positions[name] = pieces.count
            // A piece's name is what the faces swept from it are named
            // after, kept as it is written. The app calls what it draws `e`
            // and a number, which is the piece's tag.
            if let tag = Self.drawnNumber(name) {
                piece.tag = tag
                tags.insert(tag)
            } else {
                piece.givenName = name
                untagged.append(pieces.count)
            }
            pieces.append(piece)
        }
        var next = (tags.max() ?? -1) + 1
        for position in untagged {
            pieces[position].tag = next
            next += 1
        }
        // What each copy is a copy of, now that every piece has its tag.
        for (position, copy) in written {
            guard let pattern = patternIDs[copy.pattern] else {
                throw ScriptError(line: copy.line, "There is no mirror or pattern named '\(copy.pattern)' in this sketch.")
            }
            guard let source = positions[copy.source] else {
                throw ScriptError(line: copy.line, "There is nothing named '\(copy.source)' in this sketch.")
            }
            pieces[position].copy = SketchCopy(pattern: pattern, source: pieces[source].tag, instance: copy.instance)
        }
        sketch.geometry = pieces
        sketch.nextTag = next
        for shape in made { sketch.remember(shape.kind, at: shape.positions, name: shape.name) }
        for statement in body where Self.patternFunctions.contains(statement.call.name) {
            var pattern = try pattern(statement.call, pieces: pieces, positions: positions)
            pattern.id = patternIDs[statement.name ?? ""] ?? -1
            // Kept as it is written.
            if let name = statement.name, name != pattern.madeName { pattern.givenName = name }
            sketch.patterns.append(pattern)
            for formula in statement.call.formulas {
                guard let length = Self.patternLengths[formula.path] else { continue }
                formulas[pattern.formulaKey(length)] = formula.text
                // One spacing said for a fill is both directions'.
                if pattern.fill != nil, formula.path == [.label("spacing")] {
                    formulas[pattern.formulaKey("rowSpacing")] = formula.text
                }
            }
        }
        sketch.nextPattern = (patternIDs.values.max() ?? -1) + 1

        hold(shaped, in: &sketch)
        for statement in body
        where !Self.geometryFunctions.contains(statement.call.name) && !Self.patternFunctions.contains(statement.call.name)
            && !Self.shapeFunctions.contains(statement.call.name) {
            var constraint = try constraint(statement, pieces: pieces, positions: positions)
            constraint.id = sketch.constraints.count
            sketch.constraints.append(constraint)
        }
        // The copies where their operations put them: made where the text
        // leaves one out, and taken away where it has one no operation makes.
        sketch.tidyPatterns()
        // And as their sources are: where they are, and whether each is
        // construction, which the text does not say of a copy.
        Feature.Sketch.placeCopies(&sketch.geometry, patterns: sketch.patterns)

        // What the equations say between their curves' ends, as the text
        // leaves them.
        sketch.formEquations()

        // Where the text and the constraints disagree — a dimension changed
        // by hand, positions only sketched in — the constraints win.
        guard settles, !sketch.constraints.isEmpty,
              let (solved, state) = try? sketch.solved(analyze: false), !state.hasConflicts else { return }
        let moved = zip(sketch.geometry, solved).contains { before, after in
            func differ(_ a: SIMD2<Double>, _ b: SIMD2<Double>) -> Bool { simd_length(a - b) > 1e-5 }
            switch before.kind {
            case .line: return differ(before.start, after.start) || differ(before.end, after.end)
            case .arc:
                return differ(before.start, after.start) || differ(before.end, after.end)
                    || differ(before.center, after.center)
            case .circle: return differ(before.center, after.center) || abs(before.radius - after.radius) > 1e-5
            case .point: return differ(before.start, after.start)
            case .spline:
                return before.points.count != after.points.count
                    || zip(before.points, after.points).contains { differ($0, $1) }
            case .bspline:
                let (was, now) = (before.bspline?.poles ?? [], after.bspline?.poles ?? [])
                let (weighed, weighs) = (before.bspline?.weights ?? [], after.bspline?.weights ?? [])
                return was.count != now.count || zip(was, now).contains { differ($0, $1) }
                    || zip(weighed, weighs).contains { abs($0 - $1) > 1e-5 }
            case .ellipse, .other: return false
            }
        }
        // An equation's parameter left out, or written where the curve's
        // ends do not have it, is worked out.
        let refitted = state.equations.contains { position, fit in
            let was = sketch.constraints[position].equation?.parameters.map(\.value) ?? []
            return was.count != fit.values.count || zip(was, fit.values).contains { abs($0 - $1) > 1e-9 * max(1, abs($0)) }
        }
        if moved || refitted { sketch.adopt(solved, state) }
        // A fill's copies are those that fit where the constraints put its
        // outline and what it repeats.
        if sketch.patterns.contains(where: { $0.fill != nil }) { sketch.tidyPatterns() }
    }

    /// The number in a name the app gives what it draws, `e3`: `e` and a
    /// whole number written as one is. Nil for any other name.
    static func drawnNumber(_ name: some StringProtocol) -> Int? {
        guard name.first == "e", let number = Int(name.dropFirst()), number >= 0, "e\(number)" == name else { return nil }
        return number
    }

    /// The name a piece of a sketch is written under, which every piece has:
    /// it is what the faces swept from it are named after.
    private func pieceName(_ statement: ScriptStatement) throws -> String {
        guard let name = statement.name else {
            throw ScriptError(
                line: statement.line,
                "A piece of a sketch needs a name, which the faces swept from it are named after: e0 = \(statement.call.name)(…)."
            )
        }
        guard ScriptName.isWord(name) else {
            throw ScriptError(line: statement.line, "A piece's name is letters, digits and _, and starts with a letter: not '\(name)'.")
        }
        guard !SketchGeometry.reservedNames.contains(name) else {
            throw ScriptError(line: statement.line, "A piece cannot be called '\(name)': call it something else.")
        }
        return name
    }

    /// A regular polygon, `hex = polygon(sides = 6, center = [0, 0], radius
    /// = 10)`: its sides and a construction circle through its corners,
    /// held as the Polygon tool holds them (`SketchPlanner.polygon`). Its
    /// first corner is along the X from its center, or `angle` round from
    /// there. Like any piece's, its numbers are where it is drawn, and
    /// what holds it is written after: `hex` names the circle, `hex_side0`
    /// a side, and `hex.side0` and `hex.corner0`, that side's start, read
    /// too.
    private func polygon(_ call: ScriptCall, base: Int) throws -> SketchDrawPlan {
        let example = "polygon(sides = 6, center = [0, 0], radius = 10)"
        var arguments = Arguments(call)
        guard let said = arguments.labeled("sides") else {
            throw ScriptError(line: call.line, "A polygon is its sides, its center and the radius its corners are at: \(example).")
        }
        let sides = try number(said)
        guard sides == sides.rounded(), sides >= 3, sides <= Double(Self.mostSides) else {
            throw ScriptError(line: said.line, "A polygon has from 3 to \(Self.mostSides) sides.")
        }
        guard let middle = arguments.labeled("center"), let reach = arguments.labeled("radius") else {
            throw ScriptError(line: call.line, "A polygon is its sides, its center and the radius its corners are at: \(example).")
        }
        let center = try point(middle)
        let radius = try length(reach)
        let turn = try arguments.labeled("angle").map { try degrees($0) * .pi / 180 } ?? 0
        let construction = try bool(arguments.labeled("construction"))
        try arguments.finish()
        let corner = center + radius * SIMD2(cos(turn), sin(turn))
        guard radius > 0, let plan = SketchPlanner.polygon(
            center: SketchSnap(center), corner: SketchSnap(corner), sides: Int(sides), base: base, construction: construction
        ) else { throw ScriptError(line: reach.line, "A polygon needs a radius.") }
        return plan
    }

    /// More sides than this is a circle.
    private static let mostSides = 360

    /// A rectangle, `rect = rectangle(center = [0, 0], width = 40, height =
    /// 20)`, its corners rounded with `radius = 3`: its four sides from the
    /// bottom counter-clockwise, its corners' arcs where it is rounded, and
    /// a construction point in its middle, held as the Rectangle tools hold
    /// them (`SketchPlanner.rectangle(low:high:radius:base:)`). Its numbers
    /// are as rough as any piece's: what holds it is written after.
    private func rectangle(_ call: ScriptCall, base: Int) throws -> SketchDrawPlan {
        let example = "rectangle(center = [0, 0], width = 40, height = 20)"
        var arguments = Arguments(call)
        guard let middle = arguments.labeled("center"), let wide = arguments.labeled("width"),
              let high = arguments.labeled("height") else {
            throw ScriptError(line: call.line, "A rectangle is its center, its width and its height: \(example).")
        }
        let center = try point(middle)
        let size = SIMD2(try length(wide), try length(high))
        let radius = try arguments.labeled("radius").map(length) ?? 0
        let construction = try bool(arguments.labeled("construction"))
        try arguments.finish()
        guard size.x > 0, size.y > 0 else { throw ScriptError(line: call.line, "A rectangle needs a width and a height.") }
        guard radius >= 0, radius < min(size.x, size.y) / 2 else {
            throw ScriptError(line: call.line, "A rectangle's corners are rounded to less than half its narrower side.")
        }
        guard let plan = SketchPlanner.rectangle(
            low: center - size / 2, high: center + size / 2, radius: radius, base: base, construction: construction
        ) else { throw ScriptError(line: call.line, "A rectangle needs a width and a height.") }
        return plan
    }

    /// A shape as it is read: its pieces' positions, what it is, and what
    /// it is called.
    private struct ReadShape {
        var kind: SketchShape.Kind
        var positions: Range<Int>
        var name: String
    }

    /// A shape's statement, read into its pieces: a polygon's sides, then
    /// the circle through its corners; a rectangle's sides, its corners'
    /// arcs and the point in its middle. Each piece is named after the
    /// shape, as it is written once the shape is written as its pieces, and
    /// as the faces swept from it are named: `hex_side2` and the circle
    /// `hex`; `rect_side0`, `rect_corner1`, `rect_center`. Each reads as
    /// the shape's part too, `rect.side0`. Like any named piece's, their
    /// numbers are the next after the highest the sketch says. Apart from
    /// the sketch's own reading, which has no room to spare on a thread's
    /// stack in a build that is not optimized.
    private func shape(
        _ statement: ScriptStatement, pieces: inout [SketchGeometry], positions: inout [String: Int],
        untagged: inout [Int], held: inout [SketchConstraintSpec], made: inout [ReadShape], patterns: [String: Int]
    ) throws {
        let plan = statement.call.name == "rectangle"
            ? try rectangle(statement.call, base: pieces.count)
            : try polygon(statement.call, base: pieces.count)
        guard let kind = plan.shape else { return }
        let name = try pieceName(statement)
        // What the app calls a piece it draws: a figure called so would
        // share its name with a piece it draws later.
        guard Self.drawnNumber(name) == nil else {
            throw ScriptError(line: statement.line, "'\(name)' is how the app names a piece it draws: call the \(kind.function) something else.")
        }
        guard positions[name] == nil, patterns[name] == nil, !made.contains(where: { $0.name == name }) else {
            throw ScriptError(line: statement.line, "'\(name)' is already the name of something in this sketch.")
        }
        let names = kind.pieces.indices.map { kind.pieceName($0, of: name) }
        for (index, each) in names.enumerated() {
            guard positions[each] == nil, patterns[each] == nil, !made.contains(where: { $0.name == each }) else {
                throw ScriptError(line: statement.line, "'\(each)' is already the name of something in this sketch.")
            }
            positions[each] = pieces.count + index
            if let part = kind.pieces[index].part { positions[Self.part(part, of: name)] = pieces.count + index }
        }
        made.append(ReadShape(kind: kind, positions: pieces.count..<pieces.count + plan.geometry.count, name: name))
        for (index, var piece) in plan.geometry.enumerated() {
            piece.id = pieces.count
            piece.givenName = names[index]
            untagged.append(pieces.count)
            pieces.append(piece)
        }
        held += plan.constraints
    }

    /// What holds the shapes together, put in the sketch ahead of what the
    /// text says of them.
    private func hold(_ specs: [SketchConstraintSpec], in sketch: inout Feature.Sketch) {
        for spec in specs {
            var constraint = SketchConstraint(spec)
            constraint.id = sketch.constraints.count
            sketch.constraints.append(constraint)
        }
    }

    private func geometry(_ call: ScriptCall, copy: inout WrittenCopy?) throws -> SketchGeometry {
        var arguments = Arguments(call)
        if let value = arguments.labeled("copy") {
            // `copy = [p1, e3, 2]`: the operation, the piece, and which
            // repeat, with the row after it for a grid's.
            let items = try list(value)
            guard (3...4).contains(items.count), case let .path(pattern) = items[0].kind, pattern.count == 1,
                  case let .path(source) = items[1].kind, source.count == 1 else {
                throw ScriptError(line: value.line, "Expected what it is a copy of: copy = [p0, e3, 2].")
            }
            let numbers = try items.dropFirst(2).map { item -> Int in
                let number = try self.number(item)
                // A fill's copies are either way from what it repeats.
                guard number == number.rounded(), abs(number) < 1e6 else {
                    throw ScriptError(line: item.line, "Expected a whole number.")
                }
                return Int(number)
            }
            copy = WrittenCopy(
                pattern: pattern[0], source: source[0],
                instance: SketchPattern.Instance(numbers[0], numbers.count > 1 ? numbers[1] : 0), line: value.line
            )
        }
        var piece: SketchGeometry
        switch call.name {
        case "line":
            piece = SketchGeometry(
                kind: .line, start: try point(try arguments.required("start")),
                end: try point(try arguments.required("end"))
            )
        case "arc":
            // Counter-clockwise from start to end about the center.
            let center = try point(try arguments.required("center"))
            let start = try point(try arguments.required("start"))
            let end = try point(try arguments.required("end"))
            let radius = simd_length(start - center)
            guard radius > 0, simd_length(end - center) > 0 else {
                throw ScriptError(line: call.line, "An arc's ends cannot be at its center.")
            }
            let startAngle = atan2(start.y - center.y, start.x - center.x)
            var endAngle = atan2(end.y - center.y, end.x - center.x)
            if endAngle <= startAngle { endAngle += 2 * .pi }
            piece = SketchGeometry(
                kind: .arc, start: start, end: center + radius * SIMD2(cos(endAngle), sin(endAngle)),
                center: center, radius: radius, startAngle: startAngle, endAngle: endAngle
            )
        case "circle":
            let center = try point(try arguments.required("center"))
            let radius = try length(try arguments.required("radius"))
            guard radius > 0 else { throw ScriptError(line: call.line, "A circle needs a radius.") }
            piece = SketchGeometry(kind: .circle, center: center, radius: radius)
        case "point":
            piece = SketchGeometry(kind: .point, start: try point(try arguments.required("at")))
        case "ellipse":
            let major = try length(try arguments.required("majorRadius"))
            let minor = try length(try arguments.required("minorRadius"))
            guard major > 0, minor > 0 else { throw ScriptError(line: call.line, "An ellipse needs two radii.") }
            piece = .ellipse(
                center: try point(try arguments.required("center")), majorRadius: major, minorRadius: minor,
                rotation: try arguments.labeled("rotation").map(degrees).map { $0 * .pi / 180 } ?? 0
            )
        case "spline":
            let through = try list(try arguments.required("through")).map(point)
            let closed = try bool(arguments.labeled("closed"))
            guard through.count >= (closed ? 3 : 2) else {
                throw ScriptError(
                    line: call.line,
                    closed ? "A closed spline goes through at least three points."
                        : "A spline goes through at least two points."
                )
            }
            piece = .spline(through: through, closed: closed)
        case "bspline":
            // Poles are points in the document's unit; weights and knots
            // are plain numbers. Without knots, they are evenly spaced.
            func plain(_ value: ScriptValue) throws -> Double {
                guard case let .number(number, nil) = value.kind else {
                    throw ScriptError(line: value.line, "Expected a plain number.")
                }
                return number
            }
            func whole(_ value: ScriptValue) throws -> Int {
                let number = try plain(value)
                guard number == number.rounded(), abs(number) < 1e6 else {
                    throw ScriptError(line: value.line, "Expected a whole number.")
                }
                return Int(number)
            }
            let poles = try list(try arguments.required("poles")).map(point)
            let degree = try arguments.labeled("degree").map(whole) ?? 3
            let weights = try arguments.labeled("weights").map { try list($0).map(plain) }
            let periodic = try bool(arguments.labeled("periodic"))
            var curve = SketchBSpline.uniform(poles: poles, degree: degree, weights: weights, periodic: periodic)
            if let knots = arguments.labeled("knots") {
                curve.knots = try list(knots).map(plain)
                curve.multiplicities = try list(try arguments.required("multiplicities")).map(whole)
            }
            if let problem = curve.problem { throw ScriptError(line: call.line, problem) }
            piece = .bspline(curve)
        default:
            piece = SketchGeometry(kind: .other)
        }
        if let value = arguments.labeled("construction") {
            // A copy's is its source's, or its lying on the profile: worked
            // out where the copies are placed.
            guard copy == nil else {
                throw ScriptError(
                    line: value.line,
                    "A copy is construction where what it copies is: say 'construction' of that, not of the copy."
                )
            }
            piece.isConstruction = try bool(value)
        }
        if let value = arguments.labeled("projects") {
            // What in the model it is the projection of, which is always
            // construction geometry.
            guard case let .call(inner) = value.kind else {
                throw ScriptError(line: value.line, "Expected edge(a, b) or vertex(a, b, c).")
            }
            piece.projection = inner.name == "vertex" ? .vertex(try vertex(inner)) : .edge(try edge(value))
            piece.isConstruction = true
        }
        try arguments.finish()
        return piece
    }

    /// A mirror or a pattern: `mirror(all, axis = Y)`, `linearPattern([e0],
    /// instances = [3, 2], spacing = [20, 15])`, `circularPattern([e0], instances = 6)`.
    private func pattern(
        _ call: ScriptCall, pieces: [SketchGeometry], positions: [String: Int]
    ) throws -> SketchPattern {
        var arguments = Arguments(call)
        func whole(_ value: ScriptValue) throws -> Int {
            let number = try self.number(value)
            guard number == number.rounded(), number >= 1, number < 1e5 else {
                throw ScriptError(line: value.line, "Expected a whole number, one or more.")
            }
            return Int(number)
        }
        /// One value or two, for the two directions of a linear pattern.
        func pair<T>(_ value: ScriptValue?, _ read: (ScriptValue) throws -> T) throws -> [T]? {
            guard let value else { return nil }
            if case let .list(items) = value.kind {
                guard (1...2).contains(items.count) else {
                    throw ScriptError(line: value.line, "Expected one for each direction: [3, 2].")
                }
                return try items.map(read)
            }
            return [try read(value)]
        }
        func piece(_ value: ScriptValue) throws -> Int {
            guard case let .path(path) = value.kind, (1...2).contains(path.count),
                  let position = positions[path.joined(separator: ".")] else {
                throw ScriptError(line: value.line, "Expected the name of something in this sketch, like e0.")
            }
            return pieces[position].tag
        }
        /// The pieces a name stands for: a shape's is its sides, and a
        /// rounded rectangle's corners, where a pattern repeats it or fills
        /// it.
        func named(_ value: ScriptValue) throws -> [Int] {
            if case let .path(path) = value.kind, path.count == 1, positions[Self.part("side0", of: path[0])] != nil {
                let sides = positions.filter {
                    $0.key.hasPrefix(Self.part("side", of: path[0])) || $0.key.hasPrefix(Self.part("corner", of: path[0]))
                }.map(\.value).sorted()
                return sides.map { pieces[$0].tag }
            }
            return [try piece(value)]
        }
        let what = try arguments.first()
        var sources: SketchPattern.Sources
        if case .path(["all"]) = what.kind {
            sources = .all
        } else {
            sources = .pieces(try list(what).flatMap(named))
        }
        let kind: SketchPattern.Kind
        switch call.name {
        case "mirror":
            let axis: SketchPattern.Axis
            switch arguments.labeled("axis")?.kind {
            case nil, .path(["Y"])?: axis = .vertical
            case .path(["X"])?: axis = .horizontal
            default:
                let value = arguments.labeled("axis")!
                let tag = try piece(value)
                guard pieces.first(where: { $0.tag == tag })?.kind == .line else {
                    throw ScriptError(line: value.line, "A mirror is across a line, or X or Y.")
                }
                axis = .line(tag)
            }
            kind = .mirror(axis)
        case "linearPattern":
            var linear = SketchPattern.Linear()
            if let counts = try pair(arguments.labeled("instances"), whole) {
                linear.count = counts[0]
                if counts.count > 1 { linear.rows = counts[1] }
            }
            if let spacings = try pair(arguments.labeled("spacing"), length) {
                linear.spacing = spacings[0]
                if spacings.count > 1 { linear.rowSpacing = spacings[1] }
            }
            if let angles = try pair(arguments.labeled("angle"), degrees) {
                linear.angle = angles[0] * .pi / 180
                if angles.count > 1 { linear.rowAngle = angles[1] * .pi / 180 }
            }
            if let value = arguments.labeled("within") {
                // Filling an outline: as many copies as fit inside it.
                if let count = call.arguments.first(where: { $0.label == "instances" }) {
                    throw ScriptError(
                        line: count.value.line,
                        "A pattern within an outline makes as many copies as fit inside it, and takes no instances."
                    )
                }
                let outline = try list(value)
                guard !outline.isEmpty else {
                    throw ScriptError(line: value.line, "Expected the outline to fill: within = [e7], or the lines and arcs that close it.")
                }
                var fill = SketchPattern.Fill(boundary: try outline.flatMap(named))
                if let margin = arguments.labeled("margin") { fill.margin = try length(margin) }
                // One spacing is both directions'.
                let each = call.arguments.first { $0.label == "spacing" }.map { said in
                    if case let .list(items) = said.value.kind { items.count > 1 } else { false }
                } ?? false
                if !each { linear.rowSpacing = linear.spacing }
                linear.fill = fill
            }
            kind = .linear(linear)
        default:
            var circular = SketchPattern.Circular()
            if let value = arguments.labeled("instances") { circular.count = try whole(value) }
            if let value = arguments.labeled("angle") { circular.angle = try degrees(value) * .pi / 180 }
            if let value = arguments.labeled("center") {
                let element = try element(value, pieces: pieces, positions: positions)
                if element == .origin {
                    circular.center = .origin
                } else {
                    guard element.geometry >= 0, element.isPoint || pieces[element.geometry].kind == .point else {
                        throw ScriptError(line: value.line, "A circular pattern turns about a point: ORIGIN, a point, or a center like e0.center.")
                    }
                    circular.center = .point(pieces[element.geometry].tag, element.isPoint ? element.point : .start)
                }
            }
            kind = .circular(circular)
        }
        var pattern = SketchPattern(kind: kind, sources: sources)
        if let value = arguments.labeled("skip") {
            pattern.skipped = Set(try list(value).map { item -> SketchPattern.Instance in
                let refusal = "Expected a repeat, a whole number or two: 2, or [2, 1]."
                if case let .list(pair) = item.kind {
                    guard pair.count == 2 else { throw ScriptError(line: item.line, refusal) }
                    return SketchPattern.Instance(try self.whole(pair[0], -99_999...99_999, refusal), try self.whole(pair[1], -99_999...99_999, refusal))
                }
                return SketchPattern.Instance(try self.whole(item, -99_999...99_999, refusal))
            })
        }
        try arguments.finish()
        return pattern
    }

    /// A corner, by the faces that meet at it: `vertex(Pad.e0, Pad.e1,
    /// Pad.end)`, and where it was if those faces meet at more than one.
    func vertex(_ call: ScriptCall) throws -> VertexReference {
        var inner = Arguments(call)
        var faces = [FaceReference]()
        while let value = inner.positional(faces.count) { faces.append(try face(value)) }
        guard faces.count >= 3 else {
            throw ScriptError(line: call.line, "A corner is where three faces meet, or more: vertex(Pad.e0, Pad.e1, Pad.end).")
        }
        let near = try inner.labeled("near").map { try vector($0) }
        try inner.finish()
        return VertexReference(faces: faces, near: near)
    }

    private func element(
        _ value: ScriptValue, pieces: [SketchGeometry], positions: [String: Int]
    ) throws -> SketchElement {
        if case let .call(call) = value.kind, call.name == "element" {
            // A piece by its place in the sketch, and which of it.
            var arguments = Arguments(call)
            let refusal = "Expected element(piece, point): two whole numbers."
            let geometry = try whole(try arguments.first(), 0...Int(Int32.max), refusal)
            guard let which = arguments.positional(1),
                  let point = SketchElement.Point(rawValue: Int32(try whole(which, 0...Int(Int32.max), refusal))) else {
                throw ScriptError(line: value.line, refusal)
            }
            try arguments.finish()
            return SketchElement(geometry: geometry, point: point)
        }
        guard case let .path(path) = value.kind, path.count <= 3, NameTree.names(path).count == path.count else {
            throw ScriptError(line: value.line, "Expected something in the sketch, like e0 or e0.start.")
        }
        // A polygon's side, an end of one, or a corner, which is where the
        // side of its number starts: `hex.side2`, `hex.side2.end`,
        // `hex.corner2`.
        if path.count >= 2, positions[Self.part("side0", of: path[0])] != nil {
            if let side = positions[Self.part(path[1], of: path[0])] {
                switch path.count == 3 ? path[2] : nil {
                // A rectangle's middle is a point.
                case nil: return SketchElement(geometry: side, point: pieces[side].kind == .point ? .start : .curve)
                case "start"? where pieces[side].kind != .point: return SketchElement(geometry: side, point: .start)
                case "end"? where pieces[side].kind != .point: return SketchElement(geometry: side, point: .end)
                case "center"? where pieces[side].kind == .arc: return SketchElement(geometry: side, point: .center)
                default: throw ScriptError(line: value.line, "'\(path[0]).\(path[1])' has no '\(path[2])'.")
                }
            }
            if path.count == 2, path[1].hasPrefix("corner"),
               let side = positions[Self.part("side" + path[1].dropFirst("corner".count), of: path[0])] {
                return SketchElement(geometry: side, point: .start)
            }
            if path[1].hasPrefix("side") || path[1].hasPrefix("corner") {
                let sides = positions.keys.filter { $0.hasPrefix(Self.part("side", of: path[0])) }.count
                throw ScriptError(
                    line: value.line, "'\(path[0])' has \(sides) sides, counted from 0: it has no '\(path[1])'."
                )
            }
        }
        guard path.count <= 2 else {
            throw ScriptError(line: value.line, "Expected something in the sketch, like e0 or e0.start.")
        }
        if path.count == 1 {
            switch path[0] {
            case "ORIGIN": return .origin
            case "X": return .horizontalAxis
            case "Y": return .verticalAxis
            default: break
            }
        }
        guard let position = positions[path[0]] else {
            throw ScriptError(line: value.line, "There is nothing named '\(path[0])' in this sketch.")
        }
        let piece = pieces[position]
        guard path.count == 2 else {
            return SketchElement(geometry: position, point: piece.kind == .point ? .start : .curve)
        }
        // A B-spline's poles and the legs between them, counted from 0:
        // `e3.pole1`, `e3.leg0`. A clamped curve's first and last poles are
        // its start and end, and are read as those.
        if piece.kind == .bspline, let curve = piece.bspline {
            for (word, kind) in [("pole", SketchElement.Point.pole), ("leg", .leg)] where path[1].hasPrefix(word) {
                let digits = path[1].dropFirst(word.count)
                guard !digits.isEmpty, digits.allSatisfy({ ("0"..."9").contains($0) }), let index = Int(digits) else { break }
                var named = SketchElement(geometry: position, point: kind, index: index)
                if kind == .pole, curve.isClamped, index == 0 { named = SketchElement(geometry: position, point: .start) }
                if kind == .pole, curve.isClamped, index == curve.poles.count - 1 {
                    named = SketchElement(geometry: position, point: .end)
                }
                var probe = piece
                probe.id = position
                let there = kind == .pole ? probe.location(of: named) != nil : probe.leg(index) != nil
                guard there else {
                    throw ScriptError(
                        line: value.line,
                        "'\(path[0])' has \(curve.poles.count) poles, counted from 0: it has no '\(path[1])'."
                    )
                }
                return named
            }
        }
        let point: SketchElement.Point
        switch (path[1], piece.kind) {
        case ("start", .line), ("start", .arc): point = .start
        case ("end", .line), ("end", .arc): point = .end
        case ("start", .spline), ("start", .bspline), ("end", .spline), ("end", .bspline):
            point = path[1] == "start" ? .start : .end
            guard piece.pointPositions.contains(point) else {
                throw ScriptError(line: value.line, "'\(path[0])' has no '\(path[1])': it closes on itself, or is not clamped.")
            }
        case ("center", .arc), ("center", .circle): point = .center
        default:
            throw ScriptError(line: value.line, "'\(path[0])' has no '\(path[1])'.")
        }
        return SketchElement(geometry: position, point: point)
    }

    /// An open spline held to an equation: `equation(e3, "y = a*x^2 + c",
    /// a = var 0.25, c = var 0)`. A parameter written with `var` is worked
    /// out, one without it held; one left out is worked out from where the
    /// curve is. A curve in t says where along t its ends are as its
    /// parameters are: `equation(e3, "x = r*cos(t), y = r*sin(t)", r = var
    /// 10, t = [var 0, var 1.570796])`.
    private func equation(
        _ statement: ScriptStatement, pieces: [SketchGeometry], positions: [String: Int]
    ) throws -> SketchConstraint {
        let call = statement.call
        var arguments = Arguments(call)
        let named = try arguments.first()
        let curve = try element(named, pieces: pieces, positions: positions)
        guard curve.geometry >= 0, !curve.isPoint, pieces[curve.geometry].kind == .spline, !pieces[curve.geometry].isClosed
        else {
            throw ScriptError(line: named.line, "An equation holds an open spline: equation(e3, \"y = a*x^2 + c\").")
        }
        guard let written = arguments.positional(1) else {
            throw ScriptError(line: call.line, "'equation' needs the equation after the curve: equation(e3, \"y = a*x^2 + c\").")
        }
        let text = try string(written)
        let checked: (form: SketchEquation.Form, parameters: [String])
        do {
            checked = try SketchEquation.check(text)
        } catch {
            throw ScriptError(line: written.line, error.localizedDescription)
        }
        let names = checked.parameters
        var equation = SketchEquation(text: text, parameters: [])
        for name in names {
            if let value = arguments.labeled(name) {
                equation.parameters.append(.init(name: name, value: try number(value), isHeld: !value.isVariable))
            } else {
                equation.parameters.append(.init(name: name, value: 1))
                equation.fits = true
            }
        }
        if checked.form == .parametric {
            if let value = arguments.labeled("t") {
                guard case let .list(items) = value.kind, items.count == 2 else {
                    throw ScriptError(line: value.line, "t is where along t the curve starts and ends: t = [0, 1.5].")
                }
                equation.ends = try zip([SketchEquation.startT, SketchEquation.endT], items).map { name, item in
                    .init(name: name, value: try number(item), isHeld: !item.isVariable)
                }
            } else {
                equation.ends = SketchEquation.unknownEnds
                equation.fits = true
            }
        }
        var constraint = SketchConstraint(type: SketchConstraintKind.equation.rawValue, elements: [curve])
        constraint.equation = equation
        if let value = arguments.labeled("name") { constraint.name = try string(value, "name") }
        try arguments.finish()
        return constraint
    }

    private func constraint(
        _ statement: ScriptStatement, pieces: [SketchGeometry], positions: [String: Int]
    ) throws -> SketchConstraint {
        let call = statement.call
        if call.name == "equation" { return try equation(statement, pieces: pieces, positions: positions) }
        var arguments = Arguments(call)
        var type: String
        if call.name == "constraint" {
            type = try string(try arguments.first())
        } else if call.name == "coincident" {
            type = SketchConstraintKind.coincident.rawValue
        } else if let kind = Self.constraintTypes[call.name] {
            type = kind.rawValue
        } else {
            throw ScriptError(line: call.line, "There is no geometry or constraint called '\(call.name)'.")
        }

        let named = try arguments.positional(call.name == "constraint" ? 1 : 0) ?? {
            throw ScriptError(line: call.line, "'\(call.name)' needs what it constrains as its first argument.")
        }()
        var elements: [SketchElement]
        if case let .list(items) = named.kind {
            elements = try items.map { try element($0, pieces: pieces, positions: positions) }
        } else {
            elements = [try element(named, pieces: pieces, positions: positions)]
        }
        // What a symmetry is about, and where anything else is: its third.
        if let third = arguments.labeled(SketchConstraintKind(rawValue: type) == .symmetric ? "about" : "at") {
            elements.append(try element(third, pieces: pieces, positions: positions))
        }
        // A point on a curve is its own kind of constraint underneath.
        if call.name == "coincident", elements.contains(where: { !$0.isPoint }) {
            type = SketchConstraintKind.pointOnObject.rawValue
        }

        var constraint = SketchConstraint(type: type, elements: elements)
        // A point's distance across a line, to where it would be on the far
        // side: distance([p, axis], 50, centerline = true).
        if call.name == "distance", let value = arguments.labeled("centerline") {
            constraint.isAcrossCenterline = try bool(value)
            let isAcross = elements.count == 2 && elements[0].isPoint && !elements[1].isPoint
                && (elements[1].isFixedReference || pieces.indices.contains(elements[1].geometry)
                    && pieces[elements[1].geometry].kind == .line)
            if constraint.isAcrossCenterline, !isAcross {
                throw ScriptError(line: value.line, "'centerline = true' measures a point across a line: distance([p, line], 50, centerline = true).")
            }
        }
        // A diameter is a circle's or an arc's.
        if call.name == "diameter", elements.contains(where: \.isPoint) {
            throw ScriptError(line: call.line, "A diameter is of a circle or an arc; a point's distance across a line to its mirror is distance([p, line], 50, centerline = true).")
        }
        if let value = arguments.labeled("name") { constraint.name = try string(value, "name") }
        constraint.isDriving = !(try bool(arguments.labeled("reference")))
        if let value = arguments.labeled("labelOffset") { constraint.labelOffset = try point(value) }
        // Its value is its argument after what it holds, distance(e6, 30).
        let given = arguments.positional(call.name == "constraint" ? 2 : 1)
        if let value = given {
            guard constraint.isDimensional || constraint.kind == nil else {
                throw ScriptError(line: value.line, "'\(call.name)' has no value to set.")
            }
            constraint.value = constraint.isAngle ? try degrees(value) * .pi / 180 : try length(value)
            // What it follows, written after it: distance(e6, var 30 <= gap).
            constraint.formula = value.formula
            // And what it may be out by, between the two: an angle's in
            // degrees, as it is.
            if let out = value.tolerance {
                constraint.tolerance = constraint.isAngle
                    ? try tolerance(out) { try degrees($0) * .pi / 180 } : try tolerance(out, length)
            }
        } else if constraint.isDimensional {
            throw ScriptError(line: call.line, "'\(call.name)' needs a value after what it holds: \(call.name)(…, 10).")
        }
        try arguments.finish()
        // A formula anywhere else in it drives nothing.
        let driven = given?.formula
        let all = statement.allFormulas
        if all.count > (driven == nil ? 0 : 1), let stray = all.first(where: { $0.text != driven }) ?? all.last {
            throw ScriptError(line: stray.line, Self.noFormula(at: stray.path, of: call.name))
        }
        // And a tolerance anywhere else is of nothing.
        let allowed = given?.tolerance == nil ? 0 : 1
        let out = statement.allTolerances
        if out.count > allowed, let stray = out.last {
            throw ScriptError(line: stray.line, Self.noTolerance(at: stray.path, of: call.name))
        }
        return constraint
    }
}

extension DocumentContents {
    /// Reads a document from its text. `settling` hands each sketch to the
    /// solver, so that text written or changed by hand comes out holding its
    /// constraints.
    ///
    /// `files` are the other files of the document's package: those an
    /// `importStep("Imports/part.step")` or a decal's `image = "Decals/logo.png"`
    /// names one of, and every other file of Cadmium, each of which is
    /// read as more of the same document. With none the text is all there
    /// is, a document that is one file.
    public init(script: String, files: [String: Data] = [:], settling: Bool = true) throws {
        var reader = ScriptReader()
        reader.settles = settling
        reader.files = files
        reader.path = files.isEmpty ? nil : DocumentPackage.modelFile
        do {
            // Not a word of a document with a file of a newer version is
            // read: what was read of it would be all a save wrote back.
            try Cadmium.refuseNewer(script, in: reader.path)
            try Cadmium.refuseNewer(files)
            var file = try ScriptParser.parse(script)
            // The parts' files first, then what is in no part.
            file.statements = try reader.takeHistory() + file.statements
            try reader.read(file)
            try reader.readFragments()
            try reader.finishMaterials()
            try reader.finishExports()
            try reader.refuseSettingsOffBodies()
        } catch let error as ScriptError {
            throw reader.placed(error)
        }
        self.init(features: reader.features)
        lengthUnit = reader.lengthUnit
        drawings = reader.drawings
        exports = reader.exports
        boms = reader.boms
        materials = DocumentMaterial.pruned(reader.materials.map(\.material))
        layout = reader.layout
        // A feature read from another file is written back there, but
        // for a part read from the file a part is given.
        let outer = partOf
        for feature in features where outer[feature.id] == nil {
            guard let path = reader.readFrom[feature.id] else { continue }
            if feature.isPart, path == feature.standardPartPath { continue }
            if feature.isStudyHead, path == feature.standardStudyPath { continue }
            // What is in a study's braces is written where the study is.
            if feature.isCondition, feature.inStudy != nil { continue }
            layout.homes[.history(feature.id)] = path
        }
        // The parts in the order said, each with all that is in it, in
        // the places the parts had.
        if !reader.partsOrder.isEmpty {
            func root(_ id: UUID) -> UUID? {
                var at = features.first { $0.id == id }.flatMap { $0.isPart ? $0.id : outer[$0.id] }
                var steps = 0
                while let part = at, let next = outer[part], steps < features.count { at = next; steps += 1 }
                return at
            }
            let roots = features.map { root($0.id) }
            let rank = Dictionary(reader.partsOrder.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
            let places = features.indices.filter { roots[$0] != nil }
            let moved = places.sorted { a, b in
                let ra = rank[roots[a]!] ?? .max, rb = rank[roots[b]!] ?? .max
                return ra != rb ? ra < rb : a < b
            }
            var ordered = features
            for (place, from) in zip(places, moved) { ordered[place] = features[from] }
            features = ordered
        }
        followBlendNumbers()
        if let data = files[DocumentPackage.valuesFile], String(data: data, encoding: .utf8) == nil {
            throw ScriptError(line: 1, "In \(DocumentPackage.valuesFile): it is not text.")
        }
        if let text = files[DocumentPackage.valuesFile].flatMap({ String(data: $0, encoding: .utf8) }) {
            // One or the other: with both, a save would keep only one.
            guard reader.values == nil else {
                throw ScriptError(
                    line: reader.valuesLine,
                    "The document's values are in \(DocumentPackage.valuesFile) and in a block of values too: they are said once."
                )
            }
            values = text
        } else if let text = reader.values {
            values = text
        }
        followImportedFaceNames()
        keepReferredPiecesOutOfUse()
        // Each body together and built whole, as it is kept from here on.
        self = inBodyOrder()
        // A study read from a file of its own comes after the model it is
        // a study of, whose file is read after it.
        let apart = Set(features.filter { $0.isStudyHead && reader.readFrom[$0.id] != nil }.map(\.id))
        if !apart.isEmpty {
            features = features.filter { !apart.contains($0.id) } + features.filter { apart.contains($0.id) }
        }
        // What a study is solved with is in a study, where there is one
        // of its kind; and one study is open.
        keepConditionsInStudies()
        keepOneStudyOpen()
        if settling { resolveValues() }
        // A fastener called nothing in the text is called what it is.
        nameFasteners()
    }
}

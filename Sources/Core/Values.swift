// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation

// Named values: `peg diameter = 5 mm`, written in Calcium, and the numbers
// of the model that are worked out from them.
//
// A document has a text of values. A number field whose kept calculation
// mentions one of them, written after the number where the number is —
// `length = var 15 <= peg diameter * 3` on a feature, `diameter(rim, var 5.2 <=
// hole diameter)` on a sketch dimension — follows it:
// whenever the document changes, every kept calculation is worked out again
// and the numbers that come out different are put into the features, and the
// sketches whose dimensions moved are solved again. That happens here,
// before anything is built, so what is built from is a document of plain
// numbers as it always was: the evaluator rebuilds what those numbers
// changed and nothing else, and a drawing follows the solids.
//
// The number beside a calculation in the file is the last it came to. One
// that cannot be worked out — a name that is gone, a length given an angle —
// or cannot be reached by its sketch keeps that number, and says why.

/// Where values are defined: the document, a part in it, or a body, by
/// the feature the body starts from.
public enum ValueScope: Hashable, Sendable {
    case document
    case part(UUID)
    case body(UUID)
}

/// What the values of a document come to, and the calculations that use
/// them.
public struct ValueReport: Equatable, Sendable {
    /// A value a scope defines.
    public struct Name: Equatable, Sendable, Decodable {
        public var name: String
        /// The line of the text it is defined on, from 0.
        public var line: Int
        /// What it comes to, as Calcium writes it: "5.2 mm".
        public var value: String
        /// The values it is worked out from directly.
        public var uses: [String]
        /// "unit" when it takes the name of one of Calcium's units or
        /// constants, which then no longer means what it did; "outer" when
        /// it overrides a value of the scope around it.
        public var shadows: String?
        /// Whether it is a number, alone or of a unit, and not a calculation.
        public var plain: Bool
        /// Why it comes to nothing, when it does.
        public var error: String?
    }

    /// What a line of the text that ends in `=>` answers.
    public struct Answer: Equatable, Sendable, Decodable {
        public var line: Int
        public var text: String
        public var error: Bool
        /// Where on its line the answer is written, in UTF-16: from just
        /// past the arrow to the end of whatever answer is there now.
        public var start: Int?
        public var end: Int?

        /// What is written there: a space and the answer.
        public var written: String { text.isEmpty ? "" : " " + text }
    }

    /// A stretch of a line colored as Calcium colors it.
    public struct Token: Equatable, Sendable, Decodable {
        /// Where on its line, and how long, in UTF-16.
        public var offset: Int
        public var length: Int
        /// Calcium's name for what it is: "num", "str", "op", "kw", "fn",
        /// "def", "name" or "dir".
        public var kind: String

        public init(from decoder: Decoder) throws {
            var container = try decoder.unkeyedContainer()
            offset = try container.decode(Int.self)
            length = try container.decode(Int.self)
            kind = try container.decode(String.self)
        }
    }

    /// What a line is, as Calcium reads it: "code", "prose", "heading" or
    /// "raw", and where a comment at its end begins.
    public struct Line: Equatable, Sendable, Decodable {
        public var kind: String
        public var comment: Int?
    }

    /// Something wrong with a line of the text.
    public struct Problem: Equatable, Sendable, Decodable {
        public var line: Int
        public var message: String
    }

    /// A value of a scope around this one, as it comes out here.
    public struct Inherited: Equatable, Sendable, Decodable {
        public var name: String
        public var value: String
    }

    /// Something the model measures of itself, by the name it goes by in
    /// the values: `volume of Peg`.
    public struct Measured: Equatable, Sendable, Decodable {
        public var name: String
        /// What it is, as Calcium writes it; nil when it is not known.
        public var value: String?
        /// Why it is not known, when it is not.
        public var error: String?
    }

    public struct Scope: Equatable, Sendable, Decodable {
        public var names: [Name] = []
        /// The values of the scopes around it that it has not defined
        /// again, each as it comes out in this one: the document's hole is
        /// wider in a part that has a wider peg of its own.
        public var inherited: [Inherited] = []
        public var answers: [Answer] = []
        public var problems: [Problem] = []
        /// How each line is colored, when that was asked for: its tokens,
        /// and what it is.
        public var tokens: [[Token]]?
        public var lines: [Line]?

        public init() {}

        /// What there is to say about each line: what it comes to, or what
        /// is wrong with it.
        public var notes: [(line: Int, text: String, isProblem: Bool)] {
            var notes = [(line: Int, text: String, isProblem: Bool)]()
            let answered = Set(answers.map(\.line))
            for answer in answers { notes.append((answer.line, answer.text, answer.error)) }
            for problem in problems { notes.append((problem.line, problem.message, true)) }
            for name in names {
                if let error = name.error {
                    notes.append((name.line, error, true))
                } else if name.shadows == "unit" {
                    notes.append((name.line, "\(name.name) was a unit or a constant, and is this from here on.", true))
                } else if !answered.contains(name.line), !name.plain {
                    notes.append((name.line, name.value, false))
                }
            }
            return notes.sorted { $0.line < $1.line }
        }

        /// Whether anything in it is wrong.
        public var hasProblems: Bool { notes.contains(where: \.isProblem) }
    }

    /// A number a calculation drives.
    public enum Place: Hashable, Sendable {
        /// One of a feature's numbers, by the name its formula is kept under.
        case number(feature: UUID, key: String)
        /// A dimension of a sketch, by its position among the constraints.
        case dimension(sketch: UUID, constraint: Int)

        public var feature: UUID {
            switch self {
            case let .number(feature, _): feature
            case let .dimension(sketch, _): sketch
            }
        }
    }

    public struct Formula: Equatable, Sendable {
        public var scope: ValueScope
        public var text: String
        /// What it comes to, in the unit its field shows.
        public var value: Double?
        /// What that may be out by, in the same unit, when the values it is
        /// worked out from say what they may be: `wall = 5 ± 0.1 mm`, and
        /// `2 wall` is 10 and out by 0.2. Marked as following.
        public var tolerance: SizeTolerance?
        /// Why its number is not that: it comes to none, or the number
        /// could not be reached.
        public var error: String?
        /// The values it mentions.
        public var uses: [String]
    }

    public var scopes: [ValueScope: Scope] = [:]
    public var formulas: [Place: Formula] = [:]
    /// The scope each scope with values is in: a part's, the nearest part
    /// around it that has values, or the document.
    public var parents: [ValueScope: ValueScope] = [:]
    /// What the model measures of itself: read by the values and by a
    /// drawing's words, and never by a number of the model.
    public var measured: [Measured] = []

    public init() {}

    /// The scope that defines `name` as `scope` sees it: itself, or the
    /// nearest around it that does.
    public func definer(of name: String, from scope: ValueScope) -> ValueScope? {
        var at: ValueScope? = scope
        var steps = 0
        while let here = at, steps <= scopes.count {
            if scopes[here]?.names.contains(where: { $0.name == name }) == true { return here }
            at = parents[here]
            steps += 1
        }
        return nil
    }

    /// Why a number does not follow its calculation, when it does not.
    public func problem(_ place: Place) -> String? { formulas[place]?.error }

    /// What is wrong among a feature's calculations, for its row.
    public func problem(of feature: UUID) -> String? {
        formulas.first { $0.key.feature == feature && $0.value.error != nil }?.value.error
    }

    /// The numbers worked out from `name` as `scope` defines it, directly
    /// or through other values: in that scope, and in the scopes inside it
    /// that have not defined the name again. A value is looked up from
    /// where the number is, so one of the document's that is worked out
    /// from a name a part overrides is, inside the part, worked out from
    /// the part's.
    public func users(of name: String, in scope: ValueScope) -> [Place] {
        formulas.filter { _, formula in
            var seen = Set<String>()
            var waiting = formula.uses
            while let next = waiting.popLast() {
                guard seen.insert(next).inserted, let definer = definer(of: next, from: formula.scope) else { continue }
                if next == name, definer == scope { return true }
                waiting += scopes[definer]?.names.first { $0.name == next }?.uses ?? []
            }
            return false
        }.map(\.key)
    }

    /// Whether anything at all is wrong.
    public var hasProblems: Bool {
        scopes.values.contains(where: \.hasProblems) || formulas.values.contains { $0.error != nil }
    }
}

extension DocumentContents {
    /// How close a number has to be to what its calculation comes to, to be
    /// it: what the file keeps of a number.
    static let valueTolerance = 1e-6

    /// A calculation that drives a number, as the document has it.
    private struct Driven {
        var place: ValueReport.Place
        var scope: ValueScope
        var text: String
        /// The unit its field shows.
        var unit: String
        /// The number it has now, in that unit.
        var stored: Double
    }

    /// Where the scopes stand in the history: which parts and bodies have
    /// values of their own, the part each thing is in, and the body.
    private struct ScopeMap {
        var withValues: Set<ValueScope> = []
        var partOf: [UUID: UUID] = [:]
        /// The body each feature is in, the one made in another rather
        /// than that other, by the feature the body starts from.
        var bodyOf: [UUID: UUID] = [:]
        /// The body a body was made in, where it was made in another.
        var outerBody: [UUID: UUID] = [:]
    }

    /// The parts and bodies that have values of their own.
    private var scopesWithValues: Set<ValueScope> {
        Set(features.compactMap { feature in
            if case let .part(part) = feature.kind, !part.values.isEmpty { return .part(feature.id) }
            if let values = feature.bodyValues, !values.isEmpty { return .body(feature.id) }
            return nil
        })
    }

    /// Where the scopes stand now. What body each thing is in is only
    /// worked out where a body has values of its own.
    private var scopeMap: ScopeMap {
        var map = ScopeMap(withValues: scopesWithValues)
        guard !map.withValues.isEmpty else { return map }
        map.partOf = partOf
        guard map.withValues.contains(where: { if case .body = $0 { true } else { false } }) else { return map }
        let membership = bodyMembership
        let byID = Dictionary(features.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let bodies = self.bodies
        for body in bodies {
            for id in body.features where map.bodyOf[id] == nil {
                map.bodyOf[id] = body.base
                // And the sketches it is made from.
                for input in byID[id]?.inputs ?? [] where map.bodyOf[input] == nil {
                    if byID[input]?.isSketch == true || byID[input]?.isBinder == true { map.bodyOf[input] = body.base }
                }
            }
        }
        for (id, base) in membership where map.bodyOf[id] == nil { map.bodyOf[id] = base }
        for body in bodies {
            if let outer = membership[body.base], outer != body.base { map.outerBody[body.base] = outer }
        }
        return map
    }

    /// The scope a feature's calculations are worked out in: the nearest
    /// with values of its own of the body it is built in, the body that
    /// one was made in, and the parts around it; or the document. A
    /// part's own numbers — where it stands — are in the scope around it.
    private func valueScope(around id: UUID, _ map: ScopeMap) -> ValueScope {
        var body = map.bodyOf[id]
        var steps = 0
        while let base = body, steps <= features.count {
            if map.withValues.contains(.body(base)) { return .body(base) }
            body = map.outerBody[base]
            steps += 1
        }
        return partScope(around: id, map)
    }

    /// The part around `id` nearest to it that has values of its own, or
    /// the document.
    private func partScope(around id: UUID, _ map: ScopeMap) -> ValueScope {
        var at = map.partOf[id]
        var steps = 0
        while let part = at, steps <= features.count {
            if map.withValues.contains(.part(part)) { return .part(part) }
            at = map.partOf[part]
            steps += 1
        }
        return .document
    }

    /// The scope around a scope, whose values it sees where it has not
    /// defined them again: for a body, the body it was made in and then
    /// its part.
    private func parent(of scope: ValueScope, _ map: ScopeMap) -> ValueScope? {
        switch scope {
        case .document:
            return nil
        case let .part(id):
            return partScope(around: id, map)
        case let .body(base):
            var body = map.outerBody[base]
            var steps = 0
            while let outer = body, steps <= features.count {
                if map.withValues.contains(.body(outer)) { return .body(outer) }
                body = map.outerBody[outer]
                steps += 1
            }
            return partScope(around: base, map)
        }
    }

    /// The scopes there are, outermost first, each with the one it is in:
    /// the document, and every part and body that has values of its own.
    private var valueScopes: [(scope: ValueScope, text: String, parent: Int?)] {
        var scopes: [(scope: ValueScope, text: String, parent: Int?)] = [(.document, values, nil)]
        let map = scopeMap
        guard !map.withValues.isEmpty else { return scopes }
        // Each after the one it is in, however the history has them.
        var placed: [ValueScope: Int] = [.document: 0]
        var waiting = features.compactMap { feature -> ValueScope? in
            [ValueScope.part(feature.id), .body(feature.id)].first { map.withValues.contains($0) }
        }
        while !waiting.isEmpty {
            let before = waiting.count
            waiting.removeAll { scope in
                guard let parent = parent(of: scope, map), let index = placed[parent] else { return false }
                placed[scope] = scopes.count
                scopes.append((scope, values(in: scope), index))
                return true
            }
            // A ring of parts is in none.
            if waiting.count == before { break }
        }
        return scopes
    }

    /// The scope each feature's calculations are worked out in.
    private var featureScopes: [UUID: ValueScope] {
        let map = scopeMap
        guard !map.withValues.isEmpty else { return [:] }
        var scopes = [UUID: ValueScope]()
        for feature in features { scopes[feature.id] = valueScope(around: feature.id, map) }
        return scopes
    }

    /// The scope a feature's calculations are worked out in.
    public func valueScope(of feature: UUID?) -> ValueScope {
        guard let feature else { return .document }
        return featureScopes[feature] ?? .document
    }

    /// The text of a scope's values.
    public func values(in scope: ValueScope) -> String {
        switch scope {
        case .document:
            return values
        case let .part(id):
            if case let .part(part)? = feature(id)?.kind { return part.values }
            return ""
        case let .body(base):
            return feature(base)?.bodyValues ?? ""
        }
    }

    /// Gives a scope its values. A part that is gone takes none.
    public mutating func setValues(_ text: String, in scope: ValueScope) {
        switch scope {
        case .document:
            values = text
        case let .part(id):
            guard let index = features.firstIndex(where: { $0.id == id }), case var .part(part) = features[index].kind
            else { return }
            part.values = text
            features[index].kind = .part(part)
        case let .body(base):
            guard let index = features.firstIndex(where: { $0.id == base }) else { return }
            features[index].bodyValues = text.isEmpty ? nil : text
        }
    }

    /// Every scope values can be written in, with what it is called: the
    /// document, each part, whether or not it has any yet, and each body
    /// with a row of its own in the history.
    public var valueScopeTitles: [(scope: ValueScope, title: String)] {
        [(.document, "Document")] + features.filter(\.isPart).map { (.part($0.id), $0.label) }
            + bodies.filter(\.isShown).map { (.body($0.base), $0.label) }
    }

    /// Every calculation that drives a number.
    private var driven: [Driven] {
        var found = [Driven]()
        let scopes = featureScopes
        for feature in features {
            let scope = scopes[feature.id] ?? .document
            if !feature.formulas.isEmpty {
                for number in feature.numbers {
                    guard let text = feature.formulas[number.key] else { continue }
                    found.append(Driven(
                        place: .number(feature: feature.id, key: number.key), scope: scope, text: text,
                        unit: number.unit, stored: number.value
                    ))
                }
            }
            if case let .sketch(sketch) = feature.kind {
                for (index, constraint) in sketch.constraints.enumerated() {
                    guard let text = constraint.formula, constraint.isDriving, constraint.isDimensional else { continue }
                    found.append(Driven(
                        place: .dimension(sketch: feature.id, constraint: index), scope: scope, text: text,
                        unit: constraint.unit, stored: constraint.displayValue
                    ))
                }
            }
        }
        return found
    }

    /// What the kernel says of the scopes and of `driven`.
    private func worked(_ driven: [Driven], measuring evaluation: Evaluation? = nil) -> ValueReport {
        var report = ValueReport()
        let scopes = valueScopes
        guard !driven.isEmpty || evaluation != nil || scopes.contains(where: { !$0.text.isEmpty }) else { return report }
        let index = Dictionary(scopes.enumerated().map { ($1.scope, $0) }, uniquingKeysWith: { first, _ in first })
        let ask: [String: Any] = [
            "scopes": scopes.map { scope -> [String: Any] in
                var entry: [String: Any] = ["text": scope.text]
                if let parent = scope.parent { entry["parent"] = parent }
                return entry
            },
            "formulas": driven.map { ["scope": index[$0.scope] ?? 0, "text": $0.text, "unit": Calculator.calciumUnit($0.unit)] },
            "measured": measurements(from: evaluation),
        ]
        struct Told: Decodable {
            struct Formula: Decodable {
                var value: Double?
                /// Over and under.
                var tolerance: [Double]?
                var error: String?
                var uses: [String]
            }
            var scopes: [ValueReport.Scope]
            var formulas: [Formula]
            var measured: [ValueReport.Measured]?
        }
        do {
            let told = try JSONDecoder().decode(Told.self, from: Kernel.values(json: Kernel.encode(ask)))
            report.measured = told.measured ?? []
            for (scope, said) in zip(scopes, told.scopes) {
                report.scopes[scope.scope] = said
                if let parent = scope.parent { report.parents[scope.scope] = scopes[parent].scope }
            }
            for (formula, said) in zip(driven, told.formulas) {
                var tolerance: SizeTolerance?
                if let sides = said.tolerance, sides.count == 2, sides[0] > 0 || sides[1] > 0 {
                    tolerance = SizeTolerance(upper: sides[0], lower: sides[1], follows: true)
                }
                report.formulas[formula.place] = ValueReport.Formula(
                    scope: formula.scope, text: formula.text, value: said.value, tolerance: tolerance,
                    error: said.error.map(Self.sentence), uses: said.uses
                )
            }
        } catch {
            for formula in driven {
                report.formulas[formula.place] = ValueReport.Formula(
                    scope: formula.scope, text: formula.text, value: nil, tolerance: nil,
                    error: error.localizedDescription, uses: []
                )
            }
        }
        return report
    }

    /// What a scope's values come to with `text` in place of its own, as
    /// it is being typed: with the scopes around it as they are, what the
    /// model measures as `evaluation` has it, and how each line is to be
    /// colored. No number of the model is worked out and nothing is
    /// changed. Nil when there is nothing to say.
    public func values(asTyped text: String, in scope: ValueScope, measuring evaluation: Evaluation? = nil) -> ValueReport.Scope? {
        var trial = self
        trial.setValues(text, in: scope)
        let scopes = trial.valueScopes
        guard let index = scopes.firstIndex(where: { $0.scope == scope }) else { return nil }
        let ask: [String: Any] = [
            "scopes": scopes.map { scope -> [String: Any] in
                var entry: [String: Any] = ["text": scope.text]
                if let parent = scope.parent { entry["parent"] = parent }
                return entry
            },
            "measured": trial.measurements(from: evaluation),
            "colors": true,
        ]
        struct Told: Decodable { var scopes: [ValueReport.Scope] }
        guard let told = try? JSONDecoder().decode(Told.self, from: Kernel.values(json: Kernel.encode(ask))),
              told.scopes.indices.contains(index)
        else { return nil }
        return told.scopes[index]
    }

    /// The document with every scope's answers written in after its `=>`,
    /// as the scope has them — with the scopes around it, and what the
    /// model measures as `evaluation` has it — the way Calcium writes a
    /// document's answers into its file. Nothing that comes before an
    /// arrow changes, and the model reads nothing that comes after one.
    public func withAnswers(measuring evaluation: Evaluation?) -> DocumentContents {
        let scopes = valueScopes
        guard scopes.contains(where: { $0.text.contains("=>") || $0.text.contains("\u{21D2}") }) else { return self }
        let ask: [String: Any] = [
            "scopes": scopes.map { scope -> [String: Any] in
                var entry: [String: Any] = ["text": scope.text]
                if let parent = scope.parent { entry["parent"] = parent }
                return entry
            },
            "measured": measurements(from: evaluation),
            "rewrite": true,
        ]
        struct Told: Decodable {
            struct Scope: Decodable { var rewritten: String? }
            var scopes: [Scope]
        }
        guard let told = try? JSONDecoder().decode(Told.self, from: Kernel.values(json: Kernel.encode(ask))) else { return self }
        var answered = self
        for (scope, said) in zip(scopes, told.scopes) {
            if let rewritten = said.rewritten, rewritten != scope.text { answered.setValues(rewritten, in: scope.scope) }
        }
        return answered
    }

    /// The name of a value at `offset` (in UTF-16) of a line of values: the
    /// whole name, `peg diameter` from anywhere in either word, as Calcium
    /// reads the line. None in a number, an operator, a comment, a string,
    /// an answer, or a function's name.
    public static func valueName(at offset: Int, in line: String) -> String? {
        let ask: [String: Any] = ["name_at": ["line": line, "offset": offset] as [String: Any]]
        struct Told: Decodable { var name: String? }
        return (try? JSONDecoder().decode(Told.self, from: Kernel.values(json: Kernel.encode(ask))))?.name
    }

    /// Calcium's reasons begin small; ours are sentences.
    private static func sentence(_ reason: String) -> String {
        guard let first = reason.first else { return reason }
        let text = first.uppercased() + reason.dropFirst()
        return text.hasSuffix(".") ? text : text + "."
    }

    /// Says of each calculation whose number is not what it comes to that
    /// it is not.
    private func marked(_ report: ValueReport, _ driven: [Driven]) -> ValueReport {
        var report = report
        for formula in driven {
            guard var said = report.formulas[formula.place], said.error == nil, let value = said.value,
                  abs(value - formula.stored) > Self.valueTolerance * max(1, abs(value))
            else { continue }
            let shown = "\(Self.shown(value)) \(formula.unit)".trimmingCharacters(in: .whitespaces)
            if case .dimension = formula.place {
                said.error = "It comes to \(shown), which the sketch cannot be solved with."
            } else {
                said.error = "It comes to \(shown), which was not taken."
            }
            report.formulas[formula.place] = said
        }
        return report
    }

    static func shown(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...4)).grouping(.never))
    }

    /// What the values come to and what each calculation makes of them, as
    /// the document stands. Nothing is changed.
    ///
    /// With the model as it was last built, what it measures of itself is
    /// there to be read: `volume of Peg`, `mass of Fixture` (see
    /// `measurements`). Without, those names are known and their numbers
    /// are not.
    public func valueReport(measuring evaluation: Evaluation? = nil) -> ValueReport {
        let driven = self.driven
        return marked(worked(driven, measuring: evaluation), driven)
    }

    /// Works every calculation out and puts the numbers that came out
    /// different into the features, solving the sketches whose dimensions
    /// moved. A number that cannot be had stays as it was, and the report
    /// says why. What a calculation's values say they may be out by goes
    /// to its number with what it comes to (`followTolerances`).
    ///
    /// `before` is the document this one was made from by an edit. A number
    /// that the edit set while leaving its calculation alone — one dragged,
    /// say — has left the calculation behind, and the calculation is
    /// forgotten rather than the number put back.
    @discardableResult
    public mutating func resolveValues(since before: DocumentContents? = nil) -> ValueReport {
        if let before { forgetOverruled(since: before) }
        let driven = self.driven
        guard !driven.isEmpty else {
            followTolerances(ValueReport())
            return worked(driven)
        }
        let report = worked(driven)
        followTolerances(report)

        var dimensions = [UUID: [(constraint: Int, value: Double)]]()
        for formula in driven {
            guard let said = report.formulas[formula.place], said.error == nil, let value = said.value,
                  abs(value - formula.stored) > Self.valueTolerance * max(1, abs(value))
            else { continue }
            switch formula.place {
            case let .number(feature, key):
                guard let index = features.firstIndex(where: { $0.id == feature }) else { continue }
                features[index].setNumber(key, to: value)
            case let .dimension(sketch, constraint):
                dimensions[sketch, default: []].append((constraint, value))
            }
        }
        // A sketch's dimensions go in together and are solved for once:
        // one at a time, the sketch on the way may be one that cannot be.
        for (id, changes) in dimensions {
            guard let index = features.firstIndex(where: { $0.id == id }),
                  case var .sketch(sketch) = features[index].kind
            else { continue }
            var possible = true
            for change in changes {
                let constraint = sketch.constraints[change.constraint]
                let value = constraint.datum(fromDisplay: change.value)
                // A length or a radius of nothing is not a dimension.
                if !constraint.isAngle, !["DistanceX", "DistanceY"].contains(constraint.type), value <= 0 {
                    possible = false
                }
                sketch.setValue(value, constraint: change.constraint)
            }
            guard possible, let state = try? sketch.solve(analyze: false), !state.hasConflicts else { continue }
            features[index].kind = .sketch(sketch)
        }
        return marked(report, self.driven)
    }

    /// Gives each number that follows a calculation what the calculation
    /// says it may be out by, and takes that away again from one whose
    /// calculation no longer says, or is gone. A tolerance written after
    /// the number is the number's own and stays: it is the closer said.
    /// Nothing built or solved changes.
    private mutating func followTolerances(_ report: ValueReport) {
        var numbers = [UUID: [String: SizeTolerance]]()
        var dimensions = [UUID: [Int: SizeTolerance]]()
        for (place, formula) in report.formulas {
            guard let tolerance = formula.tolerance else { continue }
            switch place {
            case let .number(feature, key): numbers[feature, default: [:]][key] = tolerance
            case let .dimension(sketch, constraint): dimensions[sketch, default: [:]][constraint] = tolerance
            }
        }
        for index in features.indices {
            let id = features[index].id
            let said = numbers[id] ?? [:]
            let following = features[index].tolerances.filter(\.value.follows).keys
            for key in Set(following).union(said.keys) where features[index].tolerances[key]?.written == nil {
                if features[index].tolerances[key] != said[key] { features[index].tolerances[key] = said[key] }
            }
            guard case var .sketch(sketch) = features[index].kind else { continue }
            let found = dimensions[id] ?? [:]
            guard !found.isEmpty || sketch.constraints.contains(where: { $0.tolerance?.follows == true }) else { continue }
            var changed = false
            for position in sketch.constraints.indices where sketch.constraints[position].tolerance?.written == nil {
                // An angle's is kept as the angle is, in radians.
                let tolerance = sketch.constraints[position].tolerance(fromDisplay: found[position])
                if sketch.constraints[position].tolerance != tolerance {
                    sketch.constraints[position].tolerance = tolerance
                    changed = true
                }
            }
            if changed { features[index].kind = .sketch(sketch) }
        }
    }

    /// Forgets the calculations whose numbers were set some other way
    /// since `before`.
    private mutating func forgetOverruled(since before: DocumentContents) {
        let old = Dictionary(before.driven.map { ($0.place, $0) }, uniquingKeysWith: { first, _ in first })
        guard !old.isEmpty else { return }
        var report: ValueReport?
        for formula in driven {
            guard let was = old[formula.place], was.text == formula.text,
                  abs(was.stored - formula.stored) > Self.valueTolerance * max(1, abs(was.stored))
            else { continue }
            if report == nil { report = valueReport() }
            if let report, writeBack(formula, report) { continue }
            forget(formula.place)
        }
    }

    /// A number set some other way than through its calculation, when the
    /// calculation is one name and the name is a plain number: the number
    /// goes into the name's definition, in the unit that is written in,
    /// and everything else worked out from the name follows. False when it
    /// is anything more than that.
    private mutating func writeBack(_ formula: Driven, _ report: ValueReport) -> Bool {
        guard let (scope, defined) = plainValue(of: formula, report) else { return false }
        let ask: [String: Any] = ["set": [
            "text": values(in: scope), "line": defined.line, "value": formula.stored,
            "unit": Calculator.calciumUnit(formula.unit),
        ] as [String: Any]]
        struct Told: Decodable { var text: String }
        guard let data = try? Kernel.values(json: Kernel.encode(ask)),
              let told = try? JSONDecoder().decode(Told.self, from: data)
        else { return false }
        setValues(told.text, in: scope)
        return true
    }

    /// The named value a calculation is no more than, where the name is a
    /// plain number, and the scope that defines it: what a number set some
    /// other way than through the calculation is written into.
    private func plainValue(of formula: Driven, _ report: ValueReport) -> (scope: ValueScope, defined: ValueReport.Name)? {
        guard let said = report.formulas[formula.place], said.uses.count == 1, let name = said.uses.first,
              Self.oneName(formula.text) == name,
              let scope = report.definer(of: name, from: formula.scope),
              let defined = report.scopes[scope]?.names.first(where: { $0.name == name }),
              defined.plain, defined.error == nil, defined.shadows != "unit"
        else { return nil }
        return (scope, defined)
    }

    /// The calculation the number at `place` follows, when it follows one:
    /// as it is written, and the named value it is no more than, where
    /// that value is a plain number. A number set while such a calculation
    /// stands goes into the value, and everything else worked out from the
    /// value follows (`resolveValues(since:)`); set while any other
    /// stands, the calculation is forgotten. Whoever would set the number
    /// asks here first which it will be.
    public func calculation(at place: ValueReport.Place) -> (text: String, value: String?)? {
        guard let formula = driven.first(where: { $0.place == place }) else { return nil }
        return (formula.text, plainValue(of: formula, valueReport())?.defined.name)
    }

    /// A calculation's text as a name would be written, if it is one.
    private static func oneName(_ text: String) -> String {
        var text = text.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("=") { text.removeFirst() }
        return text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    // MARK: Renaming

    /// Gives the value `name`, as `scope` has it, another name everywhere:
    /// where it is defined, in the values worked out from it, in every
    /// field's calculation that names it, in what a drawing says between
    /// braces, and in what an instance says of it, by name and in the
    /// calculation it gives. Calcium does the renaming
    /// (`calcium_core::host::rename`), by its own reading of each line. A part's value that overrides
    /// one around it is the same value there, so the two are renamed
    /// together, with everything in between; a value of the same name in
    /// a part off to the side is another value, and is left.
    ///
    /// Throws, changing nothing, when the new name is not a name, is
    /// taken, or the old one cannot be told from the names around it.
    public mutating func renameValue(_ name: String, to new: String, in scope: ValueScope) throws {
        let new = new.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard new != name else { return }
        let report = valueReport()
        func has(_ scope: ValueScope, _ name: String) -> Bool {
            report.scopes[scope]?.names.contains { $0.name == name } == true
        }
        func chain(from scope: ValueScope) -> [ValueScope] {
            var found = [scope]
            while let next = report.parents[found[found.count - 1]], !found.contains(next) { found.append(next) }
            return found
        }
        // A scope with no values of its own yet is not in the report.
        func nearest(_ scope: ValueScope) -> ValueScope { report.scopes[scope] == nil ? .document : scope }
        // The outermost that defines it, of this scope and those around it.
        guard let root = chain(from: scope).last(where: { has($0, name) }) else {
            throw KernelError("There is no value named \(name).")
        }
        let within = Set(report.scopes.keys.filter { chain(from: $0).contains(root) })
        let around = chain(from: root).dropFirst()
        if let taken = (Array(within) + around).first(where: { has($0, new) }) {
            let title = valueScopeTitles.first { $0.scope == taken }?.title ?? "The document"
            throw KernelError(taken == .document
                ? "The document already has a value named \(new)."
                : "\(title) already has a value named \(new).")
        }

        // Every calculation there is to look in: followed or only kept.
        var places = [(feature: Int, key: String?, constraint: Int?, override: String?)]()
        var formulas = [String]()
        let scopes = featureScopes
        for (index, feature) in features.enumerated() {
            if chain(from: scopes[feature.id] ?? .document).contains(root) {
                for (key, text) in feature.formulas.sorted(by: { $0.key < $1.key }) {
                    places.append((index, key, nil, nil))
                    formulas.append(text)
                }
                if case let .sketch(sketch) = feature.kind {
                    for constraint in sketch.constraints {
                        guard let text = constraint.formula else { continue }
                        places.append((index, nil, constraint.id, nil))
                        formulas.append(text)
                    }
                }
            }
            // What an instance says of the values of what it shows, which
            // are those that thing sees, wherever the instance is.
            if case let .instance(instance) = feature.kind, !instance.overrides.isEmpty, let shown = shownThrough(instance),
               chain(from: nearest(shown.isPart && report.scopes[.part(shown.id)] != nil
                   ? .part(shown.id) : scopes[shown.id] ?? .document)).contains(root) {
                for (key, text) in instance.overrides.sorted(by: { $0.key < $1.key }) {
                    places.append((index, nil, nil, key))
                    formulas.append(text)
                }
            }
        }
        // And the calculations in the words of the drawings that see it.
        let sheets = drawings.indices.filter { chain(from: nearest(sheetScope(of: drawings[$0]))).contains(root) }
        let said = sheets.flatMap { drawings[$0].calculations }
        let texts = within.sorted { "\($0)" < "\($1)" }
        let ask: [String: Any] = ["rename": [
            "from": name, "to": new, "texts": texts.map { values(in: $0) }, "formulas": formulas + said,
        ] as [String: Any]]
        struct Told: Decodable {
            var texts: [String]
            var formulas: [String]
        }
        let told = try JSONDecoder().decode(Told.self, from: Kernel.values(json: Kernel.encode(ask)))
        guard told.texts.count == texts.count, told.formulas.count == formulas.count + said.count else {
            throw KernelError("\(name) could not be renamed.")
        }
        var changed = [String: String]()
        for (was, now) in zip(said, told.formulas.dropFirst(formulas.count)) where was != now { changed[was] = now }
        if !changed.isEmpty {
            for index in sheets { drawings[index] = drawings[index].rewritten(changed) }
        }
        for (scope, text) in zip(texts, told.texts) { setValues(text, in: scope) }
        for (place, text) in zip(places, told.formulas) {
            if let key = place.key {
                features[place.feature].formulas[key] = text
            } else if let constraint = place.constraint, case var .sketch(sketch) = features[place.feature].kind {
                sketch.setFormula(text, constraint: constraint)
                features[place.feature].kind = .sketch(sketch)
            } else if let key = place.override, case var .instance(instance) = features[place.feature].kind {
                instance.overrides[key] = nil
                instance.overrides[Self.oneName(key) == name ? new : key] = text
                features[place.feature].kind = .instance(instance)
            }
        }
    }

    /// What an instance shows in the end, through any instances it shows.
    private func shownThrough(_ instance: Feature.Instance) -> Feature? {
        var shown = feature(instance.of)
        var steps = 0
        while case let .instance(inner)? = shown?.kind, steps <= features.count {
            shown = feature(inner.of)
            steps += 1
        }
        return shown
    }

    // MARK: Offering names

    /// A value offered to someone typing a calculation.
    public struct ValueSuggestion: Equatable, Sendable {
        public var name: String
        /// What it comes to where the field is.
        public var value: String
        /// The whole of what was typed, with the name finished.
        public var completed: String
    }

    /// The values a field of `feature` can name, nearest first, each with
    /// what it comes to there: a part's own, then those that reach it from
    /// around it.
    public func valuesOffered(to feature: UUID?, in report: ValueReport) -> [(name: String, value: String)] {
        guard let told = report.scopes[valueScope(of: feature)] else { return [] }
        return told.names.filter { $0.error == nil }.map { ($0.name, $0.value) }
            + told.inherited.map { ($0.name, $0.value) }
    }

    /// The names that would finish what is being typed in a field of
    /// `feature`: those that begin with the words the text ends in, or
    /// have a word that begins with its last. `2 peg d` offers
    /// `peg diameter` and completes to `2 peg diameter`. Nothing is
    /// offered for a number, or for a name already whole.
    public func valueSuggestions(for text: String, feature: UUID?, in report: ValueReport, limit: Int = 8)
        -> [ValueSuggestion] {
        let offered = valuesOffered(to: feature, in: report)
        guard !offered.isEmpty else { return [] }
        // What the text ends in that could be a name: words and spaces.
        var start = text.endIndex
        while start > text.startIndex {
            let before = text.index(before: start)
            let character = text[before]
            guard character.isLetter || character.isNumber || character == "_" || character == " " else { break }
            start = before
        }
        // Each word's place in it.
        var words = [(at: String.Index, word: Substring)]()
        var at = start
        while at < text.endIndex {
            if text[at] == " " {
                at = text.index(after: at)
                continue
            }
            var end = at
            while end < text.endIndex, text[end] != " " { end = text.index(after: end) }
            words.append((at, text[at..<end]))
            at = end
        }
        guard !words.isEmpty, !text.hasSuffix("  ") else { return [] }
        let trailing = text.hasSuffix(" ")
        for index in words.indices {
            guard words[index].word.first?.isLetter == true || words[index].word.first == "_" else { continue }
            var typed = words[index...].map { $0.word.lowercased() }.joined(separator: " ")
            if trailing { typed += " " }
            let isLast = index == words.count - 1 && !trailing
            let found = offered.filter { value in
                let name = value.name.lowercased()
                guard name != typed else { return false }
                if name.hasPrefix(typed) { return true }
                return isLast && name.split(separator: " ").contains { $0.hasPrefix(typed) }
            }
            // The longest run of words that begins a name is the one meant.
            if !found.isEmpty {
                let kept = String(text[..<words[index].at])
                return found.prefix(limit).map { ValueSuggestion(name: $0.name, value: $0.value, completed: kept + $0.name) }
            }
            if offered.contains(where: { $0.name.lowercased() == typed }) { return [] }
        }
        return []
    }

    mutating func forget(_ place: ValueReport.Place) {
        guard let index = features.firstIndex(where: { $0.id == place.feature }) else { return }
        switch place {
        case let .number(_, key):
            features[index].formulas[key] = nil
        case let .dimension(_, constraint):
            guard case var .sketch(sketch) = features[index].kind else { return }
            sketch.setFormula(nil, constraint: sketch.constraints[constraint].id)
            features[index].kind = .sketch(sketch)
        }
    }

    /// What a field of `feature` does with `text`, where the document's
    /// values are known: as `Calculator.entry`, but a calculation that
    /// mentions a value is kept whether or not it begins with `=`, since
    /// its number is only right until the value changes.
    public func entry(_ text: String, unit: String = "", for feature: UUID? = nil) throws -> Calculator.Entry {
        // What it may be out by, after a `±`, is worked out as the size is.
        let (size, over, under) = try Calculator.tolerated(text)
        var typed = size.trimmingCharacters(in: .whitespaces)
        let keeps = typed.hasPrefix("=")
        if keeps { typed = typed.dropFirst().trimmingCharacters(in: .whitespaces) }
        let scope = valueScope(of: feature)
        func work(_ text: String) throws -> (value: Double, uses: [String]) {
            let place = ValueReport.Place.number(feature: feature ?? UUID(), key: "")
            let asked = Driven(place: place, scope: scope, text: Calculator.tidied(text), unit: unit, stored: 0)
            guard let said = worked([asked]).formulas[place] else {
                throw Calculator.Failure(message: "That does not come to a number.")
            }
            guard let value = said.value, said.error == nil else {
                throw Calculator.Failure(message: said.error ?? "That does not come to a number.")
            }
            return (value, Array(said.uses))
        }
        let said = try work(typed)
        let tolerance = try Calculator.tolerance(over: over, under: under) { try work($0).value }
        return Calculator.Entry(value: said.value, formula: keeps || !said.uses.isEmpty ? typed : nil, tolerance: tolerance)
    }

    /// What a field of `feature` for a length does with `text`, in a
    /// document or on a drawing whose unit is `unit`: as `entry`, with the
    /// length in the model's millimeters. See `Calculator.entry(_:length:)`.
    public func entry(_ text: String, length unit: LengthUnit, for feature: UUID? = nil) throws -> Calculator.Entry {
        try Calculator.entry(text, length: unit) { try entry($0, unit: $1, for: feature) }
    }

    /// What is defined where a feature's calculations are worked out, for
    /// offering as it is typed: each name with what it comes to.
    public func valuesInScope(of feature: UUID?, in report: ValueReport) -> [ValueReport.Name] {
        var found = [ValueReport.Name]()
        var at: ValueScope? = valueScope(of: feature)
        var steps = 0
        // Nearest first: a name defined again further out is not that one.
        while let scope = at, steps <= report.scopes.count {
            for name in report.scopes[scope]?.names ?? [] where !found.contains(where: { $0.name == name.name }) {
                found.append(name)
            }
            at = report.parents[scope]
            steps += 1
        }
        return found
    }

    /// What becomes of a part's own values when the part is taken away
    /// from round what is in it. Where they define nothing the scope
    /// around already has, they go to that scope, and everything goes on
    /// following them. Where they override something there, they cannot:
    /// out there the name is the outer value, for everyone. Then the
    /// calculations that used the part's values are let go and their
    /// numbers stay.
    mutating func handOnValues(of part: UUID) {
        guard case let .part(dissolved)? = feature(part)?.kind, !dissolved.values.isEmpty else { return }
        let report = valueReport()
        let scope = ValueScope.part(part)
        let outer = report.parents[scope] ?? .document
        let own = report.scopes[scope]?.names ?? []
        if own.contains(where: { report.definer(of: $0.name, from: outer) != nil }) {
            for place in Set(own.flatMap { report.users(of: $0.name, in: scope) }) { forget(place) }
        } else {
            let text = values(in: outer)
            setValues(text.isEmpty ? dissolved.values : text + "\n\n" + dissolved.values, in: outer)
        }
    }

    // MARK: A drawing's words

    /// The scope a drawing's words are worked out in: the one its bodies
    /// see, a body's own where a drawing of one body has some. Where they
    /// are in different bodies or parts, the nearest that is around them
    /// all, which is the document unless one part with values holds the
    /// others.
    public func sheetScope(of drawing: Drawing) -> ValueScope {
        let map = scopeMap
        guard !map.withValues.isEmpty else { return .document }
        func chain(_ scope: ValueScope) -> [ValueScope] {
            var found = [scope]
            while let next = parent(of: found[found.count - 1], map), found.count <= features.count + 1 {
                found.append(next)
            }
            return found
        }
        let chains = bodies(drawnBy: drawing).map { chain(valueScope(around: $0, map)) }
        guard let first = chains.first else { return .document }
        return first.first { scope in chains.allSatisfy { $0.contains(scope) } } ?? .document
    }

    /// What the calculations between braces in a drawing's notes and
    /// title block come to, as Calcium writes an answer: the number and
    /// the unit of the value as it is defined, by the precision the values
    /// ask for. `{peg diameter}` is `5 mm`; `{peg diameter in inch}`,
    /// `{2 peg diameter + 1 mm}` are calculations like any other. One that
    /// comes to nothing is left out.
    public func sheetValues(for drawing: Drawing, measuring evaluation: Evaluation? = nil) -> [String: String] {
        let asked = drawing.calculations
        guard !asked.isEmpty else { return [:] }
        let scopes = valueScopes
        let scope = sheetScope(of: drawing)
        let index = scopes.firstIndex { $0.scope == scope } ?? 0
        let ask: [String: Any] = [
            "scopes": scopes.map { scope -> [String: Any] in
                var entry: [String: Any] = ["text": scope.text]
                if let parent = scope.parent { entry["parent"] = parent }
                return entry
            },
            "shows": asked.map { ["scope": index, "text": $0] as [String: Any] },
            "measured": measurements(from: evaluation),
        ]
        struct Told: Decodable {
            struct Show: Decodable { var text: String? }
            var shows: [Show]?
        }
        guard let data = try? Kernel.values(json: Kernel.encode(ask)),
              let told = try? JSONDecoder().decode(Told.self, from: data), let shows = told.shows
        else { return [:] }
        var values = [String: String]()
        for (asked, show) in zip(asked, shows) { values[asked] = show.text }
        return values
    }

    // MARK: What the model measures

    /// What the model measures of itself, as the kernel is told it: each
    /// with the names it may go by and what it is.
    ///
    /// A body is named by what the document calls it, and so is a part:
    /// `volume of Peg`, `area of Peg`, `mass of Peg`, and `length of Peg`,
    /// `width of Peg`, `height of Peg` for how far its solid reaches along
    /// X, Y and Z as it was built; `volume of Fixture` and `mass of
    /// Fixture` are of the bodies in the part. What the document calls it
    /// is the label the user gave it, or else its name: a fastener is not
    /// named by what it is, `M4×12 ISO 4762 ×4`, which follows its size
    /// and count, but as the text names its `fasten`, `Screws`, and what
    /// is measured of it is of all the screws it places. For how a label
    /// is made a name, and how two that would be one are told apart, see
    /// `measuredNames`.
    ///
    /// What makes no solid, a light source or a study, is not measured.
    ///
    /// A mass is there where a material says how dense the body is. With
    /// no `evaluation` the names are known and the numbers are not, which
    /// is enough to tell a number of the model that it may not follow one.
    func measurements(from evaluation: Evaluation?) -> [[String: Any]] {
        let evaluation = evaluation.flatMap { $0.states.isEmpty ? nil : $0 }
        var found = [[String: Any]]()
        func add(_ what: String, _ names: [String], _ value: Double?, _ unit: String, why: String) {
            // With a number, where solids before it have all of them.
            let names = names + (2...9).compactMap { number in names.first.map { "\($0)_\(number)" } }
            var entry: [String: Any] = ["names": names.map { "\(what) of \($0)" }]
            if let value, value.isFinite { entry["text"] = "\(Self.measured(value)) \(unit)" } else { entry["why"] = why }
            found.append(entry)
        }
        // Each body's solid, and what it is made of.
        var solids = [UUID: (info: SolidInfo?, density: Double?, label: String)]()
        // Looked up by a table, and each part's solids found in one pass
        // below: this is worked out at every edit, on the main thread, and
        // a search of the history for each body, and again for each part,
        // is felt in a document of hundreds of them.
        let byID = Dictionary(features.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let partOf = self.partOf
        /// What the part a feature is in is called, where it is in one.
        func partName(_ id: UUID) -> String? { partOf[id].flatMap { byID[$0]?.shortName } }
        for body in bodies {
            // `bodies` lists what makes no solid too, each a body of its
            // own: a light source, a detector, a study and what is in it.
            // There is nothing of those to measure, and a body with nothing
            // in it yet has nothing to measure either.
            guard let tip = byID[body.tip], tip.startsSolid, !tip.isEmptyBody, !tip.showsAgain else { continue }
            let state = evaluation?.states[tip.id]
            // Not built, or one something else was made of.
            if evaluation != nil, state == nil || state?.isConsumed == true { continue }
            // A body that is its first feature's alone is called what that
            // feature is called, and not what it is.
            let called = byID[body.base].flatMap { $0.label == body.label ? $0.shortName : nil } ?? body.label
            let names = Self.measuredNames(called, tip.shortName, in: partName(body.base))
            guard !names.isEmpty else { continue }
            let info = state?.error == nil ? state?.info : nil
            let material = body.features.reversed().lazy.compactMap { byID[$0]?.material }.first
            solids[tip.id] = (info, material?.properties.density, body.label)
            let unbuilt = evaluation == nil ? "\(body.label) has not been built." : "\(body.label) did not build."
            add("volume", names, info?.volume, "mm^3", why: unbuilt)
            add("area", names, info?.area, "mm^2", why: unbuilt)
            add("mass", names, material.flatMap { material in info.map { material.properties.mass(ofVolume: $0.volume) } }, "g",
                why: material == nil ? "\(body.label) has no material." : unbuilt)
            add("length", names, info?.extents.x, "mm", why: unbuilt)
            add("width", names, info?.extents.y, "mm", why: unbuilt)
            add("height", names, info?.extents.z, "mm", why: unbuilt)
        }
        // A part: the bodies in it, and in the parts in it, added up.
        var held = [UUID: [(info: SolidInfo?, density: Double?, label: String)]]()
        if !solids.isEmpty {
            for feature in features {
                guard let solid = solids[feature.id] else { continue }
                // Outward, a part at a time; a ring of parts ends the walk.
                var at = partOf[feature.id]
                var seen = Set<UUID>()
                while let part = at, seen.insert(part).inserted {
                    held[part, default: []].append(solid)
                    at = partOf[part]
                }
            }
        }
        for part in features where part.isPart {
            let names = Self.measuredNames(part.shortName, part.shortName, in: partName(part.id))
            let within = held[part.id] ?? []
            guard !names.isEmpty, !within.isEmpty else { continue }
            let unbuilt = evaluation == nil ? "\(part.label) has not been built." : "Not everything in \(part.label) built."
            let volumes = within.map { $0.info?.volume }
            let volume = volumes.contains(where: { $0 == nil }) ? nil : volumes.compactMap { $0 }.reduce(0, +)
            add("volume", names, volume, "mm^3", why: unbuilt)
            let masses = within.map { solid in
                solid.info.flatMap { info in solid.density.map { $0 * info.volume * 1e-6 } }
            }
            let weighed = !within.contains { $0.density == nil }
            add("mass", names, masses.contains(where: { $0 == nil }) ? nil : masses.compactMap { $0 }.reduce(0, +), "g",
                why: weighed ? unbuilt : "Not everything in \(part.label) has a material.")
        }
        return found
    }

    /// The names a solid's measurements may go by, in the order they are
    /// tried: Calcium takes the first that is a name, is not one of its
    /// own, and is not taken by a solid before it. First what the solid is
    /// called, `label`; then its last feature's name, `name`, for one that
    /// cannot be a name or is taken; then each of those after what the
    /// part it is in is called, `Kit Pin`, for a `Pin` in each of two
    /// parts. One that has all of them taken has the first with a number.
    ///
    /// A name in Calcium is words of letters, figures and `_`, between
    /// spaces, so of a label: what cannot be in a word is a space beside a
    /// space or at an end, and `_` between two things that can be,
    /// `M3×8` is `M3_8` and `O-ring` `O_ring`, but for in a word that
    /// starts with a figure, where Calcium would read `_` as part of the
    /// number, and it is a space, `3-way` `3 way`; and figures standing alone
    /// join the word before, `Body 2` is `Body2`, since Calcium reads a
    /// number at the end of a name as one it is multiplied by. So `M3×8`
    /// is not `M38`, and `Bracket-2` is not `Bracket 2`; `Bracket #2`
    /// and `Bracket 2` are both `Bracket2`, and the one later in the
    /// document goes by its part's name and its own, or is `Bracket2_2`.
    static func measuredNames(_ label: String, _ name: String, in part: String? = nil) -> [String] {
        func isNamely(_ c: Character) -> Bool { c.isLetter || c.isNumber || c == "_" }
        func cleaned(_ text: String) -> String {
            var words = [String]()
            func add(_ word: String) {
                guard let first = word.first else { return }
                if first.isNumber, !words.isEmpty { words[words.count - 1] += word } else { words.append(word) }
            }
            for piece in text.split(whereSeparator: \.isWhitespace) {
                var word = ""
                var gap = false
                for c in piece {
                    guard isNamely(c) else { gap = true; continue }
                    if gap, let first = word.first {
                        // What cannot be in a word, kept between what can as
                        // `_`; but after a figure Calcium reads `_` as part
                        // of the number, so there it is a space.
                        if first.isNumber { add(word); word = "" } else { word.append("_") }
                    }
                    word.append(c)
                    gap = false
                }
                add(word)
            }
            return words.joined(separator: " ")
        }
        var candidates = [label, name]
        if let part { candidates += [part + " " + label, part + " " + name] }
        var names = [String]()
        for candidate in candidates.map(cleaned) where !candidate.isEmpty && !names.contains(candidate) {
            names.append(candidate)
        }
        return names
    }

    /// A measured number as it is told to Calcium: six figures that tell,
    /// and no more.
    static func measured(_ value: Double) -> String {
        guard value != 0 else { return "0" }
        let places = max(0, min(9, 5 - Int(floor(log10(abs(value))))))
        var text = String(format: "%.\(places)f", locale: Locale(identifier: "en_US_POSIX"), value)
        if text.contains(".") {
            while text.hasSuffix("0") { text.removeLast() }
            if text.hasSuffix(".") { text.removeLast() }
        }
        return text
    }
}

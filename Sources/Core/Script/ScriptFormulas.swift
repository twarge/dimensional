// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation

// What a number follows is written where the number is: `radius = var 30 <=
// holes / 2`, `position = [var 50 <= overall / 2, 0, 0]`. A feature keeps its
// formulas by the name of the number (`Feature.formulas`), and each of its
// numbers says which argument it is written as (`FeatureNumber.paths`), so
// that reading finds the number a formula was written on and writing finds
// the argument to write it on.
//
// What a number may be out by is written on it the same way, and found the
// same way: `length = 10 ± 0.1`, `length = var 10 ± 0.1 <= wall`
// (`Feature.tolerances`).

/// One step from a call's arguments to a number in them.
public enum ScriptStep: Hashable, Sendable, CustomStringConvertible {
    /// An argument by its label, or a field of an object by its key: what
    /// is in a call written as an argument's value is reached by the labels
    /// of its own arguments.
    case label(String)
    /// One of a list, or an argument written without a label, counted
    /// among those without.
    case index(Int)

    public var description: String {
        switch self {
        case let .label(label): label
        case let .index(index): "[\(index)]"
        }
    }
}

extension Array where Element == ScriptStep {
    /// As a reader would say it: `position[0]`, `counterbore.depth`.
    var shown: String {
        var text = ""
        for step in self {
            switch step {
            case let .label(label): text += text.isEmpty ? label : "." + label
            case let .index(index): text += "[\(index)]"
            }
        }
        return text
    }
}

/// A formula as it was read, and where.
struct ScriptFormula {
    var path: [ScriptStep]
    var text: String
    var line: Int
}

extension ScriptCall {
    /// Every number among its arguments, with where it is: its own, and
    /// those of the lists, objects and calls written as their values. Not
    /// what is in its braces, which are statements of their own.
    var numbers: [(path: [ScriptStep], value: ScriptValue)] {
        var found = [(path: [ScriptStep], value: ScriptValue)]()
        func take(_ value: ScriptValue, at path: [ScriptStep]) {
            switch value.kind {
            case .number:
                found.append((path, value))
            case let .list(items):
                for (index, item) in items.enumerated() { take(item, at: path + [.index(index)]) }
            case let .object(fields):
                for field in fields { take(field.value, at: path + [.label(field.key)]) }
            case let .call(call):
                take(call, at: path)
            case .string, .bool, .path, .entry:
                break
            }
        }
        func take(_ call: ScriptCall, at path: [ScriptStep]) {
            var bare = 0
            for argument in call.arguments {
                if let label = argument.label {
                    take(argument.value, at: path + [.label(label)])
                } else {
                    take(argument.value, at: path + [.index(bare)])
                    bare += 1
                }
            }
        }
        take(self, at: [])
        return found
    }

    /// The formulas written on its numbers.
    var formulas: [ScriptFormula] {
        numbers.compactMap { found in
            found.value.formula.map { ScriptFormula(path: found.path, text: $0, line: found.value.line) }
        }
    }
}

/// What a number may be out by as it was read, and where: one size, or
/// `[over, under]`.
struct ScriptTolerance {
    var path: [ScriptStep]
    var value: ScriptValue
    var line: Int
}

extension ScriptCall {
    /// The tolerances written on its numbers.
    var tolerances: [ScriptTolerance] {
        numbers.compactMap { found in
            found.value.tolerance.map { ScriptTolerance(path: found.path, value: $0, line: found.value.line) }
        }
    }
}

extension ScriptStatement {
    /// Every tolerance written in it and in the statements in its braces.
    var allTolerances: [ScriptTolerance] {
        var found = call.tolerances
        for statement in call.body ?? [] { found += statement.allTolerances }
        return found
    }

    /// Every formula written in it and in the statements in its braces.
    var allFormulas: [ScriptFormula] {
        var found = call.formulas
        for statement in call.body ?? [] { found += statement.allFormulas }
        return found
    }
}

enum ScriptFormulas {
    /// A number and what it follows, as it is written: `var 30 <= holes / 2`.
    /// `number` is the number as it would be written alone.
    /// `tolerance` is what it may be out by, as `ScriptNumber.tolerance`
    /// writes it, which comes between: `var 30 ± 0.1 <= holes / 2`.
    static func text(_ number: String, tolerance: String? = nil, following formula: String?) -> String {
        var text = number
        if formula != nil, !number.hasPrefix("var ") { text = "var " + text }
        if let tolerance { text += " " + tolerance }
        if let formula { text += " <= " + written(formula) }
        return text
    }

    /// A formula as it is written after its number: as it stands where it
    /// reads back so, and in quotes where it would end early or run on.
    static func written(_ formula: String) -> String {
        var depth = 0
        var plain = !formula.isEmpty && formula == formula.trimmingCharacters(in: .whitespaces)
            && !formula.hasPrefix("\"")
        for c in formula where plain {
            if c.isNewline {
                plain = false
            } else if "([{".contains(c) {
                depth += 1
            } else if ")]}".contains(c) {
                depth -= 1
                if depth < 0 { plain = false }
            } else if c == ",", depth == 0 {
                plain = false
            }
        }
        return plain && depth == 0 ? formula : ScriptName.string(formula)
    }

    /// Where the bracket is that closes a statement's arguments, by
    /// character: the one that matches its first, past what is in quotes.
    static func close(of text: String) -> Int? {
        var depth = 0
        var quote: Character?
        var escaped = false
        for (index, c) in text.enumerated() {
            if let open = quote {
                if escaped { escaped = false } else if c == "\\", open == "\"" { escaped = true } else if c == open { quote = nil }
            } else if c == "\"" || c == "`" {
                quote = c
            } else if c == "(" {
                depth += 1
            } else if c == ")" {
                depth -= 1
                if depth == 0 { return index }
            }
        }
        return nil
    }

    /// What is written on one number, its formula, what it may be out by
    /// or both: the arguments the number may be written as, the first the
    /// one it is written as when it is not written yet, and what to write
    /// there then.
    struct Placed {
        var paths: [[ScriptStep]]
        var formula: String?
        /// What it may be out by, as it is written after it: `± 0.1`.
        var tolerance: String?
        /// The argument whole, as it is added when the statement leaves it
        /// out for being what it is anyway: `offset = 0`. Nil where it
        /// cannot be added, being inside another argument.
        var missing: String?
    }

    /// A feature's statement with its formulas written on the numbers they
    /// drive. `text` is the statement as it is written with none; what is
    /// returned besides are those that found no number to be written on.
    static func placing(_ formulas: [Placed], in text: String) -> (text: String, lost: [Placed]) {
        guard !formulas.isEmpty else { return (text, []) }
        var text = text
        var lost = [Placed]()
        /// The statement's call as it now reads.
        func read() -> ScriptCall? { (try? ScriptParser.parse(text))?.statements.first?.call }
        func find(_ placed: Placed, in call: ScriptCall) -> ScriptValue? {
            let numbers = call.numbers
            for path in placed.paths {
                if let found = numbers.first(where: { $0.path == path }) { return found.value }
            }
            return nil
        }
        // What is left out for being what it is anyway is written, so that
        // there is a number to write the formula on.
        guard var call = read() else { return (text, formulas) }
        var added = Set<String>()
        for placed in formulas where find(placed, in: call) == nil {
            guard let missing = placed.missing, let end = close(of: text), !added.contains(missing) else { continue }
            // Not beside an argument of the same name that says it some
            // other way.
            if case let .label(label)? = placed.paths.first?.first, call.arguments.contains(where: { $0.label == label }) {
                continue
            }
            added.insert(missing)
            var characters = Array(text)
            characters.insert(contentsOf: (call.arguments.isEmpty ? "" : ", ") + missing, at: end)
            text = String(characters)
            guard let again = read() else { return (text, formulas) }
            call = again
        }
        // From the end of the text back, so that each is where it was read.
        var edits = [(span: Range<Int>, text: String)]()
        for placed in formulas {
            guard let value = find(placed, in: call), let span = value.span, value.formula == nil, value.tolerance == nil else {
                lost.append(placed)
                continue
            }
            let characters = Array(text)
            let number = (value.isVariable ? "var " : "") + String(characters[span])
            // A number already said to be worked out has its `var` before
            // where it is.
            let whole = Self.text(number, tolerance: placed.tolerance, following: placed.formula)
            edits.append((span, value.isVariable ? String(whole.dropFirst(4)) : whole))
        }
        var characters = Array(text)
        for edit in edits.sorted(by: { $0.span.lowerBound > $1.span.lowerBound }) {
            characters.replaceSubrange(edit.span, with: edit.text)
        }
        return (String(characters), lost)
    }
}

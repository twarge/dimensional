// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalKernel
import Foundation

/// What a number field makes of what is typed into it: not only a number
/// but anything that comes to one — `25.4/2`, `sqrt(2)*10`, `2 in + 1 mm`.
///
/// The working out is Calcium's, the engine of the Markdown calculator,
/// reached through the kernel. A bare number is in the field's own unit;
/// one written with a unit is converted to it.
public enum Calculator {
    public struct Failure: Error, LocalizedError, Equatable {
        public var message: String
        public var errorDescription: String? { message }
    }

    /// What was typed, worked out.
    public struct Entry: Equatable, Sendable {
        public var value: Double
        /// What to keep and show in place of the number: the expression,
        /// when it was typed after an `=`.
        public var formula: String?
        /// How far over and under it may be made, when that was typed
        /// after it: `1 ± 0.1`, or `1 ±[+0.1, -0.05]`. In the field's unit.
        public var tolerance: SizeTolerance?

        public init(value: Double, formula: String? = nil, tolerance: SizeTolerance? = nil) {
            self.value = value
            self.formula = formula
            self.tolerance = tolerance
        }
    }

    /// What was typed taken apart into the size and what it may be out by:
    /// `1 ± 0.1 mm`, `(1 ± 0.1) mm`, `1 +/- 0.1`, and `1 ±[+0.1, -0.05]`
    /// for one that is out by more one way than the other, the side over
    /// with its `+` and the side under with its `-`, either first. Calcium
    /// reads `±` as a measured value with its uncertainty and carries it
    /// through a calculation; a field keeps the size and the tolerance
    /// apart, as a drawing writes them. A unit written only on the
    /// tolerance is the size's too. Nil `over` when nothing is said of a
    /// tolerance.
    public static func tolerated(_ text: String) throws -> (size: String, over: String?, under: String?) {
        var typed = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "+/-", with: "±")
        typed = typed.replacingOccurrences(of: "\u{2212}", with: "-")
        // Where each character is, how deep in brackets.
        func depths(_ text: String) -> [Int] {
            var depth = 0
            return text.map { c in
                if c == "(" { depth += 1; return depth }
                if c == ")" { depth -= 1 }
                return depth
            }
        }
        func split(_ text: String, at mark: Character) -> [String] {
            let deep = depths(text)
            var parts = [""]
            for (c, depth) in zip(text, deep) {
                if c == mark, depth == 0 { parts.append("") } else { parts[parts.count - 1].append(c) }
            }
            return parts.map { $0.trimmingCharacters(in: .whitespaces) }
        }
        let number = #"^[-+]?(\d+\.?\d*|\.\d+)([eE][-+]?\d+)?"#
        var size = typed, over: String?, under: String?
        let marks = split(typed, at: "±")
        if marks.count > 2 { throw Failure(message: "One ± is enough: write the size, then ± and what it may be out by.") }
        if marks.count == 2 {
            (size, over) = (marks[0], marks[1])
        } else if typed.hasPrefix("("), let close = Self.closing(typed), close != typed.endIndex {
            // `(1 ± 0.1) mm`: the unit after the brackets is both of theirs.
            let inner = String(typed[typed.index(after: typed.startIndex)..<close])
            let rest = typed[typed.index(after: close)...].trimmingCharacters(in: .whitespaces)
            let parts = split(inner, at: "±")
            if parts.count == 2 {
                size = "(\(parts[0])) \(rest)"
                over = parts[1].hasPrefix("[") ? "\(parts[1]) \(rest)" : "(\(parts[1])) \(rest)"
            }
        }
        // `1 ±[+0.1, -0.05]`, and `1 ±[+0.1, -0.05] mm`: a side each, told
        // apart by its sign, and what follows the brackets the unit of both.
        if let sides = over, sides.hasPrefix("[") {
            let uneven = Failure(message: "Out by more one way than the other is a side over and a side under: 1 ±[+0.1, -0.05].")
            guard let close = sides.firstIndex(of: "]") else { throw uneven }
            let rest = sides[sides.index(after: close)...].trimmingCharacters(in: .whitespaces)
            let parts = split(String(sides[sides.index(after: sides.startIndex)..<close]), at: ",")
            guard parts.count == 2, parts.filter({ $0.hasPrefix("-") }).count == 1, !parts.contains("-"), !parts.contains("+"),
                  !parts.contains("")
            else { throw uneven }
            func side(_ text: String) -> String {
                let size = text.drop { "+-".contains($0) }.trimmingCharacters(in: .whitespaces)
                guard !rest.isEmpty else { return size }
                return size.range(of: number + "$", options: .regularExpression) != nil ? "\(size) \(rest)" : "(\(size)) \(rest)"
            }
            let down = parts[0].hasPrefix("-") ? 0 : 1
            (over, under) = (side(parts[1 - down]), side(parts[down]))
        }
        guard let given = over else { return (typed, nil, nil) }
        if size.isEmpty || given.isEmpty { throw Failure(message: "Write the size, then ± and what it may be out by: 1 ± 0.1.") }
        // `1 ± 0.1 mm`: the size takes the unit the tolerance is written in.
        let last = under ?? given
        if size.range(of: number + "$", options: .regularExpression) != nil,
           let figure = last.range(of: number + #"\s*"#, options: .regularExpression) {
            let unit = last[figure.upperBound...].trimmingCharacters(in: .whitespaces)
            if let first = unit.first, !first.isNumber, !"+-*/^(".contains(first) { size += " " + unit }
        }
        return (size, given, under)
    }

    /// Where the bracket that opens `text` closes.
    static func closing(_ text: String) -> String.Index? {
        var depth = 0
        for index in text.indices {
            if text[index] == "(" { depth += 1 }
            if text[index] == ")" {
                depth -= 1
                if depth == 0 { return index }
            }
        }
        return nil
    }

    /// The tolerance from what `tolerated` gave, each side worked out by
    /// `work` in the field's unit: how far, so each at least nothing, and
    /// none at all when both come to nothing.
    public static func tolerance(over: String?, under: String?, _ work: (String) throws -> Double) throws -> SizeTolerance? {
        guard let over else { return nil }
        let up = try work(over)
        let down = try under.map(work) ?? up
        guard up >= 0, down >= 0 else {
            throw Failure(message: "A tolerance says how far the size may be out, each way: write it without a sign, 1 ± 0.1.")
        }
        return up == 0 && down == 0 ? nil : SizeTolerance(upper: up, lower: down)
    }

    /// The number `text` comes to in `unit`, which is the unit as a field
    /// shows it: "mm", "°", "" for a plain number.
    public static func value(of text: String, unit: String = "") throws -> Double {
        let typed = tidied(text)
        var error: UnsafeMutablePointer<CChar>?
        guard let answer = dm_calculate(typed, calciumUnit(unit), &error) else {
            defer { dm_string_free(error) }
            throw Failure(message: error.map { String(cString: $0) } ?? "That does not come to a number.")
        }
        defer { dm_string_free(answer) }
        guard let value = Double(String(cString: answer)), value.isFinite else {
            throw Failure(message: "That does not come to a number.")
        }
        return value
    }

    /// What was typed, as Calcium reads it.
    static func tidied(_ text: String) -> String {
        var typed = text.trimmingCharacters(in: .whitespaces)
        // A decimal comma, where there is nothing a comma could separate.
        if !typed.contains("("), typed.filter({ $0 == "," }).count == 1 {
            typed = typed.replacingOccurrences(of: ",", with: ".")
        }
        return typed
    }

    /// What a field does with `text`: `1+2` is 3 and the field then says 3;
    /// `=1+2` is 3 and the field goes on saying `=1+2`.
    public static func entry(_ text: String, unit: String = "") throws -> Entry {
        let (size, over, under) = try tolerated(text)
        let tolerance = try Self.tolerance(over: over, under: under) { try value(of: $0, unit: unit) }
        let typed = size.trimmingCharacters(in: .whitespaces)
        guard typed.hasPrefix("=") else { return Entry(value: try value(of: typed, unit: unit), tolerance: tolerance) }
        let formula = typed.dropFirst().trimmingCharacters(in: .whitespaces)
        return Entry(value: try value(of: formula, unit: unit), formula: formula, tolerance: tolerance)
    }

    /// What a field for a length does with `text`, where a number that
    /// says no unit is one of `unit`: the length in the model's
    /// millimeters. The size and what it may be out by are each taken for
    /// itself, so that `1 ± 0.1 mm` is one of `unit` give or take a tenth
    /// of a millimeter.
    ///
    /// A calculation is worked out in millimeters wherever it is kept, so
    /// that it comes to the same whatever unit the document is in: a
    /// number in it that says no unit is a millimeter. One typed here that
    /// comes to a plain number is in `unit`, as a number typed alone is,
    /// and is kept with its unit written, so that it means that from here
    /// on: `3 / 4` in an inch document is kept as `(3 / 4) in`. One that
    /// says its units is kept as it is typed. `work` works out a text in
    /// the unit it is given, as `entry(_:unit:)` does, or as a document
    /// does with its values.
    public static func entry(
        _ text: String, length unit: LengthUnit, _ work: (String, String) throws -> Entry = { try entry($0, unit: $1) }
    ) throws -> Entry {
        let (size, over, under) = try tolerated(text)
        func part(_ text: String) throws -> Entry {
            // What comes to a plain number says no unit.
            guard var plain = try? work(text, "") else { return try work(text, "mm") }
            plain.value *= unit.millimeters
            if let written = plain.formula, unit != .millimeter {
                let kept = "(\(written)) \(unit.symbol)"
                guard let again = try? work("=" + kept, "mm"),
                      abs(again.value - plain.value) <= 1e-6 * Swift.max(1, abs(again.value), abs(plain.value))
                else {
                    throw Failure(message: "Give the calculation its unit, as in 2 in + 5 mm.")
                }
                plain.formula = kept
            }
            return plain
        }
        var said = try part(size)
        said.tolerance = try Self.tolerance(over: over, under: under) { try part($0).value }
        return said
    }

    /// Calcium's name for a unit a field shows.
    static func calciumUnit(_ shown: String) -> String {
        switch shown {
        case "°": "deg"
        case "µm", "μm": "um"
        default: shown
        }
    }
}

/// How far over and under its size a part may be made: `upper` over and
/// `lower` under, each a distance and not a signed one, in the size's own
/// unit. What `1 ± 0.1` says of a dimension, and what a drawing writes
/// after its size.
public struct SizeTolerance: Codable, Hashable, Sendable {
    public var upper: Double
    public var lower: Double
    /// Whether it is what the size's calculation comes to, not one written
    /// after the size: `wall = 5 ± 0.1 mm` among the values, and a size of
    /// `2 wall` is out by 0.2 for as long as it follows that. Such a
    /// tolerance is worked out with the size (`resolveValues`), is shown
    /// and drawn as any other, and is neither written in the document nor
    /// offered for typing over; one written after the size takes its place.
    public var follows = false

    public init(upper: Double, lower: Double, follows: Bool = false) {
        self.upper = upper
        self.lower = lower
        self.follows = follows
    }

    /// The same either way: `± 0.1`.
    public init(_ either: Double) { self.init(upper: either, lower: either) }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        upper = try container.decode(Double.self, forKey: .upper)
        lower = try container.decode(Double.self, forKey: .lower)
        follows = try container.decodeIfPresent(Bool.self, forKey: .follows) ?? false
    }

    public var isEven: Bool { abs(upper - lower) <= 1e-12 * max(1, upper) }

    /// Itself where it was written after the size, and nil where it only
    /// follows the size's calculation: what the document keeps, and what a
    /// field offers for typing over.
    public var written: SizeTolerance? { follows ? nil : self }

    /// As it is written after a size, its figures as `figures` writes
    /// them: `± 0.1`, or `±[+0.1, -0.05]`, which a field reads back.
    public func text(_ figures: (Double) -> String) -> String {
        isEven ? "± \(figures(upper))" : "±[+\(figures(upper)), -\(figures(lower))]"
    }

    /// The same said outright, whether or not it follows a calculation:
    /// what a drawing's dimension keeps of it.
    public var stated: SizeTolerance { SizeTolerance(upper: upper, lower: lower) }

    /// The same times `factor`: from one unit to another.
    public func scaled(by factor: Double) -> SizeTolerance {
        SizeTolerance(upper: upper * abs(factor), lower: lower * abs(factor), follows: follows)
    }
}

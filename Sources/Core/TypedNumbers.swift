// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation

/// Numbers as fields show them and take them back.
///
/// A length or an angle is shown to so many decimal places, since what is
/// smaller is nothing to it. A plain number (an equation's constant, a
/// weight, a load) may be of any size: to four places -7.2e-8 is nothing,
/// so one that places would leave too little of is shown by its figures.
public enum TypedNumbers {
    /// A measure, to `places` decimal places at most.
    public static func measure(_ value: Double, places: Int = 4) -> String {
        value.formatted(.number.precision(.fractionLength(0...places)).grouping(.never))
    }

    /// A plain number: to `places` decimal places where that leaves as many
    /// figures of it, and otherwise to eight figures, in powers of ten where
    /// it is very small or very large, as Cadmium writes it: `-7.2065825e-8`.
    public static func plain(_ value: Double, places: Int = 4) -> String {
        guard value.isFinite, value != 0 else { return measure(value, places: places) }
        // Figures from the first that is not nought to the last place.
        let kept = Int(floor(log10(abs(value)))) + 1 + places
        if kept >= places, abs(value) < 1e15 { return measure(value, places: places) }
        return ScriptNumber.exact(Double(String(format: "%.7e", value)) ?? value)
    }

    /// A number in the fewest figures that read back as exactly it.
    public static func exact(_ value: Double) -> String { ScriptNumber.exact(value) }

    /// Whether a number typed is another than the one there was, by more
    /// than arithmetic loses, whatever their size.
    public static func differ(_ one: Double, _ other: Double) -> Bool {
        abs(one - other) > 1e-12 * max(abs(one), abs(other))
    }

    /// Numbers with commas between them.
    public static func list(_ values: [Double], places: Int = 6, isMeasure: Bool = false) -> String {
        values.map { isMeasure ? measure($0, places: places) : plain($0, places: places) }.joined(separator: ", ")
    }

    /// Pairs, one to a line, each number exactly as it is.
    public static func table(_ rows: [SIMD2<Double>]) -> String {
        rows.map { "\(exact($0.x))  \(exact($0.y))" }.joined(separator: "\n")
    }

    /// The pairs typed one to a line, with a space, a comma or a tab
    /// between; nil where a line is anything but two numbers.
    public static func rows(in text: String) -> [SIMD2<Double>]? {
        var rows = [SIMD2<Double>]()
        for line in text.split(whereSeparator: \.isNewline) {
            let words = line.split(whereSeparator: { $0 == " " || $0 == "," || $0 == "\t" })
            if words.isEmpty { continue }
            let numbers = words.compactMap { Double($0) }.filter(\.isFinite)
            guard words.count == 2, numbers.count == 2 else { return nil }
            rows.append(SIMD2(numbers[0], numbers[1]))
        }
        return rows
    }
}

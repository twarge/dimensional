// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import SwiftUI

/// Where a number field's calculations are worked out: the document, whose
/// values they may name, and the feature the field is one of.
struct ValueContext {
    var contents: DocumentContents
    var feature: UUID?
    /// What the document's values come to, when someone has it already.
    var report: ValueReport?

    func entry(_ text: String, unit: String) throws -> Calculator.Entry {
        try contents.entry(text, unit: unit, for: feature)
    }

    /// The names that would finish what is being typed.
    func suggestions(for text: String) -> [DocumentContents.ValueSuggestion] {
        contents.valueSuggestions(for: text, feature: feature, in: report ?? contents.valueReport())
    }
}

/// Offers, under a field a calculation is being typed in, the named values
/// that would finish its last word or words, each with what it comes to;
/// choosing one finishes the name and leaves the rest as typed.
struct ValueSuggestions: ViewModifier {
    var text: String
    /// Whether anyone is typing in the field.
    var isActive: Bool
    @Environment(\.valueContext) private var context

    func body(content: Content) -> some View {
        // The Mac's fields have a list to offer from; an iPad's have not.
        #if os(macOS)
        let offered = isActive ? context?.suggestions(for: text) ?? [] : []
        content.textInputSuggestions {
            ForEach(offered, id: \.name) { value in
                HStack {
                    Text(value.name)
                    Spacer(minLength: 12)
                    Text(value.value).foregroundStyle(.secondary)
                }
                .textInputCompletion(value.completed)
            }
        }
        #else
        content
        #endif
    }
}

extension EnvironmentValues {
    /// Set over the fields of a document's features; without it a field
    /// works out arithmetic and units and knows no names.
    @Entry var valueContext: ValueContext?
    /// The document's unit, set over its window: what a length is shown
    /// and typed in (`DocumentContents.lengthUnit`).
    @Entry var lengthUnit = LengthUnit.millimeter
}

/// The unit beside a field or a number: a model's length, "mm", in the
/// document's unit, and any other as it is.
struct UnitText: View {
    var unit: String
    @Environment(\.lengthUnit) private var lengthUnit

    init(_ unit: String) { self.unit = unit }

    var body: some View { Text(NumberField.shown(unit, in: lengthUnit)) }
}

extension LengthUnit {
    /// A length of the model, in millimeters, as a label says it: "12.5 in".
    func said(_ millimeters: Double, places: Int? = nil) -> String {
        Self.number(length(millimeters), digits: places ?? digits) + " " + symbol
    }
}

/// A field for a number that takes a calculation as well: `25.4/2`,
/// `sqrt(2)*10`, `2 in + 1 mm`, and, among a document's features, the
/// document's named values: `peg diameter / 2` (see `Calculator` and
/// Values.swift).
///
/// What is typed is worked out on Return or on leaving the field, and the
/// field then shows the number. Typed after an `=`, or naming a value, the
/// calculation is kept instead. Something that does not come to a number
/// stays as typed, in red, with the reason in the tooltip, and nothing
/// changes.
///
/// A field whose number follows its calculation (`follows`) shows the number
/// it has come to, tinted, and the calculation while it is being typed in:
/// the fields are narrow and a name is not. One that only keeps its
/// calculation goes on showing it for as long as it still comes to the
/// number.
struct NumberField: View {
    var title: String
    var value: Double?
    /// The unit of the number: a bare number is in it, and one typed with
    /// a unit is converted to it. Empty for a plain number. A length of
    /// the model is "mm", as the model keeps it, and is shown and typed in
    /// the document's unit (`lengthUnit`), its calculations kept as
    /// `Calculator.entry(_:length:)` keeps them.
    var unit = "mm"
    /// The calculation kept behind the value, if one is.
    var formula: String?
    var places = 4
    /// Whether clearing the field means no value at all.
    var allowsEmpty = false
    /// Whether the number is worked out again from its calculation whenever
    /// the document changes.
    var follows = false
    /// Why the number is not what its calculation comes to, when it is not.
    var trouble: String?
    /// What the number may be out by, for a field that keeps that:
    /// written after the number, `10 ± 0.1`, and typed there.
    var tolerance: SizeTolerance?
    /// Called, for a field that keeps a tolerance, with what was typed
    /// after the number, or nil for none, just before `commit`. A field
    /// without it takes no tolerance.
    var commitTolerance: ((SizeTolerance?) -> Void)?
    /// Called with the new value and the calculation to keep, if any.
    var commit: (Double?, String?) -> Void

    @State private var text = ""
    @State private var problem: String?
    /// What the field said when it last handed a value on: Return and
    /// leaving the field both ask, and the second is not a second change.
    @State private var settled: String?
    @FocusState private var isFocused: Bool
    @Environment(\.valueContext) private var context
    @Environment(\.lengthUnit) private var lengthUnit

    /// Whether it is a length of the model.
    private var isLength: Bool { unit == "mm" }
    /// Whether it is a length or an angle, shown to so many places. Any
    /// other number may be of any size (`TypedNumbers`).
    private var isMeasure: Bool { isLength || unit == "°" || unit == "deg" }
    /// Millimeters in one of what it shows.
    private var scale: Double { isLength ? lengthUnit.millimeters : 1 }

    /// The unit a field of `unit` is shown in, in a document of `length`.
    static func shown(_ unit: String, in length: LengthUnit) -> String { unit == "mm" ? length.symbol : unit }

    /// A number it keeps, as it shows it.
    private func figure(_ value: Double) -> String {
        isMeasure ? Self.format(value / scale, places: places) : TypedNumbers.plain(value, places: places)
    }

    var body: some View {
        TextField(title, text: $text)
            .numberEntry()
            .focused($isFocused)
            .modifier(ValueSuggestions(text: text, isActive: isFocused))
            .foregroundStyle(problem != nil || trouble != nil ? Color.red : followed != nil ? Color.accentColor : Color.primary)
            .help(help)
            .onSubmit { apply() }
            .onChange(of: isFocused) { _, focused in
                if focused {
                    // The calculation, to be changed.
                    if let followed, text == shown { text = "=" + followed }
                } else {
                    apply()
                    if problem == nil { text = shown }
                }
            }
            .onChange(of: shown, initial: true) { _, shown in
                text = isFocused ? typing : shown
                problem = nil
                settled = nil
            }
    }

    /// The calculation the number follows.
    private var followed: String? { follows ? formula : nil }

    /// A kept calculation, while it still comes to the value: a value
    /// changed some other way — dragged, say — has left it behind.
    private var liveFormula: String? {
        guard !follows, let formula, let value, let worked = Self.worked(formula, unit: unit),
              abs(worked - value) <= 1e-9 * max(isMeasure ? 1 : abs(worked), abs(value))
        else { return nil }
        return formula
    }

    /// What the field says while nobody is typing in it.
    private var shown: String { number + toleranceText(tolerance) }

    /// The number, or the calculation it keeps.
    private var number: String {
        if let liveFormula { return "=" + liveFormula }
        return value.map(figure) ?? ""
    }

    /// What it says to someone about to type: with the tolerance written
    /// after the number, and without one that only follows the number's
    /// calculation, which is not theirs to type over.
    private var typing: String { (followed.map { "=" + $0 } ?? number) + toleranceText(tolerance?.written) }

    /// A tolerance as it is written after the number, for a field that
    /// keeps one.
    private func toleranceText(_ tolerance: SizeTolerance?) -> String {
        guard commitTolerance != nil, let tolerance else { return "" }
        return " " + tolerance.text(figure)
    }

    private var help: String {
        if let problem { return problem }
        if let followed {
            return "= \(followed)" + (trouble.map { "\n\($0)" } ?? "")
        }
        if liveFormula != nil, let value { return "= \(figure(value)) \(Self.shown(unit, in: lengthUnit))" }
        let tolerated = commitTolerance == nil ? "" : " After it, ± what it may be out by: 10 ± 0.1."
        return context == nil
            ? "A number or a calculation. Begin with = to keep the calculation." + tolerated
            : "A number, a calculation, or a named value." + tolerated
    }

    private func apply() {
        let typed = text.trimmingCharacters(in: .whitespaces)
        guard typed != shown, typed != typing, typed != settled else {
            problem = nil
            return
        }
        if typed.isEmpty {
            if allowsEmpty { commit(nil, nil) } else { text = shown }
            problem = nil
            return
        }
        do {
            let entry = isLength
                ? try context?.contents.entry(typed, length: lengthUnit, for: context?.feature) ?? Calculator.entry(typed, length: lengthUnit)
                : try context?.entry(typed, unit: unit) ?? Calculator.entry(typed, unit: unit)
            if entry.tolerance != nil, commitTolerance == nil {
                problem = "This number keeps no tolerance: it is not a size the part is made to."
                return
            }
            problem = nil
            if follows {
                text = isFocused ? entry.formula.map { "=" + $0 } ?? figure(entry.value) : figure(entry.value)
            } else {
                text = entry.formula.map { "=" + $0 } ?? figure(entry.value)
            }
            text += toleranceText(entry.tolerance)
            settled = text
            commitTolerance?(entry.tolerance)
            commit(entry.value, entry.formula)
        } catch {
            problem = error.localizedDescription
        }
    }

    static func format(_ value: Double, places: Int = 4) -> String {
        TypedNumbers.measure(value, places: places)
    }

    /// What kept calculations come to, so that showing a field does not
    /// work its calculation out again each time the view is drawn.
    @MainActor private static var known: [String: Double?] = [:]

    @MainActor private static func worked(_ formula: String, unit: String) -> Double? {
        let key = unit + "\u{1}" + formula
        if let found = known[key] { return found }
        let value = try? Calculator.value(of: formula, unit: unit)
        known[key] = value
        return value
    }
}

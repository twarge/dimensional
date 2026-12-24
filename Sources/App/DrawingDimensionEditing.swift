// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import SwiftUI

// Typing over a size on a drawing's sheet, to change the model.
//
// A double-click on a dimension's figures opens a field where they are,
// and so does the Size row of the inspector while the dimension is picked.
// What is typed goes to the number of the history the size gives
// (`DocumentContents.drive`), as one step that Undo takes back: the sketch
// or the feature changes, the model is built again, and the drawing, which
// was never touched, says the new size.
//
// A size no one number gives is not opened: why is said over the sheet,
// and in the inspector under what it says. A value the number cannot take
// leaves the field open with the reason; one the model cannot be built
// with is taken back once the build has said so.

/// A size on a drawing's sheet opened for typing over.
struct DrawingEdit: Hashable {
    /// What Undo calls a size typed over.
    static let action = "Change Size from Drawing"

    var dimension: UUID
    var part: DimensionFigure.Part
}

/// A size typed over on a sheet that the sheet does not say yet.
struct DrawingTyped: Equatable {
    var dimension: UUID
    var part: DimensionFigure.Part
    /// What was typed, as the sheet will say it.
    var text: String
    /// The feature whose number it is.
    var feature: UUID?
    /// What did not build before it was typed, which is not its doing.
    var failing: Set<UUID>
}

extension DocumentSession {
    /// Opens a size of `dimension`, as `drawing` shows it, for typing over:
    /// `part` of the sizes it says, or its first. Where no number of the
    /// history gives that size, says why over the sheet and opens nothing.
    func beginDrawingEdit(
        _ dimension: Drawing.Dimension, part: DimensionFigure.Part = .size, on drawing: Drawing, in contents: DocumentContents
    ) {
        drawingDimension = dimension.id
        drawingEdit = nil
        let figures = contents.figures(of: dimension, on: drawing, in: drawingGeometry)
        guard let figure = figures.first(where: { $0.part == part }) ?? figures.first else {
            drawingNotice = "It has nothing left to measure."
            return
        }
        guard figure.drives else {
            drawingNotice = figure.reason
            return
        }
        drawingNotice = nil
        drawingEdit = DrawingEdit(dimension: dimension.id, part: figure.part)
    }

    /// Types `text` over `figure` of a dimension of `drawing`, as one step
    /// that Undo takes back. Gives why not, where the number cannot take
    /// it, and then nothing has changed.
    @discardableResult
    func typeOver(_ figure: DimensionFigure, of dimension: UUID, with text: String, on drawing: Drawing) -> String? {
        var refusal: String?
        var said: String?
        commit?(DrawingEdit.action) { contents in
            let before = figure.number.flatMap { contents.number(at: $0.place) }
            do {
                try contents.drive(figure, typing: text, in: drawing.figures)
            } catch {
                refusal = error.localizedDescription
                return
            }
            // What the sheet will say, once it is drawn again.
            if let number = figure.number, let now = contents.number(at: number.place), now != before {
                var after = figure
                after.value = number.factor * now + number.offset
                said = after.isAngle ? drawing.figures.angle(after.value) + "°" : drawing.figures.length(after.value)
            }
        }
        if let refusal { return refusal }
        drawingEdit = nil
        drawingNotice = nil
        guard let said else { return nil }
        let typed = DrawingTyped(
            dimension: dimension, part: figure.part, text: said, feature: figure.feature,
            failing: Set(evaluation.states.filter { $0.value.error != nil }.keys)
        )
        drawingTyped = typed
        // Where nothing is built or drawn again for it, it is not left up.
        Task {
            try? await Task.sleep(for: .seconds(1))
            if drawingTyped == typed, !isBuilding, !isProjecting { drawingTyped = nil }
        }
        return nil
    }

    /// Sets what the size `figure` of a dimension gives may be out by, in
    /// millimeters or degrees, or that the model says nothing of it: as
    /// one step that Undo takes back. It is the model's, written there
    /// after the number that gives the size, and every drawing that says
    /// the size shows it. Gives why not, where the size gives no number
    /// that can be set, and then nothing has changed.
    @discardableResult
    func setTolerance(_ tolerance: SizeTolerance?, of figure: DimensionFigure) -> String? {
        var refusal: String?
        commit?("Change Tolerance") { contents in
            do {
                try contents.drive(figure, to: figure.value, tolerance: tolerance)
            } catch {
                refusal = error.localizedDescription
            }
        }
        return refusal
    }

    /// After a build: a size typed over on the sheet that the model could
    /// not be built with is taken back, and why is said over the sheet. A
    /// sheet is not left with its part gone from it.
    func settleDrawingEdit(after result: Evaluation) {
        guard let typed = drawingTyped else { return }
        let broken = result.states.filter { $0.value.error != nil && !typed.failing.contains($0.key) }
        guard !broken.isEmpty else { return }
        let why = typed.feature.flatMap { broken[$0]?.error } ?? broken.values.compactMap(\.error).sorted().first ?? ""
        drawingTyped = nil
        let tookBack = takeBackDrawingEdit?() == true
        drawingNotice = "The model could not be built with \(typed.text)\(tookBack ? ", which is taken back" : ""). \(why)"
    }
}

/// The field a size on a sheet turns into when it is double-clicked: it
/// stands where the figures were, takes the keyboard, and on Return hands
/// what was typed to `submit`, which gives back why it will not do, if it
/// will not; the field then stays open and says so. Escape, a press
/// elsewhere on the sheet, or the keyboard going elsewhere leaves the size
/// alone.
struct SheetValueField: View {
    /// What the field says when it opens.
    var initial: String
    /// The marks a size is written with, which are not part of it.
    var marks = " ⌀R°S×"
    var submit: (String) -> String?
    var cancel: () -> Void

    @State private var text = ""
    @State private var problem: String?
    @State private var isDone = false
    @FocusState private var isFocused: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        TextField("", text: $text)
            .numberEntry()
            .textFieldStyle(.plain)
            .font(.system(size: 12, weight: .medium, design: .monospaced))
            .multilineTextAlignment(.center)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .frame(width: max(84, CGFloat(text.count) * 7.5 + 20))
            .background(CanvasPalette(scheme).sketchField, in: RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(problem == nil ? Color.accentColor : .red, lineWidth: 1.5))
            .foregroundStyle(CanvasPalette(scheme).ink)
            .focused($isFocused)
            .modifier(ValueSuggestions(text: text, isActive: isFocused))
            .help(problem ?? "A number, or a calculation, and after it ± what it may be out by: 10 ± 0.1. It changes the model.")
            .onSubmit {
                guard !isDone else { return }
                let typed = text.trimmingCharacters(in: CharacterSet(charactersIn: marks))
                if let refusal = submit(typed) {
                    problem = refusal
                    isFocused = true
                } else {
                    isDone = true
                }
            }
            #if os(macOS)
            .onExitCommand { giveUp() }
            #endif
            .onChange(of: isFocused) { _, focused in
                // Return ends the editing too, and its submit may come
                // after: leaving gives up only once that has had its turn.
                if !focused { Task { @MainActor in if !isFocused { giveUp() } } }
            }
            .accessibilityLabel("Size")
            // What is wrong with what was typed, under the field, which
            // stays where the figures were.
            .overlay(alignment: .top) {
                if let problem {
                    Text(problem)
                        .font(.caption)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
                        .frame(width: 280)
                        .offset(y: 30)
                        .accessibilityLabel("Why not: \(problem)")
                }
            }
            .onAppear {
                text = initial
                isFocused = true
                // It opens as the press that asked for it goes down, and
                // the keyboard is asked for again once that has settled.
                Task { @MainActor in if !isDone { isFocused = true } }
            }
    }

    private func giveUp() {
        guard !isDone else { return }
        isDone = true
        cancel()
    }
}

/// What a picked dimension says in the inspector, size by size: a field
/// for each that a number of the history gives, which changes the model,
/// and for each that none does why not.
struct DimensionFigureRows: View {
    var dimension: Drawing.Dimension
    var drawing: Drawing
    var contents: DocumentContents
    var session: DocumentSession

    var body: some View {
        let figures = contents.figures(of: dimension, on: drawing, in: session.drawingGeometry)
        ForEach(figures, id: \.part) { figure in
            if figure.drives {
                FigureField(figure: figure, dimension: dimension.id, drawing: drawing, session: session)
                    .environment(\.valueContext, ValueContext(contents: contents, feature: figure.feature, report: session.values))
                // What the sheet writes after the size is what the size
                // itself may be out by.
                if figure.part == .size { FigureTolerance(figure: figure, drawing: drawing, session: session) }
            } else {
                if figures.count > 1 {
                    LabeledContent(figure.part.title, value: figure.isAngle
                        ? drawing.figures.angle(figure.value) + "°" : drawing.figures.length(figure.value))
                }
                if let reason = figure.reason {
                    Text(reason)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

/// What a size of a dimension may be out by, in the inspector under the
/// size: the model's, as the size is, and set in the model from here. It
/// is what is written there after the number that gives the size,
/// `60 ± 0.1`; a drawing keeps none of its own.
private struct FigureTolerance: View {
    var figure: DimensionFigure
    var drawing: Drawing
    var session: DocumentSession

    @State private var problem: String?

    var body: some View {
        let scale = drawing.figures.scale(of: figure)
        if let tolerance = figure.tolerance, tolerance.follows {
            // What its named value may be out by, and not written here.
            LabeledContent("Tolerance", value: tolerance.scaled(by: 1 / scale).text(Drawing.Figures.whole))
            Text("It follows \(figure.valueName ?? "the size's calculation"). Change it in the document's values.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            Toggle("Tolerance", isOn: Binding(
                get: { figure.tolerance != nil },
                set: { isOn in
                    // A tenth of a millimeter, five thousandths of an inch,
                    // or half a degree.
                    let usual = figure.isAngle ? 0.5 : drawing.units.isImperial ? 0.127 : 0.1
                    set(isOn ? SizeTolerance(usual) : nil)
                }
            ))
            .help("What the size may be out by. It is the model's: written there after the size, as 60 ± 0.1, and shown on every drawing that says the size.")
            if let tolerance = figure.tolerance {
                part("Over", tolerance.upper / scale) { value in
                    // While the two are alike they move together, as ±.
                    set(SizeTolerance(upper: value * scale, lower: tolerance.isEven ? value * scale : tolerance.lower))
                }
                part("Under", tolerance.lower / scale) { value in
                    set(SizeTolerance(upper: tolerance.upper, lower: value * scale))
                }
            }
            if let problem {
                Text(problem)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func set(_ tolerance: SizeTolerance?) {
        problem = session.setTolerance(tolerance, of: figure)
    }

    /// A limit of the tolerance, typed in the unit the sheet says the
    /// size in.
    private func part(_ title: String, _ value: Double, set: @escaping (Double) -> Void) -> some View {
        LabeledContent(title) {
            HStack(spacing: 4) {
                TextField(title, value: Binding(get: { value }, set: { set(max(0, $0)) }),
                          format: .number.precision(.fractionLength(0...6)))
                    .monospaced()
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                Text(drawing.figures.unit(of: figure)).foregroundStyle(.secondary)
            }
        }
    }
}

/// One size of a dimension, in the inspector, typed over to change the
/// model: Return sets it, and what will not do is said under it.
private struct FigureField: View {
    var figure: DimensionFigure
    var dimension: UUID
    var drawing: Drawing
    var session: DocumentSession

    @State private var text = ""
    @State private var problem: String?
    @FocusState private var isFocused: Bool

    private var initial: String { drawing.figures.entryText(of: figure) }

    var body: some View {
        LabeledContent(figure.part.title) {
            HStack(spacing: 4) {
                TextField(figure.part.title, text: $text)
                    .monospaced()
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                    .focused($isFocused)
                    .modifier(ValueSuggestions(text: text, isActive: isFocused))
                    .onSubmit {
                        let typed = text.trimmingCharacters(in: CharacterSet(charactersIn: " ⌀R°S×"))
                        problem = session.typeOver(figure, of: dimension, with: typed, on: drawing)
                    }
                Text(drawing.figures.unit(of: figure)).foregroundStyle(.secondary)
            }
        }
        .help("Typed over, it changes the model: \(caption) What it may be out by can be typed after it, as 60 ± 0.1.")
        .onAppear { text = initial }
        .onChange(of: initial) { _, new in
            text = new
            problem = nil
        }
        .onChange(of: isFocused) { _, focused in
            // Left without Return, it is as it was.
            if !focused, problem == nil { text = initial }
        }
        Text(problem ?? caption)
            .font(.caption)
            .foregroundStyle(problem == nil ? Color.secondary : Color.red)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// What typing over it changes.
    private var caption: String {
        if let name = figure.valueName { return "Sets \(name), in the document's values." }
        return "Sets it in \(figure.label ?? "the model")."
    }
}

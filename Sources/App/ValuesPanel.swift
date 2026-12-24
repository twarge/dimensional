// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import SwiftUI

/// The document's named values: the text, as it is written and kept, and
/// what each line comes to and what is worked out from it. In the
/// inspector, where picking a Values row in the list puts them, the two
/// are tabs, Calcium and Values; in a panel (the scenarios' pictures) they
/// are side by side.
///
/// The text is Calcium's: `peg diameter = 5 mm`, a line to a value, with
/// whatever is written around them, and after each `=>` its answer, written
/// in as it is typed, as Calcium writes it. It goes into the document,
/// answers and all, a moment after the typing stops, as one step that Undo
/// takes back, and the model follows.
struct ValuesPanel: View {
    /// Whose values these are: the document's, or a part's own, which
    /// what is in the part sees first.
    var scope = ValueScope.document
    /// The text as the document has it.
    var text: String
    var report: ValueReport
    var contents: DocumentContents
    var commit: (String) -> Void
    /// Turns to another scope's values.
    var pick: (ValueScope) -> Void = { _ in }
    /// Gives a value another name everywhere it is used; says why not,
    /// when it cannot.
    var rename: (String, String) -> String? = { _, _ in nil }
    /// What this scope's text comes to as it is being typed, before the
    /// document has it: the answers written in after each `=>`.
    var typed: (String) -> ValueReport.Scope? = { _ in nil }
    var select: (UUID) -> Void
    var close: () -> Void
    /// In the inspector: the text and what it comes to are tabs, and the
    /// panel fills the inspector's height.
    var isInspector = false

    /// The inspector's tabs: the text, or what it comes to.
    enum Tab: String {
        case calcium, values
    }

    /// The text as it is being typed.
    @State private var draft = ""
    /// What the document was last given, or gave: a change to its text that
    /// is neither is someone else's — Undo's — and is taken.
    @State private var handed = ""
    @State private var waiting: Task<Void, Never>?
    @AppStorage("valuesPanelHeight") private var height = 200.0
    @State private var heightAtPress: Double?
    /// The value being renamed from its row in the results.
    @State private var renaming: String?
    @AppStorage("valuesInspectorTab") private var tab = Tab.calcium

    private var told: ValueReport.Scope { report.scopes[scope] ?? ValueReport.Scope() }

    var body: some View {
        Group {
            if isInspector {
                VStack(spacing: 0) {
                    inspectorHeader
                    Divider()
                    // Both kept, the one not shown hidden: the editor
                    // keeps its place and what is being typed.
                    ZStack {
                        editor.opacity(tab == .calcium ? 1 : 0)
                            .allowsHitTesting(tab == .calcium)
                        if tab == .values { results }
                    }
                }
            } else {
                VStack(spacing: 0) {
                    handle
                    HStack(spacing: 0) {
                        editor
                        Divider()
                        results
                            .frame(minWidth: 220, idealWidth: 300, maxWidth: 360)
                    }
                }
                .frame(height: height)
                .background(.background)
            }
        }
        // In the inspector on the Mac the column's glass is the backing, as
        // it is for the forms there, and the canvas shows through it.
        #if !os(macOS)
        .background(isInspector ? AnyShapeStyle(.background) : AnyShapeStyle(.clear))
        #endif
        .onAppear {
            draft = text
            handed = text
        }
        .onChange(of: text) { _, new in
            guard new != handed else { return }
            waiting?.cancel()
            draft = new
            handed = new
        }
        .onChange(of: draft) { _, new in
            guard new != handed else { return }
            waiting?.cancel()
            waiting = Task {
                try? await Task.sleep(for: .milliseconds(350))
                guard !Task.isCancelled else { return }
                hand()
            }
        }
        .onDisappear { hand() }
    }

    /// Gives a value another name, in what has been typed: says why not,
    /// when it cannot.
    private func renamed(_ name: String, to new: String) -> String? {
        // What has been typed first: the name is changed in that.
        hand()
        return rename(name, new)
    }

    /// Gives the document what has been typed.
    private func hand() {
        waiting?.cancel()
        guard draft != handed else { return }
        handed = draft
        commit(draft)
    }

    /// The bar the panel is sized by, with its name and a way to put it away.
    private var handle: some View {
        HStack(spacing: 8) {
            Label("Values", systemImage: "function").font(.callout.weight(.medium))
            scopePicker
            if scope == .document {
                // The values are written as Calcium writes them; its page
                // says how.
                HStack(spacing: 4) {
                    Text("Calcium format.").foregroundStyle(.secondary)
                    Link("Learn more", destination: URL(string: "https://twarge.com/calcium/")!)
                }
                .font(.caption).lineLimit(1)
                .help("A name, =, and what it is, one to a line. Use the names in any number field.")
            } else {
                Text("Variables set here take priority over surrounding context.")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Button("Close", systemImage: "xmark") { close() }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("Put the values away")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
        .contentShape(Rectangle())
        .gesture(DragGesture(coordinateSpace: .global).onChanged { drag in
            let start = heightAtPress ?? height
            heightAtPress = start
            height = min(max(start - drag.translation.height, 120), 600)
        }.onEnded { _ in heightAtPress = nil })
    }

    /// The inspector's head: whose values these are, the tabs, and how
    /// they are written.
    private var inspectorHeader: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Label("Values", systemImage: "function").font(.headline)
                Spacer(minLength: 4)
                scopePicker
            }
            Picker("Show", selection: $tab) {
                Text("Calcium").tag(Tab.calcium)
                Text("Values").tag(Tab.values)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: .infinity)
            .help("The values as they are written, in Calcium, or what each comes to and what uses it")
            if scope == .document {
                HStack(spacing: 4) {
                    Text("Calcium format.").foregroundStyle(.secondary)
                    Link("Learn more", destination: URL(string: "https://twarge.com/calcium/")!)
                }
                .font(.caption).lineLimit(1)
                .help("A name, =, and what it is, one to a line. Use the names in any number field.")
            } else {
                Text("Variables set here take priority over surrounding context.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    /// Whose values: the document's, or one of its parts' or bodies'. A
    /// body with none yet is offered only while it is the one up, as Add
    /// Calculations puts it up: bodies are many.
    @ViewBuilder private var scopePicker: some View {
        let scopes = contents.valueScopeTitles.filter { item in
            guard case .body = item.scope else { return true }
            return item.scope == scope || !contents.values(in: item.scope).isEmpty
        }
        if scopes.count > 1 {
            Picker("Of", selection: Binding(get: { scope }, set: { pick($0) })) {
                ForEach(scopes, id: \.scope) { item in
                    Text(item.title + (report.scopes[item.scope]?.names.isEmpty == false || item.scope == .document ? "" : " (none)"))
                        .tag(item.scope)
                }
            }
            .labelsHidden()
            .fixedSize()
            .help("The document's values, or a part's or a body's own, which what is in it sees first")
        }
    }

    private var editor: some View {
        ValuesEditor(
            text: $draft, typed: typed, told: report.scopes[scope],
            rename: renamed,
            isValue: { name in told.names.contains { $0.name == name } || told.inherited.contains { $0.name == name } }
        )
            .overlay(alignment: .topLeading) {
                if draft.isEmpty {
                    Text("peg diameter = 5 mm\nclearance = 0.1 mm\nhole diameter = peg diameter + 2 clearance")
                        .font(.system(size: 13, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 8)
                        .allowsHitTesting(false)
                }
            }
            .frame(minWidth: isInspector ? 0 : 260, maxWidth: .infinity, maxHeight: .infinity)
    }

    /// One line of the results: a value and what it comes to, or something
    /// wrong with a line.
    private struct Row: Identifiable {
        var id: String
        var line: Int
        var name: String?
        var text: String
        var isProblem = false
        var users: [ValueReport.Place] = []
    }

    private var rows: [Row] {
        var rows = [Row]()
        let told = told
        for name in told.names {
            let warning = name.error ?? (name.shadows == "unit"
                ? "This was a unit or a constant of Calcium's, and is this value from here on." : nil)
            let value = name.shadows == "outer" ? name.value + ", in place of the one around this part"
                : name.shadows == "measured" ? name.value + ", in place of what the model measures" : name.value
            rows.append(Row(
                id: "n" + name.name, line: name.line, name: name.name, text: warning ?? value,
                isProblem: warning != nil, users: report.users(of: name.name, in: scope)
            ))
        }
        #if !os(macOS)
        // On the Mac the answers are written in after their arrows.
        let named = Set(told.names.map(\.line))
        for answer in told.answers where !named.contains(answer.line) {
            rows.append(Row(id: "a\(answer.line)", line: answer.line, text: answer.text, isProblem: answer.error))
        }
        #endif
        for (index, problem) in told.problems.enumerated() {
            rows.append(Row(id: "p\(index)", line: problem.line, text: problem.message, isProblem: true))
        }
        return rows.sorted { ($0.line, $0.id) < ($1.line, $1.id) }
    }

    /// The numbers that do not follow their calculations, with why.
    private var troubled: [(place: ValueReport.Place, formula: ValueReport.Formula)] {
        report.formulas.filter { $0.value.error != nil && $0.value.scope == scope }.map { ($0.key, $0.value) }
            .sorted { title($0.place) < title($1.place) }
    }

    private var results: some View {
        List {
            let rows = rows
            if rows.isEmpty, troubled.isEmpty {
                Text("What each value comes to is shown here.").foregroundStyle(.secondary)
            }
            ForEach(rows) { row in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("\(row.line + 1)").font(.caption.monospacedDigit()).foregroundStyle(.tertiary)
                        .frame(width: 22, alignment: .trailing)
                    VStack(alignment: .leading, spacing: 1) {
                        if let name = row.name {
                            Text(name).font(.callout.monospaced())
                                .popover(isPresented: Binding(
                                    get: { renaming == name },
                                    set: { if !$0, renaming == name { renaming = nil } }
                                ), arrowEdge: .top) {
                                    RenamePopover(name: name, rename: { renamed(name, to: $0) }, close: { renaming = nil })
                                }
                        }
                        Text(row.text).font(row.name == nil ? .callout : .caption)
                            .foregroundStyle(row.isProblem ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                    }
                    Spacer(minLength: 4)
                    if let name = row.name {
                        Menu("Rename", systemImage: "ellipsis") {
                            Button("Rename…") { renaming = name }
                        }
                        .labelStyle(.iconOnly)
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .help("Rename it everywhere it is used")
                    }
                    if !row.users.isEmpty {
                        Menu("\(row.users.count)") {
                            ForEach(row.users.sorted { title($0) < title($1) }, id: \.self) { place in
                                Button(title(place)) { select(place.feature) }
                            }
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                        .help("What is worked out from it")
                    }
                }
            }
            if !told.inherited.isEmpty {
                // What it has from the scopes around it, as each comes
                // out here.
                Section("From Around It") {
                    ForEach(told.inherited, id: \.name) { value in
                        HStack(alignment: .firstTextBaseline) {
                            Text(value.name).font(.callout.monospaced())
                            Spacer(minLength: 4)
                            Text(value.value).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            // What the model measures of itself, `volume of Peg`, is read
            // in the text and on a drawing and not listed here: there are
            // several of each body and part, and they crowd out the values.
            if !troubled.isEmpty {
                Section("Not Following") {
                    ForEach(troubled, id: \.place) { item in
                        Button { select(item.place.feature) } label: {
                            VStack(alignment: .leading, spacing: 1) {
                                Text("\(title(item.place)) = \(item.formula.text)").font(.callout)
                                Text(item.formula.error ?? "").font(.caption).foregroundStyle(.red)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .listStyle(.plain)
        #if os(macOS)
        // On what is behind the panel: the inspector's glass, or the
        // background the panel under the canvas gives itself.
        .scrollContentBackground(.hidden)
        #endif
    }

    /// What a number is called: the feature it is one of, and which.
    private func title(_ place: ValueReport.Place) -> String {
        let feature = contents.feature(place.feature)
        let label = feature?.label ?? "Missing"
        switch place {
        case let .number(_, key):
            // `bottomRadius` as "bottom radius".
            let words = key.reduce(into: "") { text, letter in
                if letter.isUppercase { text += " " }
                text += letter.lowercased()
            }
            return "\(label) ▸ \(words)"
        case let .dimension(_, constraint):
            guard case let .sketch(sketch)? = feature?.kind, sketch.constraints.indices.contains(constraint) else {
                return label
            }
            return "\(label) ▸ \(sketch.constraints[constraint].title)"
        }
    }
}

/// The text of the values: monospaced, and typed as it is, with none of the
/// system's improvements — a curled quote or a dash made of two hyphens is a
/// different calculation.
///
/// A line that ends in `=>` has its answer written in after the arrow as it
/// is typed, as Calcium's own editor writes it: type `a + b =>` and ` 5`
/// appears after the caret, which stays where it was, so Return goes on to
/// the next line. The answers are the panel's and not the document's: what
/// the document is handed is the text with them taken out, so that an answer
/// changing — the model built again, a value of the document's changed under
/// a part's — is not an edit, and Undo steps over nothing but typing. The
/// splicing is a port of Calcium's (apps/Calcium/Sources/EditorView.swift).
#if os(macOS)
private struct ValuesEditor: NSViewRepresentable {
    /// The text, answers and all: what the document has, or is handed.
    @Binding var text: String
    /// What the text comes to where it is written.
    var typed: (String) -> ValueReport.Scope?
    /// What the document's text came to when the model was last built: when
    /// it changes, what the model measures may have, and the answers are
    /// written in again.
    var told: ValueReport.Scope?
    /// Gives a value another name everywhere it is used; says why not,
    /// when it cannot.
    var rename: (String, String) -> String? = { _, _ in nil }
    /// Whether a name is one of the values here: defined, or seen from
    /// around.
    var isValue: (String) -> Bool = { _ in false }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        guard let view = scroll.documentView as? NSTextView else { return scroll }
        // TextKit 1, as Calcium's editor has it: its viewport layout trips
        // over characters spliced in behind the view's back.
        _ = view.layoutManager
        view.delegate = context.coordinator
        view.font = Coordinator.font
        view.isRichText = false
        view.allowsUndo = true
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.isAutomaticTextCompletionEnabled = false
        view.isContinuousSpellCheckingEnabled = false
        view.isGrammarCheckingEnabled = false
        view.smartInsertDeleteEnabled = false
        view.textContainerInset = NSSize(width: 4, height: 8)
        view.drawsBackground = false
        scroll.drawsBackground = false
        view.string = text
        context.coordinator.known = text
        context.coordinator.refresh(view)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let view = scroll.documentView as? NSTextView else { return }
        if text == context.coordinator.known {
            // The model built again: what it measures is answered anew, in
            // the view only. The document has the new answers when next it
            // is handed the text, or when it is saved.
            if told != context.coordinator.told {
                context.coordinator.told = told
                if !view.hasMarkedText() { context.coordinator.refresh(view) }
            }
            return
        }
        // Someone else's text — Undo's, a renaming's — shown, and answered.
        let selection = view.selectedRanges
        context.coordinator.known = text
        view.string = text
        view.selectedRanges = selection.filter { $0.rangeValue.upperBound <= (text as NSString).length }
        context.coordinator.refresh(view)
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: ValuesEditor
        /// The typing's own Undo. The window's is the document's, which
        /// takes back whole edits of the model; shared, the two interleave
        /// and neither takes back what was expected.
        private let undo = UndoManager()
        /// The text that the view last was given or handed on.
        var known = ""
        /// The document's report the answers were last written in for.
        var told: ValueReport.Scope?
        /// While answers are being written in: not the author's edit.
        private var isSplicing = false
        /// The answer last written on each line, so that a `=>` deleted
        /// takes its answer with it.
        private var lastAnswerByLine: [Int: String] = [:]
        /// Where the answers are now, for their color.
        private var regions: [(range: NSRange, isError: Bool)] = []
        /// An answering put off: while Undo replays, or a character is
        /// being composed.
        private var waiting: Task<Void, Never>?

        static let font = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)

        init(_ parent: ValuesEditor) { self.parent = parent }

        func undoManager(for view: NSTextView) -> UndoManager? { undo }

        func textDidChange(_ notification: Notification) {
            guard !isSplicing, let view = notification.object as? NSTextView else { return }
            waiting?.cancel()
            // An answer written in now would move what Undo recorded, or
            // break into a composition: the text is handed on as it is and
            // answered a moment later.
            if undo.isUndoing || undo.isRedoing || view.hasMarkedText() {
                hand(view)
                waiting = Task { [weak self, weak view] in
                    try? await Task.sleep(for: .milliseconds(120))
                    guard !Task.isCancelled, let self, let view, !view.hasMarkedText() else { return }
                    self.refresh(view)
                    self.hand(view)
                }
                return
            }
            refresh(view)
            hand(view)
        }

        /// A value's name under the pointer can be renamed from the text,
        /// everywhere it is used.
        func textView(_ view: NSTextView, menu: NSMenu, for event: NSEvent, at index: Int) -> NSMenu? {
            let text = view.string as NSString
            guard let line = text.calciumLines().first(where: { index >= $0.location && index <= NSMaxRange($0) }),
                  let name = DocumentContents.valueName(at: index - line.location, in: text.substring(with: line)),
                  parent.isValue(name)
            else { return menu }
            let item = NSMenuItem(title: "Rename “\(name)”…", action: #selector(renameFromMenu(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = Clicked(name: name, view: view, range: Self.range(of: name, around: index, in: line, of: text))
            menu.insertItem(item, at: 0)
            menu.insertItem(.separator(), at: 1)
            return menu
        }

        /// The name a Rename was asked for on, and where it was.
        private struct Clicked {
            var name: String
            weak var view: NSTextView?
            var range: NSRange
        }

        /// Where in the text the name at `index` is written: the whole of
        /// it, `peg diameter` from anywhere in either word. The word under
        /// the pointer, when it is written otherwise than it is named.
        private static func range(of name: String, around index: Int, in line: NSRange, of text: NSString) -> NSRange {
            var from = line.location
            while from < NSMaxRange(line) {
                let found = text.range(of: name, options: .literal, range: NSRange(location: from, length: NSMaxRange(line) - from))
                guard found.location != NSNotFound else { break }
                if index >= found.location, index <= NSMaxRange(found) { return found }
                from = found.location + 1
            }
            return NSRange(location: min(index, text.length), length: 0)
        }

        /// The rename's popover, while it is up.
        private var popover: NSPopover?

        @objc private func renameFromMenu(_ item: NSMenuItem) {
            guard let clicked = item.representedObject as? Clicked, let view = clicked.view,
                  let layout = view.layoutManager, let container = view.textContainer
            else { return }
            popover?.close()
            // Pointing at the name: its words, or where it was clicked.
            var range = clicked.range
            if range.length == 0 {
                range = view.selectionRange(forProposedRange: range, granularity: .selectByWord)
            }
            let glyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            var rect = layout.boundingRect(forGlyphRange: glyphs, in: container)
            rect.origin.x += view.textContainerOrigin.x
            rect.origin.y += view.textContainerOrigin.y
            if rect.width < 1 { rect = rect.insetBy(dx: -1, dy: 0) }

            let popover = NSPopover()
            popover.behavior = .transient
            popover.animates = true
            let name = clicked.name
            let host = NSHostingController(rootView: RenamePopover(
                name: name,
                rename: { [weak self] new in self?.parent.rename(name, new) },
                close: { [weak popover] in popover?.performClose(nil) }
            ))
            host.sizingOptions = .preferredContentSize
            popover.contentViewController = host
            // Its size before it is shown: grown after, it slides off what
            // it points at.
            popover.contentSize = host.view.fittingSize
            self.popover = popover
            // Above the name: the panel is at the foot of the window.
            popover.show(relativeTo: rect, of: view, preferredEdge: view.isFlipped ? .minY : .maxY)
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard !isSplicing, let view = notification.object as? NSTextView else { return }
            // What is typed next is the author's, not an answer's color.
            view.typingAttributes = [.font: Self.font, .foregroundColor: NSColor.labelColor]
        }

        /// Return in an answer goes past it, to the end of the line: after
        /// `a + b =>` the caret is between the arrow and ` 5`, and breaking
        /// the line there would leave the answer on a line of its own.
        func textView(_ view: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard selector == #selector(NSResponder.insertNewline(_:)) else { return false }
            let caret = view.selectedRange()
            guard caret.length == 0 else { return false }
            let text = view.string as NSString
            let lines = text.calciumLines()
            guard let index = lines.firstIndex(where: { caret.location >= $0.location && caret.location <= NSMaxRange($0) }),
                  let answer = parent.typed(view.string)?.answers.first(where: { $0.line == index }),
                  let start = answer.start
            else { return false }
            let line = lines[index]
            if caret.location >= line.location + start, caret.location < NSMaxRange(line) {
                view.setSelectedRange(NSRange(location: NSMaxRange(line), length: 0))
            }
            return false
        }

        /// The document is given the text as it stands, answers and all.
        private func hand(_ view: NSTextView) {
            let text = view.string
            known = text
            if parent.text != text { parent.text = text }
        }

        /// Where each answer is in `text` as it stands.
        private func ranges(of answers: [ValueReport.Answer], in text: NSString) -> [NSRange] {
            let lines = text.calciumLines()
            return answers.compactMap { answer in
                guard lines.indices.contains(answer.line), let start = answer.start, let end = answer.end,
                      start <= end, end <= lines[answer.line].length else { return nil }
                return NSRange(location: lines[answer.line].location + start, length: end - start)
            }
        }

        /// Works the text out, writes each answer in after its arrow, and
        /// colors it all.
        @discardableResult
        func refresh(_ view: NSTextView) -> ValueReport.Scope? {
            let told = parent.typed(view.string)
            splice(told?.answers ?? [], into: view)
            color(view, told)
            return told
        }

        /// Calcium's splice: what follows each `=>` is made its answer,
        /// out of Undo's sight, the caret kept where it was.
        private func splice(_ answers: [ValueReport.Answer], into view: NSTextView) {
            guard let storage = view.textStorage else { return }
            let text = storage.string as NSString
            let lines = text.calciumLines()
            var edits: [(range: NSRange, replacement: String)] = []
            // A `=>` deleted on the caret's line takes the answer after it.
            let caret = view.selectedRange().location
            if let caretLine = lines.firstIndex(where: { caret >= $0.location && caret <= NSMaxRange($0) }),
               let stale = lastAnswerByLine[caretLine], !stale.isEmpty,
               !answers.contains(where: { $0.line == caretLine }) {
                let line = lines[caretLine]
                let body = text.substring(with: line)
                if !body.contains("=>"), !body.contains("⇒"), body.hasSuffix(stale) {
                    let length = (stale as NSString).length
                    edits.append((NSRange(location: NSMaxRange(line) - length, length: length), ""))
                }
            }
            for (answer, range) in zip(answers, answers.map { ranges(of: [$0], in: text).first }) {
                guard let range, text.substring(with: range) != answer.written else { continue }
                edits.append((range, answer.written))
            }
            lastAnswerByLine = Dictionary(answers.map { ($0.line, $0.written) }, uniquingKeysWith: { first, _ in first })

            var selection = view.selectedRange()
            if !edits.isEmpty {
                isSplicing = true
                undo.disableUndoRegistration()
                storage.beginEditing()
                for edit in edits.sorted(by: { $0.range.location > $1.range.location }) {
                    storage.replaceCharacters(in: edit.range, with: edit.replacement)
                    selection = Self.adjust(selection, for: edit)
                }
                storage.endEditing()
                // Storage changed behind the view's back: told, so that
                // what is below the edit is laid out again.
                view.didChangeText()
                undo.enableUndoRegistration()
                isSplicing = false
            }
            regions = Self.regions(of: answers, lines: (storage.string as NSString).calciumLines())
            if !edits.isEmpty {
                let length = storage.length
                selection.location = max(0, min(selection.location, length))
                selection.length = min(selection.length, length - selection.location)
                isSplicing = true
                view.setSelectedRange(selection)
                isSplicing = false
            }
        }

        /// The caret across one splice: before it, where it was, so an
        /// answer written at the caret is after it; within it, as far in
        /// as the new answer goes, so a backspace into an answer is a step
        /// left; past it, moved by what it changed.
        private static func adjust(_ selection: NSRange, for edit: (range: NSRange, replacement: String)) -> NSRange {
            var selection = selection
            let start = edit.range.location, end = NSMaxRange(edit.range)
            let length = (edit.replacement as NSString).length
            if selection.location <= start { return selection }
            if selection.location <= end {
                selection.location = start + min(selection.location - start, length)
                selection.length = 0
                return selection
            }
            selection.location += length - edit.range.length
            return selection
        }

        /// Where each answer is once all are written: several on a line
        /// move each other along.
        private static func regions(of answers: [ValueReport.Answer], lines: [NSRange]) -> [(range: NSRange, isError: Bool)] {
            var shift: [Int: Int] = [:]
            return answers.compactMap { answer in
                guard lines.indices.contains(answer.line), let start = answer.start, let end = answer.end else { return nil }
                let line = lines[answer.line]
                let length = (answer.written as NSString).length
                let moved = shift[answer.line, default: 0]
                shift[answer.line] = moved + length - (end - start)
                let location = line.location + start + moved
                guard length > 0, location + length <= NSMaxRange(line) else { return nil }
                return (NSRange(location: location, length: length), answer.error)
            }
        }

        /// Calcium's colors, by its own reading of each line: headings,
        /// comments, the tokens of a calculation, and the answers set back
        /// from what the author wrote.
        private func color(_ view: NSTextView, _ told: ValueReport.Scope?) {
            guard let storage = view.textStorage else { return }
            storage.beginEditing()
            let whole = NSRange(location: 0, length: storage.length)
            storage.setAttributes([.font: Self.font, .foregroundColor: NSColor.labelColor], range: whole)
            let lines = (storage.string as NSString).calciumLines()
            for (index, line) in lines.enumerated() {
                let kind = told?.lines.flatMap { $0.indices.contains(index) ? $0[index] : nil }
                if kind?.kind == "heading" {
                    storage.addAttribute(.font, value: NSFont.monospacedSystemFont(ofSize: 13, weight: .bold), range: line)
                }
                if kind?.kind == "prose" || kind?.kind == "raw" {
                    storage.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: line)
                }
                for token in told?.tokens.flatMap({ $0.indices.contains(index) ? $0[index] : nil }) ?? [] {
                    let range = NSRange(location: line.location + token.offset, length: token.length)
                    guard NSMaxRange(range) <= NSMaxRange(line), let color = Palette.token(token.kind) else { continue }
                    storage.addAttribute(.foregroundColor, value: color, range: range)
                }
                if let comment = kind?.comment, comment < line.length {
                    storage.addAttribute(.foregroundColor, value: Palette.comment,
                                         range: NSRange(location: line.location + comment, length: line.length - comment))
                }
            }
            for region in regions where NSMaxRange(region.range) <= storage.length {
                storage.addAttribute(.foregroundColor, value: region.isError ? NSColor.systemRed : Palette.answer, range: region.range)
            }
            storage.endEditing()
        }
    }

    /// Calcium's palette (apps/Calcium/Sources/Style.swift), light and dark.
    private enum Palette {
        static func color(_ light: String, _ dark: String) -> NSColor {
            NSColor(name: nil) { appearance in
                let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                return NSColor(calciumHex: isDark ? dark : light) ?? .labelColor
            }
        }
        static let answer = color("#3D4BA2", "#8E9CE2")
        static let comment = color("#5F6F81", "#798BA5")
        static func token(_ kind: String) -> NSColor? {
            switch kind {
            case "num": color("#936C22", "#FBD082")
            case "str": color("#8A4C49", "#FFA026")
            case "kw", "dir": color("#6944BA", "#C8B0FF")
            case "fn": color("#6A9B7E", "#D6FFB8")
            case "def": color("#346F7D", "#C2F5FF")
            case "name": color("#606D27", "#FFF2BB")
            case "op": .secondaryLabelColor
            default: nil
            }
        }
    }
}

private extension NSColor {
    convenience init?(calciumHex hex: String) {
        var value: UInt64 = 0
        let digits = hex.dropFirst(hex.hasPrefix("#") ? 1 : 0)
        guard digits.count == 6, Scanner(string: String(digits)).scanHexInt64(&value) else { return nil }
        self.init(srgbRed: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255,
                  blue: CGFloat(value & 0xFF) / 255, alpha: 1)
    }
}

private extension NSString {
    /// Each line's range, as Calcium counts lines: broken at `\n` alone, a
    /// `\r` before it left out, and no line after a last `\n`. Foundation's
    /// own also break at U+2028 and a lone `\r`, which would put every
    /// answer below one on the wrong line.
    func calciumLines() -> [NSRange] {
        var ranges: [NSRange] = []
        var start = 0
        while true {
            let newline = range(of: "\n", options: .literal, range: NSRange(location: start, length: length - start))
            guard newline.location != NSNotFound else {
                ranges.append(NSRange(location: start, length: length - start))
                break
            }
            var end = newline.location
            if end > start, character(at: end - 1) == 0x0D { end -= 1 }
            ranges.append(NSRange(location: start, length: end - start))
            start = newline.location + 1
        }
        if ranges.count > 1, let last = ranges.last, last.length == 0 { ranges.removeLast() }
        return ranges
    }
}
#else
private struct ValuesEditor: View {
    @Binding var text: String
    /// Not used yet: an iPad's editor does not write answers in as they are
    /// typed. Those in the text are written in again when it is saved.
    var typed: (String) -> ValueReport.Scope?
    var told: ValueReport.Scope?
    var rename: (String, String) -> String? = { _, _ in nil }
    var isValue: (String) -> Bool = { _ in false }

    var body: some View {
        TextEditor(text: $text)
            .font(.system(size: 13, design: .monospaced))
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .scrollContentBackground(.hidden)
    }
}
#endif

/// A new name for a value, asked for beside the name: typed over the old,
/// Return gives it, Escape or a click elsewhere leaves it as it was. Why it
/// cannot be given is said under it, and the name can be typed again.
private struct RenamePopover: View {
    var name: String
    /// Gives the value the name; says why not, when it cannot.
    var rename: (String) -> String?
    var close: () -> Void

    @State private var newName = ""
    @State private var refusal: String?
    /// The whole name, chosen, so that what is typed takes its place.
    @State private var chosen: TextSelection?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Rename “\(name)”").font(.headline)
            TextField("Name", text: $newName, selection: $chosen)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 13, design: .monospaced))
                .focused($focused)
                .onSubmit(give)
                .onChange(of: newName) { refusal = nil }
            if let refusal {
                Text(refusal).font(.caption).foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Changed where it is defined, in the values worked out from it, and in every number that follows it.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: close)
                    .keyboardShortcut(.cancelAction)
                Button("Rename", action: give)
                    .keyboardShortcut(.defaultAction)
                    .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty || newName == name)
            }
        }
        .padding(12)
        .frame(width: 280)
        .onAppear {
            newName = name
            focused = true
        }
        .onChange(of: focused) { _, now in
            // Once the field has it: taking it puts the caret at an end.
            guard now else { return }
            DispatchQueue.main.async { chosen = TextSelection(range: newName.startIndex..<newName.endIndex) }
        }
    }

    private func give() {
        guard !newName.trimmingCharacters(in: .whitespaces).isEmpty, newName != name else { return }
        if let why = rename(newName) {
            refusal = why
        } else {
            close()
        }
    }
}

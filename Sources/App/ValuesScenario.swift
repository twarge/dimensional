// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

#if DEBUG && os(macOS)
import AppKit
import DimensionalCore
import SwiftUI
import simd

extension SnapshotLauncher {
    /// A peg and a plate with a hole for it, sized by named values, taken
    /// through what the window does with them: the values changed, a name
    /// typed into a field, a name misspelled and put right. Each edit goes
    /// through the same steps the window's own edits do. Writes, at each
    /// step, the model, the values panel beside the inspector, and the
    /// drawing of the peg; and the document as a package, opened again.
    ///
    ///     DIMENSIONAL_SCENARIO=values DIMENSIONAL_SNAPSHOT=out Dimensional   → out-1-start-model.png …
    @MainActor
    static func valuesScenario(output: String) async {
        func fail(_ why: String) -> Never {
            print("Dimensional: scenario failed: \(why)")
            exit(1)
        }
        let values = """
        # Fit

        The peg slides in the plate.

            peg diameter  = 5 mm
            clearance     = 0.1 mm
            hole diameter = peg diameter + 2 clearance =>
            peg length    = 3 peg diameter
        """
        let model = """
        @cadmium(version = 1)
        @settings(defaultLengthUnit = mm)

        Peg = cylinder(radius = var 1 <= peg diameter / 2, height = var 1 <= peg length, position = [0, 0, var 0.5 <= peg length / 2])

        Hole = sketch(on = XY) {
          rim = circle(center = [20, 0], radius = 1)
          edge = circle(center = [20, 0], radius = 8)
          diameter(rim, var 2 <= hole diameter)
          diameter(edge, 16)
        }
        Plate = extrude(Hole, length = 4)
        """
        let document = DimensionalDocument()
        do {
            document.contents = try DocumentPackage(files: [
                DocumentPackage.modelFile: Data(model.utf8), DocumentPackage.valuesFile: Data(values.utf8),
            ]).contents()
        } catch {
            fail(error.localizedDescription)
        }
        let session = DocumentSession()
        let size = CGSize(width: 1100, height: 700)
        session.viewpoint.aspect = Float(size.width / size.height)

        /// What the window's `edit` does, less Undo.
        func edit(_ change: (inout DocumentContents) -> Void) {
            var changed = document.contents
            change(&changed)
            changed.resolveValues(since: document.contents)
            document.contents = changed
        }
        func settle() async {
            session.documentChanged(to: document.contents)
            session.rebuild(document.contents, fileName: "Scenario")
            session.refreshDrawing(in: document.contents)
            try? await Task.sleep(for: .milliseconds(30))
            while session.isBuilding || session.isProjecting { try? await Task.sleep(for: .milliseconds(10)) }
        }
        func picture(_ view: some View, _ size: CGSize) async -> CGImage {
            let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height)
                .background(Color(nsColor: .windowBackgroundColor)))
            host.frame = CGRect(origin: .zero, size: size)
            let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            try? await Task.sleep(for: .milliseconds(250))
            guard let drawn = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { fail("nothing was drawn") }
            host.cacheDisplayLessGlass(in: host.bounds, to: drawn)
            guard let image = drawn.cgImage else { fail("nothing was drawn") }
            return image
        }
        func write(_ image: CGImage, _ name: String) {
            let path = "\(output)-\(name).png"
            CanvasSnapshot.writePNG(image, to: URL(fileURLWithPath: path))
            print("Dimensional: wrote \(path)")
        }
        func peg() -> Feature? { document.contents.features.first { $0.name == "Peg" } }
        func describe(_ step: String) {
            var said = [String]()
            if case let .cylinder(cylinder)? = peg()?.kind {
                said.append("peg r \(cylinder.radius) h \(cylinder.height)")
            }
            if case let .sketch(sketch)? = document.contents.features.first(where: { $0.name == "Hole" })?.kind {
                said.append("hole r \(sketch.geometry[0].radius)")
            }
            for (id, state) in session.evaluation.states {
                if let error = state.error { said.append("\(document.contents.feature(id)?.name ?? "?") failed: \(error)") }
            }
            let troubles = session.values.formulas.values.compactMap(\.error) +
                (session.values.scopes[.document]?.notes.filter(\.isProblem).map(\.text) ?? [])
            said.append(troubles.isEmpty ? "no problems" : "problems: " + troubles.sorted().joined(separator: " | "))
            said.append("rebuilt \(session.evaluation.rebuilt)")
            print("Dimensional: \(step): " + said.joined(separator: "; "))
        }
        var step = 0
        func shots(_ name: String) async {
            await settle()
            step += 1
            describe(name)
            var appearance = CanvasScene.Appearance(drawStyle: session.viewpoint.drawStyle, selectedObjects: session.selectedParts)
            appearance.isLight = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua
            appearance.lines = session.viewpoint.lines
            if step == 1 { session.viewpoint.fit(session.model.bounds) }
            if let canvas = try? await CanvasSnapshot.render(
                session.model, viewpoint: session.viewpoint, appearance: appearance, size: size
            ) {
                write(canvas, "\(step)-\(name)-model")
            } else {
                print("Dimensional: the model could not be drawn")
            }
            let contents = document.contents
            let side = HStack(spacing: 0) {
                ValuesPanel(
                    scope: session.valuesScope, text: contents.values(in: session.valuesScope),
                    report: session.values, contents: contents,
                    commit: { _ in }, pick: { _ in }, select: { _ in }, close: {}
                )
                .frame(maxHeight: .infinity, alignment: .top)
                Divider()
                InspectorView(contents: contents, session: session, update: { _, _ in })
                    .environment(\.valueContext, ValueContext(contents: contents, feature: session.selection.first))
                    .frame(width: 300)
            }
            write(await picture(side, CGSize(width: 1100, height: 420)), "\(step)-\(name)-values")
            // The sidebar with the values up: lines from their row to the
            // rows of what uses them.
            let wasUp = session.showsValues
            session.showsValues = true
            let scope = session.valuesScope
            let used = (session.values.scopes[scope]?.names ?? []).map { name in
                let users = Set(session.values.users(of: name.name, in: scope).map(\.feature))
                return "\(name.name) → " + users.compactMap { contents.feature($0)?.label }.sorted().joined(separator: ", ")
            }
            print("Dimensional: \(name): used: " + used.joined(separator: "; "))
            write(await picture(FeatureList(
                contents: contents, session: session,
                toggleHidden: { _ in }, toggleSuppressed: { _ in }, delete: { _ in }
            ), CGSize(width: 320, height: 360)), "\(step)-\(name)-list")
            session.showsValues = wasUp
            if let drawing = contents.drawing(session.openDrawing) {
                let sheet = DrawingSheetView(drawing: drawing, session: session) { _, _ in }
                write(await picture(sheet, size), "\(step)-\(name)-drawing")
            }
        }

        await settle()
        guard let peg = peg() else { fail("there is no peg") }
        session.selection = [peg.id]
        // Its drawing is made, and then looked at beside each change;
        // the inspector is of the peg, so the sheet is put up only for its
        // own picture.
        let made = document.contents.addDrawing(of: [peg.id], extents: session.extents(of: [peg.id]), date: "2026-01-01")
        if let index = document.contents.drawings.firstIndex(where: { $0.id == made.id }) {
            document.contents.drawings[index].title = "Peg ⌀{peg diameter}"
            document.contents.drawings[index].notes.append(Drawing.Note(
                text: "HOLE {hole diameter} = {hole diameter in inch}\n{missing} AND {{BRACES}}\nVOLUME {volume of Peg in cm^3}", position: SIMD2(20, 40)
            ))
        }
        func withSheet(_ name: String) async {
            session.openDrawing = nil
            await shots(name)
            session.openDrawing = made.id
            await settle()
            if let drawing = document.contents.drawing(made.id) {
                let sheet = DrawingSheetView(drawing: drawing, session: session) { _, _ in }
                write(await picture(sheet, size), "\(step)-\(name)-drawing")
            }
            session.openDrawing = nil
        }
        await withSheet("start")

        print("Dimensional: measured: \(session.values.measured.map { "\($0.name) = \($0.value ?? $0.error ?? "")" })")
        do {
            _ = try ValueContext(contents: document.contents, feature: peg.id).entry("height of Peg / 2", unit: "mm")
            fail("a measured name was taken by a field")
        } catch {
            print("Dimensional: typed 'height of Peg / 2': \(error.localizedDescription)")
        }

        // The value everything hangs from, changed in the text.
        edit { $0.values = $0.values.replacingOccurrences(of: "= 5 mm", with: "= 9 mm") }
        await withSheet("wider")

        // A name typed into a field, with no `=`: kept, and followed.
        let context = ValueContext(contents: document.contents, feature: peg.id)
        do {
            let entry = try context.entry("hole diameter * 2", unit: "mm")
            print("Dimensional: typed 'hole diameter * 2': \(entry.value), kept as \(entry.formula ?? "nothing")")
            edit { contents in
                guard let index = contents.features.firstIndex(where: { $0.id == peg.id }) else { return }
                contents.features[index].setNumber("height", to: entry.value)
                contents.features[index].formulas["height"] = entry.formula
            }
        } catch {
            fail("a name typed into a field: \(error.localizedDescription)")
        }
        for wrong in ["hole diamter", "peg diameter + 30 deg", "peg diameter +"] {
            do {
                _ = try context.entry(wrong, unit: "mm")
                fail("'\(wrong)' was taken")
            } catch {
                print("Dimensional: typed '\(wrong)': \(error.localizedDescription)")
            }
        }
        await withSheet("typed")

        // A value renamed where it is defined and not where it is used.
        edit { $0.values = $0.values.replacingOccurrences(of: "clearance     =", with: "slack =") + "\n    m = 3\n" }
        await withSheet("broken")
        edit { $0.values = values.replacingOccurrences(of: "= 0.1 mm", with: "= 1 mm") }
        await withSheet("mended")

        // A number dragged that is one plain value: the value takes it, in
        // the unit it is written in.
        edit { contents in
            guard let index = contents.features.firstIndex(where: { $0.id == peg.id }) else { return }
            contents.values += "\n    peg tall = 0.5 in\n"
            contents.features[index].formulas["height"] = "peg tall"
        }
        edit { contents in
            guard let index = contents.features.firstIndex(where: { $0.id == peg.id }) else { return }
            contents.features[index].setNumber("height", to: 25.4)
        }
        await settle()
        describe("dragged to one value")
        print("Dimensional: the values now say:\(document.contents.values.split(separator: "\n").last.map(String.init) ?? "")")

        // A value given another name, everywhere.
        edit { contents in
            do { try contents.renameValue("peg diameter", to: "pin size", in: .document) } catch {
                print("Dimensional: not renamed: \(error.localizedDescription)")
            }
        }
        print("Dimensional: renamed: \(self.sorted(document.contents.feature(peg.id)?.formulas ?? [:]))")
        print("Dimensional: offered for 'pin': \(document.contents.valueSuggestions(for: "pin", feature: peg.id, in: document.contents.valueReport()).map { "\($0.completed) (\($0.value))" })")
        await withSheet("renamed")

        // The sketch, with its driven dimension marked.
        if let hole = document.contents.features.first(where: { $0.isSketch }) {
            session.editSketch(hole)
            await settle()
            if let editing = session.editing {
                let overlay = SketchOverlay(session: editing, pointer: session.pointer, viewpoint: session.viewpoint, model: session.model)
                    .background(Color(white: 0.12))
                    .environment(\.colorScheme, .dark)
                write(await picture(overlay, size), "\(step)-sketch")
            }
            session.finishSketch()
            await settle()
        }

        // The peg in a part with a peg diameter of its own: the panel on
        // the part's values, with the document's that reach it under them.
        var fixture: UUID?
        edit { contents in
            let part = contents.group([peg.id], named: "Fixture")
            fixture = part.id
            contents.setValues("pin size = 12 mm\n", in: .part(part.id))
        }
        if let fixture { session.valuesScope = .part(fixture) }
        await withSheet("part")
        print("Dimensional: scopes are \(document.contents.valueScopeTitles.map(\.title))")
        // Dissolved: the part overrode the document's, so the peg keeps 12 on its own.
        edit { contents in
            if let fixture { contents.dissolve(fixture) }
        }
        session.valuesScope = .document
        await settle()
        describe("dissolved")
        print("Dimensional: the peg's calculations are now \(self.sorted(document.contents.feature(peg.id)?.formulas ?? [:]))")

        // A number set directly leaves its calculation behind.
        edit { contents in
            guard let index = contents.features.firstIndex(where: { $0.id == peg.id }) else { return }
            contents.features[index].setNumber("radius", to: 4)
        }
        await settle()
        describe("dragged")
        print("Dimensional: the peg's calculations are now \(self.sorted(document.contents.feature(peg.id)?.formulas ?? [:]))")

        // As a package, and opened again.
        let folder = URL(fileURLWithPath: "\(output).dimensional")
        do {
            try DocumentPackage(document.contents).write(to: folder)
            let again = try DocumentPackage(directory: folder).contents()
            guard again.script == document.contents.script, again.values == document.contents.values else {
                fail("the package opened to something else")
            }
            print("Dimensional: wrote \(folder.path), which opens to the same document")
        } catch {
            fail(error.localizedDescription)
        }
        exit(0)
    }

    /// The values panel with lines that end in `=>`, as Calcium's editor
    /// has them: opened, then a line typed into it as a keystroke would.
    /// Writes the panel at each step, and says what the text view holds,
    /// where the caret is, and what the document was handed.
    ///
    ///     DIMENSIONAL_SCENARIO=calciumpanel DIMENSIONAL_SNAPSHOT=out Dimensional   → out-1-open.png …
    @MainActor
    static func calciumPanelScenario(output: String) async {
        func fail(_ why: String) -> Never {
            print("Dimensional: scenario failed: \(why)")
            exit(1)
        }
        let values = """
        # Fit

            peg diameter  = 5 mm
            clearance     = 0.1 mm
            hole diameter = peg diameter + 2 clearance =>
            peg diameter + clearance =>
            hole diameter in inch =>
            clearance * 2 => 99 mm
            volume of Peg in cm^3 =>
            peg diametr * 2 =>
            1 + =>
        """
        let model = """
        @cadmium(version = 1)
        @settings(defaultLengthUnit = mm)

        Peg = cylinder(radius = var 1 <= peg diameter / 2, height = 15, position = [0, 0, 7.5])
        """
        let document = DimensionalDocument()
        do {
            document.contents = try DocumentPackage(files: [
                DocumentPackage.modelFile: Data(model.utf8), DocumentPackage.valuesFile: Data(values.utf8),
            ]).contents()
        } catch {
            fail(error.localizedDescription)
        }
        document.contents.resolveValues()
        let session = DocumentSession()
        session.documentChanged(to: document.contents)
        session.rebuild(document.contents, fileName: "Scenario")
        try? await Task.sleep(for: .milliseconds(30))
        while session.isBuilding { try? await Task.sleep(for: .milliseconds(10)) }

        // What the window does with what the panel hands it, less Undo:
        // the document takes the text and the report is worked out again.
        @MainActor final class Window: ObservableObject {
            @Published var contents: DocumentContents
            @Published var report: ValueReport
            var handed = [String]()
            init(_ contents: DocumentContents, _ report: ValueReport) {
                self.contents = contents
                self.report = report
            }
        }
        struct Shown: View {
            @ObservedObject var window: Window
            var evaluation: Evaluation
            var body: some View {
                ValuesPanel(
                    scope: .document, text: window.contents.values, report: window.report, contents: window.contents,
                    commit: { text in
                        window.handed.append(text)
                        window.contents.setValues(text, in: .document)
                        window.contents.resolveValues()
                        window.report = window.contents.valueReport(measuring: evaluation)
                    },
                    typed: { text in window.contents.values(asTyped: text, in: .document, measuring: evaluation) },
                    select: { _ in }, close: {}
                )
            }
        }
        UserDefaults.standard.set(330.0, forKey: "valuesPanelHeight")
        let state = Window(document.contents, session.values)
        let size = CGSize(width: 1000, height: 330)
        let host = NSHostingView(rootView: Shown(window: state, evaluation: session.evaluation)
            .frame(width: size.width, height: size.height)
            .background(Color(nsColor: .windowBackgroundColor)))
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        func shot(_ name: String) async {
            try? await Task.sleep(for: .milliseconds(250))
            host.layoutSubtreeIfNeeded()
            guard let drawn = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { fail("nothing was drawn") }
            host.cacheDisplayLessGlass(in: host.bounds, to: drawn)
            guard let image = drawn.cgImage else { fail("nothing was drawn") }
            let path = "\(output)-\(name).png"
            CanvasSnapshot.writePNG(image, to: URL(fileURLWithPath: path))
            print("Dimensional: wrote \(path)")
        }
        func textView(in view: NSView) -> NSTextView? {
            if let text = view as? NSTextView { return text }
            return view.subviews.lazy.compactMap { textView(in: $0) }.first
        }
        await shot("1-open")
        guard let text = textView(in: host) else { fail("the panel has no text view") }
        // What working the text out costs, as a keystroke pays it.
        let clock = ContinuousClock()
        let took = clock.measure {
            for _ in 0..<50 { _ = state.contents.values(asTyped: text.string, in: .document, measuring: session.evaluation) }
        }
        print("Dimensional: worked out as typed in \((took / 50).formatted(.units(allowed: [.microseconds]))) each")
        print("Dimensional: the text view holds:\n\(text.string)")

        // Typed at the end, as keystrokes are: through the text view, so
        // that what it does with an edit of its own is what is seen.
        window.makeFirstResponder(text)
        let end = (text.string as NSString).length
        text.setSelectedRange(NSRange(location: end, length: 0))
        text.insertText("\n    peg diameter * 3 =>", replacementRange: NSRange(location: end, length: 0))
        await shot("2-typed")
        let caret = text.selectedRange().location
        let line = (text.string as NSString).substring(from: (text.string as NSString).lineRange(for: NSRange(location: caret, length: 0)).location)
        print("Dimensional: typed; the caret is at \(caret) of \((text.string as NSString).length), on \(line.debugDescription)")
        try? await Task.sleep(for: .milliseconds(500))
        print("Dimensional: the document was handed: \(state.handed.last.map(\.debugDescription) ?? "nothing")")
        await shot("3-handed")
        print("Dimensional: the text view now holds \(text.string.debugDescription)")

        // Return in the answer goes past it, and the next line is begun
        // below it; then a `=>` deleted takes its answer with it.
        func lastLines(_ count: Int) -> String {
            text.string.components(separatedBy: "\n").suffix(count).joined(separator: " | ")
        }
        text.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        text.insertText("    hole diameter - peg diameter =>", replacementRange: text.selectedRange())
        print("Dimensional: after Return and a line: \(lastLines(2))")
        text.deleteBackward(nil)
        print("Dimensional: after the > is deleted: \(lastLines(1).debugDescription)")
        await shot("4-return-and-delete")
        // Saved, every scope's answers are written in as the window has them.
        try? await Task.sleep(for: .milliseconds(500))
        print("Dimensional: saved as:\n\(state.contents.withAnswers(measuring: session.evaluation).values)")
        if let line = text.string.components(separatedBy: "\n").first(where: { $0.contains("hole diameter =") }) {
            print("Dimensional: right-clicked at 6 of \(line.debugDescription): \(DocumentContents.valueName(at: 6, in: line) ?? "no name")")
        }
        // A click on the canvas takes the keyboard back from the text.
        let canvas = CanvasInputView(frame: CGRect(x: 0, y: 0, width: 40, height: 40))
        window.contentView?.addSubview(canvas)
        window.makeFirstResponder(text)
        if let click = NSEvent.mouseEvent(
            with: .leftMouseDown, location: canvas.convert(CGPoint(x: 20, y: 20), to: nil), modifierFlags: [],
            timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ) {
            canvas.mouseDown(with: click)
        }
        print("Dimensional: after a click on the canvas the keyboard is the \(window.firstResponder === canvas ? "canvas's" : "\(type(of: window.firstResponder!))'s")")
        canvas.removeFromSuperview()
        exit(0)
    }

    private static func sorted(_ formulas: [String: String]) -> String {
        formulas.sorted { $0.key < $1.key }.map { "\($0.key) = \($0.value)" }.joined(separator: ", ")
    }
}
#endif

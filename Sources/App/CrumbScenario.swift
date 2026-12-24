// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

#if DEBUG && os(macOS)
import AppKit
import DimensionalCore
import SwiftUI

extension SnapshotLauncher {
    /// The crumb over the canvas, on a body in a part in a part, through
    /// the same session calls the window makes: that nothing is named while
    /// the whole document is worked in and no body was gone into, however
    /// a body is active by being the last; that a part made active is named
    /// with the parts it is in; a body made active, with the parts it is in
    /// and itself; a sketch opened, after its body; and a sketch of another
    /// body not after this one; each with its row's symbol, and the
    /// document's one of the system's. Then the ways out: a click on a piece before
    /// the last goes out to it, leaving the sketch open as Exit Sketching
    /// does, and picks what it names, as its row would, the document
    /// nothing; Escape goes out a piece at a time, the body first, picking
    /// nothing. Then what a click on the last piece does — the first picks
    /// it, and after a pause the second types over its name — against a
    /// double click; and the crumb itself, in a window of its own (never
    /// brought in front): asked to, it types over a piece's name, Return
    /// keeps what was typed, Escape leaves it, and the piece shows the
    /// name the document now gives it. Pictures: out-1-path.png, the
    /// whole path; out-2-renaming.png, the body's name being typed over;
    /// out-3-long.png, a path of long names, the middle ones cut short
    /// before the last two, their symbols whole.
    ///
    ///     DIMENSIONAL_SCENARIO=crumb DIMENSIONAL_SNAPSHOT=out Dimensional
    @MainActor
    static func crumbScenario(output: String) async {
        let document = DimensionalDocument()
        let session = DocumentSession()
        session.commit = { _, change in change(&document.contents) }
        var failures = 0
        func check(_ isTrue: Bool, _ what: String) {
            print("Dimensional: \(isTrue ? "ok" : "FAILED"): \(what)")
            if !isTrue { failures += 1 }
        }
        func fail(_ why: String) -> Never {
            print("Dimensional: scenario failed: \(why)")
            exit(1)
        }
        func settle() async {
            session.rebuild(document.contents, fileName: "Scenario")
            try? await Task.sleep(for: .milliseconds(20))
            while session.isBuilding { try? await Task.sleep(for: .milliseconds(5)) }
        }
        func labels() -> [String] { session.scopeSteps(in: document.contents).map(\.label) }
        func kinds() -> [ScopeStep.Kind] { session.scopeSteps(in: document.contents).map(\.kind) }

        // A housing padded from a sketch, in a part Housing, in a part
        // Widget Assembly; and a plate of its own at the top, made after.
        func square(at x: Double) -> Feature.Sketch {
            var outline = Feature.Sketch()
            let corners = [SIMD2(x, 0), SIMD2(x + 40, 0), SIMD2(x + 40, 40), SIMD2(x, 40)]
            for index in 0..<4 { outline.add(.line(from: corners[index], to: corners[(index + 1) % 4])) }
            return outline
        }
        let sketch = document.contents.add(.sketch(square(at: 0)), named: "Sketch")
        var pad = Feature.Extrude(sketch: sketch.id)
        pad.extent = .length(10)
        let shell = document.contents.add(.extrude(pad), named: "Pad")
        let housing = document.contents.group([shell.id], named: "Housing")
        let assembly = document.contents.group([housing.id], named: "Widget Assembly")
        let plateSketch = document.contents.add(.sketch(square(at: 80)), named: "Sketch")
        var platePad = Feature.Extrude(sketch: plateSketch.id)
        platePad.extent = .length(4)
        let plate = document.contents.add(.extrude(platePad), named: "Pad")
        await settle()
        guard let body = document.contents.body(containing: shell.id), body.isShown,
              let plateBody = document.contents.body(containing: plate.id), plateBody.isShown else {
            fail("the pads are no bodies")
        }
        check(document.contents.partOf[body.base] == housing.id && document.contents.partOf[housing.id] == assembly.id,
              "the housing's body is in Housing, in Widget Assembly")

        // MARK: What it names

        check(session.activeBody(in: document.contents) == plateBody.base && labels().isEmpty,
              "the plate is the active body by being the last, and nothing is named: \(labels())")
        session.makeActive(part: assembly.id)
        check(labels() == ["Widget Assembly"] && kinds() == [.part], "Widget Assembly made active is named: \(labels())")
        session.makeActive(part: housing.id)
        check(labels() == ["Widget Assembly", "Housing"], "and Housing, with the part it is in: \(labels())")
        session.makeActive(body: body.base)
        check(labels() == ["Widget Assembly", "Housing", body.label] && kinds() == [.part, .part, .body],
              "the body made active is named after the parts it is in: \(labels())")
        guard let sketchFeature = document.contents.feature(sketch.id) else { fail("the sketch is gone") }
        session.makeActive(body: plateBody.base)
        session.editSketch(sketchFeature)
        check(session.editing?.featureID == sketch.id, "the housing's sketch is open")
        check(labels() == ["Widget Assembly", "Housing", body.label, "Sketch"] && kinds() == [.part, .part, .body, .sketch],
              "editing it makes its body active, and the sketch is named after it: \(labels())")
        // Each with the symbol its row has: a part's and a sketch's own,
        // as FeatureRow draws them, and a body's as BodyRow draws it.
        let symbols = session.scopeSteps(in: document.contents).map(\.symbol)
        check(symbols == [assembly.symbolName, housing.symbolName, .body, sketchFeature.symbolName] && symbols == [.part, .part, .body, .sketch],
              "each piece has its row's symbol: \(symbols)")
        check(NSImage(systemSymbolName: ScopeCrumb.documentSymbol.name, accessibilityDescription: nil) != nil,
              "the document's, \(ScopeCrumb.documentSymbol), is one of the system's")
        // A sketch named afresh while it is open is named as it now is.
        document.contents.rename(sketch.id, to: "Outline")
        check(labels().last == "Outline", "a sketch renamed while open is named as it now is: \(labels())")
        // Another body made active under a sketch that is not in it: the
        // body is not said to hold the sketch.
        session.chosenBody = plateBody.base
        check(labels() == [body.label, "Outline"] || labels() == ["Outline"],
              "a body that does not hold the open sketch is not named before it: \(labels())")
        session.chosenBody = body.base

        // MARK: Out

        let steps = session.scopeSteps(in: document.contents)
        // What is open is picked as the list picks it, a sketch by itself.
        session.pick(steps[3], in: document.contents)
        check(session.selection == [sketch.id] && session.bodySelection.isEmpty && session.isPicked(steps[3], in: document.contents),
              "a click on the sketch open picks the sketch")
        session.goOut(to: steps[2], in: document.contents)
        check(session.editing == nil && labels() == ["Widget Assembly", "Housing", body.label],
              "a click on the body leaves the sketch, kept, and the body is where the work is: \(labels())")
        check(document.contents.feature(sketch.id) != nil, "and the sketch is still there")
        check(session.selection == [body.tip] && session.bodySelection == [body.tip] && session.isPicked(steps[2], in: document.contents),
              "and the body is picked, as a click on its row picks it")
        session.editSketch(document.contents.feature(sketch.id)!)
        session.goOut(to: steps[0], in: document.contents)
        check(session.editing == nil && labels() == ["Widget Assembly"],
              "a click on Widget Assembly leaves the sketch and works in Widget Assembly, no body active: \(labels())")
        check(session.selection == [assembly.id] && session.bodySelection.isEmpty, "and Widget Assembly is picked")
        session.makeActive(body: body.base)
        session.goOut(to: nil, in: document.contents)
        check(labels().isEmpty && session.scope(in: document.contents) == nil, "a click on the document works in all of it")
        check(session.selection.isEmpty && session.bodySelection.isEmpty, "with nothing picked")
        session.makeActive(body: body.base)
        check(session.leaveScope(in: document.contents) && labels() == ["Widget Assembly", "Housing"],
              "Escape goes out of the body first, to its part: \(labels())")
        check(session.selection.isEmpty,
              "and picks nothing, or the next Escape would let go of that rather than go out")
        check(session.leaveScope(in: document.contents) && labels() == ["Widget Assembly"], "then out of Housing: \(labels())")
        check(session.leaveScope(in: document.contents) && labels().isEmpty, "then out of Widget Assembly")
        check(!session.leaveScope(in: document.contents), "and no further than the document")
        session.makeActive(body: plateBody.base)
        check(labels() == [plateBody.label], "a body at the top is named with no part before it: \(labels())")
        check(session.leaveScope(in: document.contents) && labels().isEmpty && session.chosenBody == nil,
              "and Escape goes out of it to the document")

        // MARK: Click, pause, click

        let long = Date.now.addingTimeInterval(-(doubleClickInterval + 0.2))
        func click(isLast: Bool, isPicked: Bool, canRename: Bool = true, since: Date = long) -> ScopeCrumb.Click {
            ScopeCrumb.click(isLast: isLast, isPicked: isPicked, canRename: canRename, readySince: since)
        }
        check(click(isLast: false, isPicked: false) == .goOut && click(isLast: false, isPicked: true) == .goOut,
              "a click on a piece before the last goes out to it, picked or not")
        check(click(isLast: true, isPicked: false) == .pick, "a click on the last, not picked, picks it")
        check(click(isLast: true, isPicked: true) == .rename,
              "a click on the last, a while after it became the last and picked, types over its name")
        check(click(isLast: true, isPicked: true, since: .now) == .nothing,
              "one straight after it became the last and picked is the second of a double click, and does nothing")
        check(click(isLast: true, isPicked: true, canRename: false) == .nothing,
              "on its symbol, or where no name can be changed, nothing")

        // MARK: The crumb

        var renamed = [(ScopeStep, String)]()
        func crumb() -> some View {
            ScopeCrumb(
                document: "Widget copy", steps: session.scopeSteps(in: document.contents),
                renaming: Binding(get: { session.renamingCrumb }, set: { session.renamingCrumb = $0 }),
                picked: session.scopeSteps(in: document.contents).last { session.isPicked($0, in: document.contents) }?.id,
                goOut: { session.goOut(to: $0, in: document.contents) },
                pick: { session.pick($0, in: document.contents) },
                rename: { step, name in
                    renamed.append((step, name))
                    // As the window gives it the name.
                    if step.kind == .body {
                        document.contents.renameBody(step.id, to: name)
                    } else {
                        document.contents.rename(step.id, to: name)
                    }
                }
            )
            // Over a canvas as wide as the window's, the crumb given that
            // width, as the canvas gives it.
            .frame(width: 700, height: 80)
            .environment(\.colorScheme, .light)
        }
        let host = NSHostingView(rootView: AnyView(crumb()))
        // As wide as a canvas, whatever the crumb in it asks for.
        host.sizingOptions = []
        let window = NSWindow(
            contentRect: CGRect(x: -4000, y: -4000, width: 700, height: 80),
            styleMask: [.titled], backing: .buffered, defer: false
        )
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = host
        window.orderFrontRegardless()
        window.makeKey()
        func again() async {
            host.rootView = AnyView(crumb())
            host.layoutSubtreeIfNeeded()
            try? await Task.sleep(for: .milliseconds(300))
        }
        func key(_ code: UInt16, _ characters: String) async {
            guard let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: characters,
                charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code
            ) else { return }
            window.sendEvent(event)
            try? await Task.sleep(for: .milliseconds(200))
        }
        var field: NSTextView? { window.firstResponder as? NSTextView }
        func type(_ text: String) {
            guard let field else { return }
            field.selectAll(nil)
            field.insertText(text, replacementRange: field.selectedRange())
        }
        /// How wide the crumb is drawn in the window: from the first column
        /// its capsule is drawn in to the last.
        func crumbWidth() -> CGFloat {
            host.layoutSubtreeIfNeeded()
            guard let drawn = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return 0 }
            host.cacheDisplayLessGlass(in: host.bounds, to: drawn)
            let row = Int(drawn.pixelsHigh / 2)
            var columns = [Int]()
            for x in 0..<drawn.pixelsWide {
                guard let color = drawn.colorAt(x: x, y: row)?.usingColorSpace(.sRGB) else { continue }
                // Nothing is drawn round it: the capsule is all there is.
                if color.alphaComponent > 0.5 { columns.append(x) }
            }
            guard let first = columns.first, let last = columns.last else { return 0 }
            return CGFloat(last - first) * host.bounds.width / CGFloat(drawn.pixelsWide)
        }
        func picture(_ name: String) {
            guard let drawn = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
            host.cacheDisplayLessGlass(in: host.bounds, to: drawn)
            guard let image = drawn.cgImage else { return }
            let path = "\(output)-\(name).png"
            CanvasSnapshot.writePNG(image, to: URL(fileURLWithPath: path))
            print("Dimensional: wrote \(path)")
        }

        session.editSketch(document.contents.feature(sketch.id)!)
        await again()
        let short = crumbWidth()
        check(short < ScopeCrumb.widest - 40, "the crumb is as wide as its names, \(Int(short)) points, not as wide as it may go")
        picture("1-path")
        check(field == nil, "no name is being typed over until asked")
        session.renamingCrumb = body.base
        await again()
        check(field?.string == body.label, "asked to, the body's name is up to be typed over: \(field?.string ?? "no field")")
        type("Shell")
        host.layoutSubtreeIfNeeded()
        try? await Task.sleep(for: .milliseconds(200))
        picture("2-renaming")
        await key(36, "\r")
        check(renamed.count == 1 && renamed.first?.0.kind == .body && renamed.first?.0.id == body.base && renamed.first?.1 == "Shell",
              "Return keeps what was typed, as the body's name: \(renamed.map(\.1))")
        check(session.renamingCrumb == nil && field == nil, "and the name is a name again")
        check(labels() == ["Widget Assembly", "Housing", "Shell", "Outline"], "and the crumb says it: \(labels())")
        session.renamingCrumb = sketch.id
        await again()
        check(field?.string == "Outline", "the sketch's name is up to be typed over: \(field?.string ?? "no field")")
        type("Never Mind")
        await key(53, "\u{1b}")
        check(renamed.count == 1 && session.renamingCrumb == nil && field == nil, "Escape leaves it as it was")
        session.renamingCrumb = housing.id
        await again()
        check(field?.string == "Housing", "a part's name is up to be typed over: \(field?.string ?? "no field")")
        type("Housing Part")
        await key(36, "\r")
        check(renamed.count == 2 && renamed.last?.0.kind == .part && renamed.last?.1 == "Housing Part",
              "and Return gives the part the name: \(renamed.map(\.1))")
        await again()

        // Long names: the crumb keeps to its width, the last two whole.
        for (id, name) in [(assembly.id, "Widget Assembly With a Very Long Name Indeed"), (housing.id, "Housing Subassembly Also Long")] {
            document.contents.rename(id, to: name)
        }
        document.contents.features[document.contents.features.firstIndex { $0.id == body.base }!].bodyName = "Shell of the Housing"
        document.contents.rename(sketch.id, to: "Outline of the Shell")
        await again()
        let width = crumbWidth()
        check(width <= ScopeCrumb.widest + 20, "a path of long names keeps the crumb \(Int(width)) points wide")
        picture("3-long")

        session.exitSketch()
        window.orderOut(nil)
        print("Dimensional: \(failures == 0 ? "every check passed" : "\(failures) checks failed")")
        exit(failures == 0 ? 0 : 1)
    }
}
#endif

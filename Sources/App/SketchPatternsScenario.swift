// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

#if DEBUG && os(macOS)
import AppKit
import DimensionalCore
import SwiftUI
import simd

extension SnapshotLauncher {
    /// Mirror, Linear Pattern and Circular Pattern in the sketch editor,
    /// used the way the window uses them: the same session calls the rail,
    /// the canvas, the card and the keys make. Half an outline is drawn on
    /// the right of the Y axis and the whole sketch mirrored across it; a
    /// hole drawn after is mirrored as it is drawn; the hole selected and
    /// made a grid of three by two; a smaller hole selected and made a
    /// bolt circle of six on the origin; its source dragged out, and the
    /// copies going with it; the grid taken up again by a double-click on
    /// a copy and made four wide; one copy deleted, which skips it. Then
    /// pads the sketch, and checks that the faces swept from the copies
    /// are named after them and that the text reads back the same. Says
    /// what each step made, fails on anything that did not, and writes a
    /// picture of the canvas with the rail, the hint and the card at each.
    ///
    ///     DIMENSIONAL_SCENARIO=sketchpatterns DIMENSIONAL_SNAPSHOT=out Dimensional
    ///         → out-1-mirror.png, … out-6-done.png
    @MainActor
    static func sketchPatternsScenario(output: String) async {
        let document = DimensionalDocument()
        let session = DocumentSession()
        var steps = [String]()
        session.commit = { action, change in
            let before = document.contents
            change(&document.contents)
            if document.contents != before { steps.append(action) }
        }
        let size = CGSize(width: 1200, height: 800)
        session.viewpoint.aspect = Float(size.width / size.height)
        var failures = 0
        func check(_ isTrue: Bool, _ what: String) {
            print("Dimensional: \(isTrue ? "ok" : "FAILED"): \(what)")
            if !isTrue { failures += 1 }
        }
        func fail(_ why: String) -> Never {
            print("Dimensional: scenario failed: \(why)")
            exit(1)
        }
        func isClose(_ a: SIMD2<Double>, _ b: SIMD2<Double>) -> Bool { simd_distance(a, b) < 1e-4 }
        func settle() async {
            session.rebuild(document.contents, fileName: "Scenario")
            try? await Task.sleep(for: .milliseconds(20))
            while session.isBuilding { try? await Task.sleep(for: .milliseconds(5)) }
        }
        var editing: SketchSession {
            guard let editing = session.editing else { fail("no sketch open") }
            return editing
        }
        func copies(of kind: SketchPatternKind? = nil) -> [SketchGeometry] {
            guard let sketch = session.working else { return [] }
            return sketch.geometry.filter { piece in
                guard let copy = piece.copy, let pattern = sketch.pattern(copy.pattern) else { return false }
                return kind == nil || SketchPatternKind(pattern.kind) == kind
            }
        }
        func say(_ step: String) {
            let kinds = Dictionary(grouping: editing.geometry, by: \.kind).map { "\($0.value.count) \($0.key.rawValue)" }.sorted()
            let made = copies().count
            let open = editing.patternEdit.map { " — \($0.kind.title) open, repeating \($0.pattern.sources == .all ? "the whole sketch" : "\(session.working?.pieces(repeatedBy: $0.pattern.id).count ?? 0) pieces")" } ?? ""
            let refused = session.sketchFailure.map { " — refused: \($0)" } ?? ""
            print("Dimensional: \(step): \(kinds.joined(separator: ", ")), \(made) of them copies; \(session.working?.patterns.count ?? 0) operations; \(steps.count) undo steps\(open)\(refused)")
        }
        func click(_ x: Double, _ y: Double, count: Int = 1) {
            session.sketchHover(at: SIMD2(x, y), tolerance: 0.6)
            session.sketchClick(at: SIMD2(x, y), tolerance: 0.6, count: count)
        }
        /// A rail tile's action, found by its id as the window shows it.
        func tap(_ id: String) {
            let window = DocumentView(document: document, session: session)
            guard let item = window.railItems.flatMap({ [$0] + $0.menu }).first(where: { $0.id == id }) else {
                fail("no rail item '\(id)'")
            }
            guard item.isEnabled else { fail("rail item '\(id)' is disabled") }
            item.action()
        }
        /// A key, as the canvas hands it to the window.
        func press(_ key: KeyStroke.Key) {
            let window = DocumentView(document: document, session: session)
            _ = window.handleKey(KeyStroke(key: key, modifiers: []))
        }

        var shot = 0
        func compose(_ canvas: CGImage, with view: some View) async -> CGImage {
            let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
            host.frame = CGRect(origin: .zero, size: size)
            let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isOpaque = false
            window.backgroundColor = .clear
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            try? await Task.sleep(for: .milliseconds(150))
            guard let drawn = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return canvas }
            host.cacheDisplayLessGlass(in: host.bounds, to: drawn)
            guard let over = drawn.cgImage,
                  let context = CGContext(
                      data: nil, width: canvas.width, height: canvas.height, bitsPerComponent: 8, bytesPerRow: 0,
                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  ) else { return canvas }
            let whole = CGRect(x: 0, y: 0, width: canvas.width, height: canvas.height)
            context.draw(canvas, in: whole)
            context.draw(over, in: whole)
            return context.makeImage() ?? canvas
        }
        func picture(_ name: String) async {
            await settle()
            shot += 1
            var appearance = CanvasScene.Appearance()
            appearance.isLight = Self.isLight
            appearance.hiddenPart = session.evaluation.partID(of: editing.featureID)
            appearance.faintCuts = true
            appearance.fade = 1
            do {
                let canvas = try await CanvasSnapshot.render(session.model, viewpoint: session.viewpoint, appearance: appearance, size: size)
                let window = DocumentView(document: document, session: session)
                let over = ZStack {
                    SketchOverlay(session: editing, pointer: session.pointer, viewpoint: session.viewpoint, model: session.model)
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(window.railItems) { item in
                            Label(item.title + (item.keys.isEmpty ? "" : "  " + item.keys.joined()), symbol: item.symbol)
                                .font(.system(size: 11.5, weight: item.isOn ? .semibold : .regular))
                                .foregroundStyle(item.isEnabled ? Color.primary : Color.secondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(RoundedRectangle(cornerRadius: 6).fill(item.isOn ? Color.accentColor.opacity(0.35) : Color.gray.opacity(0.18)))
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    window.hint
                        .padding(.top, 10)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    if let edit = editing.patternEdit {
                        SketchPatternPanel(edit: edit, geometry: editing.geometry, failure: session.sketchFailure, session: session)
                            .environment(\.valueContext, ValueContext(contents: document.contents, report: session.values))
                            .padding(.leading, 190)
                            .padding(.bottom, 14)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                    }
                }
                .environment(\.colorScheme, Self.isLight ? .light : .dark)
                let image = await compose(canvas, with: over)
                let path = "\(output)-\(shot)-\(name).png"
                CanvasSnapshot.writePNG(image, to: URL(fileURLWithPath: path))
                print("Dimensional: wrote \(path)")
            } catch {
                fail(error.localizedDescription)
            }
        }

        session.newSketch(on: PrincipalPlane.xy.placement)
        guard session.editing != nil else { fail("no sketch was opened") }
        await settle()
        // Framed on the outline about to be drawn, which is all there is,
        // once the camera has come round onto the sketch's plane.
        try? await Task.sleep(for: .seconds(DocumentSession.sketchGlideDuration + 0.3))
        var frame = DimensionalBounds()
        frame.expand(to: SIMD3(-48, -32, 0))
        frame.expand(to: SIMD3(48, 32, 0))
        session.viewpoint.fit(frame)

        // Half an outline, its ends on the Y axis.
        session.editing?.tool = .line
        for (x, y) in [(0.0, -25.0), (40, -25), (40, 10), (20, 25), (0, 25)] { click(x, y) }
        click(0, 25, count: 2)
        say("half an outline")

        // Mirror, with nothing selected: the whole sketch, across Y.
        session.editing?.selected = []
        tap("pattern.mirror")
        say("mirror")
        check(editing.patternEdit?.pattern.sources == .all, "Mirror with nothing selected mirrors the whole sketch")
        check(copies(of: .mirror).count == 4, "each of the four lines has its mirror")
        check(copies(of: .mirror).contains { isClose($0.start, SIMD2(-40, -25)) || isClose($0.end, SIMD2(-40, -25)) },
              "the bottom corner is mirrored to (-40, -25)")
        await picture("mirror")
        press(.return)
        say("Return")
        check(editing.patternEdit == nil && steps.last == "Mirror", "Return puts the mirror in as one step")

        // A hole drawn after it is mirrored as it is drawn.
        session.editing?.tool = .circle
        click(8, -17)
        click(10, -17)
        say("a hole drawn")
        check(copies(of: .mirror).contains { $0.kind == .circle && isClose($0.center, SIMD2(-8, -17)) },
              "the hole drawn after the mirror is mirrored too")

        // The hole selected, and a grid of three by two made of it.
        click(10, -17)
        tap("pattern.linear")
        session.updateSketchPattern { pattern in
            pattern.kind = .linear(SketchPattern.Linear(count: 3, spacing: 10, rows: 2, rowSpacing: 10))
        }
        say("linear pattern")
        let grid = copies(of: .linear).map(\.center)
        check(grid.count == 5, "a grid of three by two is the hole and five copies")
        for center in [SIMD2(18.0, -17), SIMD2(28, -17), SIMD2(8, -7), SIMD2(18, -7), SIMD2(28, -7)] {
            check(grid.contains { isClose($0, center) }, "a copy at \(center)")
        }
        await picture("grid")
        session.finishSketchPattern()
        check(copies(of: .mirror).contains { $0.kind == .circle && isClose($0.center, SIMD2(-28, -7)) },
              "the whole-sketch mirror mirrors the grid made after it")
        say("grid done")

        // A smaller hole selected, Circular Pattern by its key, and 6
        // typed: a bolt circle on the origin.
        session.editing?.tool = .circle
        click(6, 0)
        click(7.5, 0)
        click(7.5, 0)
        press(.character("u"))
        check(editing.patternEdit?.kind == .circular, "U takes up Circular Pattern, from the Pattern tile's menu")
        session.updateSketchPattern { pattern in
            guard case var .circular(circular) = pattern.kind else { return }
            circular.count = 6
            pattern.kind = .circular(circular)
        }
        say("circular pattern, 6 typed")
        let bolts = copies(of: .circular)
        check(bolts.count == 5, "six holes: the one drawn and five copies")
        for step in 1..<6 {
            let angle = Double(step) * .pi / 3
            check(bolts.contains { isClose($0.center, SIMD2(cos(angle), sin(angle)) * 6) }, "a bolt hole at \(step * 60)°")
        }
        await picture("bolt-circle")
        session.finishSketchPattern()
        check(session.sketchPatternKind == .circular, "the tile now makes a circular pattern on a click")

        // The bolt circle's source dragged out by its center: the copies go
        // round further out with it.
        session.editing?.tool = .select
        guard let source = editing.geometry.first(where: { $0.kind == .circle && $0.copy == nil && isClose($0.center, SIMD2(6, 0)) }) else {
            fail("no bolt hole to drag")
        }
        guard session.sketchPress(at: SIMD2(6, 0), tolerance: 0.6) else { fail("the bolt hole's center would not move") }
        session.sketchDrag(to: SIMD2(7, 0), ended: false)
        session.sketchDrag(to: SIMD2(8, 0), ended: true)
        say("bolt hole dragged")
        check(isClose(editing.geometry[source.id].center, SIMD2(8, 0)), "the hole dragged is at (8, 0)")
        let around = copies(of: .circular)
        check(around.count == 5 && around.allSatisfy { abs(simd_length($0.center) - 8) < 1e-4 && abs($0.radius - 1.5) < 1e-4 },
              "its five copies went out to a circle of radius 8")

        // A double-click on one of the grid's copies takes the grid up
        // again: four wide now.
        click(30, -7)
        click(30, -7, count: 2)
        say("double-click on a copy")
        check(editing.patternEdit?.kind == .linear && editing.patternEdit?.isNew == false, "the double-click opens the grid to change")
        let tagsBefore = Set(copies(of: .linear).map(\.tag))
        session.updateSketchPattern { pattern in
            pattern.kind = .linear(SketchPattern.Linear(count: 4, spacing: 9, rows: 2, rowSpacing: 10))
        }
        say("four wide")
        check(copies(of: .linear).count == 7, "four by two is the hole and seven copies")
        check(tagsBefore.isSubset(of: Set(copies(of: .linear).map(\.tag))), "the copies there before keep their tags")
        await picture("grid-changed")
        press(.return)

        // One of the grid's copies deleted on its own: that repeat is
        // skipped from then on.
        click(19, -17)
        session.deleteSketchSelection()
        say("a copy deleted")
        let skipped = session.working?.patterns.first { SketchPatternKind($0.kind) == .linear }?.skipped
        check(skipped == [SketchPattern.Instance(1)], "the deleted copy's repeat is skipped")
        session.pointer.clear()
        await picture("done")

        // Out of the sketch, and padded.
        guard let sketchID = session.editing?.featureID else { fail("no sketch to pad") }
        session.finishSketch()
        guard let pad = document.contents.sweep(sketchID, as: .pad) else { fail("the sketch could not be padded") }
        await settle()
        let state = session.state(of: pad.id)
        print(String(format: "Dimensional: padded: volume %.3f%@", state?.info?.volume ?? -1, state?.error.map { " error: \($0)" } ?? ""))
        check(state?.error == nil, "the mirrored outline with its holes pads")
        guard case let .sketch(finished) = document.contents.feature(sketchID)?.kind else { fail("the sketch is gone") }
        let names = Set(state?.topology?.faces.flatMap(\.names) ?? [])
        let swept = finished.geometry.filter { $0.copy != nil && !$0.isConstruction }
        check(!swept.isEmpty && swept.allSatisfy { names.contains("\(pad.name).\($0.name)") },
              "every copy in the profile names the face swept from it (\(swept.count) of them)")
        let text = document.contents.script
        let read = try? DocumentContents(script: text)
        check(read?.script == text, "the text reads back the same")
        for line in text.split(separator: "\n") where line.contains("Pattern(") || line.contains("mirror(") {
            print("Dimensional: text: \(line.trimmingCharacters(in: .whitespaces))")
        }
        print("Dimensional: \(failures == 0 ? "all checks passed" : "\(failures) checks failed")")
        exit(failures == 0 ? 0 : 1)
    }
}
#endif

// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

#if DEBUG && os(macOS)
import AppKit
import DimensionalCore
import SwiftUI
import simd

extension SnapshotLauncher {
    /// Types over the sizes of a drawing that dimensions itself, the way
    /// the window does, and checks that the model changes and the drawing
    /// does not. A plate 40 by 20 is padded 5, its width the named value
    /// `plate width`, with a hole through it and a corner rounded.
    ///
    /// The pad's 5 typed over as 3 makes the plate thinner, and the same
    /// dimension says 3. The width typed over as 45 sets `plate width`.
    /// The height, made to follow a calculation, is not opened, and why is
    /// said. On the drawing in inches, 1 typed over the height is an inch.
    /// The round typed over as 500 cannot be built, and is taken back.
    /// Through it all the drawing dimensions itself, and its text is as
    /// it was. Writes a picture of the sheet at the start and the end,
    /// and of the window's sheet and inspector with the pad's size opened
    /// for typing over and with the height's refused.
    ///
    ///     DIMENSIONAL_SCENARIO=drawingdriving DIMENSIONAL_SNAPSHOT=out Dimensional
    ///         → out-1-before.png, out-2-field-sheet.png, out-3-field-inspector.png,
    ///           out-4-refused-sheet.png, out-5-refused-inspector.png, out-6-after.png
    @MainActor
    static func drawingDrivingScenario(output: String) async {
        var failures = 0
        func check(_ isTrue: Bool, _ what: String) {
            print("Dimensional: \(isTrue ? "ok" : "FAILED"): \(what)")
            if !isTrue { failures += 1 }
        }
        func fail(_ why: String) -> Never {
            print("Dimensional: scenario failed: \(why)")
            exit(1)
        }

        let text = """
        @settings(defaultLengthUnit = mm)

        Bracket = body() {
          outline = sketch(on = XY) {
            bottom = line(start = [0, 0], end = [38, 1])
            right = line(start = [38, 1], end = [41, 19])
            top = line(start = [41, 19], end = [1, 22])
            left = line(start = [1, 22], end = [0, 0])
            coincident([bottom.end, right.start])
            coincident([right.end, top.start])
            coincident([top.end, left.start])
            coincident([left.end, bottom.start])
            coincident([bottom.start, ORIGIN])
            horizontal(bottom)
            horizontal(top)
            vertical(left)
            vertical(right)
            horizontalDistance([bottom.start, bottom.end], var 40 <= plate width)
            verticalDistance([bottom.start, top.end], 20)
          }
          plate = extrude(outline, length = 5)
          hole = sketch(on = offsetPlane(XY, offset = 5)) {
            c = circle(center = [10, 10], radius = 3)
            diameter(c, 8)
            horizontalDistance([ORIGIN, c.center], 12)
            verticalDistance([ORIGIN, c.center], 10)
          }
          bore = extrudeCut(hole)
          rounded = fillet(radius = 2, edges = [edge(plate.bottom, plate.right)])
        }
        """
        guard var contents = try? DocumentContents(script: text),
              let rounded = contents.features.first(where: { $0.name == "rounded" })
        else { fail("the plate's text did not read") }
        contents.values = "plate width = 40 mm\n"
        contents.resolveValues()
        var drawing = contents.addDrawing(of: [rounded.id], extents: SIMD3(40, 20, 5))
        drawing.isAutomatic = true
        contents.drawings = [drawing]
        let sheetText = { (contents: DocumentContents) in contents.script.components(separatedBy: "\n").filter { $0.contains("drawing") || $0.contains("view(") } }
        let drawnAs = sheetText(contents)

        let session = DocumentSession()
        // As the window's edit does: the change, then the values worked
        // out since before it; and each step kept, for Undo.
        var steps = [(action: String, before: DocumentContents)]()
        session.commit = { action, change in
            let before = contents
            change(&contents)
            contents.resolveValues(since: before)
            if contents != before { steps.append((action, before)) }
        }
        session.takeBackDrawingEdit = {
            guard let last = steps.last, last.action == DrawingEdit.action else { return false }
            contents = last.before
            steps.removeLast()
            return true
        }
        /// Builds the document, and the open drawing's views from it.
        func settle() async {
            session.rebuild(contents, fileName: "Scenario")
            try? await Task.sleep(for: .milliseconds(20))
            while session.isBuilding { try? await Task.sleep(for: .milliseconds(5)) }
            // What the build took back is built in its turn.
            if session.built != contents {
                session.rebuild(contents, fileName: "Scenario")
                try? await Task.sleep(for: .milliseconds(20))
                while session.isBuilding { try? await Task.sleep(for: .milliseconds(5)) }
            }
            session.openDrawing = drawing.id
            session.refreshDrawing(in: contents)
            try? await Task.sleep(for: .milliseconds(20))
            var waited = 0
            while session.isProjecting || session.drawingGeometry.views.isEmpty, waited < 6000 {
                try? await Task.sleep(for: .milliseconds(5))
                waited += 1
            }
        }
        /// The drawing as the window shows it.
        func shown() -> Drawing {
            guard let current = contents.drawing(drawing.id) else { fail("the drawing went") }
            return current.resolved(in: session.drawingGeometry)
        }
        func said(_ shown: Drawing) -> [String: [String]] {
            var said = [String: [String]]()
            let geometry = session.drawingGeometry
            for dimension in shown.dimensions {
                guard let view = shown.view(dimension.view), let measure = geometry.measure(dimension, on: view) else { continue }
                said[view.name, default: []].append(Drawing.text(of: dimension, measuring: measure, figures: shown.figures))
            }
            return said.mapValues { $0.sorted() }
        }
        /// The dimension made from a driver, as the sheet now shows it.
        func dimension(_ driver: String) -> Drawing.Dimension {
            guard let found = shown().dimensions.first(where: { $0.driver == driver }) else { fail("no dimension gives \(driver)") }
            return found
        }
        /// Double-clicks a size and types over it, as the sheet does;
        /// gives why not, where it is not opened or not taken.
        func type(_ text: String, over driver: String) -> String? {
            let sheet = shown(), picked = dimension(driver)
            session.beginDrawingEdit(picked, on: sheet, in: contents)
            guard let edit = session.drawingEdit else { return session.drawingNotice ?? "not opened" }
            guard let figure = contents.figure(edit.part, of: picked, on: sheet, in: session.drawingGeometry) else { return "no size" }
            return session.typeOver(figure, of: picked.id, with: text, on: sheet)
        }
        var shot = 0
        func picture(_ name: String) {
            shot += 1
            let sheet = shown().rendered(session.drawingGeometry)
            let perMillimeter = 4.0
            let width = Int(sheet.size.x * perMillimeter), height = Int(sheet.size.y * perMillimeter)
            guard let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { fail("no room to draw the sheet") }
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.scaleBy(x: perMillimeter, y: perMillimeter)
            sheet.draw(in: context, ink: CGColor(gray: 0, alpha: 1), finest: 0.5 / perMillimeter)
            guard let image = context.makeImage() else { fail("the sheet did not draw") }
            let path = "\(output)-\(shot)-\(name).png"
            CanvasSnapshot.writePNG(image, to: URL(fileURLWithPath: path))
            print("Dimensional: wrote \(path)")
        }

        /// A view as the window draws it, off the screen.
        func pictured(_ view: some View, _ size: CGSize, _ name: String) async {
            shot += 1
            let content = view
                .frame(width: size.width, height: size.height)
                .background(Color(nsColor: .windowBackgroundColor))
                .environment(\.colorScheme, .light)
            let host = NSHostingView(rootView: content)
            host.appearance = NSAppearance(named: .aqua)
            host.frame = CGRect(origin: .zero, size: size)
            let frame = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            frame.contentView = host
            host.layoutSubtreeIfNeeded()
            try? await Task.sleep(for: .milliseconds(300))
            guard let drawn = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { fail("nothing was drawn") }
            host.cacheDisplayLessGlass(in: host.bounds, to: drawn)
            guard let image = drawn.cgImage else { fail("nothing was drawn") }
            let path = "\(output)-\(shot)-\(name).png"
            CanvasSnapshot.writePNG(image, to: URL(fileURLWithPath: path))
            print("Dimensional: wrote \(path)")
        }
        /// The sheet as the window has it, and the drawing's inspector.
        func window(_ name: String) async {
            guard let current = contents.drawing(drawing.id) else { fail("the drawing went") }
            await pictured(
                DrawingSheetView(drawing: current, session: session, contents: contents) { _, _ in },
                CGSize(width: 1300, height: 860), "\(name)-sheet"
            )
            await pictured(
                Form {
                    DrawingInspector(drawing: current, contents: contents, session: session, change: { _, _ in }, export: { _ in })
                }
                .formStyle(.grouped),
                CGSize(width: 320, height: 1500), "\(name)-inspector"
            )
        }

        await settle()
        let first = shown()
        check(said(first)["front"] == ["5"] && said(first)["top"] == ["10", "12", "20", "40", "R2", "⌀8"],
              "the drawing says what the history drives: \(said(first))")
        picture("before")

        // A double-click on the pad's 5 opens a field where it stands,
        // found by where the figures are on the sheet.
        let pad = dimension("plate/length")
        let laid = first.rendered(session.drawingGeometry)
        if let room = laid.dimensions[pad.id] {
            check(laid.dimension(at: room.middle) == pad.id, "a press on the pad's figures finds its dimension")
        } else {
            check(false, "the pad's figures have a place on the sheet")
        }
        session.beginDrawingEdit(pad, on: first, in: contents)
        check(session.drawingEdit == DrawingEdit(dimension: pad.id, part: .size) && session.drawingDimension == pad.id,
              "and opens it for typing over, picked")
        await window("field")
        session.drawingEdit = nil

        // The pad, typed over: thinner, and the same dimension says so.
        check(type("3", over: "plate/length") == nil, "the pad's 5 is typed over as 3")
        check(session.drawingEdit == nil && session.drawingTyped?.text == "3", "what was typed stands in until the sheet says it")
        check(steps.map(\.action) == [DrawingEdit.action], "as one step: \(steps.map(\.action))")
        await settle()
        check(said(shown())["front"] == ["3"], "the sheet says 3: \(said(shown())["front"] ?? [])")
        check(dimension("plate/length").id == pad.id, "by the dimension it was")
        check(contents.drawing(drawing.id)?.isAutomatic == true && contents.drawing(drawing.id)?.dimensions.isEmpty == true,
              "and the drawing still dimensions itself")

        // The width, which is a named value: the value is what changes.
        check(type("45", over: "outline/DistanceX(0.1,0.2)") == nil, "the width's 40 is typed over as 45")
        check(contents.values == "plate width = 45 mm\n", "which sets plate width: \(contents.values.debugDescription)")
        await settle()
        check(said(shown())["top"]?.contains("45") == true, "and the sheet says 45: \(said(shown())["top"] ?? [])")

        // A size that follows a calculation is not opened.
        if let index = contents.features.firstIndex(where: { $0.name == "outline" }),
           case var .sketch(sketch) = contents.features[index].kind,
           let height = sketch.constraints.first(where: { $0.type == "DistanceY" }) {
            sketch.setFormula("plate width / 2.25", constraint: height.id)
            contents.features[index].kind = .sketch(sketch)
            contents.resolveValues()
        }
        await settle()
        let before = contents
        let why = type("30", over: "outline/DistanceY(0.1,2.2)")
        check(why == "It follows a calculation, in outline: = plate width / 2.25. Change the calculation in the model.",
              "a size that follows a calculation is not opened, and says the calculation: \(why ?? "opened")")
        check(session.drawingEdit == nil && contents == before, "and nothing changes")
        await window("refused")

        // In inches, a size is typed in inches.
        if let index = contents.features.firstIndex(where: { $0.name == "outline" }),
           case var .sketch(sketch) = contents.features[index].kind,
           let height = sketch.constraints.first(where: { $0.type == "DistanceY" }) {
            sketch.setFormula(nil, constraint: height.id)
            contents.features[index].kind = .sketch(sketch)
        }
        if let index = contents.drawings.firstIndex(where: { $0.id == drawing.id }) { contents.drawings[index].units = .inch }
        await settle()
        let inches = shown()
        if let figure = contents.figure(of: dimension("outline/DistanceY(0.1,2.2)"), on: inches, in: session.drawingGeometry) {
            check(inches.figures.entryText(of: figure) == "0.78740157", "the field opens with the whole of the size: \(inches.figures.entryText(of: figure))")
        } else {
            check(false, "the height says a size")
        }
        check(type("1", over: "outline/DistanceY(0.1,2.2)") == nil, "1 is typed over the height")
        await settle()
        check(said(shown())["top"]?.contains("1.000") == true, "which is an inch: \(said(shown())["top"] ?? [])")
        if let index = contents.drawings.firstIndex(where: { $0.id == drawing.id }) { contents.drawings[index].units = .millimeter }
        await settle()

        // A round the plate cannot have is taken back, and why is said.
        let sound = contents
        let stepsBefore = steps.count
        check(type("500", over: "rounded/size") == nil, "the round's 2 is typed over as 500")
        check(contents != sound, "which the number takes")
        await settle()
        check(contents == sound && steps.count == stepsBefore, "but the model cannot be built with it, and it is taken back")
        check(session.drawingNotice?.hasPrefix("The model could not be built with 500, which is taken back.") == true,
              "and the sheet says why: \(session.drawingNotice ?? "nothing")")
        check(said(shown())["top"]?.contains("R2") == true, "the round is 2 still: \(said(shown())["top"] ?? [])")

        // Nothing of it reached the drawing.
        check(sheetText(contents) == drawnAs, "the drawing's text is as it was")
        check(contents.drawing(drawing.id)?.isAutomatic == true, "and it dimensions itself still")
        picture("after")

        print("Dimensional: \(failures == 0 ? "all checks passed" : "\(failures) check(s) failed")")
        exit(failures == 0 ? 0 : 1)
    }
}
#endif

// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

#if DEBUG && os(macOS)
import AppKit
import DimensionalCore
import SwiftUI

extension SnapshotLauncher {
    /// The sidebar's renaming, through the keys and the clicks as a person
    /// makes them, on the list itself in a window of its own (never brought
    /// in front): a part picked and Return pressed types over its name, and
    /// Return again keeps what was typed; a body's Rename from its menu
    /// does the same; a body's Origin row picked by ↓ has its axes and its
    /// point drawn, and → and ← open and shut it; Escape leaves a name as it was; and the arrow keys
    /// move in the name being typed rather than folding the tree. Any
    /// row's name is typed over by a click on it once the row is picked —
    /// click, pause, click — and a double click is still a double click.
    /// A render's row is as tall as its small picture, and as tall while
    /// the picture is still being made; and its name is typed over when
    /// asked. (That a click on the picture or the name
    /// opens the row is SwiftUI's to deliver, and is not delivered in a
    /// window that is not in front: it is not tried here.) Then the inspector in
    /// a window whose content runs under its title bar, as the window's
    /// does, with the build spinner up: out-1-inspector.png.
    ///
    ///     DIMENSIONAL_SCENARIO=sidebar DIMENSIONAL_SNAPSHOT=out Dimensional
    @MainActor
    static func sidebarScenario(output: String) async {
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

        // A plate, a body, and a block in a part.
        var outline = Feature.Sketch()
        let corners = [SIMD2(0.0, 0), SIMD2(60, 0), SIMD2(60, 60), SIMD2(0, 60)]
        for index in 0..<4 { outline.add(.line(from: corners[index], to: corners[(index + 1) % 4])) }
        let sketch = document.contents.add(.sketch(outline), named: "Sketch")
        var extrude = Feature.Extrude(sketch: sketch.id)
        extrude.extent = .length(10)
        let pad = document.contents.add(.extrude(extrude), named: "Pad")
        var box = Feature.Box()
        box.corner = Placement(position: SIMD3(80, 0, 0))
        let block = document.contents.add(.box(box), named: "Block")
        let part = document.contents.group([block.id], named: "Part")
        await settle()
        guard let plate = document.contents.body(containing: pad.id), plate.isShown else { fail("the plate is no body") }
        // And a render of it, whose small picture is made once the list is up.
        let render = ExportRender(name: "Render", viewpoint: session.viewpoint, isLight: true, size: CGSize(width: 3, height: 2))
        document.contents.exports.renders.append(render)

        // The list, as the window has it, with what it renames written down.
        var renamedParts = [(UUID, String)]()
        var renamedBodies = [(UUID, String)]()
        var renamedFeatures = [(UUID, String)]()
        var renamedRenders = [(UUID, String)]()
        let list = FeatureList(
            contents: document.contents, session: session,
            toggleHidden: { _ in }, toggleSuppressed: { _ in }, delete: { _ in },
            renameBody: { renamedBodies.append(($0, $1)) },
            renamePart: { renamedParts.append(($0, $1)) },
            renameFeature: { renamedFeatures.append(($0, $1)) },
            openRender: { session.openRender = $0 },
            renameRender: { renamedRenders.append(($0, $1)) }
        )
        let host = NSHostingView(rootView: list.frame(width: 300, height: 500))
        let window = NSWindow(
            contentRect: CGRect(x: -4000, y: -4000, width: 300, height: 500),
            styleMask: [.titled], backing: .buffered, defer: false
        )
        window.contentView = host
        window.orderFrontRegardless()
        window.makeKey()
        host.layoutSubtreeIfNeeded()
        try? await Task.sleep(for: .milliseconds(300))

        func table(in view: NSView) -> NSTableView? {
            if let table = view as? NSTableView { return table }
            for child in view.subviews { if let found = table(in: child) { return found } }
            return nil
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
        /// The name being typed, when a field has the keys.
        var field: NSTextView? { window.firstResponder as? NSTextView }
        func type(_ text: String) {
            guard let field else { return }
            field.selectAll(nil)
            field.insertText(text, replacementRange: field.selectedRange())
        }
        guard let rows = table(in: host) else { fail("the list has no table") }

        // The render's row holds the space of its small picture while the
        // picture is made, so that nothing moves when it comes.
        let waiting = rows.rect(ofRow: rows.numberOfRows - 1).height
        await settle()
        session.exporter.refreshPreviews(of: session)
        for _ in 0..<400 {
            try? await Task.sleep(for: .milliseconds(50))
            if session.exporter.previews[Exporter.previewKey(render)] != nil { break }
        }
        try? await Task.sleep(for: .milliseconds(300))
        let pictured = rows.rect(ofRow: rows.numberOfRows - 1).height
        check(waiting > 60 && abs(waiting - pictured) < 1,
              "a render's row is as tall while its picture is made as once it has it: \(Int(waiting)) and \(Int(pictured)) points")

        // A part picked, and Return.
        session.selection = [part.id]
        try? await Task.sleep(for: .milliseconds(200))
        window.makeFirstResponder(rows)
        await key(36, "\r")
        check(session.renamingRow == part.id, "Return on the part's row asks for its name to be typed over")
        check(field?.string == "Part", "the part's name is up to be typed over: \(field?.string ?? "no field")")
        // The arrows are the name's while it is typed.
        let collapsed = session.collapsedRows
        let expanded = session.expandedRows
        await key(123, String(UnicodeScalar(NSLeftArrowFunctionKey)!))
        check(session.collapsedRows == collapsed && session.expandedRows == expanded, "← moves in the name, and folds nothing")
        type("Bracket")
        await key(36, "\r")
        check(renamedParts.count == 1 && renamedParts.first?.0 == part.id && renamedParts.first?.1 == "Bracket",
              "Return keeps what was typed: \(renamedParts.map(\.1))")
        check(session.renamingRow == nil && field == nil, "and the name is a name again")

        // The body's Rename, from its menu.
        session.selection = [plate.tip]
        session.bodySelection = [plate.tip]
        try? await Task.sleep(for: .milliseconds(200))
        session.renamingBody = plate.base
        try? await Task.sleep(for: .milliseconds(300))
        check(field?.string == plate.label, "the body's Rename puts its name up: \(field?.string ?? "no field")")
        type("Base Plate")
        await key(36, "\r")
        check(renamedBodies.count == 1 && renamedBodies.first?.0 == plate.base && renamedBodies.first?.1 == "Base Plate",
              "the body is renamed: \(renamedBodies.map(\.1))")
        check(renamedFeatures.isEmpty && !session.isRenamingRow, "and not the feature it begins with, which has a name of its own")

        // Escape leaves it.
        session.selection = [part.id]
        session.bodySelection = []
        try? await Task.sleep(for: .milliseconds(200))
        window.makeFirstResponder(rows)
        await key(36, "\r")
        type("Never Mind")
        await key(53, "\u{1b}")
        check(renamedParts.count == 1 && session.renamingRow == nil, "Escape leaves the name as it was")
        // Return on any other row types over its name too.
        session.selection = [sketch.id]
        try? await Task.sleep(for: .milliseconds(200))
        window.makeFirstResponder(rows)
        await key(36, "\r")
        check(session.renamingRow == sketch.id && field?.string == "Sketch", "Return on a sketch's row types over its name")
        await key(53, "\u{1b}")
        check(session.renamingRow == nil && renamedFeatures.isEmpty, "and Escape leaves it")

        // MARK: The Origin row

        // ↓ from the body's row is to its Origin, which is picked as any
        // row is, and nothing else with it; while it is, its axes and its
        // point are to be drawn where the body stands, and no planes.
        func arrow(_ code: UInt16, _ character: Int) async {
            guard let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [.function, .numericPad],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                characters: String(UnicodeScalar(character)!), charactersIgnoringModifiers: String(UnicodeScalar(character)!),
                isARepeat: false, keyCode: code
            ) else { return }
            window.sendEvent(event)
            try? await Task.sleep(for: .milliseconds(200))
        }
        session.selection = [plate.tip]
        session.bodySelection = [plate.tip]
        try? await Task.sleep(for: .milliseconds(200))
        window.makeFirstResponder(rows)
        check(session.originMarks(in: document.contents).isEmpty, "no origin is drawn with the body picked")
        await arrow(125, NSDownArrowFunctionKey)
        check(session.pickedOriginRows == [plate.base] && session.selection.isEmpty && session.pickedOrigins.isEmpty,
              "↓ from the body's row picks its Origin, alone")
        let whole = session.originMarks(in: document.contents)
        check(whole.map(\.origin) == [.x, .y, .z, .origin] && whole.allSatisfy(\.isBold),
              "its axes and its point are drawn: \(whole.map(\.origin.rowTitle))")
        check(session.deletion(in: document.contents).isEmpty && session.datumPicks().isEmpty && session.pickedOriginPlane == nil,
              "Delete has nothing to take out, and no tool starts from it")
        let originRow = "origin-\(plate.base.uuidString)"
        await arrow(124, NSRightArrowFunctionKey)
        check(session.expandedRows.contains(originRow), "→ opens it")
        await arrow(123, NSLeftArrowFunctionKey)
        check(!session.expandedRows.contains(originRow), "and ← shuts it")
        // Its eye open as well, its planes are drawn with them, faint; the
        // eye goes on drawing it when it is let go of.
        session.toggleOriginShown(plate.base, in: document.contents)
        check(session.originMarks(in: document.contents).count { $0.isBold } == 4
                  && session.originMarks(in: document.contents).count == 7, "with its eye open, all seven are, and only those four bold")
        await arrow(125, NSDownArrowFunctionKey)
        check(session.pickedOriginRows.isEmpty && !session.selection.isEmpty, "↓ again picks the next row and lets go of it")
        check(session.originMarks(in: document.contents).count == 7 && !session.originMarks(in: document.contents).contains(where: \.isBold),
              "and its eye still draws it")
        session.toggleOriginShown(plate.base, in: document.contents)
        check(session.originMarks(in: document.contents).isEmpty, "until that is shut too")
        // While a reference is being picked it is not one, and is left.
        session.selection = [plate.tip]
        session.bodySelection = [plate.tip]
        try? await Task.sleep(for: .milliseconds(200))
        session.toggleReferencePick(ReferencePick(
            feature: plate.tip, slot: "scenario", wants: .solid, isMany: false, prompt: "Click a solid.", takesPlanes: true
        )) { _, _ in nil }
        await arrow(125, NSDownArrowFunctionKey)
        check(session.referencePick != nil && session.selection == [plate.tip] && session.pickedOriginRows.isEmpty,
              "while a reference is being picked, its row ends neither the picking nor what is selected")
        session.endReferencePick()
        // Something picked on the canvas lets go of it.
        session.selection = []
        session.bodySelection = []
        session.pickedOriginRows = [plate.base, part.id]
        check(session.originMarks(in: document.contents).count == 8, "a body's and a part's picked together are both drawn")
        session.selection = [part.id]
        check(session.pickedOriginRows.isEmpty, "and something picked on the canvas lets go of them")
        session.selection = [sketch.id]
        try? await Task.sleep(for: .milliseconds(200))

        // MARK: Click, pause, click

        // This window is never in front, so a click in it is not the
        // list's to pick a row by or a row's to open by: those are tried
        // in the app's own window (`DIMENSIONAL_WINDOW_PROBE=sidebar`).
        // What is told here is what watches the clicks go by.

        /// A click where a person would make one, through the application,
        /// as the mouse's own are sent: the button down, and its coming up
        /// there for the list to find, which follows the mouse itself from
        /// the press and would wait for it for ever.
        func click(_ point: NSPoint, count: Int = 1) async {
            func mouse(_ type: NSEvent.EventType) -> NSEvent? {
                NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: count, pressure: 1
                )
            }
            guard let down = mouse(.leftMouseDown), let up = mouse(.leftMouseUp) else { return }
            NSApp.postEvent(up, atStart: false)
            NSApp.sendEvent(down)
            try? await Task.sleep(for: .milliseconds(120))
        }
        func marks(in view: NSView) -> [NameMarkView] {
            ((view as? NameMarkView).map { [$0] } ?? []) + view.subviews.flatMap { marks(in: $0) }
        }
        func middle(of view: NSView) -> NSPoint { view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil) }
        let pause = NSEvent.doubleClickInterval + 0.35
        func rest(_ seconds: Double) async { try? await Task.sleep(for: .milliseconds(Int(seconds * 1000))) }

        // On the name of the row already picked, one click, left alone.
        window.makeFirstResponder(rows)
        try? await Task.sleep(for: .milliseconds(200))
        check(marks(in: host).count >= 4, "every row's name can be clicked on: \(marks(in: host).count) names")
        check(marks(in: host).filter { $0.isReady() }.count == 1, "and one of them is the name of the row picked")
        if let name = marks(in: host).first(where: { $0.isReady() }) {
            check(host.hitTest(host.convert(middle(of: name), from: nil)) !== name, "what marks a name takes no click itself")
            await click(middle(of: name))
            check(!session.isRenamingRow && field == nil, "a click on the name of the row picked waits, in case it is half of a double click")
            await rest(pause)
            check(session.renamingRow == sketch.id && field?.string == "Sketch",
                  "and then its name is up to be typed over: \(field?.string ?? "no field")")
            let collapsed = session.collapsedRows
            await key(123, String(UnicodeScalar(NSLeftArrowFunctionKey)!))
            check(session.collapsedRows == collapsed, "the arrows are the name's, asked for this way too")
            type("Outline")
            await key(36, "\r")
            check(renamedFeatures.count == 1 && renamedFeatures.first?.0 == sketch.id && renamedFeatures.first?.1 == "Outline",
                  "Return keeps what was typed: \(renamedFeatures.map(\.1))")
            check(!session.isRenamingRow && field == nil, "and the name is a name again")
        } else {
            check(false, "the picked row's name is found")
        }
        // A double click on it is a double click, and types over nothing.
        window.makeFirstResponder(rows)
        if let name = marks(in: host).first(where: { $0.isReady() }) {
            await click(middle(of: name))
            await click(middle(of: name), count: 2)
            await rest(pause)
            check(field == nil && !session.isRenamingRow, "a double click on a name types over nothing")
            // Nor a click that something else follows before the wait is up.
            await click(middle(of: name))
            await click(NSPoint(x: 150, y: 20))
            await rest(pause)
            check(field == nil && !session.isRenamingRow, "nor a click that another, anywhere, follows")
        } else {
            check(false, "the picked row's name is found again")
        }
        // On the name of a row that is not the one picked, a click is the
        // list's, to pick the row by.
        if let other = marks(in: host).first(where: { !$0.isReady() }) {
            await click(middle(of: other))
            await rest(pause)
            check(field == nil && !session.isRenamingRow, "a click on the name of a row not picked types over nothing")
        } else {
            check(false, "another row's name is found")
        }
        // A drawing's sheet up in place of the model, made after the list,
        // which keeps the rows it was made with. A pick in the model's rows
        // is a pick in the model and puts the sheet away: the next row,
        // by ↓, which picks through the list as a click does (this window
        // is not the key one, and a click sent to it picks nothing).
        let sheet = document.contents.addDrawing(of: [pad.id], extents: SIMD3(60, 60, 10))
        session.openDrawing = sheet.id
        window.makeFirstResponder(rows)
        try? await Task.sleep(for: .milliseconds(200))
        let pickedBefore = session.selection
        let down = String(UnicodeScalar(NSDownArrowFunctionKey)!)
        if let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [.function, .numericPad], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, characters: down,
            charactersIgnoringModifiers: down, isARepeat: false, keyCode: 125
        ) {
            window.sendEvent(event)
        }
        try? await Task.sleep(for: .milliseconds(300))
        check(!session.selection.isEmpty && session.selection != pickedBefore && session.openDrawing == nil,
              "a pick in the model's rows puts the drawing's sheet away for the model: "
                  + "\(session.selection.compactMap { document.contents.feature($0)?.label }) picked, "
                  + "the sheet \(session.openDrawing == nil ? "put away" : "still up")")
        // Picked from the sheet, as a dimension's intent link picks what
        // gives it, the sheet stays up.
        session.openDrawing = sheet.id
        session.selection = [pad.id]
        try? await Task.sleep(for: .milliseconds(200))
        check(session.openDrawing == sheet.id, "picked from the sheet, as a dimension's intent link picks, the sheet stays up")
        session.openDrawing = nil
        // With more than one thing picked, a click on a name is not a rename.
        session.selection = [sketch.id, part.id]
        try? await Task.sleep(for: .milliseconds(200))
        check(marks(in: host).allSatisfy { !$0.isReady() }, "with two rows picked, no name is waiting for a click")
        // A body's name, the body picked.
        session.selection = [plate.tip]
        session.bodySelection = [plate.tip]
        try? await Task.sleep(for: .milliseconds(200))
        window.makeFirstResponder(rows)
        if let name = marks(in: host).first(where: { $0.isReady() }) {
            await click(middle(of: name))
            await rest(pause)
            check(session.renamingBody == plate.base && session.renamingRow == nil && field?.string == plate.label,
                  "a click on the name of the body picked types over the body's name: \(field?.string ?? "no field")")
            await key(53, "\u{1b}")
            check(!session.isRenamingRow && renamedBodies.count == 1, "and Escape leaves it")
        } else {
            check(false, "the picked body's name is found")
        }

        // A render's row is as tall as its small picture; asked to, its
        // name is typed over, and Return is the name's, whatever the list
        // has picked.
        session.selection = [sketch.id]
        session.bodySelection = []
        try? await Task.sleep(for: .milliseconds(200))
        window.makeFirstResponder(rows)
        check(session.exporter.previews[Exporter.previewKey(render)] != nil, "the render has its small picture")
        let row = rows.rect(ofRow: rows.numberOfRows - 1)
        check(row.height > 60, "its row is as tall as its picture: \(Int(row.height)) points")
        session.renamingRow = render.id
        try? await Task.sleep(for: .milliseconds(300))
        check(field?.string == "Render", "asked to, a render's name is up to be typed over: \(field?.string ?? "no field")")
        type("Hero")
        await key(36, "\r")
        check(renamedRenders.count == 1 && renamedRenders.first?.0 == render.id && renamedRenders.first?.1 == "Hero",
              "Return keeps what was typed: \(renamedRenders.map(\.1))")
        check(!session.isRenamingRow && renamedFeatures.count == 1, "and asks for no other name")
        session.openRender = nil
        window.orderOut(nil)

        // The inspector in a window whose content runs under the title
        // bar, the spinner up in its corner.
        session.selection = [pad.id]
        session.bodySelection = []
        BuildSpinner.isAlwaysShown = true
        let inspector = InspectorView(contents: document.contents, session: session, update: { _, _ in })
            .environment(\.valueContext, ValueContext(contents: document.contents, feature: pad.id, report: session.values))
        let panel = CGSize(width: 320, height: 520)
        let inspectorHost = NSHostingView(rootView: inspector.frame(width: panel.width, height: panel.height))
        let holder = NSWindow(
            contentRect: CGRect(origin: CGPoint(x: -4000, y: -4000), size: panel),
            styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false
        )
        holder.titlebarAppearsTransparent = true
        holder.contentView = inspectorHost
        holder.orderFrontRegardless()
        inspectorHost.layoutSubtreeIfNeeded()
        try? await Task.sleep(for: .milliseconds(400))
        print("Dimensional: the title bar covers the top \(Int(inspectorHost.safeAreaInsets.top)) points")
        if let drawn = inspectorHost.bitmapImageRepForCachingDisplay(in: inspectorHost.bounds) {
            inspectorHost.cacheDisplayLessGlass(in: inspectorHost.bounds, to: drawn)
            if let image = drawn.cgImage {
                let path = "\(output)-1-inspector.png"
                CanvasSnapshot.writePNG(image, to: URL(fileURLWithPath: path))
                print("Dimensional: wrote \(path)")
            }
        }
        holder.orderOut(nil)

        print("Dimensional: \(failures == 0 ? "every check passed" : "\(failures) checks failed")")
        exit(failures == 0 ? 0 : 1)
    }
}
#endif

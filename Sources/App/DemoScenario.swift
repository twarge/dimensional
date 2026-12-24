// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

#if DEBUG && os(macOS)
import AppKit
import DimensionalCore
import SwiftUI

/// The Widget opened as the button below the Open panel opens it with no
/// document open, which is what File ▸ Open The Widget Demo does, in a
/// window of its own, and checked: that the menu has the item and the
/// panel the button; that what opens is an untitled copy named The
/// Widget, saved nowhere, and the package in the application is as it
/// was; that it builds with no feature failing; that its five drawings
/// and six studies are there, and each drawing draws something that was
/// built. Pictures: out-panel.png, the Open panel with its button, where
/// the screen can be taken; out-model.png, the model as the canvas draws
/// it, light, and out-model-dark.png; out-sheet.png, its first drawing's
/// sheet.
///
///     DIMENSIONAL_SCENARIO=demo DIMENSIONAL_SNAPSHOT=out Dimensional
@MainActor
enum DemoScenario {
    static var isAsked: Bool { ProcessInfo.processInfo.environment["DIMENSIONAL_SCENARIO"] == "demo" }
    private static var output: String { ProcessInfo.processInfo.environment["DIMENSIONAL_SNAPSHOT"] ?? "demo" }
    /// The package's files before it was opened, and the document opened.
    private static var before: [String: Data]?
    private static weak var opened: NSDocument?
    private static var isRunning = false
    private static var failures = 0

    private static func check(_ isTrue: Bool, _ what: String) {
        print("Dimensional: \(isTrue ? "ok" : "FAILED"): \(what)")
        if !isTrue { failures += 1 }
    }

    private static func fail(_ why: String) -> Never {
        print("Dimensional: scenario failed: \(why)")
        exit(1)
    }

    /// From the launcher, once the app has launched: opens the demo.
    static func start() async {
        guard let bundled = DemoDocument.bundled else { fail("the application has no \(DemoDocument.name).dimensional") }
        before = try? DocumentPackage(directory: bundled).files
        check(before?.keys.contains("model.cadmium") == true, "the package in the application is read: \(before?.count ?? 0) files")
        // A window the app opens by itself as it launches, an untitled
        // document, is let open first and then closed, so that the demo's
        // is the only one.
        try? await Task.sleep(for: .milliseconds(800))
        for document in NSDocumentController.shared.documents { document.close() }
        try? await Task.sleep(for: .milliseconds(300))

        // File ▸ Open The Widget Demo.
        let items = NSApp.mainMenu?.items.compactMap(\.submenu).flatMap(\.items) ?? []
        let item = items.first { $0.title == DemoDocumentCommands.title }
        check(item != nil, "the File menu has \(DemoDocumentCommands.title)")
        // The Open panel, with no document open, as the Mac shows it at
        // launch: its button opens the demo, and the panel goes.
        NSDocumentController.shared.openDocument(nil)
        var panel: NSOpenPanel?
        for _ in 0..<200 {
            panel = NSApp.windows.lazy.compactMap { $0 as? NSOpenPanel }.first { $0.isVisible }
            if panel?.accessoryView != nil { break }
            try? await Task.sleep(for: .milliseconds(50))
        }
        guard let accessory = panel?.accessoryView as? OpenPanelAccessory else {
            fail(panel == nil ? "no Open panel came up" : "the Open panel has no button for the demo")
        }
        func buttons(in view: NSView) -> [NSButton] {
            ((view as? NSButton).map { [$0] } ?? []) + view.subviews.flatMap { buttons(in: $0) }
        }
        guard let button = buttons(in: accessory).first(where: { $0.title == DemoDocumentCommands.title }) else {
            fail("the Open panel's accessory has no \(DemoDocumentCommands.title)")
        }
        check(true, "the Open panel offers \(button.title)")
        // The panel as the screen has it, where it can be taken: a window
        // draws nothing of itself while the display is asleep.
        if let panel {
            try? await Task.sleep(for: .milliseconds(700))
            let capture = Process()
            capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            capture.arguments = ["-x", "-o", "-l", "\(panel.windowNumber)", "\(output)-panel.png"]
            try? capture.run()
            capture.waitUntilExit()
            print("Dimensional: \(capture.terminationStatus == 0 ? "wrote \(output)-panel.png" : "the panel was not pictured")")
        }
        button.performClick(nil)
        var document: NSDocument?
        for _ in 0..<200 where document == nil {
            try? await Task.sleep(for: .milliseconds(50))
            document = NSDocumentController.shared.documents.first
        }
        guard let document else { fail("the demo did not open from the Open panel") }
        check(panel?.isVisible != true, "the panel has gone")
        opened = document
        check(document.fileURL == nil, "it opens untitled, saved nowhere")
        check(document.displayName == DemoDocument.name, "named \(DemoDocument.name): \(document.displayName ?? "none")")
        check(!document.isDocumentEdited, "and not marked as changed")
        try? await Task.sleep(for: .seconds(240))
        fail("the demo's window was not built in four minutes")
    }

    /// From the demo's window, once it is up.
    static func run(_ view: DocumentView) async {
        guard isAsked, !isRunning else { return }
        isRunning = true
        let document = view.document, session = view.session
        // The window of another document, closing.
        for _ in 0..<200 where !document.isLoaded || document.contents.features.isEmpty {
            try? await Task.sleep(for: .milliseconds(50))
        }
        guard document.isLoaded, !document.contents.drawings.isEmpty, !Task.isCancelled else {
            isRunning = false
            return
        }
        check(document.fileURL == nil, "the window's document is in no file")
        for _ in 0..<2400 {
            if session.hasBuilt, !session.isBuilding, session.current == document.contents { break }
            try? await Task.sleep(for: .milliseconds(50))
        }
        check(session.hasBuilt && !session.isBuilding, "it builds")
        let contents = document.contents
        let evaluation = session.evaluation
        for feature in contents.features {
            if let error = evaluation.states[feature.id]?.error { print("Dimensional: \(feature.label): \(error)") }
        }
        check(evaluation.failures == 0, "no feature fails: \(evaluation.failures) failed")
        for warning in session.model.warnings { print("Dimensional: warning: \(warning)") }
        check(session.model.parts.count >= 10, "the assembly's solids are drawn: \(session.model.parts.count)")

        let drawings = contents.drawings.map(\.title)
        check(contents.drawings.count == 5, "five drawings: \(drawings.joined(separator: ", "))")
        // All of it is made of something, so that what the Materials
        // sidebar has under none is no solid: a study's fixture, say.
        let bare = MaterialsPanel.solids(in: contents, session: session).filter { $0.material == nil }
        check(bare.isEmpty, "every solid is listed under its material: \(bare.map(\.label).joined(separator: ", "))")
        let studies = contents.features.filter(\.isStudyHead).map(\.label)
        check(studies.count == 6, "six studies: \(studies.joined(separator: ", "))")
        let evaluator = session.evaluator
        for drawing in contents.drawings {
            let sources = await evaluator.drawingSources(contents.bodies(drawnBy: drawing), in: contents)
            check(!sources.isEmpty, "\(drawing.title) draws what was built: \(sources.count) source(s)")
        }

        // Pictures: the model as the canvas draws it, and the first sheet.
        var viewpoint = session.viewpoint
        viewpoint.fit(session.model.bounds)
        for isLight in [true, false] {
            var appearance = CanvasScene.Appearance()
            appearance.drawStyle = viewpoint.drawStyle
            appearance.lines = viewpoint.lines
            appearance.isLight = isLight
            if let image = try? await CanvasSnapshot.render(
                session.model, viewpoint: viewpoint, appearance: appearance, size: CGSize(width: 1600, height: 1200)
            ) {
                let path = "\(output)-model\(isLight ? "" : "-dark").png"
                CanvasSnapshot.writePNG(image, to: URL(fileURLWithPath: path))
                print("Dimensional: wrote \(path)")
            } else {
                check(false, "the model is pictured")
            }
        }
        if let first = contents.drawings.first {
            let sources = await evaluator.drawingSources(contents.bodies(drawnBy: first), in: contents)
            let geometry = DrawingGeometry.build(first, sources: sources, values: contents.sheetValues(for: first, measuring: evaluation))
            let sheet = first.resolved(in: geometry).rendered(geometry)
            check(!sheet.labels.isEmpty || !geometry.views.isEmpty, "\(first.title)'s sheet has views")
            let perMillimeter = 5.0
            let width = Int(sheet.size.x * perMillimeter), height = Int(sheet.size.y * perMillimeter)
            if let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) {
                let palette = CanvasPalette.light
                context.setFillColor(palette.sheet.resolve(in: EnvironmentValues()).cgColor)
                context.fill(CGRect(x: 0, y: 0, width: width, height: height))
                context.scaleBy(x: perMillimeter, y: perMillimeter)
                sheet.draw(in: context, ink: palette.sheetInk, shade: palette.sheetShade)
                if let image = context.makeImage() {
                    CanvasSnapshot.writePNG(image, to: URL(fileURLWithPath: "\(output)-sheet.png"))
                    print("Dimensional: wrote \(output)-sheet.png")
                }
            }
        }

        // Nothing was written into the application's copy.
        if let bundled = DemoDocument.bundled {
            check((try? DocumentPackage(directory: bundled).files) == before, "the package in the application is as it was")
        }
        check(opened?.fileURL == nil, "and the document is still in no file")
        print("Dimensional: \(failures == 0 ? "all checks passed" : "\(failures) check(s) failed")")
        exit(failures == 0 ? 0 : 1)
    }
}
#endif

// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

#if DEBUG && os(macOS)
import AppKit
import DimensionalCore
import SwiftUI
import simd

extension SnapshotLauncher {
    /// A new drawing of a part with a boss, a flange, a post and holes, as
    /// it is laid out with nothing moved: the picture of the part in the
    /// corner the views leave, and every figure off the part. Then its
    /// picture made a dimetric at half the scale. The sheets themselves,
    /// drawn straight: out-1-new.png, out-2-dimetric.png. Then a second
    /// drawing beside it, both worked out in the background and kept, each
    /// up at once when it is opened and when it is gone back to, and each
    /// worked out again when the part changes, open or not.
    ///
    ///     DIMENSIONAL_SCENARIO=drawinglayout DIMENSIONAL_SNAPSHOT=out Dimensional
    ///
    /// Given a document, it is that document's drawings instead: each as
    /// it is kept, and as it would be made anew of the same things, with
    /// what of its figures is written over a view or off the sheet said.
    ///
    ///     DIMENSIONAL_SCENARIO=drawinglayout DIMENSIONAL_SNAPSHOT=out Dimensional Widget.dimensional
    @MainActor
    static func drawingLayoutScenario(output: String, input: String? = nil) async {
        var failures = 0
        func check(_ isTrue: Bool, _ what: String) {
            print("Dimensional: \(isTrue ? "ok" : "FAILED"): \(what)")
            if !isTrue { failures += 1 }
        }
        func fail(_ why: String) -> Never {
            print("Dimensional: scenario failed: \(why)")
            exit(1)
        }
        if let input {
            await drawingsOfDocument(at: input, output: output)
            return
        }
        let text = """
        Body = body() {
          base = box(length = 100, width = 100, height = 20, position = [50, 50, 10])
          pad = box(length = 50, width = 50, height = 6, position = [50, 50, 23], union = false)
          flange = cylinder(radius = 17.4, height = 3.5, position = [50, 50, 27.75], union = false)
          post = cylinder(radius = 10, height = 63, position = [50, 50, 61], union = false)
          whole = union([pad, flange, post])
          a = cylinder(radius = 1.7, height = 6, position = [35, 35, 23], union = false)
          b = cylinder(radius = 1.7, height = 6, position = [65, 35, 23], union = false)
          c = cylinder(radius = 1.7, height = 6, position = [35, 65, 23], union = false)
          d = cylinder(radius = 1.7, height = 6, position = [65, 65, 23], union = false)
          bore = cylinder(radius = 6, height = 80, position = [50, 50, 60], union = false)
          widget = cut([a, b, c, d, bore])
        }
        """
        guard var contents = try? DocumentContents(script: text) else { fail("the part's text does not read") }
        let evaluator = Evaluator()
        _ = await evaluator.evaluate(contents)
        guard let widget = contents.features.first(where: { $0.name == "widget" })?.id else { fail("there is no widget") }
        let sources = await evaluator.drawingSources([widget], in: contents)
        guard !sources.isEmpty else { fail("the widget was not built") }
        // As the app makes one: the room the part takes, and what a picture
        // of it covers, from its meshes; and nothing moved afterwards.
        let extents = DrawingGeometry.build(Drawing(name: "probe"), sources: sources).extents
        var measured = PictureExtent()
        for source in sources { measured.add(PictureExtent(of: source.mesh)) }
        guard let covered = measured.outline else { fail("nothing to picture") }
        let boxed = Drawing.fittingScale(extents: extents, on: DrawingSheet())
        var drawing = contents.addDrawing(of: [widget], extents: extents, title: "Widget", date: "2026-12-11", picture: covered)
        var geometry = DrawingGeometry.build(drawing, sources: sources)
        print("Dimensional: the part is \(extents.x) × \(extents.y) × \(extents.z); its picture covers "
            + "\(Int(covered.size.x)) × \(Int(covered.size.y)), in a box \(Int(Drawing.size(of: .isometric, extents: extents).x)) × "
            + "\(Int(Drawing.size(of: .isometric, extents: extents).y)); by the box the sheet would be at \(Drawing.scaleText(boxed))")

        func meets(_ a: SheetDrawing.Extent, _ b: SheetDrawing.Extent) -> Bool {
            a.low.x < b.high.x && a.high.x > b.low.x && a.low.y < b.high.y && a.high.y > b.low.y
        }

        // As it is made: first angle on an ISO sheet, Top below Front and
        // Right on its left, and the picture below and to the left.
        let sheet = pictured(drawing, geometry, output: output, name: "1-new")
        guard let front = drawing.view(showing: .front), let picture = drawing.view(showing: .isometric),
              let top = drawing.view(showing: .top), let right = drawing.view(showing: .right) else { fail("a view is missing") }
        let sheetScale = drawing.scale
        check(drawing.angle == .first && sheetScale == 1, "an A3 sheet, first angle, at \(Drawing.scaleText(sheetScale))")
        // The picture is measured from the part's meshes, not from the box
        // round the part: a post on a plate leaves most of that box empty.
        let box = Drawing.size(of: .isometric, extents: extents)
        check(covered.size.x < box.x + 0.5 && covered.size.y < box.y - 5 && boxed <= sheetScale,
              "the picture is measured to less than the box round the part, seen cornerwise: "
                  + "\(Int(covered.size.y)) mm of its \(Int(box.y)) upward")
        // What the picture was measured to cover is what its lines do.
        if let drawn = geometry.picture(of: drawing) {
            check(simd_distance(drawn.low, covered.low) < 0.5 && simd_distance(drawn.high, covered.high) < 0.5,
                  "the picture covers what its meshes were measured to, to \(max(simd_distance(drawn.low, covered.low), simd_distance(drawn.high, covered.high))) mm")
        }
        check(picture.position.x < front.position.x && picture.position.y < front.position.y,
              "the picture is below Front and to its left, in the corner Top and Right leave")
        if let own = sheet.extents[picture.id] {
            check(!drawing.views.contains { $0.id != picture.id && sheet.extents[$0.id].map { meets($0, own) } == true },
                  "on no other view")
            let margin = DrawingSheet.margin
            check(own.low.x > margin && own.low.y > margin && own.high.x < sheet.size.x - margin && own.high.y < sheet.size.y - margin,
                  "and inside the frame")
        }
        check(top.position.x == front.position.x && right.position.y == front.position.y, "Top and Right in line with Front")
        // Top, which is over the title block's side of the sheet, is left
        // of it, so that its dimensions have the room down to the frame.
        if let room = sheet.extents[top.id] {
            check(room.high.x < sheet.size.x - DrawingSheet.margin - Drawing.titleBlockWidth,
                  "Top is left of the title block, by \(sheet.size.x - DrawingSheet.margin - Drawing.titleBlockWidth - room.high.x) mm")
        }
        let frame = SheetDrawing.Extent(
            low: SIMD2(repeating: DrawingSheet.margin), high: sheet.size - SIMD2(repeating: DrawingSheet.margin)
        )
        let outside = sheet.dimensions.values.filter {
            $0.low.x < frame.low.x || $0.low.y < frame.low.y || $0.high.x > frame.high.x || $0.high.y > frame.high.y
        }
        check(outside.isEmpty, "every figure is inside the frame")
        // Every figure off the part it is of, and off the other views.
        var over = 0, round = 0
        for dimension in drawing.resolved(in: geometry).dimensions {
            guard let figures = sheet.dimensions[dimension.id] else { continue }
            if [.diameter, .radius, .hole].contains(dimension.kind) { round += 1 }
            if drawing.views.contains(where: { sheet.extents[$0.id].map { meets($0, figures) } == true }) {
                over += 1
                print("Dimensional: \(dimension.name) is over a view")
            }
        }
        check(round >= 3, "the circles are called out: \(round) of them")
        check(over == 0, "no figures are written over a view: \(sheet.dimensions.count) dimensions")

        // The picture made a dimetric, at half the scale: narrower, its
        // scale said under it, and where it was.
        guard let index = drawing.views.firstIndex(where: { $0.id == picture.id }) else { fail("the picture went away") }
        drawing.views[index].pictorial = .dimetric
        drawing.views[index].scale = sheetScale / 2
        geometry = DrawingGeometry.build(drawing, sources: sources, reusing: geometry)
        let second = pictured(drawing, geometry, output: output, name: "2-dimetric")
        check(second.labels.contains { $0.text == "SCALE \(Drawing.scaleText(sheetScale / 2))" && $0.view == picture.id },
              "a view at its own scale says so under it")
        if let before = sheet.extents[picture.id], let after = second.extents[picture.id] {
            check(after.size.x < before.size.x * 0.6, "the dimetric at half scale is smaller: \(Int(after.size.x)) mm across for \(Int(before.size.x))")
        }
        check(drawing.scale(of: top) == sheetScale && drawing.scale(of: drawing.views[index]) == sheetScale / 2,
              "the other views keep the sheet's scale")

        // Each drawing's sheet is worked out in the background, a row
        // showing its picture or not, and kept: opened, it is up at once,
        // and gone back to, it is not worked out again; a change to what
        // it draws is, open or not.
        let other = contents.addDrawing(of: [widget], extents: extents, title: "Again", date: "2026-12-11", picture: covered)
        let ids = contents.drawings.map(\.id)
        let session = DocumentSession()
        func settled() async {
            try? await Task.sleep(for: .milliseconds(30))
            while session.isBuilding || session.isProjecting { try? await Task.sleep(for: .milliseconds(10)) }
        }
        func kept(_ from: [UUID: Int]? = nil, by seconds: Double = 60) async -> Bool {
            let began = Date()
            while Date().timeIntervalSince(began) < seconds {
                let made = session.keptSheets.mapValues(\.madeFrom)
                if ids.allSatisfy({ made[$0] != nil && made[$0] != from?[$0] }) { return true }
                try? await Task.sleep(for: .milliseconds(50))
            }
            return false
        }
        session.documentChanged(to: contents)
        session.rebuild(contents, fileName: "Kept")
        await settled()
        session.exporter.refreshPreviews(of: session)
        check(await kept(), "both drawings are worked out in the background, with no row showing either")
        for round in ["opened", "gone back to"] {
            for id in ids {
                let before = session.drawingGeometryRevision
                let began = Date()
                session.openDrawing = id
                let isUp = session.drawingLaidOut?.drawing.id == id
                session.refreshDrawing(in: contents)
                await settled()
                check(isUp && session.drawingGeometryRevision == before + 1,
                      "\(round), \(contents.drawing(id)?.title ?? "a drawing")'s sheet is up at once and not worked out again "
                          + "(\(Int(Date().timeIntervalSince(began) * 1000)) ms to settle)")
                session.openDrawing = nil
            }
        }
        // The post made taller, with one drawing open: both follow it.
        session.openDrawing = drawing.id
        session.refreshDrawing(in: contents)
        await settled()
        let tall = session.drawingGeometry.extents.z
        let was = session.keptSheets.mapValues(\.madeFrom)
        guard let post = contents.features.firstIndex(where: { $0.name == "post" }),
              case var .cylinder(cylinder) = contents.features[post].kind else { fail("there is no post") }
        cylinder.height += 20
        contents.features[post].kind = .cylinder(cylinder)
        session.documentChanged(to: contents)
        session.rebuild(contents, fileName: "Kept")
        await settled()
        session.refreshDrawing(in: contents)
        await settled()
        check(abs(session.drawingGeometry.extents.z - tall - 20) < 0.01,
              "the open sheet follows the taller post: \(tall) mm high, then \(session.drawingGeometry.extents.z)")
        session.exporter.refreshPreviews(of: session)
        check(await kept(was), "and the drawing not open is worked out again in the background")
        session.openDrawing = other.id
        let isUp = session.drawingLaidOut?.drawing.id == other.id
        check(isUp && abs(session.drawingGeometry.extents.z - tall - 20) < 0.01,
              "opened, it is up at once with the taller post")

        print(failures == 0 ? "Dimensional: every check passed" : "Dimensional: \(failures) checks failed")
        exit(failures == 0 ? 0 : 1)
    }

    /// The drawings of the document at `path`, as kept and as made anew.
    @MainActor
    private static func drawingsOfDocument(at path: String, output: String) async {
        func fail(_ why: String) -> Never {
            print("Dimensional: scenario failed: \(why)")
            exit(1)
        }
        var contents: DocumentContents
        do { contents = try DocumentContents.open(URL(fileURLWithPath: path)).contents } catch { fail(error.localizedDescription) }
        let evaluator = Evaluator()
        let evaluation = await evaluator.evaluate(contents)
        guard !contents.drawings.isEmpty else { fail("the document has no drawing") }
        var failures = 0
        func meets(_ a: SheetDrawing.Extent, _ b: SheetDrawing.Extent) -> Bool {
            a.low.x < b.high.x && a.high.x > b.low.x && a.low.y < b.high.y && a.high.y > b.low.y
        }
        /// What of a sheet's figures is over a view, off the sheet, or on
        /// one another.
        func report(_ drawing: Drawing, _ geometry: DrawingGeometry, _ sheet: SheetDrawing, as what: String) {
            let resolved = drawing.resolved(in: geometry)
            let margin = DrawingSheet.margin
            var faults = [String]()
            var boxes = [(name: String, box: SheetDrawing.Extent)]()
            for dimension in resolved.dimensions {
                guard let figures = sheet.dimensions[dimension.id] else { continue }
                let label = resolved.view(dimension.view).flatMap { geometry.measure(dimension, on: $0) }
                    .map { Drawing.text(of: dimension, measuring: $0) } ?? dimension.name
                for view in drawing.views {
                    if let room = sheet.extents[view.id], meets(room, figures) { faults.append("\(label) is over \(view.name)") }
                }
                if figures.low.x < margin || figures.low.y < margin || figures.high.x > sheet.size.x - margin
                    || figures.high.y > sheet.size.y - margin { faults.append("\(label) is off the frame") }
                for other in boxes where meets(other.box, figures) { faults.append("\(label) is on \(other.name)") }
                boxes.append((label, figures))
            }
            print("Dimensional: \(faults.isEmpty ? "ok" : "FAILED"): \(drawing.title) \(what), at \(Drawing.scaleText(resolved.scale)): "
                + "\(boxes.count) dimensions" + (faults.isEmpty ? ", none over a view, off the frame or on another" : ": " + faults.joined(separator: "; ")))
            if !faults.isEmpty { failures += 1 }
        }
        for (number, kept) in contents.drawings.enumerated() {
            let sources = await evaluator.drawingSources(contents.bodies(drawnBy: kept), in: contents)
            guard !sources.isEmpty else { fail("\(kept.title) draws nothing that was built") }
            let values = contents.sheetValues(for: kept, measuring: evaluation)
            let geometry = DrawingGeometry.build(kept, sources: sources, values: values)
            let name = kept.title.replacingOccurrences(of: " ", with: "-")
            let sheet = pictured(kept, geometry, output: output, name: "\(number + 1)-\(name)-kept")
            report(kept, geometry, sheet, as: "as it is kept")

            // Anew, as New Drawing makes it of the same things on the same sheet.
            var copy = contents
            var measured = PictureExtent()
            for source in sources { measured.add(PictureExtent(of: source.mesh)) }
            let made = copy.addDrawing(
                of: kept.sources, sheet: kept.sheet, extents: geometry.extents, title: kept.title, date: kept.fields["date"],
                picture: measured.outline
            )
            let again = DrawingGeometry.build(made, sources: sources, values: copy.sheetValues(for: made, measuring: evaluation))
            let anew = pictured(made, again, output: output, name: "\(number + 1)-\(name)-new")
            report(made, again, anew, as: "made anew")
            let boxed = Drawing.fittingScale(extents: geometry.extents, on: kept.sheet)
            if boxed != made.scale {
                print("Dimensional: by the box round it, it would have been at \(Drawing.scaleText(boxed))")
            }
            // Shaded: every view with the part behind its lines, on paper
            // and on the blueprint, and nothing of the figures moved by it.
            var shaded = kept
            shaded.showsShading = true
            let began = Date()
            let lit = DrawingGeometry.build(shaded, sources: sources, values: values, reusing: geometry)
            let took = Date().timeIntervalSince(began)
            let views = shaded.views.filter { lit.views[$0.id]?.shading.isEmpty == false }.count
            let onPaper = pictured(shaded, lit, output: output, name: "\(number + 1)-\(name)-shaded")
            _ = pictured(shaded, lit, output: output, name: "\(number + 1)-\(name)-shaded-dark", dark: true)
            let isWhole = views == shaded.views.count && onPaper.shading.count >= views
                && onPaper.labels.count == sheet.labels.count
            print(String(
                format: "Dimensional: %@: %@ shaded: %d of %d views have the part behind them, made in %.2f s",
                isWhole ? "ok" : "FAILED", kept.title, views, shaded.views.count, took
            ))
            if !isWhole { failures += 1 }
            // In the files as well: the PDF and the SVG each carry the pictures.
            if let pdf = onPaper.pdf() {
                let path = "\(output)-\(number + 1)-\(name)-shaded.pdf"
                try? pdf.write(to: URL(fileURLWithPath: path))
                let svg = onPaper.svg()
                try? svg.write(toFile: "\(output)-\(number + 1)-\(name)-shaded.svg", atomically: true, encoding: .utf8)
                print("Dimensional: wrote \(path) (\(pdf.count / 1024) KB) and .svg (\(svg.utf8.count / 1024) KB)")
            }
            // The inspector with the picture of the part picked, and then
            // the view from above: what each is drawn as, and from where.
            for projection in [DrawingProjection.isometric, .top] {
                guard let view = kept.view(showing: projection) else { continue }
                await inspector(of: kept, picking: view.id, in: contents, output: output, name: "\(number + 1)-\(name)-inspector-\(view.name)")
            }
        }
        print(failures == 0 ? "Dimensional: every check passed" : "Dimensional: \(failures) checks failed")
        exit(failures == 0 ? 0 : 1)
    }

    /// The drawing's inspector as the window has it, with a view picked.
    @MainActor
    private static func inspector(
        of drawing: Drawing, picking view: UUID, in contents: DocumentContents, output: String, name: String
    ) async {
        let session = DocumentSession()
        session.rebuild(contents, fileName: "Scenario")
        session.openDrawing = drawing.id
        session.refreshDrawing(in: contents)
        try? await Task.sleep(for: .milliseconds(30))
        while session.isBuilding || session.isProjecting { try? await Task.sleep(for: .milliseconds(10)) }
        session.drawingView = view
        let size = CGSize(width: 320, height: 1500)
        let content = Form {
            DrawingInspector(drawing: drawing, contents: contents, session: session, change: { _, _ in }, export: { _ in })
        }
        .formStyle(.grouped)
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
        guard let drawn = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplayLessGlass(in: host.bounds, to: drawn)
        guard let image = drawn.cgImage else { return }
        let path = "\(output)-\(name).png"
        CanvasSnapshot.writePNG(image, to: URL(fileURLWithPath: path))
        print("Dimensional: wrote \(path)")
    }

    @MainActor
    private static func pictured(
        _ drawing: Drawing, _ geometry: DrawingGeometry, output: String, name: String, dark: Bool = false
    ) -> SheetDrawing {
        let sheet = drawing.resolved(in: geometry).rendered(geometry)
        let perMillimeter = 6.0
        let width = Int(sheet.size.x * perMillimeter), height = Int(sheet.size.y * perMillimeter)
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return sheet }
        // Paper, or the blueprint the window shows in the dark.
        let palette = dark ? CanvasPalette.dark : CanvasPalette.light
        context.setFillColor(palette.sheet.resolve(in: EnvironmentValues()).cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.scaleBy(x: perMillimeter, y: perMillimeter)
        sheet.draw(in: context, ink: palette.sheetInk, shade: palette.sheetShade)
        if let image = context.makeImage() {
            let path = "\(output)-\(name).png"
            CanvasSnapshot.writePNG(image, to: URL(fileURLWithPath: path))
            print("Dimensional: wrote \(path)")
        }
        return sheet
    }
}
#endif

// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

#if DEBUG && os(macOS)
import AppKit
import DimensionalCore
import SwiftUI
import simd

extension SnapshotLauncher {
    /// The Dimension tool and the grouped rails, used the way the window
    /// uses them: the same session calls the canvas, the rail and the keys
    /// make. A few lines, circles and an arc are drawn; then the tool picks
    /// a line and puts its number above it, which makes its run across,
    /// and the number typed; a circle makes its diameter and an arc its
    /// radius; two parallel lines their gap and two others their angle;
    /// Tab changes the kind while placing; a circle selected first and D
    /// pressed dimensions it at once, and the tile's menu makes a radius;
    /// a size the sketch already holds goes on as a reference; a number
    /// right-clicked is switched from diameter to radius; a centerline and
    /// a line beside it, the number put past the centerline, make the
    /// line's distance across it. Then the merged
    /// constraint tiles: Point on Object from the Coincident tile, and a
    /// box drawn by hand squared by the one Horizontal/Vertical tile. Then
    /// the families of drawing tools, by their keys. Every key the rails
    /// had before is checked to still run something, in the sketch, the
    /// model and a drawing, and each rail is written out with its menus.
    /// Fails on anything that did not happen, and writes pictures of the
    /// canvas with its rails and hint along the way.
    ///
    ///     DIMENSIONAL_SCENARIO=smartdimension DIMENSIONAL_SNAPSHOT=out Dimensional
    ///         → out-1-ghost.png, … out-6-model-rails.png
    @MainActor
    static func smartDimensionScenario(output: String) async {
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
        func settle() async {
            session.rebuild(document.contents, fileName: "Scenario")
            try? await Task.sleep(for: .milliseconds(20))
            while session.isBuilding { try? await Task.sleep(for: .milliseconds(5)) }
        }
        var editing: SketchSession {
            guard let editing = session.editing else { fail("no sketch open") }
            return editing
        }
        var window: DocumentView { DocumentView(document: document, session: session) }
        func click(_ x: Double, _ y: Double, count: Int = 1) {
            session.sketchHover(at: SIMD2(x, y), tolerance: 0.6)
            session.sketchClick(at: SIMD2(x, y), tolerance: 0.6, count: count)
        }
        func hover(_ x: Double, _ y: Double) { session.sketchHover(at: SIMD2(x, y), tolerance: 0.6) }
        /// A rail item's action, found by its id as the window shows it,
        /// on either rail and in any menu.
        func item(_ id: String) -> RailItem? {
            let rails = window.railItems + window.railFooter + window.constraintItems + window.viewItems
            return rails.flatMap { [$0] + $0.menu }.first { $0.id == id }
        }
        func tap(_ id: String) {
            guard let found = item(id) else { fail("no rail item '\(id)'") }
            guard found.isEnabled else { fail("rail item '\(id)' is disabled") }
            found.action()
        }
        func press(_ key: KeyStroke.Key, _ modifiers: CanvasModifiers = []) {
            _ = window.handleKey(KeyStroke(key: key, modifiers: modifiers))
        }
        func dimensions(_ type: String) -> [SketchConstraint] { editing.constraints.filter { $0.type == type } }
        func say(_ step: String) {
            let kinds = Dictionary(grouping: editing.constraints, by: \.type).map { "\($0.value.count) \($0.key)" }.sorted()
            let refused = session.sketchFailure.map { " — \($0)" } ?? ""
            print("Dimensional: \(step): \(kinds.joined(separator: ", ")); tool \(editing.tool.rawValue); \(steps.count) undo steps\(refused)")
        }
        func describe(_ items: [RailItem]) -> String {
            items.map { item in
                var text = item.title
                if !item.keys.isEmpty { text += " " + item.keys.joined() }
                if !item.isEnabled { text += " (off)" }
                if !item.menu.isEmpty {
                    text += (item.isSplit ? " ◢[" : " ▸[") + item.menu.map { entry in
                        entry.title + (entry.keys.isEmpty ? "" : " " + entry.keys.joined())
                    }.joined(separator: ", ") + "]"
                }
                return text
            }.joined(separator: " | ")
        }
        /// Every key in `keys` runs something on the rails as they are.
        func checkKeys(_ keys: [(String, CanvasModifiers)], _ place: String) {
            let commands = window.allCommands
            var lost = [String]()
            for (key, modifiers) in keys {
                let stroke = KeyStroke(key: key == "delete" ? .delete : .character(key), modifiers: modifiers)
                let found = commands.contains { item in
                    item.shortcut?.matches(stroke) == true || item.otherShortcuts.contains { $0.matches(stroke) }
                }
                if !found { lost.append((modifiers.contains(.shift) ? "⇧" : "") + (modifiers.contains(.command) ? "⌘" : "") + key) }
            }
            check(lost.isEmpty, "every key \(place) had still runs something\(lost.isEmpty ? "" : "; lost: \(lost.joined(separator: " "))")")
        }

        var shot = 0
        func compose(_ canvas: CGImage, with view: some View) async -> CGImage {
            let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
            host.frame = CGRect(origin: .zero, size: size)
            let holder = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            holder.isOpaque = false
            holder.backgroundColor = .clear
            holder.contentView = host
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
            if let editing = session.editing { appearance.hiddenPart = session.evaluation.partID(of: editing.featureID) }
            appearance.faintCuts = true
            appearance.fade = 1
            do {
                let canvas = try await CanvasSnapshot.render(session.model, viewpoint: session.viewpoint, appearance: appearance, size: size)
                let shown = window
                let menu = session.dimensionMenu.flatMap { request in
                    session.editing?.constraints.first { $0.id == request.constraint }.map { (request, $0) }
                }
                let over = ZStack {
                    if let editing = session.editing {
                        SketchOverlay(session: editing, pointer: session.pointer, viewpoint: session.viewpoint, model: session.model)
                    }
                    RailPicture(items: shown.railItems + shown.railFooter)
                        .padding(12)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    RailPicture(items: shown.viewItems + shown.constraintItems, isTrailing: true)
                        .padding(12)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                    shown.hint
                        .padding(.top, 10)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    if let (request, constraint) = menu {
                        SketchDimensionMenu(
                            constraint: constraint, switches: session.working?.switches(of: constraint.id) ?? [], session: session
                        )
                        .background(RoundedRectangle(cornerRadius: 10).fill(.background).shadow(radius: 6))
                        .fixedSize()
                        .offset(x: request.at.x, y: request.at.y + 12)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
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
        try? await Task.sleep(for: .seconds(DocumentSession.sketchGlideDuration + 0.3))
        var frame = DimensionalBounds()
        frame.expand(to: SIMD3(-50, -36, 0))
        frame.expand(to: SIMD3(50, 30, 0))
        session.viewpoint.fit(frame)

        // What there is to dimension: two parallel slanted lines, a circle,
        // an arc, a point, and a box drawn by hand, none of it square.
        session.editing?.tool = .line
        click(-45, -20)
        click(-25, -8)
        click(-25, -8, count: 2)
        session.editing?.tool = .line
        click(-45, -10)
        click(-25, 2)
        click(-25, 2, count: 2)
        session.editing?.tool = .circle
        click(10, 10)
        click(16, 10)
        session.editing?.tool = .arc
        click(30, -15)
        click(36, -15)
        click(30, -9)
        session.editing?.tool = .point
        click(-30, 20)
        session.editing?.tool = .line
        for (x, y) in [(-10.0, -30.0), (10, -28.5), (9, -18), (-11, -19.4), (-10, -30)] { click(x, y) }
        say("drawn")
        check(editing.geometry.filter { $0.kind == .line }.count == 6, "six lines drawn")
        check(editing.constraints.allSatisfy { $0.type == "Coincident" }, "nothing drawn was straightened")
        let lineA = 0, lineB = 1, circle = 2, point = SketchElement(geometry: 4, point: .start)
        let box = [5, 6, 7, 8]

        // Dimension from its tile: two parallel lines, then where the
        // number goes, make the gap between them.
        tap("tool.dimension")
        check(editing.tool == .dimension, "the Dimension tile takes up the tool")
        click(-35, -14)
        click(-35, -4)
        check(editing.dimensionPicks == [.curve(lineA), .curve(lineB)], "two clicks on lines pick both")
        click(-20, -14)
        check(dimensions("Distance").count == 1 && dimensions("Distance")[0].elements.count == 2,
              "two parallel lines make the gap between them")
        check(editing.editingDimension == dimensions("Distance").first?.id, "its number is open for typing at once")
        session.finishDimensionEdit(nil)
        check(editing.tool == .dimension, "the tool stays in hand for the next dimension")
        say("gap")

        // Two lines that are not parallel: the angle.
        click(-35, -14)
        click(0, -29.25)
        click(-15, -35)
        check(dimensions("Angle").count == 1, "two lines that are not parallel make their angle")
        session.finishDimensionEdit(nil)

        // A slanted line, its number above it: how far across it runs.
        click(-35, -14)
        hover(-35, 4)
        check(editing.dimensionGhost(at: SIMD2(-35, 4))?.title == "Horizontal Distance",
              "with the number above a slanted line, the ghost is its distance across")
        hover(-15, -14)
        check(editing.dimensionGhost(at: SIMD2(-15, -14))?.title == "Vertical Distance", "beside it, its distance up")
        hover(-35, 4)
        await picture("ghost")
        click(-35, 4)
        check(dimensions("DistanceX").count == 1, "the click above puts on its horizontal distance")
        if let typed = try? Calculator.entry("24", unit: "mm") { session.finishDimensionEdit(typed) }
        await settle()
        let run = editing.geometry[lineA].end.x - editing.geometry[lineA].start.x
        check(abs(abs(run) - 24) < 1e-6, String(format: "24 typed: the line now runs %.3f across", run))
        say("across")

        // A circle is its diameter and an arc its radius.
        click(16, 10)
        hover(26, 20)
        check(editing.dimensionGhost(at: SIMD2(26, 20))?.title == "Diameter", "a circle's ghost is its diameter")
        click(26, 20)
        session.finishDimensionEdit(nil)
        check(dimensions("Diameter").count == 1, "a circle makes its diameter")
        click(30 + 6 * cos(.pi / 4), -15 + 6 * sin(.pi / 4))
        click(42, -4)
        session.finishDimensionEdit(nil)
        check(dimensions("Radius").count == 1, "an arc makes its radius")

        // A point and the circle's center, the number above them; Tab
        // makes it the distance up instead.
        click(-30, 20)
        click(10, 10)
        hover(-10, 30)
        check(editing.dimensionGhost(at: SIMD2(-10, 30))?.title == "Horizontal Distance", "above two points: across")
        press(.tab)
        check(editing.dimensionKind == .distanceY, "Tab steps to the next kind, the distance up")
        check(editing.dimensionGhost(at: SIMD2(-10, 30))?.title == "Vertical Distance", "and the ghost follows")
        await picture("tab")
        click(-10, 30)
        session.finishDimensionEdit(nil)
        check(dimensions("DistanceY").count == 1 && editing.dimensionKind == nil,
              "the click puts the kind Tab chose on, and the next dimension is smart again")
        say("tab")

        // A circle selected first, and D: dimensioned at once.
        press(.escape)
        check(editing.tool == .select, "Escape puts the tool down")
        session.editing?.tool = .circle
        click(-5, 15)
        click(-2, 15)
        session.editing?.tool = .select
        click(-2, 15)
        check(editing.selected == [.curve(9)], "the new circle is selected")
        press(.character("d"))
        check(editing.tool == .dimension, "D takes up the Dimension tool")
        check(dimensions("Diameter").count == 2 && editing.editingDimension != nil,
              "with a circle selected, D puts its diameter on at once, open for typing")
        session.finishDimensionEdit(nil)
        // And from the tile's menu, a radius on purpose.
        press(.escape)
        session.editing?.tool = .circle
        click(40, 15)
        click(42, 15)
        session.editing?.tool = .select
        click(42, 15)
        tap("dimension.radius")
        session.finishDimensionEdit(nil)
        check(dimensions("Radius").count == 2, "the menu's Radius, with a circle selected, makes its radius at once")
        // The same circle's diameter on top: the sketch holds it already.
        click(42, 15)
        click(46, 20)
        let reference = dimensions("Diameter").first { !$0.isDriving }
        check(reference != nil && session.sketchFailure?.contains("reference") == true,
              "a size the sketch already holds goes on as a reference")
        say("selected first, menu, reference")

        // Afterwards: the first circle's diameter right-clicked, and made
        // its radius.
        press(.escape)
        check(editing.tool == .select, "Escape puts the tool down, and the sketch stays open")
        guard let diameter = dimensions("Diameter").first(where: { $0.elements == [.curve(circle)] }),
              let layout = SketchDimensionLayout(diameter, in: editing.geometry, unitsPerPoint: 0.6 / 8),
              let screen = session.viewpoint.project(editing.plane.place(layout.label), in: size, model: session.model)
        else { fail("no diameter to right-click") }
        check(session.sketchSecondaryClick(at: layout.label, tolerance: 0.6, screen: screen), "a right-click on the number opens its menu")
        check(session.working?.switches(of: diameter.id) == [.radius], "a diameter's menu offers its radius")
        await picture("menu")
        session.switchDimension(diameter.id, to: .radius)
        let switched = editing.constraints.first { $0.id == diameter.id }
        check(switched?.type == "Radius" && abs((switched?.value ?? 0) - 6) < 1e-6 && session.dimensionMenu == nil,
              "Change to Radius makes it a radius of 6")
        say("switched")
        check(session.dimensionMenu == nil, "the menu is closed")

        // Picked on the canvas, and taken out: a click on a dimension's
        // number picks it, and Delete takes it out. Every other constraint
        // has a mark, a coincidence too, and a click there picks it.
        guard let radius = editing.constraints.first(where: { $0.id == diameter.id }),
              let radiusLayout = SketchDimensionLayout(radius, in: editing.geometry, unitsPerPoint: 0.6 / 8)
        else { fail("no radius to pick") }
        click(radiusLayout.label.x, radiusLayout.label.y)
        check(editing.highlighted?.id == radius.id && editing.selected.isEmpty && item("delete")?.isEnabled == true,
              "a click on a dimension's number picks it, and Delete is offered")
        check(editing.prompt.hasPrefix("Radius picked"), "the bar says what is picked: \(editing.prompt)")
        let counted = editing.constraints.count
        press(.delete)
        check(editing.constraints.count == counted - 1 && !editing.constraints.contains { $0.type == "Radius" && $0.elements == [.curve(circle)] }
              && editing.highlighted == nil,
              "Delete takes the picked dimension out")
        let marks = editing.constraintMarks(unitsPerPoint: 0.6 / 8)
        let geometric = editing.constraints.filter { !$0.isDimensional }
        check(Set(marks.map(\.constraint)) == Set(geometric.map(\.id)),
              "each of the \(geometric.count) geometric constraints has a mark (\(marks.count) marks)")
        guard let coincident = geometric.first(where: { $0.type == "Coincident" }),
              let mark = marks.first(where: { $0.constraint == coincident.id }) else { fail("no coincidence to pick") }
        check(mark.glyph == "⊙", "a coincidence is marked ⊙")
        click(mark.at.x, mark.at.y)
        check(editing.highlighted?.id == coincident.id && editing.selected.isEmpty, "a click on a coincidence's mark picks it")
        click(mark.at.x, mark.at.y)
        check(editing.highlighted == nil, "a second click lets it go")
        click(mark.at.x, mark.at.y)
        press(.escape)
        check(editing.highlighted == nil && editing.tool == .select, "and so does Escape")
        say("picked")

        // Keys: D and ⇧D take the tool up, Escape puts it down.
        press(.character("d"), .shift)
        check(editing.tool == .dimension, "⇧D, Distance's key before, takes up Dimension too")
        press(.escape)

        // The merged constraint tiles. A point and a line: the Coincident
        // tile is Point on Object.
        session.editing?.selected = [point, .curve(lineB)]
        check(item("constraint.join")?.title == "Point on Object", "with a point and a line, the Coincident tile is Point on Object")
        tap("constraint.join")
        check(editing.constraints.contains { $0.type == "PointOnObject" }, "and puts the point on the line")
        // The box drawn by hand, squared by one tile: each side whichever
        // it is nearer.
        session.editing?.selected = box.map { .curve($0) }
        check(item("constraint.levelOrPlumb")?.title == "Horizontal/Vertical", "with the box selected, the tile is Horizontal/Vertical")
        tap("constraint.levelOrPlumb")
        let level = editing.constraints.filter { $0.type == "Horizontal" && box.contains($0.elements[0].geometry) }.count
        let plumb = editing.constraints.filter { $0.type == "Vertical" && box.contains($0.elements[0].geometry) }.count
        check(level == 2 && plumb == 2, "the box's sides are made two level and two plumb by one click")
        await settle()
        let squared = box.allSatisfy { index in
            let side = editing.geometry[index].end - editing.geometry[index].start
            return abs(side.x) < 1e-6 || abs(side.y) < 1e-6
        }
        check(squared, "the box is square now")
        say("constraints")

        // D with a side of the box selected: its length goes on off the
        // box, whichever way round the side was drawn, clear of it by the
        // stand-off and no further than it need be.
        let corners = box.flatMap { [editing.geometry[$0].start, editing.geometry[$0].end] }
        let low = corners.reduce(SIMD2(repeating: Double.infinity)) { simd_min($0, $1) }
        let high = corners.reduce(SIMD2(repeating: -Double.infinity)) { simd_max($0, $1) }
        let standOff = SketchDimensionLayout.standOff * 0.6 / 8
        for side in box {
            session.editing?.selected = [.curve(side)]
            press(.character("d"))
            session.finishDimensionEdit(nil)
            press(.escape)
            guard let made = editing.constraints.last(where: { $0.elements == [.curve(side)] && $0.isDimensional }),
                  let layout = SketchDimensionLayout(made, in: editing.geometry, unitsPerPoint: 0.6 / 8)
            else { fail("D made no length for side \(side)") }
            let out = simd_max(low - layout.label, layout.label - high).max()
            check(out > standOff * 0.9 && out < standOff * 1.5,
                  "D on side \(side) puts its number off the box, \(SketchDimensionLayout.format(out / standOff * 26)) points out")
        }
        say("off the part")

        // A tolerance typed after a dimension's number, as Calcium writes
        // one: kept, shown after the number, and opened with it.
        if let sized = editing.constraints.last(where: { $0.isDimensional && $0.isDriving && !$0.isAngle }) {
            // The number as it is, to the last place, so that only the
            // tolerance is new.
            let typed = "\(sized.displayValue) ± 0.1"
            session.editing?.editingDimension = sized.id
            session.finishDimensionEdit(try? Calculator.entry(typed, unit: sized.unit))
            let kept = editing.constraints.first { $0.id == sized.id }
            check(kept?.tolerance == SizeTolerance(0.1) && abs((kept?.value ?? 0) - sized.value) < 1e-9,
                  "a tolerance typed after a dimension's number is kept, and the number stays")
            let shown = kept.flatMap { SketchDimensionLayout($0, in: editing.geometry, unitsPerPoint: 0.6 / 8)?.text } ?? ""
            check(shown.hasSuffix("± 0.1 mm"), "and written after it on the canvas: \(shown)")
            // Typed again without one, it has none.
            session.editing?.editingDimension = sized.id
            session.finishDimensionEdit(try? Calculator.entry("\(sized.displayValue)", unit: sized.unit))
            check(editing.constraints.first { $0.id == sized.id }?.tolerance == nil, "and typed without one, it has none")
        } else {
            fail("no driving length to give a tolerance")
        }
        say("tolerance")

        // A centerline, and a line beside it: the number put past the
        // centerline makes the line's distance across it, drawn across to
        // where the line would be on the far side; on this side, the
        // distance from it.
        session.editing?.drawsConstruction = true
        session.editing?.tool = .line
        click(-55, -48)
        click(-25, -48)
        click(-25, -48, count: 2)
        session.editing?.drawsConstruction = false
        session.editing?.tool = .line
        click(-50, -40)
        click(-35, -40)
        click(-35, -40, count: 2)
        let centerline = editing.geometry.count - 2, top = editing.geometry.count - 1
        check(editing.geometry[centerline].isConstruction && !editing.geometry[top].isConstruction,
              "a centerline drawn, and a line beside it")
        tap("tool.dimension")
        click(-45, -48)
        click(-45, -40)
        check(editing.dimensionPicks == [.curve(centerline), .curve(top)], "the centerline and the line are picked")
        check(editing.dimensionPrompt.contains("past the centerline"), "the hint says what the far side of the centerline makes")
        hover(-20, -44)
        check(editing.dimensionGhost(at: SIMD2(-20, -44))?.title == "Distance", "on the line's side, the ghost is the distance from the centerline")
        hover(-22, -51)
        check(editing.dimensionGhost(at: SIMD2(-22, -51))?.title == "Distance Across Centerline",
              "past the centerline, the distance across it")
        await picture("centerline")
        click(-22, -51)
        let across = editing.constraints.last
        check(across?.type == "Distance" && across?.isAcrossCenterline == true && abs((across?.value ?? 0) - 16) < 1e-6
              && across?.elements == [SketchElement(geometry: top, point: .end), .curve(centerline)],
              "the click puts on the line's distance across the centerline, 16, from the line's end nearer the number")
        check(steps.last == "Distance Across Centerline", "the undo step is named for it: \(steps.last ?? "none")")
        check(SketchDimensionLayout(across!, in: editing.geometry, unitsPerPoint: 0.6 / 8)?.text == "⌀ 16", "written ⌀ 16")
        session.finishDimensionEdit(try? Calculator.entry("30", unit: "mm"))
        await settle()
        let gap = abs(editing.geometry[top].start.y - editing.geometry[centerline].start.y)
        check(abs(gap - 15) < 1e-6, String(format: "30 typed: the line is now %.3f off the centerline", gap))
        check(session.working?.switches(of: across!.id) == [.distance], "its menu offers the distance from the centerline")
        press(.escape)
        say("centerline")

        // Fit in the sketch: all of it, numbers too, in what the toolbar,
        // the rails and the selection bar leave of the canvas. The hint is
        // at the top of the inspector, and takes none of it.
        let clearance = session.renderClearance
        session.canvasFrame = CGRect(origin: .zero, size: size)
        session.renderClearance = 52
        session.canvasCovers = [
            .leading: CGRect(x: 0, y: 52, width: 230, height: 700),
            .trailing: CGRect(x: 1010, y: 52, width: 190, height: 700),
            .bottom: CGRect(x: 540, y: 752, width: 120, height: 34),
        ]
        session.fitAll()
        let room = session.canvasRoom
        check(room.minY == 52 + 20 && room.maxY == 752 - 20,
              "Fit keeps below the toolbar and above the selection bar, with no room kept for the hint in the inspector: \(Int(room.minY))…\(Int(room.maxY))")
        let fitUnits = Double(session.viewpoint.visibleHalfHeight(in: session.model)) * 2 / Double(size.height)
        var drawn = editing.geometry.flatMap { $0.polyline(segmentsPerTurn: 48) }
        for constraint in editing.constraints {
            if let layout = SketchDimensionLayout(constraint, in: editing.geometry, unitsPerPoint: fitUnits) {
                drawn += layout.labelCorners(unitsPerPoint: fitUnits)
            }
        }
        let shown = drawn.compactMap { session.viewpoint.project(editing.plane.place($0), in: size, model: session.model) }
        let fitLeft = shown.map(\.x).min() ?? 0, fitRight = shown.map(\.x).max() ?? 0
        let fitTop = shown.map(\.y).min() ?? 0, fitBottom = shown.map(\.y).max() ?? 0
        check(shown.count == drawn.count && fitLeft >= room.minX - 2 && fitRight <= room.maxX + 2
              && fitTop >= room.minY - 2 && fitBottom <= room.maxY + 2,
              "Fit keeps the sketch and its numbers in the room the rails leave: \(Int(fitLeft))…\(Int(fitRight)) × \(Int(fitTop))…\(Int(fitBottom)) in \(Int(room.minX))…\(Int(room.maxX)) × \(Int(room.minY))…\(Int(room.maxY))")
        check(fitRight - fitLeft > room.width * 0.97 || fitBottom - fitTop > room.height * 0.97, "and fills it one way")
        // With the inspector hidden the hint is over the canvas again, and
        // Fit keeps below it.
        session.canvasCovers[.top] = CGRect(x: 420, y: 52, width: 360, height: 58)
        check(session.canvasRoom.minY == 110 + 20, "with the hint over the canvas, Fit keeps below it: \(Int(session.canvasRoom.minY))")
        session.canvasFrame = .zero
        session.canvasCovers = [:]
        session.renderClearance = clearance
        say("fit")

        // The tile at the head of the right rail says how the sketch
        // stands, in its color; where the solver names constraints that
        // fight, a click on it picks them all, and Delete takes them out.
        guard let solver = editing.solver, let status = item("sketch.status") else { fail("no constraint status tile") }
        check(window.constraintItems.first?.id == "sketch.status" && status.title == SolverStatus.describe(solver).0,
              "the constraint status heads the right rail: \(status.title)")
        guard let length = editing.constraints.last(where: {
            $0.type == "Distance" && $0.isDriving && $0.elements.count == 1 && box.contains($0.elements[0].geometry)
        }) else { fail("no length on the box to give twice") }
        _ = session.changeSketch("Conflicting Length") { sketch in
            sketch.add(SketchConstraint(type: "Distance", value: length.value + 5, elements: length.elements))
        }
        await settle()
        let flagged = editing.flaggedConstraints
        let conflicting = item("sketch.status")
        check(!flagged.isEmpty && flagged.contains { $0.id == editing.constraints.count - 1 }
              && conflicting?.tint == .red && conflicting?.symbol == "exclamationmark.triangle.fill",
              "a side given a second length: \(conflicting?.title ?? "no tile"), red, \(conflicting?.subtitle ?? "nothing to pick")")
        tap("sketch.status")
        check(editing.pickedConstraints.map(\.id) == flagged.map(\.id) && editing.selected.isEmpty && item("sketch.status")?.isOn == true,
              "a click on the status picks the \(flagged.count) constraints it names")
        check(editing.prompt.contains(flagged.count == 1 ? "picked — Delete takes it out" : "\(flagged.count) constraints picked — Delete takes them out"),
              "the hint says so: \(editing.prompt)")
        tap("sketch.status")
        check(editing.pickedConstraints.isEmpty, "a second click lets them go")
        tap("sketch.status")
        let unflagged = editing.constraints.count - flagged.count
        press(.delete)
        await settle()
        check(editing.constraints.count == unflagged && editing.solver?.flagged.isEmpty == true
              && editing.pickedConstraints.isEmpty && item("sketch.status")?.subtitle == nil,
              "Delete takes them out, and the status is \(item("sketch.status")?.title ?? "gone")")
        say("status")

        // The families of drawing tools: each member's key takes it up, and
        // its tile shows it.
        press(.character("p"))
        check(editing.tool == .polyline && item("family.line")?.title == "Polyline", "P takes up Polyline, and the Line tile shows it")
        press(.character("l"))
        check(editing.tool == .line && item("family.line")?.title == "Line", "L takes up Line again")
        press(.character("m"))
        check(editing.tool == .chamfer && item("family.fillet")?.title == "Chamfer", "M takes up Chamfer, on the Fillet tile")
        // The Polygon tool draws as many sides as the choice taken from
        // its tile, a hexagon's until then, and its key takes up that one.
        press(.character("g"))
        check(editing.tool == .polygon && editing.polygonSides == 6 && item("family.polygon")?.title == "Hexagon"
              && editing.prompt.contains("hexagon"), "G takes up the Polygon tool, a hexagon's: \(editing.prompt)")
        check(item("family.polygon")?.menu.map(\.id) == ["tool.polygon.3", "tool.polygon.5", "tool.polygon", "tool.polygon.8", "tool.slot"],
              "the tile's menu has each choice of sides, and the Slot")
        tap("tool.polygon.3")
        check(editing.tool == .polygon && editing.polygonSides == 3 && item("family.polygon")?.title == "Triangle"
              && editing.prompt.contains("triangle"), "Triangle from the tile's menu: \(editing.prompt)")
        let before = editing.geometry.count
        click(300, 300)
        click(304, 300)
        await settle()
        let triangle = Array(editing.geometry.suffix(from: min(before, editing.geometry.count)))
        check(triangle.map(\.kind) == [.line, .line, .line, .circle] && triangle.last?.isConstruction == true,
              "two clicks draw three sides and the circle through their corners: \(triangle.map(\.kind))")
        press(.character("g"))
        check(editing.tool == .polygon && editing.polygonSides == 3, "G takes up the one last used")
        tap("tool.polygon")
        check(editing.polygonSides == 6 && item("family.polygon")?.title == "Hexagon", "and the hexagon again from the menu")
        tap("tool.slot")
        check(editing.tool == .slot && item("family.polygon")?.title == "Slot", "Slot from the Polygon tile's menu")
        press(.escape)
        check(item("family.polygon")?.title == "Slot", "the tile keeps showing the one last used")
        press(.character("e"))
        check(editing.tool == .centerRectangle, "E takes up Center Rectangle")
        press(.escape)
        checkKeys(
            ["l", "p", "r", "e", "c", "a", "s", "g", "t", "o", "f", "m", "i", "n", "u", "q", "d", "delete"].map { ($0, []) }
                + ["a", "p", "t", "n", "h", "v", "e", "s", "l", "d"].map { ($0, [.shift]) },
            "in a sketch"
        )
        // Construction sits with the drawing tools it changes, not at the foot.
        let left = window.railItems.map(\.id)
        check(left.firstIndex(of: "construction") == left.firstIndex(of: "tool.point").map { $0 + 1 }
              && !window.railFooter.contains { $0.id == "construction" },
              "Construction is on the rail just after Point")
        print("Dimensional: sketch, left: " + describe(window.railItems + window.railFooter))
        print("Dimensional: sketch, right: " + describe(window.viewItems + window.constraintItems))
        check(window.railItems.count + window.railFooter.count <= 19, "the sketch's left rail has \(window.railItems.count + window.railFooter.count) tiles")
        check(window.viewItems.count + window.constraintItems.count <= 14, "the sketch's right rail has \(window.viewItems.count + window.constraintItems.count) tiles")
        session.pointer.clear()
        await picture("sketch-rails")

        // Out of the sketch: the model's rails.
        guard let sketchID = session.editing?.featureID else { fail("no sketch") }
        session.finishSketch()
        session.selection = []
        session.subSelection = []
        await settle()
        print("Dimensional: idle, left: " + describe(window.railItems + window.railFooter))
        print("Dimensional: view rail: " + describe(window.viewItems))
        check(item("import")?.title == "Import from a File…" && item("add")?.menu.contains { $0.id == "import" } == true,
              "Import is in Add's menu")
        check(item("home")?.menu.contains { $0.id == "home.front" } == true
              && item("home")?.menu.filter(\.isOn).count == 1,
              "the standard views are in Home's menu, one chosen as home: \(item("home")?.menu.filter(\.isOn).map(\.id) ?? [])")
        check(item("display")?.menu.contains { $0.id == "finishes" } == true
              && item("display")?.menu.contains { $0.id == "projection.orthographic" } == true,
              "Color by Finish and the projection are in Display's menu")
        session.selection = [sketchID]
        print("Dimensional: a sketch selected: " + describe(window.railItems))
        check(item("revolve")?.menu.contains { $0.id == "helix" } == true, "Helix is under Revolve")
        checkKeys(["e", "v", "h", "r", "delete"].map { ($0, []) }, "with a sketch selected")
        // A plain box beside, padded from a sketch of its own.
        session.selection = []
        var plate = Feature.Sketch()
        plate.add(.line(from: SIMD2(60, 0), to: SIMD2(90, 0)))
        plate.add(.line(from: SIMD2(90, 0), to: SIMD2(90, 20)))
        plate.add(.line(from: SIMD2(90, 20), to: SIMD2(60, 20)))
        plate.add(.line(from: SIMD2(60, 20), to: SIMD2(60, 0)))
        let plateSketch = document.contents.add(.sketch(plate), named: "Plate")
        guard let pad = document.contents.sweep(plateSketch.id, as: .pad) else { fail("the plate could not be padded") }
        await settle()
        session.selection = [pad.id]
        print("Dimensional: a solid selected: " + describe(window.railItems))
        check(item("pattern")?.menu.map(\.id) == ["pattern.linear", "pattern.polar", "pattern.scaled", "mirror"],
              "Mirror is in the Pattern tile's menu")
        checkKeys(["m", "h", "o", "r", "p", "i", "delete"].map { ($0, []) } + [("a", [.shift, .command])], "with a solid selected")
        await picture("solid-rails")
        if let part = session.evaluation.partID(of: pad.id) {
            session.selection = []
            session.subSelection = [DimensionalSubElement(objectID: part, element: .face(1))]
            print("Dimensional: a face picked: " + describe(window.railItems))
            check(item("blend")?.menu.map(\.id) == ["fillet", "chamfer"], "Fillet and Chamfer share a tile")
            await picture("face-rails")
            session.subSelection = []
        }
        await picture("idle-rails")

        // A drawing of it: Measure's place is Dimension's, on D, and the
        // automatic switch is just after it in the rail, on ⇧D, not at
        // the foot.
        session.subSelection = []
        session.selection = []
        window.modelCommands.newDrawing?()
        await settle()
        if session.openDrawing != nil {
            // A new drawing opens on the choice of projections; that is
            // put away first.
            session.picksProjections = false
            print("Dimensional: drawing, left: " + describe(window.railItems + window.railFooter))
            check(item("measure")?.title == "Dimension", "the drawing's Measure is called Dimension")
            check(item("dimension")?.title == "Automatic", "and the automatic switch is called Automatic")
            let drawingRail = window.railItems.map(\.id)
            check(drawingRail.firstIndex(of: "dimension") == drawingRail.firstIndex(of: "measure").map { $0 + 1 }
                  && window.railFooter.isEmpty,
                  "Automatic is in the rail just after Dimension, with nothing at the foot")
            check(item("dimension")?.symbol == "bolt.badge.automatic", "and drawn as a bolt with an A")
            checkKeys(["p", "s", "l", "m", "d"].map { ($0, []) } + [("d", [.shift])], "on a drawing")
            press(.character("m"))
            check(session.measuring, "M, its key before, still takes up the drawing's Dimension")
            press(.escape)
            press(.character("d"))
            check(session.measuring, "and D does too")
            press(.escape)
        } else {
            print("Dimensional: no drawing opened here; its rail is not checked")
        }

        print("Dimensional: \(failures == 0 ? "all checks passed" : "\(failures) checks FAILED")")
        exit(failures == 0 ? 0 : 1)
    }
}

/// A rail as a picture, for the scenarios: each tile's symbol, name and
/// keys, the line under it, and a mark on what opens a menu — ◢ where a
/// click does something itself too.
struct RailPicture: View {
    var items: [RailItem]
    var isTrailing = false

    var body: some View {
        VStack(alignment: isTrailing ? .trailing : .leading, spacing: 3) {
            ForEach(items) { item in
                HStack(spacing: 6) {
                    Image(symbol: item.symbol)
                        .symbolRenderingMode(.hierarchical)
                        .frame(width: 18)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(item.title + (item.keys.isEmpty ? "" : "  " + item.keys.joined()))
                            .font(.system(size: 11.5, weight: item.isOn ? .semibold : .regular))
                        if let subtitle = item.subtitle {
                            Text(subtitle).font(.system(size: 9.5)).foregroundStyle(.secondary)
                        }
                    }
                    if !item.menu.isEmpty {
                        Text(item.isSplit ? "◢" : "▸").font(.system(size: 9)).foregroundStyle(.secondary)
                    }
                }
                .foregroundStyle(item.isEnabled ? Color.primary : Color.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 6).fill(item.isOn ? Color.accentColor.opacity(0.35) : Color.gray.opacity(0.18)))
            }
        }
    }
}
#endif

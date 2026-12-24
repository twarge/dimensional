// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

#if DEBUG && os(macOS)
import AppKit
import DimensionalCore
import SwiftUI
import simd

extension SnapshotLauncher {
    /// Draws with the sketch tools the way the window does — the same
    /// session calls the canvas and the keys make — and says after each
    /// step what is in the sketch and which tool is in hand: a square from
    /// the rectangle tool, a run of lines closed on its start, a corner
    /// rounded and its radius typed, a corner cut off by picking its two
    /// lines, two corners rounded alike, a round too big refused. Then pads
    /// the sketch, which only closed outlines allow. Writes a picture with a
    /// fillet about to be made, and one of the sketch at the end.
    ///
    ///     DIMENSIONAL_SCENARIO=sketchtools DIMENSIONAL_SNAPSHOT=out Dimensional   → out-1-preview.png, out-2-done.png
    @MainActor
    static func sketchToolsScenario(output: String) async {
        func fail(_ why: String) -> Never {
            print("Dimensional: scenario failed: \(why)")
            exit(1)
        }
        var contents = DocumentContents()
        let session = DocumentSession()
        var steps = [String]()
        session.commit = { action, change in
            let before = contents
            change(&contents)
            if contents != before { steps.append(action) }
        }
        let isLight = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua
        func settle() async {
            session.rebuild(contents, fileName: "Scenario")
            try? await Task.sleep(for: .milliseconds(20))
            while session.isBuilding { try? await Task.sleep(for: .milliseconds(5)) }
        }
        func say(_ step: String) {
            guard let editing = session.editing else { fail("no sketch open at '\(step)'") }
            let kinds = Dictionary(grouping: editing.geometry, by: \.kind).map { "\($0.value.count) \($0.key.rawValue)" }.sorted()
            let status = editing.solver.map { SolverStatus.describe($0).0 } ?? "unsolved"
            let refused = session.sketchFailure.map { " — refused: \($0)" } ?? ""
            print("Dimensional: \(step): \(kinds.joined(separator: ", ")); \(editing.constraints.count) constraints, \(status); tool \(editing.tool.rawValue); \(steps.count) undo steps\(refused)")
        }
        func click(_ x: Double, _ y: Double, count: Int = 1, square: Bool = false) {
            session.sketchHover(at: SIMD2(x, y), tolerance: 0.5, square: square)
            session.sketchClick(at: SIMD2(x, y), tolerance: 0.5, count: count, square: square)
        }
        var shot = 0
        func picture(_ name: String) async {
            await settle()
            guard let editing = session.editing else { fail("no sketch to draw") }
            shot += 1
            // Straight down on the sketch, as the window turns to face one,
            // and framed on what is drawn.
            var drawn = DimensionalBounds()
            for piece in editing.geometry {
                for point in piece.polyline() { drawn.expand(to: SIMD3<Float>(Float(point.x), Float(point.y), 0)) }
            }
            // Its own, since the session's is still gliding to the sketch.
            var viewpoint = session.viewpoint
            viewpoint.aspect = 1.5
            viewpoint.apply(.top)
            viewpoint.fit(drawn)
            viewpoint.zoom = 1.2
            var appearance = CanvasScene.Appearance()
            appearance.isLight = isLight
            appearance.hiddenPart = session.evaluation.partID(of: editing.featureID)
            appearance.faintCuts = true
            appearance.fade = 1
            do {
                var image = try await CanvasSnapshot.render(session.model, viewpoint: viewpoint, appearance: appearance)
                let renderer = ImageRenderer(content: SketchOverlay(
                    session: editing, pointer: session.pointer, viewpoint: viewpoint, model: session.model
                ).frame(width: CGFloat(image.width), height: CGFloat(image.height))
                    .environment(\.colorScheme, isLight ? .light : .dark))
                if let drawn = renderer.cgImage,
                   let context = CGContext(
                       data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                   ) {
                    let whole = CGRect(x: 0, y: 0, width: image.width, height: image.height)
                    context.draw(image, in: whole)
                    context.draw(drawn, in: whole)
                    image = context.makeImage() ?? image
                }
                let path = "\(output)-\(shot)-\(name).png"
                CanvasSnapshot.writePNG(image, to: URL(fileURLWithPath: path))
                print("Dimensional: wrote \(path)")
            } catch {
                fail(error.localizedDescription)
            }
        }

        session.newSketch(on: PrincipalPlane.xy.placement)
        guard session.editing != nil else { fail("no sketch was opened") }

        // A rectangle, and then one with Shift held: a square.
        session.editing?.tool = .rectangle
        click(-40, -10)
        click(-22, 4)
        say("rectangle")
        session.editing?.tool = .rectangle
        click(0, 0)
        click(24, 9, square: true)
        say("square, Shift held")
        if let pieces = session.editing?.geometry.suffix(4) {
            print("Dimensional: its sides: " + pieces.map { String(format: "%.3f", simd_distance($0.start, $0.end)) }.joined(separator: ", "))
        }
        session.editing?.tool = .centerRectangle
        click(-30, 30)
        click(-22, 33, square: true)
        say("center square, Shift held")

        // A run of lines: each click ends one and starts the next, and
        // coming back to the start closes it and puts the tool down.
        session.editing?.tool = .line
        click(40, 0)
        click(60, 0)
        say("first line")
        click(60, 14)
        say("second line")
        click(40, 0)
        say("back to the start")
        // And one ended by a double-click.
        session.editing?.tool = .line
        click(40, 30)
        click(55, 30)
        click(55, 40)
        click(55, 40, count: 2)
        say("open run, double-clicked")
        // The rest put their one thing down and are put down themselves.
        session.editing?.tool = .circle
        click(-30, -30)
        click(-25, -30)
        say("circle")
        session.editing?.tool = .point
        click(-45, 20)
        say("point")

        // The Construction switch with nothing selected: every tool draws
        // construction until it is turned off, and the tool is put down as
        // usual between shapes.
        func constructionCount() -> Int { session.editing?.geometry.count { $0.isConstruction && $0.kind != .point } ?? 0 }
        let constructionBefore = constructionCount()
        session.toggleConstruction()
        guard session.editing?.drawsConstruction == true else { fail("the Construction switch did not turn the tools to construction") }
        session.editing?.tool = .line
        click(-45, -50)
        click(-20, -50)
        click(-20, -50, count: 2)
        session.editing?.tool = .circle
        click(10, -45)
        click(14, -45)
        say("construction line and circle")
        guard constructionCount() == constructionBefore + 2 else {
            fail("drawn with construction on, \(constructionCount() - constructionBefore) pieces were construction, not 2")
        }
        session.toggleConstruction()
        session.editing?.tool = .circle
        click(10, -60)
        click(13, -60)
        guard constructionCount() == constructionBefore + 2, session.editing?.drawsConstruction == false else {
            fail("with construction off, the circle drawn was construction")
        }
        // That circle was only to show it; it goes again.
        session.editing?.tool = .select
        click(13, -60)
        session.deleteSketchSelection()
        // The eraser dragged fast over two circles takes both, as one step,
        // and touched to a third takes that.
        let before = session.editing?.geometry.count, stepsBefore = steps.count
        for x in [10.0, 20, 30] {
            session.editing?.tool = .circle
            click(x, -60)
            click(x + 3, -60)
        }
        let drawn = steps.count
        session.editing?.tool = .erase
        guard session.sketchPress(at: SIMD2(4, -60), tolerance: 0.5) else { fail("the eraser did not take the press") }
        session.sketchDrag(to: SIMD2(24, -60), ended: false)
        session.sketchDrag(to: SIMD2(25, -60), ended: true)
        guard steps.count == drawn + 1 else { fail("the eraser's drag was \(steps.count - drawn) steps, not 1") }
        click(33, -60)
        guard steps.count == drawn + 2, drawn > stepsBefore, session.editing?.geometry.count == before else {
            fail("the eraser left \((session.editing?.geometry.count ?? 0) - (before ?? 0)) pieces of the three circles")
        }
        say("three circles erased")
        // With a piece selected, the switch changes that piece instead, and
        // leaves the tools as they were.
        session.editing?.tool = .select
        click(-25, -30)
        guard let picked = session.editing?.selected.first?.geometry else { fail("the circle was not selected") }
        guard session.editing?.prompt.contains("Q turns construction") == true else {
            fail("with a piece selected, the hint does not say Q: \(session.editing?.prompt ?? "")")
        }
        session.toggleConstruction()
        guard session.editing?.geometry.piece(at: picked)?.isConstruction == true,
              session.editing?.drawsConstruction == false else { fail("the selected circle was not made construction") }
        say("selected circle made construction")
        session.toggleConstruction()
        guard session.editing?.geometry.piece(at: picked)?.isConstruction == false else { fail("the circle was not made profile again") }
        session.editing?.selected = []

        // Round the square's corner at (24, 0): the corner, then how far.
        session.editing?.tool = .fillet
        click(24, 0)
        say("fillet: corner picked")
        session.sketchHover(at: SIMD2(24 - 1.2, 1.2), tolerance: 0.5, square: false)
        await picture("preview")
        click(24 - 1.2, 1.2)
        say("fillet placed")
        print("Dimensional: radius open for typing: \(session.editing?.editingDimension.map(String.init) ?? "no")")
        session.finishDimensionEdit(try? Calculator.entry("5", unit: "mm"))
        say("radius typed as 5")

        // Cut off the square's opposite corner, picked by its two lines.
        session.editing?.tool = .chamfer
        click(12, 24)
        say("chamfer: one line picked")
        click(0, 12)
        say("chamfer: the other line picked")
        click(2, 22)
        say("chamfer placed")
        session.finishDimensionEdit(try? Calculator.entry("6", unit: "mm"))
        say("distance typed as 6")

        // Two corners of the first rectangle selected, then rounded alike.
        session.editing?.tool = .select
        click(-40, -10)
        click(-22, 4)
        session.editing?.tool = .fillet
        say("fillet with two corners selected")
        click(-39, -9)
        say("both rounded")
        session.finishDimensionEdit(nil)

        // Too big for the lines, and a corner an arc ends at.
        session.editing?.tool = .fillet
        click(60, 0)
        click(40, 30)
        say("a round too big")
        session.sketchEscape()
        if let arc = session.editing?.geometry.first(where: { $0.kind == .arc }) {
            click(arc.start.x, arc.start.y)
            say("a corner an arc ends at")
        }
        session.editing?.tool = .select

        if let editing = session.editing {
            for constraint in editing.constraints where constraint.isDimensional {
                print("Dimensional: dimension \(constraint.type) \(SketchDimensionLayout.format(constraint.displayValue)) on \(constraint.elements.map { $0.describe(in: editing.geometry) }.joined(separator: " – "))")
            }
        }
        session.pointer.clear()
        await picture("done")

        // Pad it: every outline has to be closed for that.
        guard let sketch = session.editing?.featureID, let plane = session.editing?.plane else { fail("no sketch to pad") }
        session.finishSketch()

        // Extrude taken up looking square onto the sketch just left: the
        // view turns to see the arrow from the side, gliding there over a
        // turn's time rather than jumping.
        try? await Task.sleep(for: .seconds(DocumentSession.sketchGlideDuration + 0.1))
        session.viewpoint.align(to: plane)
        let origin = plane.place(.zero)
        let normal = simd_normalize(simd_cross(plane.place(SIMD2(1, 0)) - origin, plane.place(SIMD2(0, 1)) - origin))
        func facing() -> Float { abs(simd_dot(session.viewpoint.direction, normal)) }
        session.selection = [sketch]
        session.beginExtrude(in: contents)
        guard session.tool != nil else { fail("Extrude did not start on the sketch") }
        let atOnce = facing()
        try? await Task.sleep(for: .seconds(DocumentSession.turnDuration / 2))
        let midway = facing()
        try? await Task.sleep(for: .seconds(DocumentSession.turnDuration / 2 + 0.15))
        let after = facing()
        print(String(format: "Dimensional: extrude from square on: facing %.3f at once, %.3f midway, %.3f after", atOnce, midway, after))
        guard atOnce > 0.999, midway < atOnce - 0.005, midway > after + 0.005, after < 0.92 else {
            fail("the view did not glide round to see the arrow")
        }
        session.cancelAnyTool()
        // The open run of lines would stop it.
        if let index = contents.features.firstIndex(where: { $0.id == sketch }),
           case var .sketch(drawn) = contents.features[index].kind {
            let open = drawn.geometry.filter { $0.kind == .line && $0.start.x >= 40 && $0.start.y >= 30 }.map(\.id)
            drawn.removeGeometry(open)
            contents.features[index].kind = .sketch(drawn)
        }
        guard let pad = contents.sweep(sketch, as: .pad) else { fail("the sketch could not be padded") }
        await settle()
        let state = session.state(of: pad.id)
        print(String(format: "Dimensional: padded: volume %.3f%@", state?.info?.volume ?? -1, state?.error.map { " error: \($0)" } ?? ""))
        exit(0)
    }
}
#endif

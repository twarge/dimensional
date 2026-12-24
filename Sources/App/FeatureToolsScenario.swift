// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

#if DEBUG && os(macOS)
import AppKit
import DimensionalCore
import SwiftUI
import simd

extension SnapshotLauncher {
    /// The Hole and Pattern tools, used the way the window uses them — the
    /// same session calls the rail, the canvas and the panel make — on a
    /// plate 60 × 60 × 10: a counterbored clearance hole clicked onto its
    /// top face and a second click beside it; Done; the hole patterned in
    /// a row, its arrow pulled, then turned round the plate, grown and
    /// mirrored; the whole plate mirrored and joined; and holes at the
    /// circles of a sketch under it, whatever their size. Says what each
    /// step made, fails on anything that did not build, and writes a
    /// picture of the canvas with the rails and the tool's panel at each,
    /// and of the inspector with the finished hole.
    ///
    ///     DIMENSIONAL_SCENARIO=featuretools DIMENSIONAL_SNAPSHOT=out Dimensional
    ///         → out-1-plate.png, out-2-hole.png, … out-9-inspector.png
    @MainActor
    static func featureToolsScenario(output: String) async {
        let document = DimensionalDocument()
        let session = DocumentSession()
        session.commit = { _, change in change(&document.contents) }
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

        // The plate.
        var outline = Feature.Sketch()
        let corners = [SIMD2(0.0, 0), SIMD2(60, 0), SIMD2(60, 60), SIMD2(0, 60)]
        for index in 0..<4 { outline.add(.line(from: corners[index], to: corners[(index + 1) % 4])) }
        let sketch = document.contents.add(.sketch(outline), named: "Sketch")
        var extrude = Feature.Extrude(sketch: sketch.id)
        extrude.extent = .length(10)
        let pad = document.contents.add(.extrude(extrude), named: "Pad")

        func settle() async {
            // Whatever is being shown: the document, or a tool's preview of it.
            if !session.hasTool { session.rebuild(document.contents, fileName: "Scenario") }
            try? await Task.sleep(for: .milliseconds(20))
            while session.isBuilding { try? await Task.sleep(for: .milliseconds(5)) }
        }
        var step = 0
        func compose(_ canvas: CGImage, with view: some View, size: CGSize) async -> CGImage {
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
        func shot(_ name: String) async {
            await settle()
            step += 1
            let viewpoint = session.viewpoint
            var appearance = CanvasScene.Appearance(
                drawStyle: session.viewpoint.drawStyle, selectedObjects: session.selectedParts
            )
            appearance.isLight = Self.isLight
            appearance.lines = session.viewpoint.lines
            for element in session.subSelection {
                appearance.selectedElements[element.objectID, default: []].insert(element.element)
            }
            do {
                let canvas = try await CanvasSnapshot.render(session.model, viewpoint: viewpoint, appearance: appearance, size: size)
                // What the window draws over the canvas for the tool in
                // hand, drawn here piece by piece: the window's own chrome
                // puts the panel in the inspector when that is up, and
                // leaves the rails out of a picture made off screen.
                let window = DocumentView(document: document, session: session)
                let over = ZStack {
                    if let pattern = session.patternTool {
                        PatternHandle(tool: pattern, viewpoint: viewpoint, model: session.model)
                    }
                    if let holes = session.holeTool {
                        HoleMarks(tool: holes, viewpoint: viewpoint, model: session.model)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(window.railItems) { item in
                            Label(item.title, symbol: item.symbol)
                                .font(.system(size: 12, weight: item.isOn ? .semibold : .regular))
                                .foregroundStyle(item.isEnabled ? Color.primary : Color.secondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(RoundedRectangle(cornerRadius: 6).fill(item.isOn ? Color.accentColor.opacity(0.35) : Color.gray.opacity(0.18)))
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    window.hint
                        .padding(.top, 10)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    Group {
                        if let pattern = session.patternTool {
                            PatternSettings(tool: pattern, failure: session.patternFailure, session: session, isPanel: true)
                        } else if let holes = session.holeTool {
                            HoleSettings(tool: holes, failure: session.holeFailure, session: session, isPanel: true)
                        } else if let fasteners = session.fastenerTool {
                            FastenerSettings(tool: fasteners, failure: session.fastenerFailure, session: session, isPanel: true)
                        }
                    }
                    .environment(\.valueContext, ValueContext(contents: document.contents, report: session.values))
                    .padding(.leading, 190)
                    .padding(.bottom, 14)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                    SelectionBar(
                        summary: nil, onCancel: { session.cancelAnyTool() }, onDone: { session.finishAnyTool() }
                    )
                    .padding(.bottom, 14)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                }
                .environment(\.colorScheme, Self.isLight ? .light : .dark)
                let image = await compose(canvas, with: over, size: size)
                let path = "\(output)-\(step)-\(name).png"
                CanvasSnapshot.writePNG(image, to: URL(fileURLWithPath: path))
                print("Dimensional: wrote \(path)")
            } catch {
                fail(error.localizedDescription)
            }
        }
        /// The inspector for what is selected, as the window shows it.
        func inspectorShot(
            _ name: String, height: CGFloat = 800, of shown: (session: DocumentSession, contents: DocumentContents)? = nil
        ) async {
            await settle()
            let panel = CGSize(width: 340, height: height)
            let blank = CGContext(
                data: nil, width: Int(panel.width), height: Int(panel.height), bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )!
            blank.setFillColor(Self.isLight ? .white : CGColor(gray: 0.12, alpha: 1))
            blank.fill(CGRect(origin: .zero, size: panel))
            let contents = shown?.contents ?? document.contents
            let session = shown?.session ?? session
            let inspector = InspectorView(contents: contents, session: session, update: { _, _ in })
                .environment(\.valueContext, ValueContext(contents: contents, feature: session.selection.first, report: session.values))
            let image = await compose(blank.makeImage()!, with: inspector, size: panel)
            step += 1
            let path = "\(output)-\(step)-\(name).png"
            CanvasSnapshot.writePNG(image, to: URL(fileURLWithPath: path))
            print("Dimensional: wrote \(path)")
        }
        func volume(_ id: UUID) -> Double { session.state(of: id)?.info?.volume ?? -1 }
        func screen(_ point: SIMD3<Double>) -> CGPoint {
            guard let at = session.viewpoint.project(SIMD3<Float>(point), in: size, model: session.model) else {
                fail("\(point) is off screen")
            }
            return at
        }
        /// The plate's flat face looking up.
        func topFace() -> DimensionalSubElement? {
            for part in session.model.parts where !part.isSketch {
                var best: (face: UInt32, z: Float)?
                for vertex in part.mesh.vertices where vertex.normal.z > 0.999 && vertex.faceID > 0 {
                    if best == nil || vertex.position.z > best!.z { best = (vertex.faceID, vertex.position.z) }
                }
                if let best { return DimensionalSubElement(objectID: part.id, element: .face(Int(best.face))) }
            }
            return nil
        }

        session.rebuild(document.contents, fileName: "Scenario")
        await settle()
        session.viewpoint.fit(session.model.bounds)
        session.viewpoint.azimuth += 0.25
        await shot("plate")
        let plate = volume(pad.id)
        check(abs(plate - 36000) < 1, String(format: "the plate is %.1f mm³", plate))

        // MARK: Holes

        // Hole on the rail, with nothing picked: a click on the top face.
        session.lastHoleRecipe = HoleRecipe(standard: .isoMetric, size: "M5x0.8", fit: .clearance, mouth: .counterbore)
        session.beginHoles(in: document.contents)
        check(session.holeTool != nil && session.workbench(in: document.contents) == .tool, "Hole is the tool in hand")
        _ = session.holeClick(at: screen(SIMD3(12, 12, 10)), in: size, element: nil)
        await settle()
        guard let holes = session.holeTool, holes.points.count == 1 else { fail("a click on the top face placed no hole") }
        check(isNear(holes.points[0], SIMD2(12, 12), 0.6), "the hole is where the face was clicked: \(holes.points[0])")
        check(holes.face != nil, "its sketch holds on to the face: \(holes.face?.name ?? "none")")
        print(String(format: "Dimensional: one hole, ⌀%.2f with a counterbore — %@", holes.recipe.diameter, session.holeFailure ?? "built"))
        // The panel's settings: tapped M6, 12 deep, with its thread.
        session.updateHoles { $0.recipe = $0.recipe.changed { $0.size = "M6x1" } }
        session.updateHoles { $0.recipe = $0.recipe.changed { $0.fit = .tapped; $0.mouth = .plain } }
        await settle()
        let tapped = volume(holes.holeID)
        check(session.holeFailure == nil && tapped < plate, String(format: "tapped M6 ↧12 cut it to %.1f mm³", tapped))
        // Back to a counterbored clearance hole, the one the pattern repeats.
        session.updateHoles { $0.recipe = $0.recipe.changed { $0.fit = .clearance; $0.mouth = .counterbore } }
        await shot("hole")
        let one = volume(holes.holeID)
        check(session.holeFailure == nil && one < plate, String(format: "a counterbored M6 clearance hole: %.1f mm³", one))
        session.finishHoles()
        await settle()
        guard let hole = document.contents.features.last, case let .hole(made) = hole.kind else { fail("Done left no hole") }
        check(made.thread == nil && made.diameter == 6.6 && made.depth == nil, "Done left Hole: ⌀\(made.diameter), \(made.mouth)")
        check(session.selection == [hole.id], "the hole is selected after Done")
        await shot("hole-done")

        // MARK: Patterns

        session.beginPattern(.linear, in: document.contents)
        guard let linear = session.patternTool else { fail("Pattern did not start on the selected hole") }
        check(linear.draft.sources == [hole.id] && linear.draft.direction == SIMD3(1, 0, 0),
              "the pattern repeats the hole along X")
        check(linear.draft.spacing == 20 && linear.draft.count == 3,
              "spaced to fit the counterbore: \(linear.draft.count) × \(linear.draft.spacing) mm")
        await shot("linear")
        let three = volume(linear.feature.id)
        let bore = plate - one
        check(abs((plate - three) - 3 * bore) < bore * 0.05, String(format: "three holes: %.1f mm³", three))
        // The arrow, pulled out: the spacing follows.
        guard let handle = session.patternHandle(in: size), session.patternPress(at: handle, in: size) else {
            fail("the pattern's arrow could not be taken hold of")
        }
        let far = linear.frame.place(linear.draft.center + SIMD3(42, 0, 0))
        session.patternDrag(to: screen(far), in: size, ended: false)
        session.patternDrag(to: screen(far), in: size, ended: true)
        check(abs((session.patternTool?.draft.spacing ?? 0) - 21) < 0.6,
              "pulling the arrow spaced them \(session.patternTool?.draft.spacing ?? 0) mm")
        session.updatePattern { $0.draft.rows = 2; $0.draft.rowSpacing = 30 }
        await shot("linear-grid")
        check(session.patternFailure == nil, "a grid of 3 × 2: \(session.patternFailure ?? "built")")

        /// The pattern being set up, which another kind makes afresh.
        func shown() -> UUID { session.patternTool?.feature.id ?? UUID() }
        session.setPatternKind(.polar)
        await shot("polar")
        check(session.patternFailure == nil && abs((plate - volume(shown())) - 6 * bore) < bore * 0.1,
              "six round the plate's middle: \(session.patternFailure ?? "built")")
        session.setPatternKind(.scaled)
        await settle()
        check(session.patternFailure == nil, "grown copies: \(session.patternFailure ?? "built")")
        session.setPatternKind(.mirror)
        await shot("mirror-features")
        check(session.patternFailure == nil && abs((plate - volume(shown())) - 2 * bore) < bore * 0.05,
              "the hole mirrored across the plate's middle: \(session.patternFailure ?? "built")")
        session.setPatternKind(.polar)
        session.finishPattern()
        await settle()
        guard let polar = document.contents.features.last, case let .polarPattern(round) = polar.kind else {
            fail("Done left no polar pattern")
        }
        check(round.count == 6 && round.step == 60 && round.origin == SIMD3(30, 30, 5), "Done left \(polar.label): 6 × 60° about the middle")

        // The whole plate, mirrored across YZ and joined.
        session.selection = [pad.id]
        session.beginPattern(.mirror, in: document.contents)
        guard let whole = session.patternTool, whole.draft.isWholeSolid else { fail("Mirror did not take the whole plate") }
        await shot("mirror-whole")
        let doubled = volume(whole.feature.id)
        check(abs(doubled - 2 * volume(polar.id)) < 1, String(format: "the plate and its image: %.1f mm³", doubled))
        session.finishPattern()
        await settle()

        // The inspector, with the hole picked.
        session.selection = [hole.id]
        await settle()
        do {
            let panel = CGSize(width: 340, height: 800)
            let blank = CGContext(
                data: nil, width: Int(panel.width), height: Int(panel.height), bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )!
            blank.setFillColor(Self.isLight ? .white : CGColor(gray: 0.12, alpha: 1))
            blank.fill(CGRect(origin: .zero, size: panel))
            let contents = document.contents
            let inspector = InspectorView(contents: contents, session: session, update: { _, _ in })
                .environment(\.valueContext, ValueContext(contents: contents, feature: hole.id, report: session.values))
            let image = await compose(blank.makeImage()!, with: inspector, size: panel)
            step += 1
            let path = "\(output)-\(step)-inspector.png"
            CanvasSnapshot.writePNG(image, to: URL(fileURLWithPath: path))
            print("Dimensional: wrote \(path)")
        }

        // MARK: Changing what was made

        // A double-click on the pad: the Extrude tool on it, in its place,
        // the view rolled back to it, past the hole cut in it.
        func index(_ id: UUID) -> Int? { document.contents.features.firstIndex { $0.id == id } }
        let padIndex = index(pad.id)
        let before0 = document.contents.features.count
        session.editFeature(pad.id, in: document.contents)
        check(session.tool?.isEditing == true && session.tool?.feature.id == pad.id, "Edit Pad takes up the Extrude tool")
        check(session.tool?.distance == 10 && session.tool?.result == .newBody, "at the pad's 10 mm, a body of its own")
        check(session.shownUpTo == [pad.id] && session.featureEdit?.feature == pad.id, "the view rolled back to the pad")
        session.updateTool { $0.distance = 15 }
        await shot("edit-pad")
        check(abs(volume(pad.id) - 54000) < 1, String(format: "pulled to 15 mm: %.1f mm³", volume(pad.id)))
        session.finishTool()
        await settle()
        if case let .extrude(changed)? = document.contents.feature(pad.id)?.kind {
            check(changed.extent == .length(15) && index(pad.id) == padIndex, "Done changed Pad in its place: \(changed.extent)")
        } else {
            check(false, "Pad is still an extrusion")
        }
        check(session.shownUpTo.isEmpty && session.featureEdit == nil, "and rolled the view forward again")
        check(document.contents.features.count == before0, "nothing was added")

        // Cancel puts it back as it was.
        let before = document.contents
        session.editFeature(pad.id, in: document.contents)
        session.updateTool { $0.distance = 3 }
        await settle()
        session.cancelAnyTool()
        await settle()
        check(document.contents == before && session.shownUpTo.isEmpty, "Cancel left the history and the view as they were")

        // The hole, its points and size, rolled back to before the pattern.
        session.editFeature(hole.id, in: document.contents)
        await settle()
        guard let editing = session.holeTool, editing.isEditing else { fail("Edit Hole did not take up the Hole tool") }
        check(editing.points.count == 1 && editing.recipe.mouth == .counterbore, "with its one point, counterbored")
        check(session.shownUpTo == [hole.id], "the view rolled back to the hole, before the pattern")
        _ = session.holeClick(at: screen(SIMD3(40, 12, 15)), in: size, element: nil)
        session.updateHoles { $0.recipe = $0.recipe.changed { $0.mouth = .plain } }
        await shot("edit-hole")
        check(session.holeTool?.points.count == 2 && session.holeFailure == nil, "a second hole clicked beside it: \(session.holeFailure ?? "built")")
        session.finishHoles()
        await settle()
        let drilled = document.contents.features.filter { if case .hole = $0.kind { true } else { false } }
        if case let .hole(changed)? = document.contents.feature(hole.id)?.kind,
           case let .sketch(points)? = document.contents.feature(changed.sketch)?.kind {
            check(drilled.count == 1 && changed.mouth == .plain && points.geometry.count == 2,
                  "Done left the one Hole, plain, at \(points.geometry.count) points")
        } else {
            check(false, "the hole and its sketch are still there")
        }
        check(session.shownUpTo.isEmpty, "and rolled the view forward again")

        // The polar pattern, with its numbers.
        session.editFeature(polar.id, in: document.contents)
        guard let round = session.patternTool, round.isEditing else { fail("Edit PolarPattern did not take up the Pattern tool") }
        check(round.draft.kind == .polar && round.draft.polarCount == 6 && round.draft.sweep == 360, "six over a whole turn")
        session.updatePattern { $0.draft.polarCount = 4 }
        await shot("edit-polar")
        let polarIndex = index(polar.id)
        session.finishPattern()
        await settle()
        if case let .polarPattern(changed)? = document.contents.feature(polar.id)?.kind {
            check(changed.count == 4 && changed.step == 90 && index(polar.id) == polarIndex, "Done left 4 × 90° in its place")
        } else {
            check(false, "the polar pattern is still one")
        }

        // A feature no tool takes up is changed in the inspector, and
        // picking something else ends it.
        session.editFeature(sketch.id, in: document.contents)
        check(!session.hasTool && session.featureEdit?.feature == sketch.id, "a sketch is changed in the inspector")
        session.selection = []
        check(session.featureEdit == nil, "picking something else ends it")

        // MARK: Holes at a sketch's circles

        // A sketch under the plate, its circles three sizes: selected, Hole
        // drills one of its own size at each, up into the plate above.
        var marks = Feature.Sketch()
        marks.plane = PrincipalPlane.xy.placement
        marks.add(.circle(center: SIMD2(20, 30), radius: 1))
        marks.add(.circle(center: SIMD2(30, 30), radius: 4))
        marks.add(.circle(center: SIMD2(40, 30), radius: 2))
        marks.add(.circle(center: SIMD2(30, 30), radius: 10, construction: true))
        let drive = document.contents.add(.sketch(marks), named: "Sketch")
        await settle()
        guard let plateTip = document.contents.body(containing: pad.id)?.tip else { fail("the plate has no body") }
        let solid = volume(plateTip)
        session.selection = [drive.id]
        session.beginHoles(in: document.contents)
        guard let atCircles = session.holeTool, let driving = atCircles.driving else { fail("Hole with a sketch selected did not take its circles") }
        check(driving.mouths.count == 3, "a hole at each of its 3 circles, not its construction circle: \(driving.mouths.count)")
        check(atCircles.target == plateTip, "into the plate: \(atCircles.target.flatMap { document.contents.feature($0)?.label } ?? "nothing")")
        check(atCircles.recipe.isReversed, "drilled up, along the sketch's normal, since the plate is above it")
        session.updateHoles { $0.recipe = $0.recipe.changed { $0.standard = .isoMetric; $0.size = "M3x0.5"; $0.fit = .clearance; $0.mouth = .plain } }
        session.updateHoles { $0.recipe = $0.recipe.changed { $0.depth = nil } }
        await shot("sketch-holes")
        // The plate is 15 thick since its pad was pulled further.
        let threeHoles = Double.pi * 1.7 * 1.7 * 15 * 3
        let cut = solid - volume(atCircles.holeID)
        check(session.holeFailure == nil && abs(cut - threeHoles) < threeHoles * 0.05,
              String(format: "three ⌀3.4 holes right through took %.1f mm³ (%.1f expected)", cut, threeHoles))
        check(session.lastHoleRecipe.isReversed == false, "the next holes on a face are not reversed for it")
        session.finishHoles()
        await settle()
        guard let sketchHole = document.contents.features.last, case let .hole(fromSketch) = sketchHole.kind,
              fromSketch.sketch == drive.id else { fail("Done left no hole on the sketch") }
        check(document.contents.features.filter { $0.id == drive.id }.count == 1, "the sketch is the hole's own, not a copy")
        // Taken up again with the sketch still driving it.
        session.editFeature(sketchHole.id, in: document.contents)
        await settle()
        check(session.holeTool?.driving?.mouths.count == 3 && session.holeTool?.isEditing == true, "a double-click takes it up at the sketch's circles")
        session.updateHoles { $0.recipe = $0.recipe.changed { $0.size = "M4x0.7" } }
        session.finishHoles()
        await settle()
        if case let .hole(resized)? = document.contents.feature(sketchHole.id)?.kind {
            check(resized.diameter == 4.5 && resized.sketch == drive.id, "Done left it ⌀\(resized.diameter) at the same sketch")
        }
        // A circle moved off the plate takes its hole with it.
        let fourAll = volume(sketchHole.id)
        if let at = document.contents.features.firstIndex(where: { $0.id == drive.id }),
           case var .sketch(moved) = document.contents.features[at].kind {
            moved.removeGeometry([0])
            moved.add(.circle(center: SIMD2(90, 30), radius: 1))
            document.contents.features[at].kind = .sketch(moved)
        }
        await settle()
        let oneHole = Double.pi * 2.25 * 2.25 * 15
        let back = volume(sketchHole.id) - fourAll
        check(abs(back - oneHole) < oneHole * 0.05, String(format: "a circle moved off the plate gave back %.1f mm³ (%.1f, one hole)", back, oneHole))

        // Continue Hole: on into the next body along it, one 5 clear of the
        // plate, with a farther one to choose instead.
        let alone = document.contents
        var ends = [UUID]()
        for (name, middle) in [("Far", 50.0), ("Near", 25.0)] {
            var box = Feature.Box()
            (box.length, box.width, box.height) = (60, 60, 10)
            box.placement.position = SIMD3(30, 30, middle)
            ends.append(document.contents.add(.box(box), named: name).id)
        }
        await settle()
        session.selection = [sketchHole.id]
        session.continueHole(sketchHole.id, in: document.contents)
        await settle()
        guard let continued = session.holeTool else { fail("Continue Hole took up no tool: \(session.status ?? "")") }
        check(continued.target == ends[1] && continued.driving?.continuing?.solids == [ends[1], ends[0]],
              "the nearest body along the hole is taken, the farther offered")
        check(continued.recipe.fit == .tapped && continued.recipe.size == "M4x0.7" && continued.recipe.isReversed,
              "clearance goes on tapped, the same size and way: \(continued.recipe.title)")
        session.updateHoles { $0.recipe = $0.recipe.changed { $0.depth = 6 } }
        await settle()
        // Two of its three places are over it: ⌀3.3, 6 deep from its own
        // face, and the drill's point.
        let threaded = 2 * (Double.pi * 1.65 * 1.65 * (6 + 1.65 / tan(59 * Double.pi / 180) / 3))
        let gone = 36000 - volume(continued.holeID)
        check(session.holeFailure == nil && abs(gone - threaded) < threaded * 0.02,
              String(format: "it is drilled from where it goes in: %.1f mm³ (%.1f) %@", gone, threaded, session.holeFailure ?? ""))
        await shot("continue-hole")
        session.finishHoles()
        await settle()
        if case let .hole(made)? = document.contents.feature(continued.holeID)?.kind {
            check(made.sketch == drive.id && made.startsAtEntry && document.contents.holeSeries(of: made).map(\.id) == [sketchHole.id, continued.holeID],
                  "Done left a hole of its own at the first one's sketch")
        } else {
            fail("Done left no hole")
        }
        await inspectorShot("hole-series", height: 1300)
        document.contents = alone
        session.selection = []
        await settle()

        // MARK: Fasten

        // Fasten… in the hole's inspector, where nothing is in its holes
        // yet: the tool taken up on them, whatever is picked.
        session.selection = [hole.id]
        await inspectorShot("hole-inspector", height: 1300)
        check(document.contents.fasteners(inHolesOf: hole).isEmpty, "nothing is in the hole's holes: its inspector offers Fasten…")
        session.selection = []
        session.beginFasteners(in: document.contents, hole: hole.id)
        check(session.fastenerTool?.holeFeature?.feature.id == hole.id, "Fasten… takes the tool up on the hole's own holes")
        session.cancelFasteners()

        // Fasten on the rail, with nothing picked: a click down the first
        // hole, the counterbored M6 clearance hole at (12, 12), right
        // through the plate.
        session.selection = []
        session.subSelection = []
        session.beginFasteners(in: document.contents)
        check(session.fastenerTool != nil && session.workbench(in: document.contents) == .tool, "Fasten is the tool in hand")
        check(session.fastenerTool?.isEmpty == true, "with nothing picked it waits for a hole")
        _ = session.fastenerClick(at: screen(SIMD3(12, 12, 15)), in: size, element: nil)
        await settle()
        guard let fasten = session.fastenerTool, let (drilled, inHole) = fasten.holeFeature else {
            fail("a click down the hole picked no Hole feature: \(session.status ?? "")")
        }
        check(drilled.id == hole.id, "the click picked \(drilled.label), the hole it went down")
        check(fasten.fastener.standard == "ISO4762" && fasten.fastener.size == "M6", "a socket head cap screw, \(fasten.fastener.size), the holes' size")
        check(inHole.takesNut, "a clearance hole right through takes a nut")
        let through = fasten.exit ?? -1
        check(abs(through - 15) < 0.01, String(format: "the hole comes out of the plate %.2f along it (15)", through))
        check(fasten.fastener.length == fasten.suggestedLength, "its length follows what the hole needs: \(fasten.fastener.length)")
        await shot("fasten")
        // Washers under the head, and a nut with its washers on the far side.
        session.updateFasteners { tool in
            tool.fastener.holes?.washer = true
            var nut = Feature.Fastener.Nut()
            nut.washer = true
            nut.lockWasher = true
            tool.fastener.holes?.nut = nut
        }
        await settle()
        guard let nutted = session.fastenerTool else { fail("the tool went away") }
        // Through 15 less the counterbore, the washers and nut, 2 threads.
        check(session.fastenerFailure == nil, "screw, washers and nut built: \(session.fastenerFailure ?? "")")
        check(nutted.fastener.length >= 15 && nutted.fastener.length == nutted.suggestedLength,
              "a nut on makes it longer: \(nutted.fastener.length)")
        let stacked = (try? nutted.fastener.stack(in: inHole, exit: through)) ?? []
        check(stacked.map(\.fastener.standard) == ["ISO4762", "ISO7092", "ISO7089", "DIN127", "ISO4032"], "screw, small washer; washer, lock washer, nut")
        await shot("fasten-nut")
        session.finishFasteners()
        await settle()
        guard let screws = document.contents.features.last, case let .fastener(left) = screws.kind, left.holes != nil else {
            fail("Done left no fasteners")
        }
        check(session.state(of: screws.id)?.error == nil, "they build in the document: \(session.state(of: screws.id)?.error ?? "")")
        let line = document.contents.script.split(separator: "\n").first { $0.contains("fasten(") }.map(String.init) ?? ""
        print("Dimensional: \(line)")
        // Outside the plate's braces, the hole is named through the plate.
        let drilledName = document.contents.textNames.name(of: drilled.id) ?? drilled.name
        check(line.contains("fasten(\(drilledName), length = ") && line.contains("washer = true, nut = { washer = true, lockWasher = true }"), "written as one fasten line")
        let counted = document.contents.fastenerItems(of: left)
        // The hole was given a second point when it was taken up again.
        check(counted.map(\.count) == [2, 2, 2, 2, 2] && document.contents.holeCount(of: inHole) == 2,
              "one of each in each of its two holes: \(counted.map { "\($0.fastener.title) × \($0.count)" })")
        // Called what they are, in the sidebar, the inspector and the
        // hole's inspector, and not written.
        check(screws.label == "M6×\(Int(left.length)) ISO 4762 ×2" && !screws.isNamed,
              "called what they are: \(screws.label)")
        check(document.contents.fasteners(inHolesOf: hole).map(\.id) == [screws.id], "the hole's inspector has them, to edit in Fasten")
        session.selection = [hole.id]
        await inspectorShot("hole-fastened-inspector", height: 1300)
        session.selection = [screws.id]
        await inspectorShot("fastener-inspector", height: 1500)
        // What the Fasten tool sets is in their inspector, each change made
        // at once: the washer under the head taken off, the length kept.
        let inspector = FeatureInspector(
            feature: screws, contents: document.contents, state: nil, session: session, editSketch: { _ in }, update: { _, _ in },
            editContents: { _, change in change(&document.contents); document.contents.nameFasteners() }
        )
        guard let controls = inspector.fastenerControls() else { fail("the screws' inspector has none of the Fasten tool's rows") }
        check(controls.tool.holeFeature?.feature.id == hole.id && controls.tool.lengthChosen, "their inspector sets them in \(drilled.label)'s holes")
        check(left.holes?.washer == true, "a washer under the head to take off")
        controls.change { $0.fastener.holes?.washer = false }
        if case let .fastener(bare)? = document.contents.feature(screws.id)?.kind {
            check(bare.holes?.washer == false && bare.holes?.nut != nil && bare.length == left.length,
                  "the inspector took the washer off at once, the nut and length kept")
            check(document.contents.fastenerItems(of: bare).map(\.fastener.standard) == ["ISO4762", "ISO7089", "DIN127", "ISO4032"],
                  "nothing under the head now: \(document.contents.fastenerItems(of: bare).map(\.fastener.standard))")
        }
        await settle()
        check(session.state(of: screws.id)?.error == nil, "they build without it: \(session.state(of: screws.id)?.error ?? "")")
        // Taken up again by a double-click, and the nut taken off.
        session.editFeature(screws.id, in: document.contents)
        await settle()
        check(session.fastenerTool?.isEditing == true && session.fastenerTool?.lengthChosen == true, "a double-click takes it up, its length as it was")
        session.updateFasteners { $0.fastener.holes?.nut = nil }
        session.finishFasteners()
        await settle()
        if case let .fastener(changed)? = document.contents.feature(screws.id)?.kind {
            check(changed.holes?.nut == nil && changed.length == left.length, "Done took the nut off and kept the length")
        }
        // Dowel pins in them instead: the holes are not made for one, and
        // are drilled again for it, with the fasteners, as one change.
        session.editFeature(screws.id, in: document.contents)
        await settle()
        session.updateFasteners { tool in
            tool.fastener.choose(standard: "ISO8734")
            tool.fastener.holes?.washer = false
            tool.fastener.holes?.nut = nil
            tool.lengthChosen = false
        }
        guard let pinning = session.fastenerTool, let (_, unfit) = pinning.holeFeature else { fail("the tool went away") }
        check(!pinning.fastener.suits(unfit), "a clearance hole is not made for a pin")
        session.updateFasteners { tool in
            guard let hole = tool.holeFeature?.hole, let made = try? tool.fastener.fitted(hole) else { return }
            tool.fitted = made
            if let pin = FastenerCatalog.standard("ISO8734"), let size = Feature.Fastener.size(of: pin, for: made) { tool.fastener.size = size.name }
        }
        await settle()
        guard let fitted = session.fastenerTool else { fail("the tool went away") }
        check(fitted.holeFeature?.hole.takes == Feature.Hole.Takes(standard: "ISO8734", size: "6") && fitted.fastener.size == "6",
              "the holes take a 6 mm dowel pin: \(String(describing: fitted.holeFeature?.hole.takes))")
        check(session.fastenerFailure == nil, "the pins build: \(session.fastenerFailure ?? "")")
        await shot("fasten-pins")
        session.finishFasteners()
        await settle()
        if case let .hole(refit)? = document.contents.feature(hole.id)?.kind {
            check(refit.diameter == 6 && refit.takes?.standard == "ISO8734", "Done drilled the holes for the pins: ⌀\(refit.diameter)")
        }
        check(session.state(of: screws.id)?.error == nil, "the pins build in the document: \(session.state(of: screws.id)?.error ?? "")")
        let pinLine = document.contents.script.split(separator: "\n").first { $0.contains("fasten(") }.map(String.init) ?? ""
        print("Dimensional: \(pinLine)")
        let pins = document.contents.feature(screws.id)?.label ?? ""
        check(pins.hasPrefix("6×") && pins.hasSuffix(" ISO 8734 ×2"), "now called what they are: \(pins)")
        // Wood screws in them from their inspector, the first a metric hole
        // takes (as Kind ▸ Wood Screw picks it), the holes drilled again
        // for them: the clearance for their shank, countersunk for their
        // heads, as one change.
        let woodInspector = FeatureInspector(
            feature: document.contents.feature(screws.id) ?? screws, contents: document.contents, state: nil, session: session,
            editSketch: { _ in }, update: { _, _ in },
            editContents: { _, change in change(&document.contents); document.contents.nameFasteners() }
        )
        guard let wooden = woodInspector.fastenerControls() else { fail("the pins' inspector has none of the Fasten tool's rows") }
        wooden.change { tool in
            tool.fastener.choose(standard: FastenedKind.woodScrew.standards.first { !$0.isInch }?.id ?? "")
            tool.lengthChosen = false
            guard let hole = tool.holeFeature?.hole, let made = try? tool.fastener.fitted(hole) else { return }
            tool.fitted = made
            if let wood = FastenerCatalog.standard(tool.fastener.standard), let size = Feature.Fastener.size(of: wood, for: made) {
                tool.fastener.size = size.name
            }
        }
        await settle()
        if case let .hole(woodHole)? = document.contents.feature(hole.id)?.kind, let wood = FastenerCatalog.standard("DIN7997"),
           let six = wood.size("6") {
            check(woodHole.takes == Feature.Hole.Takes(standard: "DIN7997", size: "6") && woodHole.depth == nil
                  && abs(woodHole.diameter - (wood.woodHole(six, through: true) ?? 0)) < 1e-9,
                  "the holes are the clearance for a 6 mm wood screw's shank: \(HoleRecipe(hole: woodHole).title)")
            if case .countersink = woodHole.mouth {} else { check(false, "countersunk for its head: \(woodHole.mouth)") }
        }
        let woodScrews = document.contents.feature(screws.id)?.label ?? ""
        check(woodScrews.hasPrefix("6×") && woodScrews.hasSuffix(" DIN 7997 ×2"), "called what they are, with no M: \(woodScrews)")
        check(session.state(of: screws.id)?.error == nil, "the wood screws build: \(session.state(of: screws.id)?.error ?? "")")
        session.selection = [screws.id]
        await inspectorShot("wood-screw-inspector", height: 1500)

        // The inspector with the plate's whole body picked: the body, not
        // its last feature.
        session.selectBody(containing: pad.id, in: document.contents)
        await inspectorShot("body-inspector")

        // A body patterned at its part's level: a pattern of bodies beside
        // it, turned about an axis of the part's origin picked by its row
        // in the sidebar (PatternBodies.swift, PatternAxisPick.swift).
        do {
            let bodies = DimensionalDocument()
            let other = DocumentSession()
            other.commit = { _, change in change(&bodies.contents) }
            guard let contents = try? DocumentContents(script: """
            Holder = part() {
              Arm = body() {
                s = sketch(on = XY) {
                  e0 = line(start = [10, -2], end = [20, -2])
                  e1 = line(start = [20, -2], end = [20, 2])
                  e2 = line(start = [20, 2], end = [10, 2])
                  e3 = line(start = [10, 2], end = [10, -2])
                }
                pad = extrude(s, length = 3)
              }
            }
            """), let holder = contents.features.first(where: \.isPart)?.id,
               let arm = contents.features.first(where: { $0.name == "pad" })?.id else { fail("the arm did not read") }
            bodies.contents = contents
            func built() async {
                if !other.hasTool { other.rebuild(bodies.contents, fileName: "Bodies") }
                try? await Task.sleep(for: .milliseconds(20))
                while other.isBuilding { try? await Task.sleep(for: .milliseconds(5)) }
            }
            await built()
            other.makeActive(part: holder)
            other.selectBody(containing: arm, in: bodies.contents)
            other.beginPattern(.polar, in: bodies.contents)
            guard let started = other.patternTool else { fail("Pattern did not take up the arm") }
            check(started.draft.isApart && started.draft.isWholeSolid && started.draft.target == arm,
                  "with the part active, the arm's body is patterned as bodies beside it")
            check(other.patternAxisRowPick(.origin(OriginPick(owner: holder, origin: .x))), "the part's X Axis row is taken for the axis")
            check(other.patternTool.map { $0.draft.axis == SIMD3(1, 0, 0) && $0.draft.origin == .zero } == true
                  && other.patternTool?.picksAxis == false, "it turns about the part's X axis")
            check(other.patternAxisRowPick(.origin(OriginPick(owner: holder, origin: .z))), "and the Z Axis row, picked again")
            other.updatePattern { $0.draft.polarCount = 4 }
            other.finishPattern()
            await built()
            guard let ring = bodies.contents.features.last, case let .polarPattern(made) = ring.kind else {
                fail("Done left no pattern of bodies")
            }
            check(made.isApart && made.axis == SIMD3(0, 0, 1) && bodies.contents.partOf[ring.id] == holder
                  && bodies.contents.body(containing: ring.id)?.base == ring.id,
                  "\(ring.label) is the part's, beside the arm, about Z")
            let drawn = other.model.parts.compactMap { other.evaluation.featureIDs[$0.id] }
            check(drawn.filter { $0 == arm }.count == 1 && drawn.filter { $0 == ring.id }.count == 3
                  && Set(other.evaluation.shownParts[ring.id] ?? []).count == 3,
                  "the arm, and three copies of it, each a part of its own")
            check(abs((other.state(of: arm)?.info?.volume ?? 0) - 120) < 1e-6, "the arm is as it was")
            if let index = bodies.contents.features.firstIndex(where: { $0.id == ring.id }) {
                bodies.contents.features[index].isSuppressed = true
            }
            await built()
            check(Set(other.model.parts.compactMap { other.evaluation.featureIDs[$0.id] }) == [arm],
                  "suppressed, the arm alone is left")
            // The inspector's pick takes an origin's axis by its row too.
            other.toggleReferencePick(
                ReferencePick(feature: ring.id, slot: "axis", wants: .axis, isMany: false, prompt: "")
            ) { _, _ in nil }
            check(other.patternAxisRowPick(.origin(OriginPick(owner: holder, origin: .y))), "the inspector takes the Y Axis row")
            if case let .polarPattern(turned)? = bodies.contents.feature(ring.id)?.kind {
                check(turned.axis == SIMD3(0, 1, 0) && turned.origin == .zero && other.referencePick == nil,
                      "and turns the copies about Y")
            }

            // The ring picked, Pattern repeats it whole, as bodies beside
            // it: it shows solids and has none of its own to join copies to.
            if let index = bodies.contents.features.firstIndex(where: { $0.id == ring.id }) {
                bodies.contents.features[index].isSuppressed = false
            }
            await built()
            other.selection = [ring.id]
            check(other.canPattern(in: bodies.contents), "a pattern of bodies can be repeated in turn")
            other.beginPattern(.linear, in: bodies.contents)
            guard let stacking = other.patternTool else { fail("Pattern did not take up the ring") }
            check(stacking.draft.isApart && stacking.draft.isWholeSolid && stacking.draft.target == ring.id,
                  "the ring is repeated whole, as bodies")
            other.setPatternApart(false)
            check(other.patternTool?.draft.isApart == true, "and is never joined to a body: it has none")
            other.updatePattern {
                $0.draft.direction = SIMD3(0, 0, 1)
                $0.draft.spacing = 10
                $0.draft.count = 2
            }
            await built()
            check(other.patternFailure == nil, "the preview builds: \(other.patternFailure ?? "")")
            other.finishPattern()
            await built()
            guard let stack = bodies.contents.features.last, stack.repeatedBody == ring.id, stack.placesCopies else {
                fail("Done left no pattern of the ring")
            }
            check(other.state(of: stack.id)?.error == nil && Set(other.evaluation.shownParts[stack.id] ?? []).count == 4,
                  "\(stack.label) is the arm and its three copies again, each a part of its own")
            other.selection = [stack.id]
            await inspectorShot("pattern-of-pattern-inspector", of: (other, bodies.contents))
            other.editFeature(stack.id, in: bodies.contents)
            check(other.patternTool?.isEditing == true, "it opens in the Pattern tool again")
            check(other.patternTool.map { $0.draft.isApart && $0.draft.target == ring.id && $0.subject == ring.label } == true,
                  "which says it repeats \(ring.label)")
            other.cancelPattern()

            // And an instance of the arm, likewise.
            guard let shown = bodies.contents.instance(of: arm, at: Placement(position: SIMD3(0, 0, 30))) else {
                fail("the arm took no instance")
            }
            await built()
            other.selection = [shown.id]
            check(other.canPattern(in: bodies.contents), "an instance can be repeated")
            other.beginPattern(.linear, in: bodies.contents)
            check(other.patternTool.map { $0.draft.isApart && $0.draft.target == shown.id } == true,
                  "the instance is repeated as bodies")
            other.updatePattern {
                $0.draft.direction = SIMD3(0, 1, 0)
                $0.draft.spacing = 10
                $0.draft.count = 3
            }
            other.finishPattern()
            await built()
            guard let row = bodies.contents.features.last, row.repeatedBody == shown.id else {
                fail("Done left no pattern of the instance")
            }
            check(other.state(of: row.id)?.error == nil && Set(other.evaluation.shownParts[row.id] ?? []).count == 2,
                  "\(row.label) is the instance twice more")
        }

        print("Dimensional: \(failures == 0 ? "all checks passed" : "\(failures) checks FAILED")")
        exit(failures == 0 ? 0 : 1)
    }

    private static func isNear(_ a: SIMD2<Double>, _ b: SIMD2<Double>, _ within: Double) -> Bool {
        simd_length(a - b) <= within
    }
}

extension DocumentSession {
    /// What the window's rail would show for `contents`, for a scenario
    /// that has no window: a tool in hand, or not.
    func workbench(in contents: DocumentContents) -> Workbench {
        hasTool ? .tool : editing != nil ? .sketch : selection.isEmpty ? .idle : .selection
    }
}
#endif

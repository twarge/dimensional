// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

#if DEBUG && os(macOS)
import AppKit
import DimensionalCore
import SwiftUI
import simd

extension SnapshotLauncher {
    /// Opens sketches the way the window does and checks what the model is
    /// drawn cut at each time. A step with a ramp up its middle, beside a
    /// block in a part of its own and a post in another, is built whole,
    /// then cut across by the section bar, put away and put up again, each
    /// building the model again by itself; a sketch begun on the ramp's
    /// slanted face cuts it at the ramp's plane instead, and closing it
    /// brings the bar's section back. The sketch opened again has its Section button tried, then is
    /// undone away. A sketch on the plane the step was padded from, which
    /// has all of it in front, and one in an empty document cut nothing.
    /// A pad with a pocket in it, built, is rolled back to the pad and
    /// forward again, which builds it again the same way.
    /// None of it changes the document or adds to undo. Writes pictures
    /// before, during and after the sketch on the ramp.
    ///
    ///     DIMENSIONAL_SCENARIO=sketchsection DIMENSIONAL_SNAPSHOT=out Dimensional
    ///         → out-1-before.png, out-2-sketch.png, out-3-sketch-aside.png, out-4-after.png
    ///
    /// With `-sketchSection NO` after it, as turning the switch off in
    /// Settings leaves things, no sketch cuts the model.
    @MainActor
    static func sketchSectionScenario(output: String) async {
        var failures = 0
        func check(_ isTrue: Bool, _ what: String) {
            print("Dimensional: \(isTrue ? "ok" : "FAILED"): \(what)")
            if !isTrue { failures += 1 }
        }
        func fail(_ why: String) -> Never {
            print("Dimensional: scenario failed: \(why)")
            exit(1)
        }
        let cutsAtSketch = Preference.sketchSectionIsOn
        print("Dimensional: sketches cut the model: \(cutsAtSketch ? "yes" : "no, as Settings say")")

        // The step: a block 60 long and 10 high, with a ramp from it up to
        // a block 30 high, drawn on the XZ plane and padded 30 back along Y.
        var contents = DocumentContents()
        var profile = Feature.Sketch()
        profile.plane = PrincipalPlane.xz.placement
        let corners: [SIMD2<Double>] = [SIMD2(0, 0), SIMD2(60, 0), SIMD2(60, 10), SIMD2(40, 10), SIMD2(20, 30), SIMD2(0, 30)]
        for index in corners.indices { profile.add(.line(from: corners[index], to: corners[(index + 1) % corners.count])) }
        let outline = contents.add(.sketch(profile), named: "Profile")
        guard let pad = contents.sweep(outline.id, as: .pad),
              let padIndex = contents.features.firstIndex(where: { $0.id == pad.id }),
              case var .extrude(extrude) = pad.kind else { fail("the profile did not pad") }
        extrude.extent = .length(30)
        contents.features[padIndex].kind = .extrude(extrude)
        // A block wholly in front of the ramp's plane, and a post it goes
        // through, each in a part placed where it stands.
        func place(_ part: UUID, at placement: Placement) {
            guard let index = contents.features.firstIndex(where: { $0.id == part }) else { return }
            contents.features[index].kind = .part(Feature.Part(placement: placement))
        }
        var block = Feature.Box()
        (block.length, block.width, block.height) = (10, 10, 10)
        block.corner = .identity
        let blockMade = contents.add(.box(block), named: "Block")
        let blockPart = contents.group([blockMade.id], named: "Beside")
        place(blockPart.id, at: Placement(position: SIMD3(70, -20, 0)))
        var post = Feature.Box()
        (post.length, post.width, post.height) = (8, 8, 60)
        post.corner = .identity
        let postMade = contents.add(.box(post), named: "Post")
        let postPart = contents.group([postMade.id], named: "Behind")
        place(postPart.id, at: Placement(position: SIMD3(2, -45, 0)))

        let session = DocumentSession()
        var steps = [String]()
        session.commit = { action, change in
            let before = contents
            change(&contents)
            if contents != before { steps.append(action) }
        }
        func settle() async {
            session.rebuild(contents, fileName: "Scenario")
            await builds()
        }
        /// Waits for whatever build the session has asked for of itself,
        /// asking for none: the section, a sketch's cut and the roll-back
        /// are the view's, and the window does not build again for them.
        func builds() async {
            try? await Task.sleep(for: .milliseconds(20))
            while session.isBuilding { try? await Task.sleep(for: .milliseconds(5)) }
        }
        let isLight = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua
        var shot = 0
        func picture(_ name: String, from viewpoint: Viewpoint) async {
            await settle()
            shot += 1
            var appearance = CanvasScene.Appearance()
            appearance.isLight = isLight
            appearance.hiddenPart = session.editing.flatMap { session.evaluation.partID(of: $0.featureID) }
            appearance.faintCuts = session.editing != nil
            appearance.fade = session.editing != nil ? 1 : 0
            do {
                var image = try await CanvasSnapshot.render(session.model, viewpoint: viewpoint, appearance: appearance)
                if let editing = session.editing {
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
                }
                let path = "\(output)-\(shot)-\(name).png"
                CanvasSnapshot.writePNG(image, to: URL(fileURLWithPath: path))
                print("Dimensional: wrote \(path)")
            } catch {
                fail(error.localizedDescription)
            }
        }
        func caps() -> [DimensionalPart] { session.model.parts.filter(\.isSectionCap) }
        func drawn(_ feature: UUID) -> DimensionalPart? {
            session.model.parts.first { $0.id == session.evaluation.partID(of: feature) && !$0.isSectionCap }
        }

        await settle()
        guard let step = drawn(pad.id) else { fail("the step was not built") }
        let ramp = simd_normalize(SIMD3<Float>(1, 0, 1))
        guard let rampFace = step.mesh.vertices.first(where: { simd_dot($0.normal, ramp) > 0.999 })?.faceID else {
            fail("the step has no ramp")
        }

        // The bar's own section, across the step, put up once the model is
        // built: setting it is what builds the model again, cut.
        let chosen = SectionPlane(axis: .y, position: -12, isFlipped: true)
        func cutAcrossY() -> Bool {
            caps().count == 2 && caps().allSatisfy { $0.mesh.vertices.allSatisfy { abs($0.position.y + 12) < 5e-3 } }
        }
        check(caps().isEmpty, "built without the bar, nothing is cut")
        session.section = chosen
        await builds()
        check(cutAcrossY(), "the bar cuts the step and the block across Y, facing the camera")
        session.section = nil
        await builds()
        check(caps().isEmpty && drawn(blockMade.id) != nil, "the bar put away, nothing is cut")
        session.section = chosen
        await builds()
        check(cutAcrossY(), "and put up again, the cut is back")
        let aside = session.viewpoint
        await picture("before", from: aside)

        // A sketch on the ramp, as Sketch on Face makes it.
        session.subSelection = [DimensionalSubElement(objectID: step.id, element: .face(Int(rampFace)))]
        guard let plane = session.pickedPlane else { fail("the ramp gave no plane") }
        let before = contents
        session.newSketch(on: plane, host: session.pickedHost)
        guard session.editing != nil else { fail("no sketch was opened") }
        // Opening it is enough to cut the model, with nothing else asking
        // for a build: the window builds again for the new sketch, but a
        // sketch opened that is already there changes no history.
        await builds()
        if let opened = session.editing {
            let cut = SectionPlane(sketch: opened.plane)
            let onSketch = !caps().isEmpty && caps().allSatisfy { cap in
                cap.mesh.vertices.allSatisfy { abs(simd_dot(SIMD3<Double>($0.position) - cut.origin, cut.normal)) < 5e-3 }
            }
            check(onSketch == cutsAtSketch, "opening the sketch is what cuts the model at its plane, or leaves the bar's cut")
        }
        await settle()
        guard let editing = session.editing else { fail("the sketch closed") }
        let sketchCut = SectionPlane(sketch: editing.plane)
        print(String(
            format: "Dimensional: sketch on the ramp: normal (%.3f, %.3f, %.3f)",
            sketchCut.normal.x, sketchCut.normal.y, sketchCut.normal.z
        ))
        check(steps == ["New Sketch"], "opening it adds only the sketch to undo (\(steps))")
        check(session.section == chosen, "the bar's section is kept while sketching")
        if cutsAtSketch {
            check(session.shownSection == sketchCut, "the model is cut at the ramp's plane")
            check(simd_distance(sketchCut.normal, SIMD3<Double>(ramp)) < 1e-5, "the cut looks out along the ramp")
            let onPlane = caps().allSatisfy { $0.mesh.vertices.allSatisfy { abs(sketchCut.distance(to: SIMD3<Double>($0.position))) < 5e-3 } }
            check(caps().count == 2 && onPlane, "the step and the post are cut on the ramp's plane, and nothing across Y")
            check(
                drawn(pad.id)?.mesh.vertices.allSatisfy { sketchCut.distance(to: SIMD3<Double>($0.position)) < 5e-3 } == true,
                "nothing of the step is left in front of the ramp"
            )
            check(drawn(blockMade.id) == nil, "the block wholly in front of it is cut away")
            check(drawn(postMade.id) != nil, "the post through it is drawn, cut")
        } else {
            check(session.shownSection == chosen, "the model is cut where the bar has it, as before")
        }
        check(session.state(of: pad.id)?.info?.volume ?? 0 > 0, "the step itself is whole")

        // Something drawn across the ramp and the cut below it.
        func flat(_ point: SIMD3<Float>) -> SIMD2<Double> {
            let along = point - editing.plane.origin
            return SIMD2(Double(simd_dot(along, editing.plane.xAxis)), Double(simd_dot(along, editing.plane.yAxis)))
        }
        session.editing?.tool = .rectangle
        for corner in [flat(SIMD3(47, -6, 3)), flat(SIMD3(30, -24, 20))] {
            session.sketchHover(at: corner, tolerance: 0.5, square: false)
            session.sketchClick(at: corner, tolerance: 0.5, count: 1, square: false)
        }
        await picture("sketch", from: session.viewpoint)
        await picture("sketch-aside", from: aside)

        // Closed as Done closes it.
        let sketch = editing.featureID
        let drawnIn = contents
        let undoSteps = steps.count
        session.finishSketch()
        await settle()
        check(session.shownSection == chosen, "closed, the bar's section is back")
        check(
            caps().count == 2 && caps().allSatisfy { $0.mesh.vertices.allSatisfy { abs($0.position.y + 12) < 5e-3 } },
            "and the model is cut across Y again"
        )
        check(drawn(blockMade.id) != nil, "the block is back")
        check(contents == drawnIn && steps.count == undoSteps, "closing changes nothing in the document")
        await picture("after", from: aside)

        // Opened again: nothing to undo for it, and its button.
        guard let feature = contents.feature(sketch) else { fail("the sketch went") }
        session.editSketch(feature)
        await settle()
        check(contents == drawnIn && steps.count == undoSteps, "opening it again changes nothing in the document")
        check(session.isSectioned == cutsAtSketch, "the Section button shows whether it cuts")
        session.toggleSection()
        await builds()
        check(session.shownSection == (cutsAtSketch ? chosen : sketchCut), "the Section button turns the cut \(cutsAtSketch ? "off" : "on")")
        check(cutAcrossY() == cutsAtSketch, "and the model is built cut as it says")
        check(session.section == chosen, "and leaves the bar's section alone")
        session.toggleSection()
        await builds()
        check(session.shownSection == (cutsAtSketch ? sketchCut : chosen), "and back")
        check(cutAcrossY() != cutsAtSketch, "and built so")

        // Undone away, which closes it.
        contents = before
        session.followSketch(in: contents)
        await settle()
        check(session.editing == nil && session.shownSection == chosen, "undone away, the bar's section is back")

        // On the plane the step was padded from, which faces into it.
        guard let profileFeature = contents.feature(outline.id) else { fail("the profile went") }
        session.editSketch(profileFeature)
        await settle()
        check(session.shownSection == chosen, "a sketch with the whole model in front of it cuts nothing away")
        check(drawn(pad.id) != nil && drawn(blockMade.id) != nil, "and everything is drawn")
        session.finishSketch()

        // No section of the bar's, and the sketch closed: nothing cut.
        session.section = nil
        await builds()
        check(caps().isEmpty && session.shownSection == nil, "with the bar closed, nothing is cut")

        // Rolled back once the model is built, and forward again, which
        // builds it again as the bar's section does: a pad with a pocket.
        func square(_ size: Double, at corner: SIMD2<Double> = .zero, height: Double = 0) -> Feature.Sketch {
            var sketch = Feature.Sketch()
            sketch.plane.position = SIMD3(0, 0, height)
            let corners = [corner, corner + SIMD2(size, 0), corner + SIMD2(size, size), corner + SIMD2(0, size)]
            for index in 0..<4 { sketch.add(.line(from: corners[index], to: corners[(index + 1) % 4])) }
            return sketch
        }
        var holed = DocumentContents()
        let base = holed.add(.sketch(square(40)), named: "Base")
        guard let block = holed.sweep(base.id, as: .pad) else { fail("the base did not pad") }
        let hole = holed.add(.sketch(square(10, at: SIMD2(15, 15), height: 10)), named: "Hole")
        guard let pocket = holed.sweep(hole.id, as: .pocket, onto: block.id) else { fail("the pocket was not made") }
        let rolled = DocumentSession()
        rolled.commit = { _, change in change(&holed) }
        rolled.rebuild(holed, fileName: "Rolled")
        try? await Task.sleep(for: .milliseconds(20))
        while rolled.isBuilding { try? await Task.sleep(for: .milliseconds(5)) }
        func shows(_ feature: UUID) -> Bool {
            rolled.evaluation.partID(of: feature).map { id in rolled.model.parts.contains { $0.id == id } } ?? false
        }
        check(shows(pocket.id) && !shows(block.id), "built whole, the pocket is drawn and the pad is not")
        check(rolled.canShowUpTo(block.id), "the view can be rolled back to the pad")
        rolled.toggleShownUpTo(block.id, in: holed)
        try? await Task.sleep(for: .milliseconds(20))
        while rolled.isBuilding { try? await Task.sleep(for: .milliseconds(5)) }
        check(shows(block.id) && !shows(pocket.id), "rolled back, the pad is drawn and the pocket is not")
        rolled.toggleShownUpTo(block.id, in: holed)
        try? await Task.sleep(for: .milliseconds(20))
        while rolled.isBuilding { try? await Task.sleep(for: .milliseconds(5)) }
        check(shows(pocket.id) && !shows(block.id), "and forward again, the pocket is back")
        // A sketch is somewhere to roll back to as well: the pocket's, drawn
        // on the pad. The pocket, last, is not: nothing came after it.
        check(rolled.canRollBack(to: pocket.id, in: holed) == false, "nothing came after the pocket to roll back past")
        check(rolled.canRollBack(to: hole.id, in: holed) == true, "the view can be rolled back to the pocket's sketch")
        rolled.toggleShownUpTo(hole.id, in: holed)
        try? await Task.sleep(for: .milliseconds(20))
        while rolled.isBuilding { try? await Task.sleep(for: .milliseconds(5)) }
        check(shows(hole.id) && shows(block.id) && !shows(pocket.id), "rolled back to the sketch, it is drawn on the pad")
        rolled.toggleShownUpTo(hole.id, in: holed)
        try? await Task.sleep(for: .milliseconds(20))
        while rolled.isBuilding { try? await Task.sleep(for: .milliseconds(5)) }
        check(shows(pocket.id) && !shows(hole.id), "and forward again, the sketch is used up")

        // An empty document.
        var empty = DocumentContents()
        let bare = DocumentSession()
        bare.commit = { _, change in change(&empty) }
        bare.rebuild(empty, fileName: "Empty")
        while bare.isBuilding { try? await Task.sleep(for: .milliseconds(5)) }
        bare.newSketch(on: PrincipalPlane.xy.placement)
        bare.editing?.tool = .rectangle
        bare.sketchClick(at: SIMD2(-10, -5), tolerance: 0.5, count: 1, square: false)
        bare.sketchClick(at: SIMD2(10, 5), tolerance: 0.5, count: 1, square: false)
        bare.rebuild(empty, fileName: "Empty")
        try? await Task.sleep(for: .milliseconds(20))
        while bare.isBuilding { try? await Task.sleep(for: .milliseconds(5)) }
        // Its four sides, and the construction point in its middle that
        // opposite corners are held symmetric about.
        let drawn = bare.editing?.geometry ?? []
        check(
            drawn.map(\.kind) == [.line, .line, .line, .line, .point] &&
                drawn.map(\.isConstruction) == [false, false, false, false, true],
            "a rectangle is drawn in an empty document"
        )
        check(bare.shownSection == nil && !bare.model.parts.contains(where: \.isSectionCap), "and nothing is cut")
        bare.finishSketch()

        print("Dimensional: \(failures == 0 ? "all checks passed" : "\(failures) check(s) failed")")
        exit(failures == 0 ? 0 : 1)
    }
}
#endif

// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

#if DEBUG && os(macOS)
import AppKit
import DimensionalCore
import SwiftUI
import simd

extension SnapshotLauncher {
    /// Things dragged on the canvas the way the canvas drags them — the
    /// same session calls a press, a drag and Escape make — on a base, a
    /// lid and a pin: that a thing alone is not taken hold of; that a press
    /// that hardly travels moves nothing; that a drag moves the lid in the
    /// plane of the screen, shown while held and put in the document as one
    /// step on release, and put back by Escape; that with the lid and the
    /// pin in a part a drag on either moves the part, and with the part
    /// made active moves the one pressed, in the part's coordinates
    /// however it stands, with what is outside it left alone; that an
    /// instance of the part is dragged as itself; and the ways in and out
    /// of a part. Then what a drag lines up with: a lid dragged over a
    /// plate is laid on it, goes where the pointer is with the freeing key
    /// down, lies on its next face at Tab, and goes onto the plate's corner
    /// from near it; a pin stands in line with a hole, and its origin comes
    /// level with the document's. Then keeping: a lid let go on the plate
    /// with a side level is offered both as mates, and Return keeps them;
    /// held, it slides only where they allow; the plate dragged takes it
    /// along; a pin let go in the hole with the keeping key down is held
    /// there in the one step; the plate made taller lifts both; and the
    /// lid held fast moves the plate. Says what each step did, fails on
    /// anything that did not, and writes pictures:
    /// out-1-held.png … out-13-held-fast.png.
    ///
    /// Given a document, it instead makes each part of it active in turn
    /// and drags a thing in it, to see that every kind of part can be
    /// arranged: one an import made, a part in a part, a part an instance
    /// shows. Then it drags each thing in the part and builds the history
    /// as the hold has it, to see that every solid is built where the drag
    /// drew it: what is held to the thing, the copies a pattern places of
    /// it and the screws in its holes go with it while it is held, and not
    /// only once it is let go (The Widget has all three).
    ///
    ///     DIMENSIONAL_SCENARIO=assembly DIMENSIONAL_SNAPSHOT=out Dimensional [document]
    @MainActor
    static func assemblyScenario(output: String, input: String?) async {
        let document = DimensionalDocument()
        let session = DocumentSession()
        var steps = [String]()
        session.commit = { name, change in
            let before = document.contents
            change(&document.contents)
            // As the window's own edit does: what is held goes with what
            // it is held to, and each part's statements are kept together.
            document.contents.settle(since: before, with: session.evaluation.mates)
            document.contents = document.contents.inPartOrder()
            if document.contents != before {
                steps.append(name)
                session.followOffer(to: document.contents)
            }
        }
        var amended = 0
        session.amend = { from, to in
            guard document.contents == from, from != to else { return false }
            document.contents = to
            amended += 1
            return true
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
        /// Waits for what the session is building: the document, or a
        /// preview a drag put up.
        func built() async {
            try? await Task.sleep(for: .milliseconds(20))
            while session.isBuilding { try? await Task.sleep(for: .milliseconds(5)) }
        }
        /// What a held thing is lined up with is worked out in the
        /// background while it moves: until that is in.
        func lined() async {
            while session.snapWork != nil || session.snapWaiting != nil { try? await Task.sleep(for: .milliseconds(2)) }
        }
        func drag(to point: CGPoint, in size: CGSize, ended: Bool, snaps: Bool = true, keeps: Bool = false) async {
            session.thingDrag(to: point, in: size, ended: ended, snaps: snaps, keeps: keeps)
            await lined()
        }
        func gizmoDrag(to point: CGPoint, in size: CGSize, ended: Bool, snaps: Bool) async {
            session.gizmoDrag(to: point, in: size, ended: ended, snaps: snaps)
            await lined()
        }
        func nextSnapChoice() async -> Bool {
            let held = session.nextSnapChoice()
            await lined()
            return held
        }
        func settle() async {
            session.rebuild(document.contents, fileName: "Scenario")
            await built()
        }
        func screen(_ point: SIMD3<Double>) -> CGPoint {
            guard let at = session.viewpoint.project(SIMD3<Float>(point), in: size, model: session.model) else {
                fail("\(point) is off screen")
            }
            return at
        }
        /// The middle of what is drawn for a feature, where it stands, and
        /// where a drag has it drawn.
        func middle(_ id: UUID) -> SIMD3<Double> {
            var bounds = DimensionalBounds()
            let ids = Set(session.evaluation.partIDs(of: id))
            for part in session.model.parts where ids.contains(part.id) && !part.isSketch {
                var box = part.bounds
                if let moved = session.draggedParts[part.id] { box = box.placed(by: moved) }
                guard !box.isEmpty else { continue }
                bounds.expand(to: box.min)
                bounds.expand(to: box.max)
            }
            return SIMD3<Double>(bounds.center)
        }
        /// A point of a feature's solid that a press on the canvas strikes:
        /// the middle of one of its triangles that nothing is in front of.
        func visiblePoint(of id: UUID) -> CGPoint? {
            let ids = Set(session.evaluation.partIDs(of: id))
            for part in session.model.parts where ids.contains(part.id) && !part.isSketch {
                let mesh = part.mesh
                for triangle in stride(from: 0, to: mesh.indices.count / 3, by: max(1, mesh.indices.count / 3 / 400)) {
                    let corners = (0..<3).map { mesh.vertices[Int(mesh.indices[triangle * 3 + $0])].position }
                    let center = (corners[0] + corners[1] + corners[2]) / 3
                    guard let at = session.viewpoint.project(center, in: size, model: session.model),
                          CGRect(origin: .zero, size: size).insetBy(dx: 40, dy: 40).contains(at) else { continue }
                    let ray = session.viewpoint.ray(through: at, in: size, model: session.model)
                    if let hit = session.model.firstFace(hitBy: ray), hit.partID == part.id { return at }
                }
            }
            return nil
        }
        func number(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(0...2))) }
        var step = 0
        /// The canvas as the window draws it while a thing is held or
        /// after: what is outside the part worked in fainter, the gizmo on
        /// what is selected, and the crumb over the top.
        func shot(_ name: String) async {
            step += 1
            var appearance = CanvasScene.Appearance(drawStyle: session.viewpoint.drawStyle, selectedObjects: session.selectedParts)
            appearance.isLight = Self.isLight
            appearance.lines = session.viewpoint.lines
            appearance.fadedParts = session.partsOutsideScope
            appearance.turned = session.draggedParts
            for lit in session.snapElements { appearance.selectedElements[lit.objectID, default: []].insert(lit.element) }
            // What a picked mate holds by, as the window lights it.
            for lit in session.mateLighting(in: document.contents).elements {
                appearance.selectedElements[lit.objectID, default: []].insert(lit.element)
            }
            let handles = CanvasHandles(
                gizmo: session.placementGizmo(in: document.contents), held: nil, hovered: nil, arrow: nil
            )
            do {
                let layer = HandleLayer()
                var viewpoint = session.viewpoint
                viewpoint.aspect = Float(size.width / size.height)
                var image = try await CanvasSnapshot.render(
                    session.model, viewpoint: viewpoint, appearance: appearance, size: size
                ) { camera in
                    layer.sync(handles, camera: camera, viewpoint: viewpoint, model: session.model, size: size)
                    return layer.root
                }
                let path = session.scopeSteps(in: document.contents)
                let marks = session.thingHold.flatMap { $0.isMoving && !$0.snaps.isEmpty ? $0 : nil }
                let offer = session.thingHold == nil ? session.mateOffer : nil
                if !path.isEmpty || marks != nil || offer != nil {
                    let crumb = ZStack(alignment: .top) {
                        if let marks {
                            SnapMarks(hold: marks, words: session.snapWords, viewpoint: viewpoint, model: session.model)
                        }
                        if let offer {
                            MateOfferCard(offer: offer, session: session, viewpoint: viewpoint, model: session.model)
                        }
                        if !path.isEmpty {
                            ScopeCrumb(document: "Scenario", steps: path, renaming: .constant(nil), goOut: { _ in }).padding(.top, 10)
                        }
                    }
                    .frame(width: size.width, height: size.height, alignment: .top)
                    let host = NSHostingView(rootView: crumb)
                    host.frame = CGRect(origin: .zero, size: size)
                    host.layoutSubtreeIfNeeded()
                    if let drawn = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                        host.cacheDisplayLessGlass(in: host.bounds, to: drawn)
                        if let over = drawn.cgImage, let context = CGContext(
                            data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                        ) {
                            let whole = CGRect(x: 0, y: 0, width: image.width, height: image.height)
                            context.draw(image, in: whole)
                            context.draw(over, in: whole)
                            image = context.makeImage() ?? image
                        }
                    }
                }
                let file = "\(output)-\(step)-\(name).png"
                CanvasSnapshot.writePNG(image, to: URL(fileURLWithPath: file))
                print("Dimensional: wrote \(file)")
            } catch {
                fail(error.localizedDescription)
            }
        }
        /// A move in the plane of the screen: so far right and so far up.
        func across(_ right: Double, _ up: Double) -> SIMD3<Double> {
            let projection = session.viewpoint.screenProjection(in: size, model: session.model)
            return SIMD3<Double>(projection.right) * right + SIMD3<Double>(projection.up) * up
        }
        /// Presses on a feature's solid and drags it by `move`, a move in
        /// the plane of the screen, without letting go. Nil when the press
        /// took hold of nothing.
        func press(_ id: UUID, dragBy move: SIMD3<Double>) -> CGPoint? {
            guard let at = visiblePoint(of: id),
                  session.thingPress(at: at, in: size, contents: document.contents), let hold = session.thingHold
            else { return nil }
            let to = screen(hold.grip + move)
            session.thingDrag(to: to, in: size, ended: false, snaps: false)
            return to
        }

        // Snap on the rail is off until someone turns it on. It is on for
        // all of this, and what the rail was left at is put back each time,
        // so that a run changes nothing for the next launch.
        let snapLeftAt = UserDefaults.standard.object(forKey: Preference.snapsParts)
        func snap(_ on: Bool) {
            session.snapsParts = on
            UserDefaults.standard.set(snapLeftAt, forKey: Preference.snapsParts)
        }
        snap(true)

        if let input {
            await arrangeEveryPart(of: input, document: document, session: session, size: size, check: check, fail: fail)
            print("Dimensional: assembly scenario \(failures == 0 ? "passed" : "failed: \(failures)")")
            exit(failures == 0 ? 0 : 1)
        }

        // MARK: One thing, then two

        var block = Feature.Box()
        block.length = 60
        block.width = 40
        block.corner = .identity
        let base = document.contents.add(.box(block), named: "Base")
        await settle()
        session.viewpoint.fit(session.model.bounds)
        // Alone in the document, it is dragged all the same: a drag begun
        // on a solid moves it, and the rectangle is for one begun on none.
        guard let onBase = visiblePoint(of: base.id) else { fail("the base is not in view") }
        check(session.thingPress(at: onBase, in: size, contents: document.contents)
              && session.thingHold?.thing == .body(base.id), "a thing alone in the document is taken hold of too")
        await drag(to: CGPoint(x: onBase.x + 40, y: onBase.y - 20), in: size, ended: false, snaps: false)
        check(session.thingHold?.isMoving == true && session.thingHold?.isStill == false && !session.draggedParts.isEmpty,
              "and goes where it is dragged")
        check(session.cancelThingDrag() && steps.isEmpty, "which Escape undoes")
        await built()

        var cover = Feature.Box()
        cover.length = 30
        cover.width = 20
        cover.height = 5
        cover.corner = Placement(position: SIMD3(80, 0, 0))
        let lid = document.contents.add(.box(cover), named: "Lid")
        await settle()
        session.viewpoint.fit(session.model.bounds)
        session.viewpoint.zoom *= 1.6

        // A press that hardly travels is a click that slipped.
        guard let onLid = visiblePoint(of: lid.id) else { fail("the lid is not in view") }
        check(session.thingPress(at: onLid, in: size, contents: document.contents), "a press on the lid takes hold of it")
        check(session.thingHold?.thing == .body(lid.id) && session.thingHold?.isMoving == false,
              "as the lid, which is not moving yet")
        await drag(to: CGPoint(x: onLid.x + 3, y: onLid.y), in: size, ended: false)
        check(session.thingHold?.isMoving == false, "three points of travel move nothing")
        await drag(to: CGPoint(x: onLid.x + 3, y: onLid.y), in: size, ended: true)
        check(session.thingHold == nil && steps.isEmpty, "and the release leaves the document as it was")
        check(!session.cancelThingDrag(), "with nothing held, Escape is not the drag's")

        // MARK: A drag, held, let go of, and made

        let before = document.contents
        let was = middle(lid.id)
        let move = across(-25, 12)
        session.selection = [lid.id]
        guard press(lid.id, dragBy: move) != nil else { fail("the lid was not taken hold of") }
        check(session.thingHold?.isMoving == true, "a drag of more than five points moves it")
        await built()
        check(simd_distance(middle(lid.id) - was, move) < 0.01,
              "held, the lid is drawn \(number(simd_length(middle(lid.id) - was))) mm from where it was, under the pointer")
        check(document.contents == before, "and the document is as it was")
        check(session.placementGizmo(in: document.contents) == nil, "the gizmo is away while it is dragged")
        await shot("held")
        check(session.cancelThingDrag(), "Escape lets go of it")
        await built()
        check(simd_distance(middle(lid.id), was) < 0.01 && document.contents == before && steps.isEmpty,
              "and it is back where it was")

        guard let to = press(lid.id, dragBy: move) else { fail("the lid was not taken hold of again") }
        await drag(to: to, in: size, ended: true, snaps: false)
        await settle()
        check(steps == ["Move Lid"], "the release is one step: \(steps)")
        check(simd_distance(middle(lid.id) - was, move) < 0.01, "which leaves the lid where it was dropped")
        if case let .box(moved) = document.contents.feature(lid.id)?.kind {
            check(simd_distance(moved.corner.position, SIMD3(80, 0, 0) + move) < 0.01,
                  "its corner at \(moved.corner.position), said as the box's own position")
        }
        check(session.selection == [lid.id] && session.placementGizmo(in: document.contents) != nil,
              "selected, with its gizmo on it")
        await shot("moved")

        // MARK: A part, from outside and from inside

        var peg = Feature.Cylinder()
        peg.radius = 3
        peg.height = 12
        peg.base = Placement(position: SIMD3(70, 40, 0))
        let pin = document.contents.add(.cylinder(peg), named: "Pin")
        let part = document.contents.group([lid.id, pin.id], named: "Cover")
        // Stood somewhere of its own, a quarter turn about Z: what is in it
        // is then moved in coordinates that are not the document's.
        document.contents.place(.part(part.id), at: Placement(position: SIMD3(10, -30, 0), angle: 90))
        session.selection = []
        steps = []
        await settle()
        session.viewpoint.fit(session.model.bounds)
        session.viewpoint.zoom *= 1.4

        var lidWas = middle(lid.id), pinWas = middle(pin.id), baseWas = middle(base.id)
        var slide = across(14, 9)
        guard var dropped = press(pin.id, dragBy: slide) else { fail("the pin was not taken hold of") }
        check(session.thingHold?.thing == .part(part.id), "with nothing active, a press on the pin takes hold of Cover")
        check(session.partsOutsideScope.isEmpty, "and nothing is outside the document to draw fainter")
        await drag(to: dropped, in: size, ended: true, snaps: false)
        await settle()
        check(steps == ["Move Cover"], "dragged, that is one step: \(steps)")
        check(simd_distance(middle(pin.id) - pinWas, slide) < 0.01 && simd_distance(middle(lid.id) - lidWas, slide) < 0.01,
              "the pin and the lid went together, \(number(simd_length(middle(pin.id) - pinWas))) mm")
        check(simd_distance(middle(base.id), baseWas) < 0.01, "and the base stayed")
        check(session.selection == [part.id], "Cover is left selected")

        session.selection = []
        session.makeActive(part: part.id)
        check(session.scopePath(in: document.contents).map(\.label) == ["Cover"], "Cover made active is what the crumb says")
        // What is outside the part worked in is dragged where it is: the
        // base, in the document.
        check(visiblePoint(of: base.id).map { session.thingPress(at: $0, in: size, contents: document.contents) } == true
              && session.thingHold?.thing == .body(base.id) && session.thingHold?.scope == nil,
              "a press on the base, outside it, takes hold of the base, in the document")
        session.thingHold = nil
        steps = []
        lidWas = middle(lid.id); pinWas = middle(pin.id); baseWas = middle(base.id)
        slide = across(-8, 15)
        guard let inside = press(pin.id, dragBy: slide) else { fail("the pin was not taken hold of in Cover") }
        dropped = inside
        check(session.thingHold?.thing == .body(pin.id), "in Cover, a press on the pin takes hold of the pin")
        let basePart = session.evaluation.partID(of: base.id)
        check(basePart.map { session.partsOutsideScope == [$0] } == true, "the base, outside, is drawn fainter while it moves")
        await built()
        await shot("in-part")
        await drag(to: dropped, in: size, ended: true, snaps: false)
        await settle()
        check(steps == ["Move Pin"], "dragged, that is one step: \(steps)")
        check(simd_distance(middle(pin.id) - pinWas, slide) < 0.01,
              "the pin went \(number(simd_length(middle(pin.id) - pinWas))) mm where the pointer took it, in a part turned a quarter")
        check(simd_distance(middle(lid.id), lidWas) < 0.01 && simd_distance(middle(base.id), baseWas) < 0.01,
              "and the lid and the base stayed")
        check(session.partsOutsideScope.isEmpty, "nothing is fainter once it is let go")

        // MARK: In and out

        guard let onPin = visiblePoint(of: pin.id) else { fail("the pin is not in view") }
        check(session.scopeSecondaryClick(at: onPin, in: size, contents: document.contents)
              && session.scopeMenu?.parts == [part.id], "a secondary click on the pin offers to work in Cover")
        session.scopeMenu = nil
        check(session.leaveScope(in: document.contents) && session.scope(in: document.contents) == nil,
              "Escape with nothing in hand goes out of Cover")
        check(!session.leaveScope(in: document.contents), "and no further than the document")
        check(session.scopePath(in: document.contents).isEmpty, "where there is no crumb")

        // MARK: An instance

        let again = document.contents.add(
            .instance(Feature.Instance(of: part.id, placement: Placement(position: SIMD3(0, 90, 0)))), named: "Cover Again"
        )
        steps = []
        await settle()
        session.viewpoint.fit(session.model.bounds)
        session.viewpoint.zoom *= 1.2
        let shownWas = middle(again.id)
        lidWas = middle(lid.id)
        slide = across(10, -6)
        guard let shown = press(again.id, dragBy: slide) else { fail("what the instance shows was not taken hold of") }
        check(session.thingHold?.thing == .instance(again.id), "a press on what an instance shows takes hold of the instance")
        await drag(to: shown, in: size, ended: true, snaps: false)
        await settle()
        check(steps == ["Move Cover Again"], "dragged, that is one step: \(steps)")
        check(simd_distance(middle(again.id) - shownWas, slide) < 0.01 && simd_distance(middle(lid.id), lidWas) < 0.01,
              "the instance went, and what it shows stayed")
        await shot("instance")

        // Working in the part an instance shows is working in the original.
        session.makeActive(part: part.id)
        check(visiblePoint(of: again.id).map { session.thingPress(at: $0, in: size, contents: document.contents) } == true
              && session.thingHold?.thing == .instance(again.id) && session.thingHold?.scope == nil,
              "in Cover, a press on what the instance shows takes hold of the instance, in the document")
        session.thingHold = nil
        lidWas = middle(lid.id)
        let shownLid = middle(again.id)
        slide = across(6, 6)
        guard let original = press(lid.id, dragBy: slide) else { fail("the lid was not taken hold of in Cover") }
        await drag(to: original, in: size, ended: true, snaps: false)
        await settle()
        check(simd_length(middle(lid.id) - lidWas) > 1 && simd_length(middle(again.id) - shownLid) > 0.5,
              "the lid moved in Cover moves in the instance too")

        // MARK: Lining up

        // A plate with a hole through it, a lid beside it and a pin: what
        // is dragged over the plate lands on it, lines up with its sides,
        // its corners and its hole, and is left there.
        session.makeActive(part: nil)
        session.selection = []
        document.contents = DocumentContents()
        let slab = document.contents.add(.box(block), named: "Slab")
        // The hole is level with no origin: the lid's, which is its middle,
        // comes to y = 10 with its side level with the plate's.
        var bore = Feature.Cylinder()
        bore.radius = 3
        bore.height = 10
        bore.base = Placement(position: SIMD3(48, 14, 0))
        let drill = document.contents.add(.cylinder(bore), named: "Drill")
        let plate = document.contents.add(
            .boolean(Feature.Boolean(operation: .cut, target: slab.id, tools: [drill.id])), named: "Plate"
        )
        let top = document.contents.add(.box(cover), named: "Lid")
        peg.base = Placement(position: SIMD3(90, 50, 0))
        let dowel = document.contents.add(.cylinder(peg), named: "Pin")
        steps = []
        await settle()
        session.viewpoint.fit(session.model.bounds)
        session.viewpoint.look(azimuth: session.viewpoint.azimuth, elevation: 1.05)
        let platePart = session.evaluation.partID(of: plate.id)

        /// Presses on a thing at a point of it, and waits for what it can
        /// be lined up with to be read.
        func take(_ id: UUID, at point: SIMD3<Double>) async -> ThingHold {
            guard session.thingPress(at: screen(point), in: size, contents: document.contents),
                  session.thingHold?.thing == .body(id) else { fail("nothing was taken hold of at \(point)") }
            var waited = 0
            while session.thingHold?.own == nil, waited < 600 {
                try? await Task.sleep(for: .milliseconds(5))
                waited += 1
            }
            guard let hold = session.thingHold, hold.own != nil else { fail("what it lines up with was not read") }
            return hold
        }
        /// The point of the plate's top under the pointer, behind what is held.
        func onPlate(_ pointer: CGPoint, behind hold: ThingHold) -> SIMD3<Double>? {
            let ray = session.viewpoint.ray(through: pointer, in: size, model: session.model)
            guard let hit = session.model.firstFace(hitBy: ray, ignoring: hold.parts), hit.partID == platePart else { return nil }
            let at = SIMD3<Double>(ray.origin + ray.direction * hit.distance)
            return abs(at.z - 10) < 0.01 ? at : nil
        }
        func words() -> String { session.snapWords ?? "nothing" }

        // Drag Parts off on the rail: a press on the lid takes nothing. On
        // again for what follows, whatever it was left at.
        session.dragsParts = false
        check(!session.thingPress(at: screen(SIMD3(85, 5, 5)), in: size, contents: document.contents) && session.thingHold == nil,
              "with Drag Parts off a press on the lid takes nothing")
        session.dragsParts = true

        // The lid, held by its top, taken over the plate.
        let lidLow = SIMD3<Double>(80, 0, 0)
        var held = await take(top.id, at: SIMD3(85, 5, 5))
        check(simd_distance(held.grip, SIMD3(85, 5, 5)) < 0.05, "the lid is held by a point of its top")
        check(held.own?.isEmpty == false && held.others.count == 2,
              "with \(held.own?.count ?? 0) landmarks of its own, and those of \(held.others.count) solids about it")
        var corner = SIMD3<Double>(12, 9, 10)
        var pointer = screen(corner + (held.grip - lidLow))
        guard onPlate(pointer, behind: held) != nil else { fail("the pointer is not over the plate's top") }
        await drag(to: pointer, in: size, ended: false)
        held = session.thingHold ?? held
        check(held.snaps.map(\.kind) == [.touching], "dragged over the plate, the lid is laid on it: \(words())")
        // The pointer is where a point on screen says, which is no nearer
        // than the screen's own arithmetic; the face is on the face exactly.
        check(abs(held.delta.place(lidLow).z - 10) < 1e-9 && abs(held.delta.rotation.angle) < 1e-9
              && simd_distance(held.delta.place(lidLow), corner) < 0.01,
              "flat on its top, with the point held still under the pointer")
        check(session.snapElements.count == 2, "the two faces together are lit")
        await built()
        check(simd_distance(middle(top.id), corner + SIMD3(15, 10, 2.5)) < 0.01, "and is drawn there")
        await shot("landed")

        // The key that frees a drag.
        await drag(to: pointer, in: size, ended: false, snaps: false)
        held = session.thingHold ?? held
        check(held.snaps.isEmpty && abs(simd_dot(held.delta.position, held.normal)) < 1e-6 && session.snapWords == nil,
              "with the freeing key down it goes where the pointer is, in the plane of the screen")
        await drag(to: pointer, in: size, ended: false)
        check(session.thingHold?.snaps.map(\.kind) == [.touching], "and lands again when the key is let go")
        // Snap off on the rail: as with the key down, until it is on again.
        snap(false)
        await drag(to: pointer, in: size, ended: false)
        check(session.thingHold?.snaps.isEmpty == true && session.snapWords == nil, "with Snap off on the rail it goes where the pointer is")
        snap(true)
        await drag(to: pointer, in: size, ended: false)
        check(session.thingHold?.snaps.map(\.kind) == [.touching], "and lands again with Snap on")

        // Tab: another face down.
        let down = session.thingHold?.snaps.first?.moving.element
        check(await nextSnapChoice(), "Tab is the drag's while a thing is held")
        held = session.thingHold ?? held
        check(held.snaps.first?.kind == .touching && held.snaps.first?.moving.element != down
              && abs(held.delta.rotation.angle - .pi / 2) < 1e-6,
              "and lays the next face down, a quarter turn: \(words())")
        await built()
        await shot("on-its-side")
        for _ in 0..<5 { _ = await nextSnapChoice() }
        held = session.thingHold ?? held
        check(held.snaps.first?.moving.element == down && abs(held.delta.rotation.angle) < 1e-9,
              "six presses come back round to the first")
        check(session.cancelThingDrag(), "Escape puts it back")
        await built()
        check(simd_distance(middle(top.id), SIMD3(95, 10, 2.5)) < 0.01 && steps.isEmpty, "where it was, with nothing done")

        // Near the plate's far corner: its sides go level and its corner on.
        held = await take(top.id, at: SIMD3(85, 5, 5))
        corner = SIMD3(30.3, 20.4, 10)
        pointer = screen(corner + (held.grip - lidLow))
        guard onPlate(pointer, behind: held) != nil else { fail("the pointer is not over the plate's top") }
        await drag(to: pointer, in: size, ended: false)
        held = session.thingHold ?? held
        check(held.snaps.count >= 2 && simd_distance(held.delta.place(lidLow), SIMD3(30, 20, 10)) < 1e-6,
              "a third of a millimeter from the plate's corner, the lid goes onto it: \(words())")
        await built()
        await shot("in-the-corner")
        await drag(to: pointer, in: size, ended: true)
        await settle()
        check(steps == ["Move Lid"], "let go, that is one step: \(steps)")
        if case let .box(moved) = document.contents.feature(top.id)?.kind {
            check(simd_distance(moved.corner.position, SIMD3(30, 20, 10)) < 1e-6 && abs(moved.placement.angle) < 1e-9,
                  "which leaves its corner at \(moved.corner.position), to the micron")
        } else {
            check(false, "the lid is still a box")
        }

        // The pin, held by its top, taken to just off the hole.
        steps = []
        held = await take(dowel.id, at: SIMD3(90, 50, 12))
        pointer = screen(SIMD3(48.5, 14.4, 22))
        guard let under = onPlate(pointer, behind: held) else { fail("the pointer is not over the plate's top") }
        check(simd_length(SIMD2(under.x - 48, under.y - 14)) > 3, "the pointer is over the plate beside the hole, not in it")
        await drag(to: pointer, in: size, ended: false)
        held = session.thingHold ?? held
        check(held.snaps.map(\.kind) == [.touching, .coaxial], "the pin stands on the plate, in line with the hole: \(words())")
        check(simd_distance(held.delta.place(SIMD3(90, 50, 0)), SIMD3(48, 14, 10)) < 1e-6,
              "its axis on the hole's, from 0.64 mm off")
        await built()
        await shot("in-line")
        await drag(to: pointer, in: size, ended: true)
        await settle()
        check(steps == ["Move Pin"], "let go, that is one step: \(steps)")
        if case let .cylinder(moved) = document.contents.feature(dowel.id)?.kind {
            check(simd_distance(moved.base.position, SIMD3(48, 14, 10)) < 1e-6, "which leaves it over the hole")
        } else {
            check(false, "the pin is still a cylinder")
        }

        // Origins: the pin taken clear of everything, to where its own
        // origin is 0.4 mm from the document's YZ plane.
        steps = []
        held = await take(dowel.id, at: SIMD3(48, 14, 22))
        let projection = session.viewpoint.screenProjection(in: size, model: session.model)
        let right = SIMD3<Double>(projection.right), up = SIMD3<Double>(projection.up)
        var clear: CGPoint?
        // So far up the screen that it is level with nothing, and so far
        // across that its origin is at x = 0.4.
        for lift in [30.0, -30, 45, -45] where clear == nil && abs(right.x) > 0.1 {
            let to = screen(held.grip + right * ((0.4 - 48 - lift * up.x) / right.x) + up * lift)
            let sight = session.viewpoint.ray(through: to, in: size, model: session.model)
            if CGRect(origin: .zero, size: size).contains(to),
               session.model.firstFace(hitBy: sight, ignoring: held.parts) == nil { clear = to }
        }
        guard let clear else { fail("nowhere clear of the plate to take the pin") }
        await drag(to: clear, in: size, ended: false)
        held = session.thingHold ?? held
        check(!held.snaps.isEmpty && held.snaps.allSatisfy { $0.moving.isDatum && $0.fixed.isDatum },
              "clear of everything, the pin's origin comes level with the document's: \(words())")
        check(abs(held.delta.place(SIMD3(48, 14, 10)).x) < 1e-9, "its origin on the YZ plane, from 0.4 mm off")
        await built()
        await shot("origin")
        check(session.cancelThingDrag() && steps.isEmpty, "and Escape puts it back")
        await built()

        // MARK: Keeping

        /// Where a thing stands, by the lid's corner and by the middle of
        /// the pin's lower end, which are what these moves are measured
        /// from: a primitive alone in its body is placed by its middle.
        /// The plate, a box with a hole cut in it, is placed as a body is.
        func low(_ placement: Placement, of id: UUID) -> Placement {
            switch id {
            case top.id: placement.moved(by: SIMD3(-cover.length, -cover.width, -cover.height) / 2)
            case dowel.id: placement.moved(by: SIMD3(0, 0, -peg.height / 2))
            default: placement
            }
        }
        func place(_ id: UUID) -> Placement { low(document.contents.things.placement(of: .body(id)), of: id) }
        func mates() -> [Feature] { document.contents.features.filter(\.isMate) }
        func stands(_ feature: Feature) -> String {
            let state = session.evaluation.states[feature.id]
            return state?.error ?? state?.mate.map { "\($0)" } ?? "not built"
        }
        /// Waits for the build, and for whatever it then puts right to be
        /// built in its turn.
        func settled() async {
            await settle()
            await built()
        }

        // The lid, taken from the corner to where its long side is a
        // third of a millimeter from the plate's.
        steps = []
        var lidAt = place(top.id).position
        held = await take(top.id, at: lidAt + SIMD3(5, 5, 5))
        pointer = screen(SIMD3(12, 0.3, 10) + SIMD3(5, 5, 5))
        guard onPlate(pointer, behind: held) != nil else { fail("the pointer is not over the plate's top") }
        await drag(to: pointer, in: size, ended: false)
        held = session.thingHold ?? held
        check(held.snaps.map(\.kind) == [.touching, .flush], "the lid lies on the plate with a side level: \(words())")
        await drag(to: pointer, in: size, ended: true)
        check(steps == ["Move Lid"] && mates().isEmpty, "let go, it is moved and nothing holds it yet: \(steps)")
        let offered = session.mateOffer
        check(offered?.items.map(\.words) == ["Touching Slab", "Level with Slab"]
              && offered?.items.allSatisfy { $0.isTicked && $0.mate != nil } == true,
              "and what it was lined up with is offered to be kept: \(offered?.items.map(\.words) ?? [])")
        await settle()
        check(session.mateOffer != nil, "the offer stays while the move is built")
        await shot("offer")
        check(session.keepOffer() && session.mateOffer == nil, "Return keeps it")
        check(steps == ["Move Lid", "Mate Lid to Slab"] && mates().map(\.kindTitle) == ["Anchored", "Touching Mate", "Flush Mate"],
              "as one step, two mates, and before them what anchors the first thing: \(steps), \(mates().map(\.name))")
        check(document.contents.anchors(in: nil).keys.map(\.id) == [slab.id]
              && document.contents.script.contains("Anchored = anchored(Body)"),
              "the plate, the first thing there, is what is anchored")
        await settled()
        check(mates().allSatisfy { session.evaluation.states[$0.id]?.mate == .met },
              "each found on the model and met: \(mates().map(stands))")
        lidAt = place(top.id).position
        check(abs(lidAt.x - 12) < 0.2 && abs(lidAt.y) < 1e-9 && abs(lidAt.z - 10) < 1e-9 && amended == 0,
              "with the lid left where it was dropped, at \(lidAt)")
        check(session.evaluation.freedom[.body(top.id)]?.count == 1, "and one way left to slide")
        session.selection = Set(mates().filter { $0.mate?.kind == .touching }.map(\.id))
        // Picked, as by its row in the sidebar, it lights the faces it
        // holds together: one on the lid and one on the plate.
        let lit = session.mateLighting(in: document.contents)
        check(lit.elements.count == 2 && Set(lit.elements.map(\.objectID)).count == 2
              && lit.elements.allSatisfy { if case .face = $0.element { true } else { false } }
              && lit.corners.isEmpty && lit.origins.isEmpty && session.picksMate(in: document.contents),
              "picked, the touching mate lights a face of each: \(lit.elements.map(\.description).sorted())")
        await shot("kept")
        session.selection = []
        check(session.mateLighting(in: document.contents).elements.isEmpty, "and let go, nothing")

        // Held, it goes only where they allow.
        steps = []
        held = await take(top.id, at: lidAt + SIMD3(5, 5, 5))
        check(held.kept.count == 4, "taken hold of, its mates ask \(held.kept.count) things of its move")
        pointer = screen(held.grip + SIMD3(-7, 7, 0))
        await drag(to: pointer, in: size, ended: false, snaps: false)
        held = session.thingHold ?? held
        check(held.solver?.things.map(\.id) == [slab.id, top.id] && Set(held.moves.keys) == [.body(top.id)],
              "mated, it is moved by the plate and the lid together, and only the lid has to go")
        let lidNow = low(held.moved, of: top.id).position
        check(abs(lidNow.y) < 1e-9 && abs(lidNow.z - 10) < 1e-9 && lidAt.x - lidNow.x > 4 && lidNow.x > 1,
              "pulled across and along, it slides along the side and stays on it: to \(lidNow)")
        await drag(to: pointer, in: size, ended: true, snaps: false)
        await settled()
        check(steps == ["Move Lid"] && session.mateOffer == nil && simd_distance(place(top.id).position, lidNow) < 1e-9
              && amended == 0, "and is left there, in one step with nothing to put right")

        // Pulled square off the side it slides along, the way they do not
        // allow at all, it stays: the plate it is held to is anchored.
        steps = []
        lidAt = place(top.id).position
        held = await take(top.id, at: lidAt + SIMD3(5, 5, 5))
        let sight = SIMD3<Double>(session.viewpoint.screenProjection(in: size, model: session.model).forward)
        var off = simd_normalize(simd_cross(SIMD3(1, 0, 0), sight)) * 9
        if off.z < 0 { off = -off }
        await drag(to: screen(held.grip + off), in: size, ended: false, snaps: false)
        let stuck = session.thingHold
        let crept = stuck?.moves[.body(top.id)] ?? .identity
        check(stuck?.thing == .body(top.id) && stuck?.isMoving == true && stuck?.solver?.reached == false
              && stuck?.moves[.body(slab.id)] == nil && simd_length(crept.position) < 1 && abs(crept.position.y) < 1e-9
              && abs(crept.position.z) < 1e-9 && abs(crept.angle) < 1e-9,
              "pulled square off the side it slides along, the lid does not leave it, and the plate stays: \(number(simd_length(crept.position))) mm along it")
        check(session.cancelThingDrag(), "Escape lets go of it")
        await built()
        check(steps.isEmpty && simd_distance(place(top.id).position, lidAt) < 1e-12 && session.draggedParts.isEmpty,
              "and it is where it was")
        // Pulled across and along, as before, it slides.
        held = await take(top.id, at: lidAt + SIMD3(5, 5, 5))
        await drag(to: screen(held.grip + SIMD3(-7, 7, 0)), in: size, ended: false, snaps: false)
        check(session.thingHold?.isStill == false, "and pulled across and along, it slides as before")
        check(session.cancelThingDrag(), "which Escape lets go of")
        await built()

        // The plate is anchored: a drag of it moves nothing, and says so.
        steps = []
        lidAt = place(top.id).position
        let pinAt = place(dowel.id).position
        let slabAt = place(slab.id).position
        guard let onSlab = visiblePoint(of: plate.id) else { fail("the plate is not to be seen") }
        session.status = nil
        check(session.thingPress(at: onSlab, in: size, contents: document.contents) && session.thingHold?.fixedBy != nil,
              "the plate pressed is held, as a click on it would be")
        await drag(to: CGPoint(x: onSlab.x + 40, y: onSlab.y - 25), in: size, ended: false, snaps: false)
        check(session.thingHold == nil && session.draggedParts.isEmpty && steps.isEmpty
              && session.status == "Slab is anchored: delete Anchored to move it.",
              "dragged, it stays, and says what anchors it: \(session.status ?? "nothing said")")
        check(!session.thingHolds(at: onSlab, in: size, contents: document.contents), "a finger on it slides the view")
        await drag(to: CGPoint(x: onSlab.x + 40, y: onSlab.y - 25), in: size, ended: true, snaps: false)

        // Anchor, with the plate selected whole, is on, and a click on it
        // lets the plate go. The plate and the lid are then tied to
        // nothing that stays: the lid pulled square off the side, which
        // held it a moment ago, takes the plate along, and what was let
        // go of is given back by Escape.
        session.selectBody(containing: slab.id, in: document.contents)
        let anchorTile = DocumentView(document: document, session: session).anchorItem
        check(anchorTile?.isOn == true, "with the plate selected, Anchor is on the rail, and on")
        session.toggleAnchor()
        await settled()
        check(steps == ["Free Slab"] && document.contents.anchors(in: nil).isEmpty
              && DocumentView(document: document, session: session).anchorItem?.isOn == false,
              "a click on it lets the plate go, as one step: \(steps)")
        session.selection = []
        session.bodySelection = []
        steps = []
        let middles = (lid: middle(top.id), plate: middle(plate.id))
        held = await take(top.id, at: lidAt + SIMD3(5, 5, 5))
        await drag(to: screen(held.grip + off), in: size, ended: false, snaps: false)
        let adrift = session.thingHold
        let (lidGone, plateGone) = (adrift?.moves[.body(top.id)], adrift?.moves[.body(slab.id)])
        check(adrift?.solver?.reached == true && lidGone != nil && plateGone != nil && adrift?.moves[.body(dowel.id)] == nil,
              "the plate let go, the lid pulled square off its side takes the plate along, and leaves the pin")
        if let adrift {
            let put = adrift.base.placing(adrift.moves, known: adrift.known).settling(with: adrift.geometry).moved
            check(put.isEmpty, "and where they have gone their mates are met: nothing is left to settle")
        }
        // (Not by the 9 mm of the pull, each of them: nothing says the
        // plate is to stay level, and the two swing as they go.)
        check(simd_distance(middle(top.id), middles.lid) > 2 && simd_distance(middle(plate.id), middles.plate) > 2,
              "both drawn gone that way, the lid \(number(simd_distance(middle(top.id), middles.lid))) mm and the plate \(number(simd_distance(middle(plate.id), middles.plate))) mm")
        await shot("follows")
        check(session.cancelThingDrag(), "Escape lets go of it")
        await built()
        check(steps.isEmpty && simd_distance(place(top.id).position, lidAt) < 1e-12
              && simd_distance(place(slab.id).position, slabAt) < 1e-12, "and both are where they were")
        // Anchored again.
        session.selectBody(containing: slab.id, in: document.contents)
        session.toggleAnchor()
        await settled()
        check(steps == ["Anchor Slab"] && document.contents.anchors(in: nil).keys.map(\.id) == [slab.id]
              && simd_distance(place(slab.id).position, slabAt) < 1e-12,
              "and a click on Anchor anchors the plate again, where it is: \(steps)")
        session.selection = []
        session.bodySelection = []
        let shift = place(slab.id).position - slabAt
        // The pin, which no mate holds, is taken off the hole it stands
        // over, to be brought back to it.
        held = await take(dowel.id, at: pinAt + SIMD3(0, 0, 12))
        await drag(to: screen(held.grip + across(14, 9)), in: size, ended: true, snaps: false)
        await settled()
        check(steps == ["Anchor Slab", "Move Pin"] && session.thingHold == nil
              && simd_distance(place(dowel.id).position, pinAt) > 5 && simd_distance(place(top.id).position, lidAt) < 1e-12,
              "the pin, which nothing holds, goes where it is dragged, alone: \(steps)")

        // The pin into the hole, let go with the keeping key down.
        steps = []
        held = await take(dowel.id, at: place(dowel.id).position + SIMD3(0, 0, 12))
        pointer = screen(SIMD3(48.5, 14.4, 22) + shift)
        await drag(to: pointer, in: size, ended: false)
        held = session.thingHold ?? held
        check(held.snaps.map(\.kind) == [.touching, .coaxial], "the pin stands in line with the hole again: \(words())")
        await drag(to: pointer, in: size, ended: true, keeps: true)
        check(steps == ["Mate Pin to Slab"] && session.mateOffer == nil && mates().count == 5,
              "let go with the keeping key down, it is moved and held in the one step: \(steps)")
        await settled()
        let inHole = mates().last
        check(mates().suffix(2).allSatisfy { session.evaluation.states[$0.id]?.mate == .met },
              "its two mates found and met: \(mates().suffix(2).map(stands))")
        check(inHole?.mate?.kind == .coaxial && inHole?.mate?.isFlipped != nil && amended == 1 && steps.count == 1,
              "and which way round the pin goes in the hole written down, as no step of its own")
        check(simd_distance(place(dowel.id).position, SIMD3(48, 14, 10) + shift) < 1e-6
              && session.evaluation.freedom[.body(dowel.id)]?.count == 1,
              "the pin over the hole, with one turn left to it")

        // The plate made taller, from its underside up, lifts what sits on it.
        steps = []
        amended = 0
        lidAt = place(top.id).position
        session.commit?("Change Slab") { contents in
            guard let index = contents.features.firstIndex(where: { $0.id == slab.id }),
                  case var .box(taller) = contents.features[index].kind else { return }
            let corner = taller.corner
            taller.height = 16
            taller.corner = corner
            contents.features[index].kind = .box(taller)
        }
        await settled()
        check(steps == ["Change Slab"] && amended == 1, "the plate made 6 mm taller is one step: \(steps)")
        check(simd_distance(place(top.id).position, lidAt + SIMD3(0, 0, 6)) < 1e-6
              && simd_distance(place(dowel.id).position, SIMD3(48, 14, 16) + shift) < 1e-6,
              "and the lid and the pin are lifted with its top, by what the build found")
        // They go up on the canvas, and are then drawn as built.
        let rising = session.thingGlide?.ways ?? [:]
        check(rising.count == 2 && rising.values.allSatisfy { abs($0.to.position.z - $0.from.position.z - 6) < 1e-6 },
              "both on their way up as the build of it comes in: \(rising.values.map { $0.to.position.z - $0.from.position.z })")
        var gliding = 0
        while session.thingGlide != nil, gliding < 1000 {
            try? await Task.sleep(for: .milliseconds(5))
            gliding += 1
        }
        check(session.thingGlide == nil && session.draggedParts.isEmpty
              && simd_distance(middle(top.id), place(top.id).position + SIMD3(15, 10, 2.5)) < 0.01, "and drawn there once they are")
        await shot("taller")

        // The lid's end level with the plate's as well, lined up while the
        // plate and the lid are moved together: held fast, a drag on it
        // then moves nothing, the plate being anchored.
        steps = []
        amended = 0
        lidAt = place(top.id).position
        held = await take(top.id, at: lidAt + SIMD3(5, 5, 5))
        pointer = screen(place(slab.id).position + SIMD3(0.3, 0, 16) + SIMD3(5, 5, 5))
        await drag(to: pointer, in: size, ended: false)
        held = session.thingHold ?? held
        check(held.snaps.first?.kind == .flush && simd_distance(low(held.moved, of: top.id).position, place(slab.id).position + SIMD3(0, 0, 16)) < 1e-6,
              "slid to the plate's end, the lid's end comes level with it: \(words())")
        await drag(to: pointer, in: size, ended: true)
        check(session.keepOffer(), "and that is kept too")
        await settled()
        check(session.evaluation.freedom[.body(top.id)]?.count == 0
              && mates().allSatisfy { session.evaluation.states[$0.id]?.mate?.isHolding == true },
              "which leaves the lid no way to move: \(mates().map(stands))")
        steps = []
        let all = [slab.id, top.id, dowel.id].map { place($0).position }
        guard let onTop = visiblePoint(of: top.id),
              session.thingPress(at: onTop, in: size, contents: document.contents), let fast = session.thingHold
        else { fail("the lid was not pressed") }
        check(fast.thing == .body(top.id), "a press on the lid takes hold of the lid")
        let away = across(-10, 6)
        session.status = nil
        await drag(to: screen(fast.grip + away), in: size, ended: false, snaps: false)
        check(session.thingHold?.solver?.things.count == 3 && session.thingHold?.isStill == true,
              "dragged, the plate, the lid and the pin are asked together, and none of them goes")
        await drag(to: screen(fast.grip + away), in: size, ended: true, snaps: false)
        await settled()
        check(steps.isEmpty && session.status == "Lid is held where it is by its mates."
              && zip([slab.id, top.id, dowel.id], all).allSatisfy { simd_distance(place($0).position, $1) < 1e-12 },
              "let go, all three are where they were, and it says why: \(session.status ?? "nothing said")")
        await shot("held-fast")

        // The list and the inspector, with a mate picked and then the lid.
        func picture(_ view: some View, _ panel: CGSize, _ name: String) async {
            let host = NSHostingView(rootView: view.frame(width: panel.width, height: panel.height))
            let holder = NSWindow(
                contentRect: CGRect(origin: CGPoint(x: -4000, y: -4000), size: panel),
                styleMask: [.titled], backing: .buffered, defer: false
            )
            holder.contentView = host
            holder.orderFrontRegardless()
            host.layoutSubtreeIfNeeded()
            try? await Task.sleep(for: .milliseconds(400))
            if let drawn = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                host.cacheDisplayLessGlass(in: host.bounds, to: drawn)
                if let image = drawn.cgImage {
                    step += 1
                    let path = "\(output)-\(step)-\(name).png"
                    CanvasSnapshot.writePNG(image, to: URL(fileURLWithPath: path))
                    print("Dimensional: wrote \(path)")
                }
            }
            holder.orderOut(nil)
        }
        if let coaxial = mates().first(where: { $0.mate?.kind == .coaxial }) {
            session.selection = [coaxial.id]
            session.bodySelection = []
            await picture(FeatureList(
                contents: document.contents, session: session,
                toggleHidden: { _ in }, toggleSuppressed: { _ in }, delete: { _ in }
            ), CGSize(width: 300, height: 420), "list")
            await picture(
                InspectorView(contents: document.contents, session: session, update: { _, _ in })
                    .environment(\.valueContext, ValueContext(contents: document.contents, feature: coaxial.id, report: session.values)),
                CGSize(width: 320, height: 520), "mate"
            )
            session.selectBody(containing: top.id, in: document.contents)
            await picture(
                InspectorView(contents: document.contents, session: session, update: { _, _ in })
                    .environment(\.valueContext, ValueContext(contents: document.contents, feature: top.id, report: session.values)),
                CGSize(width: 320, height: 1000), "held"
            )
            session.selection = []
            session.bodySelection = []
        }

        // What was made reads back as it was written.
        let script = document.contents.script
        let lines = script.split(separator: "\n").filter { $0.contains("= mate") }
        for line in lines { print("Dimensional: \(line)") }
        check(lines.count == 5 && script.contains("\nAnchored 2 = anchored(Body)\n")
              && (try? DocumentContents(script: script).script) == script,
              "five mates in the script and what anchors the plate, which reads back the same")

        // MARK: By the gizmo's handles

        // A base and a lid beside it on the same floor, nothing holding
        // either, and the lid selected: its gizmo slides it by steps, into
        // line with the base where an arrow can take it there, and anywhere
        // with the freeing key down.
        session.selection = []
        session.bodySelection = []
        session.mateOffer = nil
        document.contents = DocumentContents()
        let floor = document.contents.add(.box(block), named: "Base")
        cover.corner = Placement(position: SIMD3(80, 0, 0))
        let cap = document.contents.add(.box(cover), named: "Lid")
        await settle()
        session.viewpoint.fit(session.model.bounds)
        session.selection = [cap.id]
        steps = []
        let defaults = UserDefaults.standard
        let stepsWere = [Preference.moveStep, Preference.turnStep].map { ($0, defaults.object(forKey: $0)) }
        defaults.set(7.0, forKey: Preference.moveStep)
        defaults.set(15.0, forKey: Preference.turnStep)
        /// Takes hold of the lid's gizmo at a point of it, and waits for
        /// what the lid can be lined up with to be read, where it slides.
        func grab(_ handle: GizmoHandle, at point: SIMD3<Double>) async {
            guard session.gizmoPress(at: screen(point), in: size, contents: document.contents),
                  session.gizmoHold?.handle == handle else { fail("the gizmo was not taken hold of by \(handle)") }
            guard case .turn = handle else {
                var waited = 0
                while session.gizmoHold?.thing?.own == nil, waited < 600 {
                    try? await Task.sleep(for: .milliseconds(5))
                    waited += 1
                }
                guard session.gizmoHold?.thing?.own != nil else { fail("what the lid lines up with was not read") }
                return
            }
        }
        guard let stood = session.placementGizmo(in: document.contents) else { fail("the lid has no gizmo") }
        let seen = session.viewpoint.screenProjection(in: size, model: session.model)
        let perPoint = Double(stood.unitsPerPoint(seen))
        let along = SIMD3<Double>(stood.way(0, seen))
        let onArrow = stood.origin + along * (Double(PlacementGizmo.arrowStart + PlacementGizmo.arrowLength / 2) * perPoint)
        let x = SIMD3<Double>(1, 0, 0)
        func slid() -> SIMD3<Double> { session.gizmoHold?.delta.position ?? .zero }

        await grab(.axis(0), at: onArrow)
        check(session.gizmoHold?.thing?.thing == .body(cap.id) && session.gizmoHold?.thing?.others.count == 1,
              "an arrow of the lid's gizmo holds the lid as a drag of it would, with the base to line up with")
        await gizmoDrag(to: screen(onArrow - x * 8.2), in: size, ended: false, snaps: true)
        check(simd_distance(slid(), SIMD3(-7, 0, 0)) < 1e-9 && session.snapWords == nil,
              "with steps of 7 mm, dragged 8.2 mm it has gone 7: \(number(-slid().x)) mm")
        await gizmoDrag(to: screen(onArrow - x * 11.9), in: size, ended: false, snaps: true)
        check(simd_distance(slid(), SIMD3(-14, 0, 0)) < 1e-9, "and dragged 11.9 mm, 14: \(number(-slid().x)) mm")
        // A third of a millimeter short of the base's side, which is on no
        // step: the side is nearer than the step.
        let nearly = screen(onArrow - x * 19.7)
        await gizmoDrag(to: nearly, in: size, ended: false, snaps: true)
        check(simd_distance(slid(), SIMD3(-20, 0, 0)) < 1e-9 && session.gizmoHold?.thing?.snaps.map(\.kind) == [.touching],
              "a third of a millimeter from the base's side it goes against it, off its steps: \(number(-slid().x)) mm, \(words())")
        check(session.snapElements.count == 2, "with the two faces together lit")
        await built()
        check(simd_distance(middle(cap.id), SIMD3(75, 10, 2.5)) < 0.01, "and is drawn there")
        await shot("gizmo-snapped")
        await gizmoDrag(to: nearly, in: size, ended: false, snaps: false)
        check(abs(slid().x + 19.7) < 0.05 && abs(slid().x + 20) > 0.1 && abs(slid().y) < 1e-9 && abs(slid().z) < 1e-9
              && session.snapWords == nil,
              "with the freeing key down it is where the pointer has it, on no step and against nothing: \(number(-slid().x)) mm")
        await gizmoDrag(to: nearly, in: size, ended: false, snaps: true)
        await gizmoDrag(to: nearly, in: size, ended: true, snaps: true)
        await settle()
        check(steps == ["Move"] && session.mateOffer?.items.map(\.words) == ["Touching Base"]
              && session.mateOffer?.items.first?.isTicked == true,
              "let go there, it is one step, and the side is offered to be kept: \(session.mateOffer?.items.map(\.words) ?? [])")
        check(session.keepOffer() && steps == ["Move", "Mate Lid to Base"]
              && document.contents.features.filter(\.isMate).compactMap(\.mate?.kind) == [.anchored, .touching],
              "which Return keeps as a mate, the base anchored with it: \(steps)")
        await settle()

        // The arrow square to that one cannot take the lid to the base:
        // it goes by its steps and lines up with nothing.
        document.contents.features.removeAll(where: \.isMate)
        await settle()
        steps = []
        guard let beside = session.placementGizmo(in: document.contents) else { fail("the lid has no gizmo") }
        let upward = SIMD3<Double>(beside.way(2, seen))
        let onUp = beside.origin + upward * (Double(PlacementGizmo.arrowStart + PlacementGizmo.arrowLength / 2) * perPoint)
        await grab(.axis(2), at: onUp)
        await gizmoDrag(to: screen(onUp + SIMD3(0, 0, 1) * 16), in: size, ended: false, snaps: true)
        check(simd_distance(slid(), SIMD3(0, 0, 14)) < 1e-9 && session.snapWords == nil,
              "up its other arrow it goes by its steps, 16 mm being 14: \(number(slid().z)) mm")
        // Its top a third of a millimeter short of level with the base's.
        await gizmoDrag(to: screen(onUp + SIMD3(0, 0, 1) * 4.7), in: size, ended: false, snaps: true)
        check(simd_distance(slid(), SIMD3(0, 0, 5)) < 1e-9 && session.gizmoHold?.thing?.snaps.map(\.kind) == [.flush],
              "and its top goes level with the base's from near it: \(number(slid().z)) mm, \(words())")
        check(session.cancelGizmoDrag() && session.gizmoHold == nil, "Escape lets go of it")
        await settle()

        // A turn goes by its own steps, and lines up with nothing.
        let ring = beside.ringArrow(2, seen)
        let spoke = SIMD3<Double>(ring.middle) * perPoint
        func turned(_ degrees: Double) -> CGPoint {
            screen(beside.origin + simd_quatd(angle: degrees * .pi / 180, axis: beside.axes[2]).act(spoke))
        }
        func turn() -> Double { (session.gizmoHold?.delta.rotation.angle ?? 0) * 180 / .pi }
        await grab(.turn(2), at: beside.origin + spoke)
        await gizmoDrag(to: turned(20), in: size, ended: false, snaps: true)
        check(abs(abs(turn()) - 15) < 1e-6, "with steps of 15\u{B0}, turned 20\u{B0} it has gone 15: \(number(turn()))\u{B0}")
        await gizmoDrag(to: turned(24), in: size, ended: false, snaps: true)
        check(abs(abs(turn()) - 30) < 1e-6, "and turned 24\u{B0}, 30: \(number(turn()))\u{B0}")
        await gizmoDrag(to: turned(24), in: size, ended: false, snaps: false)
        check(abs(abs(turn()) - 24) < 0.5, "and with the freeing key down, as far as it was turned: \(number(turn()))\u{B0}")
        check(session.cancelGizmoDrag(), "Escape lets go of that too")
        for (key, was) in stepsWere {
            if let was { defaults.set(was, forKey: key) } else { defaults.removeObject(forKey: key) }
        }
        _ = floor

        print("Dimensional: assembly scenario \(failures == 0 ? "passed" : "failed: \(failures)")")
        exit(failures == 0 ? 0 : 1)
    }

    /// Makes each part of a document active in turn and drags a thing in
    /// it, then puts it back with Escape: that every kind of part can be
    /// worked in.
    @MainActor
    private static func arrangeEveryPart(
        of input: String, document: DimensionalDocument, session: DocumentSession, size: CGSize,
        check: (Bool, String) -> Void, fail: (String) -> Never
    ) async {
        do {
            document.contents = try DocumentContents.open(URL(fileURLWithPath: input)).contents
        } catch {
            fail(error.localizedDescription)
        }
        // Its parts are arranged here, not its studies read: none is solved
        // for a build, which would be minutes of each one.
        session.solvesStudiesInBuild = false
        session.rebuild(document.contents, fileName: "Scenario")
        try? await Task.sleep(for: .milliseconds(30))
        while session.isBuilding { try? await Task.sleep(for: .milliseconds(10)) }
        session.viewpoint.fit(session.model.bounds)
        let contents = document.contents
        let things = contents.things
        let parts = contents.features.filter(\.isPart)
        print("Dimensional: \(parts.count) parts, \(things.things(in: nil).count) things in the document")
        for scope in [UUID?.none] + parts.map({ Optional($0.id) }) {
            let name = scope.flatMap { contents.feature($0)?.label } ?? "the document"
            session.makeActive(part: scope)
            check(session.scope(in: contents) == scope, "\(name) is made active")
            // The things in it that are drawn, by a solid of each.
            var drawn = [Thing: Int]()
            for part in session.model.parts where !part.isSketch && !part.mesh.indices.isEmpty {
                guard let thing = session.thing(ofPart: part.id, in: contents, known: things), drawn[thing] == nil else { continue }
                drawn[thing] = part.id
            }
            guard drawn.count > 1 else {
                // A part alone where it is: a press on a solid of it takes
                // hold of the thing of that part the solid belongs to.
                guard let (alone, solid) = drawn.first, case let .part(within) = alone,
                      let mesh = session.model.parts.first(where: { $0.id == solid })?.mesh else {
                    print("Dimensional: \(name) has \(drawn.count) thing drawn that is no part")
                    continue
                }
                var pressed = false
                for triangle in stride(from: 0, to: mesh.indices.count / 3, by: max(1, mesh.indices.count / 3 / 200)) where !pressed {
                    let corners = (0..<3).map { mesh.vertices[Int(mesh.indices[triangle * 3 + $0])].position }
                    guard let at = session.viewpoint.project((corners[0] + corners[1] + corners[2]) / 3, in: size, model: session.model),
                          CGRect(origin: .zero, size: size).contains(at),
                          session.model.firstFace(hitBy: session.viewpoint.ray(through: at, in: size, model: session.model))?.partID == solid
                    else { continue }
                    pressed = true
                    let took = session.thingPress(at: at, in: size, contents: contents)
                    let hold = session.thingHold
                    check(took && hold?.scope == within && hold.map { things.scope(of: $0.thing) } == within,
                          "\(name) holds \(things.label(of: alone)) alone, and a press on it takes hold of \(hold?.label ?? "nothing"), which is in it")
                    session.thingHold = nil
                }
                check(pressed, "a solid of \(things.label(of: alone)) was pressed")
                continue
            }
            var dragged = false
            for (thing, part) in drawn.sorted(by: { $0.value < $1.value }) where !dragged {
                guard let mesh = session.model.parts.first(where: { $0.id == part })?.mesh else { continue }
                for triangle in stride(from: 0, to: mesh.indices.count / 3, by: max(1, mesh.indices.count / 3 / 200)) {
                    let corners = (0..<3).map { mesh.vertices[Int(mesh.indices[triangle * 3 + $0])].position }
                    guard let at = session.viewpoint.project((corners[0] + corners[1] + corners[2]) / 3, in: size, model: session.model),
                          CGRect(origin: .zero, size: size).contains(at),
                          session.model.firstFace(hitBy: session.viewpoint.ray(through: at, in: size, model: session.model))?.partID == part,
                          session.thingPress(at: at, in: size, contents: contents), let hold = session.thingHold
                    else { continue }
                    check(hold.thing == thing && things.scope(of: thing) == scope,
                          "in \(name), a press takes hold of \(things.label(of: thing)), which is directly in it")
                    // What is anchored is not dragged: the next thing is.
                    guard hold.fixedBy == nil else {
                        session.thingHold = nil
                        break
                    }
                    session.thingDrag(to: CGPoint(x: at.x + 30, y: at.y + 20), in: size, ended: false)
                    let moving = session.thingHold
                    check(moving?.isMoving == true && (moving?.contents != contents || moving?.solver?.reached == false),
                          "and a drag moves it, or its mates hold it where it is")
                    // What it lines up with, once read: how much of it
                    // there is, and how long a move of the pointer takes.
                    var waited = 0
                    while session.thingHold?.own == nil, waited < 2000 {
                        try? await Task.sleep(for: .milliseconds(5))
                        waited += 1
                    }
                    if let read = session.thingHold, let own = read.own {
                        var longest = Duration.zero
                        for step in 1...20 {
                            let to = CGPoint(x: at.x + 30 + CGFloat(step) * 7, y: at.y + 20 + CGFloat(step) * 3)
                            longest = max(longest, ContinuousClock().measure {
                                session.thingDrag(to: to, in: size, ended: false)
                            })
                        }
                        let about = read.others.values.reduce(0) { $0 + $1.count }
                        check(longest < .milliseconds(16),
                              "with \(own.count) landmarks of its own and \(about) on \(read.others.count) solids about it, a move of the pointer lines it up in \(longest.formatted(.units(allowed: [.milliseconds], fractionalPart: .show(length: 2)))) at most")
                    } else {
                        check(false, "what \(things.label(of: thing)) lines up with was read")
                    }
                    check(session.cancelThingDrag(), "and Escape puts it back")
                    dragged = true
                    break
                }
            }
            check(dragged, "something in \(name) was dragged, of \(drawn.count) things")

            // What a drag draws is what is then built: each thing in turn
            // is held and moved, the history as the hold has it is built,
            // and every solid is found where the drag drew it, or where it
            // was if the drag did not draw it moved. The copies a pattern
            // places of a body are among them, and what its mates hold to
            // it.
            func wait() async {
                try? await Task.sleep(for: .milliseconds(30))
                while session.isBuilding { try? await Task.sleep(for: .milliseconds(10)) }
            }
            for (thing, part) in drawn.sorted(by: { $0.value < $1.value }).prefix(12) {
                guard let mesh = session.model.parts.first(where: { $0.id == part })?.mesh else { continue }
                var pressed: CGPoint?
                for triangle in stride(from: 0, to: mesh.indices.count / 3, by: max(1, mesh.indices.count / 3 / 200)) {
                    let corners = (0..<3).map { mesh.vertices[Int(mesh.indices[triangle * 3 + $0])].position }
                    guard let at = session.viewpoint.project((corners[0] + corners[1] + corners[2]) / 3, in: size, model: session.model),
                          CGRect(origin: .zero, size: size).contains(at),
                          session.model.firstFace(hitBy: session.viewpoint.ray(through: at, in: size, model: session.model))?.partID == part,
                          session.thingPress(at: at, in: size, contents: contents), session.thingHold?.thing == thing
                    else { continue }
                    pressed = at
                    break
                }
                guard let at = pressed else { continue }
                session.thingDrag(to: CGPoint(x: at.x + 30, y: at.y + 20), in: size, ended: false, snaps: false)
                guard let moving = session.thingHold, moving.isMoving else {
                    _ = session.cancelThingDrag()
                    continue
                }
                let shown = session.draggedParts
                // By the middle of its corners, which goes where the solid
                // does when it is turned, as the middle of its box does not.
                func center(_ mesh: DimensionalMesh) -> SIMD3<Float> {
                    mesh.vertices.reduce(SIMD3<Float>.zero) { $0 + $1.position } / Float(max(mesh.vertices.count, 1))
                }
                var was = [Int: SIMD3<Float>]()
                for part in session.model.parts where !part.isSketch && !part.mesh.indices.isEmpty { was[part.id] = center(part.mesh) }
                let changed = moving.contents
                // Where the solver had the things, the mates are met, and
                // settling has nothing left to put right.
                if moving.solver != nil {
                    let placed = moving.base.placing(moving.moves, known: moving.known)
                    let put = placed.settling(with: moving.geometry).moved
                    check(put.isEmpty,
                          "in \(name), \(things.label(of: moving.thing)) dragged with its mates, \(moving.moves.count) things moved, and what is settled after is nothing\(put.isEmpty ? "" : ": but \(put.map(things.label(of:)).sorted().joined(separator: ", "))")")
                }
                _ = session.cancelThingDrag()
                session.rebuild(changed, fileName: "Scenario")
                await wait()
                var astray = [String]()
                for part in session.model.parts {
                    guard let old = was[part.id] else { continue }
                    let expected = shown[part.id].map { move in
                        let at = move * SIMD4<Float>(old.x, old.y, old.z, 1)
                        return SIMD3<Float>(at.x, at.y, at.z)
                    } ?? old
                    let off = simd_distance(expected, center(part.mesh))
                    // A screw in a hole of a thing that has turned is drawn
                    // turned with it, and built in the hole as it was: the
                    // same place, and its head not quite the same way round.
                    let made = session.evaluation.featureIDs[part.id].flatMap { contents.feature($0) }
                    let isScrew = if case .fastener = made?.kind { true } else { false }
                    if off > (isScrew && moving.solver != nil ? 0.1 : 0.01) {
                        let label = session.evaluation.featureIDs[part.id].flatMap { contents.feature($0)?.label } ?? "part \(part.id)"
                        astray.append("\(label) by \(off)")
                    }
                }
                check(astray.isEmpty,
                      "in \(name), \(things.label(of: moving.thing)) dragged with \(shown.count) solids drawn moved, each is built where it was drawn\(astray.isEmpty ? "" : ": but not \(astray.joined(separator: ", "))")")
                session.rebuild(contents, fileName: "Scenario")
                await wait()
            }
        }
        session.makeActive(part: nil)
        session.rebuild(contents, fileName: "Scenario")
        try? await Task.sleep(for: .milliseconds(30))
        while session.isBuilding { try? await Task.sleep(for: .milliseconds(10)) }
    }
}
#endif

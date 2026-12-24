// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

#if DEBUG && os(macOS)
import AppKit
import DimensionalCore
import simd
import SwiftUI

extension SnapshotLauncher {
    /// What a feature refers to, changed from its inspector: the pick
    /// button beside each reference is pressed, and the model clicked as
    /// the canvas would have it clicked — the faces a fixture holds and a
    /// shell opens, the part a load is on, the edges a fillet rounds, the
    /// solid a move moves, the face a plane is made from and the face a
    /// mate holds a thing to — with the
    /// clicks that are refused, and the keys and the change of selection
    /// that end the picking. Before that, a load is aimed by the two
    /// turning arrows that stand on it.
    ///
    ///     DIMENSIONAL_SCENARIO=references DIMENSIONAL_SNAPSHOT=out Dimensional   → out-load.png, out-aimed.png, out-faces.png, out-edges.png, out-lit.png
    @MainActor
    static func referencesScenario(output: String) async {
        var failures = 0
        func check(_ isTrue: Bool, _ what: String) {
            print("Dimensional: \(isTrue ? "ok" : "FAILED"): \(what)")
            if !isTrue { failures += 1 }
        }
        func fail(_ why: String) -> Never {
            print("Dimensional: scenario failed: \(why)")
            exit(1)
        }
        let document = DimensionalDocument()
        do {
            document.contents = try DocumentContents(script: """
            Body = body() {
              Block = box(length = 40, width = 30, height = 20, position = [20, 15, 10])
              Round = fillet(radius = 3, edges = [edge(Block.end, Block.u_max)])
            }
            Body 2 = body() {
              Tub = box(length = 30, width = 30, height = 20, position = [75, 15, 10])
              Hollow = shell(thickness = 2, faces = [Tub.end])
            }
            Spare = box(length = 10, width = 10, height = 12, position = [115, 35, 6])
            Body 3 = body() {
              Post = box(length = 10, width = 10, height = 30, position = [115, 5, 15])
              Moved = move(by = [0, 0, 4])
            }
            Late = box(length = 10, width = 10, height = 8, position = [145, 5, 4])
            Study = stress(hidden = true) {
              Held = fixture(Body.Round, faces = [Block.start])
              Force = load(Body.Round, faces = [Block.end], force = [0, 0, -100])
            }
            Above = datumPlane([Body.Block.end], offset = 5)
            Shelf = box(length = 30, width = 30, height = 10, position = [15, 75, 5])
            Step = box(length = 30, width = 30, height = 16, position = [55, 75, 8])
            Lid = box(length = 20, width = 20, height = 5, position = [15, 75, 32.5])
            Seat = mateTouching([Lid.start, Shelf.end])
            """)
        } catch {
            fail("the model was not read: \(error.localizedDescription)")
        }
        let session = DocumentSession()
        var steps = [String]()
        session.commit = { action, change in
            steps.append(action)
            let before = document.contents
            change(&document.contents)
            // As the window's own edit does: what is held goes with what it
            // is held to.
            document.contents.settle(since: before, with: session.evaluation.mates)
        }
        session.amend = { from, to in
            guard document.contents == from, from != to else { return false }
            document.contents = to
            return true
        }
        let size = CGSize(width: 900, height: 640)
        session.viewpoint.aspect = Float(size.width / size.height)
        func settle() async {
            session.documentChanged(to: document.contents)
            session.rebuild(document.contents, fileName: "References")
            try? await Task.sleep(for: .milliseconds(20))
            while session.isBuilding { try? await Task.sleep(for: .milliseconds(5)) }
        }
        func feature(_ name: String) -> Feature {
            guard let found = document.contents.features.first(where: { $0.name == name }) else { fail("there is no \(name)") }
            return found
        }
        /// The inspector of a feature, as the window has it up: selected.
        func inspector(_ name: String) -> FeatureInspector {
            let shown = feature(name)
            session.selection = [shown.id]
            return FeatureInspector(
                feature: shown, contents: document.contents, state: session.evaluation.states[shown.id],
                session: session, editSketch: { _ in },
                update: { changed, _ in
                    guard let index = document.contents.features.firstIndex(where: { $0.id == changed.id }) else { return }
                    document.contents.features[index] = changed
                }
            )
        }
        func press(_ button: ReferencePickButton) { session.toggleReferencePick(button.pick, take: button.take) }
        /// The solid `name` is part of, as it is drawn: the part, and the
        /// feature its history has got to.
        func drawn(_ name: String) -> (part: Int, tip: UUID) {
            let id = feature(name).id
            // Rolled back, that is short of the end of its body.
            let body = document.contents.body(containing: id)?.features ?? [id]
            let shown = Set(session.model.parts.map(\.id))
            let tip = body.last { feature in
                session.evaluation.partID(of: feature).map { shown.contains($0) && session.feature(ofPart: $0) == feature } ?? false
            } ?? document.contents.body(containing: id)?.tip ?? id
            guard let part = session.evaluation.partID(of: tip) else { fail("\(name) is not drawn") }
            return (part, tip)
        }
        /// The flat face of `name`'s solid that looks along `normal`.
        func face(_ name: String, _ normal: SIMD3<Float>) -> DimensionalSubElement {
            let part = drawn(name).part
            guard let mesh = session.model.parts.first(where: { $0.id == part })?.mesh else { fail("\(name) has no mesh") }
            var best: (face: UInt32, along: Float)?
            for vertex in mesh.vertices where vertex.faceID > 0 && simd_dot(vertex.normal, normal) > 0.999 {
                let along = simd_dot(vertex.position, normal)
                if best == nil || along > best!.along { best = (vertex.faceID, along) }
            }
            guard let best else { fail("\(name) has no face looking along \(normal)") }
            return DimensionalSubElement(objectID: part, element: .face(Int(best.face)))
        }
        /// The edge of `name`'s solid between the faces looking along `a` and `b`.
        func edge(_ name: String, _ a: SIMD3<Float>, _ b: SIMD3<Float>) -> DimensionalSubElement {
            let (part, tip) = drawn(name)
            guard let topology = session.state(of: tip)?.topology,
                  case let .face(first) = face(name, a).element, case let .face(second) = face(name, b).element,
                  let index = topology.edges.firstIndex(where: { Set($0.faces) == [first, second] })
            else { fail("\(name) has no edge between \(a) and \(b)") }
            return DimensionalSubElement(objectID: part, element: .edge(index + 1))
        }
        func click(_ element: DimensionalSubElement) -> Bool {
            session.referenceClick(at: .zero, in: size, element: element, contents: document.contents)
        }
        func volume(_ name: String) -> Double { session.state(of: feature(name).id)?.info?.volume ?? -1 }
        func faces(_ name: String) -> [FaceReference] {
            feature(name).listedFaces ?? feature(name).loadedOn?.flatMap(\.faces) ?? []
        }
        let (up, down, east, north) = (SIMD3<Float>(0, 0, 1), SIMD3<Float>(0, 0, -1), SIMD3<Float>(1, 0, 0), SIMD3<Float>(0, 1, 0))
        let window = DocumentView(document: document, session: session)

        await settle()
        session.viewpoint.fit(session.model.bounds)
        for name in ["Round", "Hollow", "Moved"] where session.state(of: feature(name).id)?.error != nil {
            fail("\(name) was not built: \(session.state(of: feature(name).id)?.error ?? "")")
        }

        // MARK: The way a load pushes

        func force(_ name: String) -> SIMD3<Double> {
            if case let .structural(.load(load)) = feature(name).kind, case let .force(force) = load.kind { force } else { .zero }
        }
        func degrees(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Double {
            acos(max(-1, min(1, simd_dot(simd_normalize(a), simd_normalize(b))))) * 180 / .pi
        }
        session.selection = [feature("Force").id]
        guard let aim = session.placementGizmo(in: document.contents), let aimed = aim.force else {
            fail("a load that is a force has no gizmo on it")
        }
        let projection = session.viewpoint.screenProjection(in: size, model: session.model)
        var top = SIMD3<Double>.zero
        if case let .face(number) = face("Round", up).element,
           let mesh = session.model.parts.first(where: { $0.id == drawn("Round").part })?.mesh {
            let corners = mesh.vertices.filter { $0.faceID == UInt32(number) }
            top = corners.reduce(SIMD3<Double>.zero) { $0 + SIMD3<Double>($1.position) } / Double(max(corners.count, 1))
        }
        check(simd_distance(aim.origin, top) < 0.01 && aimed == SIMD3(0, 0, -100),
              "a load selected has a gizmo at the middle of its face, for the force it is")
        check(simd_distance(aim.axes[0], SIMD3(0, 0, 1)) < 1e-9 && simd_distance(aim.arrowWay(0, projection), SIMD3(0, 0, -1)) < 1e-6,
              "its arrow stands out of the face and points the way the force pushes, into it")
        let arcs = [GizmoHandle.turn(1), .turn(2)].map { aim.visibility($0, projection) }
        let others = [GizmoHandle.turn(0), .axis(1), .axis(2), .plane(0), .plane(1), .plane(2), .free].map { aim.visibility($0, projection) }
        check(arcs.allSatisfy { $0 > 0 } && others.allSatisfy { $0 == 0 }, "it has two turning arrows, and nothing to slide it by")
        if let middle = session.viewpoint.project(SIMD3<Float>(aim.origin), in: size, model: session.model) {
            check(aim.handle(under: middle, projection) == nil, "and its middle is nothing to take hold of")
        }
        await picture("load", inspector: "Force", gizmo: true)
        // One of the arrows, dragged a sixth of a quarter turn round its arc.
        let scale = Double(aim.unitsPerPoint(projection))
        let grab = aim.origin + SIMD3<Double>(aim.ringArrow(1, projection).middle) * scale
        let round30 = simd_quatd(angle: 30 * .pi / 180, axis: aim.axes[1])
        guard let from = session.viewpoint.project(SIMD3<Float>(grab), in: size, model: session.model),
              let to = session.viewpoint.project(SIMD3<Float>(aim.origin + round30.act(grab - aim.origin)), in: size, model: session.model)
        else { fail("the load's turning arrow is off screen") }
        check(aim.handle(under: from, projection) == .turn(1), "a press on a turning arrow takes hold of it")
        let before = document.contents
        guard session.gizmoPress(at: from, in: size, contents: document.contents) else { fail("the load's gizmo was not taken hold of") }
        session.gizmoDrag(to: to, in: size, ended: false, snaps: true)
        let held = session.placementGizmo(in: document.contents)?.force ?? .zero
        check(document.contents == before && !session.isBuilding && abs(degrees(held, aimed) - 30) < 0.01,
              String(format: "dragged, the arrow swings with it (%.2f°) and nothing is built or solved yet", degrees(held, aimed)))
        await picture("aimed", inspector: "Force", gizmo: true)
        steps = []
        session.gizmoDrag(to: to, in: size, ended: true, snaps: true)
        let now = force("Force")
        check(steps == ["Aim Load"] && abs(degrees(now, aimed) - 30) < 0.01 && abs(simd_length(now) - 100) < 0.001
              && abs(simd_dot(now, aim.axes[1])) < 0.001,
              String(format: "let go, the load is the same force turned 30° about that arrow's line: (%.2f, %.2f, %.2f) N", now.x, now.y, now.z))
        await settle()
        if let after = session.placementGizmo(in: document.contents) {
            check(simd_distance(after.origin, top) < 0.01 && degrees(after.axes[0], SIMD3<Double>(-now)) < 0.01,
                  "and the gizmo stands on it as it now points")
        } else {
            check(false, "and the gizmo stands on it as it now points")
        }
        press(inspector("Force").loadedPickButton)
        check(session.placementGizmo(in: document.contents) == nil, "the gizmo is away while faces are picked for it")
        press(inspector("Force").loadedPickButton)

        // MARK: The faces a fixture holds

        check(!click(face("Round", up)), "with nothing being picked a click is the canvas's own")
        press(inspector("Held").loadedPickButton)
        check(session.isPicking("on", of: feature("Held").id), "the target of what a fixture holds has the canvas pick for it")
        check(session.subSelection == [face("Round", down)], "the face it holds is lit on the model")
        check(click(face("Round", north)) && faces("Held").count == 2, "a click on another face adds it")
        check(session.selection == [feature("Held").id] && session.referencePick != nil, "the fixture stays selected, and the picking goes on")
        check(session.subSelection == [face("Round", down), face("Round", north)], "and both are lit")
        await picture("faces", inspector: "Held")
        check(click(face("Round", north)) && faces("Held").count == 1, "a second click on it takes it off")
        check(click(edge("Round", north, east)) && faces("Held").count == 1 && session.referenceRefusal != nil,
              "a click on an edge is refused: \(session.referenceRefusal ?? "")")
        let onTub = click(face("Hollow", north))
        if case let .structural(.fixture(held)) = feature("Held").kind {
            check(onTub && held.on.count == 2 && held.on[1].part == drawn("Hollow").tip && held.on[1].faces.count == 1,
                  "a click on another part adds that face of it: the fixture is on faces of both")
        }
        await picture("two-parts", inspector: "Held")
        check(click(face("Hollow", north)) && feature("Held").loadedOn?.count == 1, "a second click on it takes it, and its part, off again")
        // A body picked by its row in the sidebar is taken whole.
        await settle()
        let wholeTub = session.referenceRowTake(drawn("Hollow").tip)
        if case let .structural(.fixture(held)) = feature("Held").kind {
            check(wholeTub && held.on.count == 2 && held.on[1].isWhole, "a body picked in the sidebar is held whole")
        }
        await picture("whole", inspector: "Held")
        // A row's pick reads the document as the session last had it to
        // build, which the window gives it after every change.
        await settle()
        check(session.referenceRowTake(drawn("Hollow").tip) && feature("Held").loadedOn?.count == 1, "and picked there again, is taken off")
        check(window.confirm() && session.referencePick == nil && session.subSelection.isEmpty, "Return ends the picking, and nothing is left lit")
        await settle()

        // MARK: The faces a shell opens

        let hollow = volume("Hollow")
        press(inspector("Hollow").facesPickButton)
        await settle()
        // The face it opens is gone from the tub as the shell leaves it:
        // the view is rolled back to the tub while its faces are picked.
        check(session.shownUpTo == [feature("Tub").id] && drawn("Hollow").tip == feature("Tub").id,
              "picking a shell's faces rolls the view back to the solid before the shell")
        check(session.subSelection == [face("Hollow", up)], "where the face it opens is lit")
        check(click(face("Round", up)) && faces("Hollow").count == 1 && session.referenceRefusal != nil,
              "a face of another solid is refused: \(session.referenceRefusal ?? "")")
        check(click(face("Hollow", east)) && faces("Hollow").count == 2, "a click on a face of the shell's solid opens it too")
        await settle()
        check(session.state(of: feature("Hollow").id)?.error == nil && volume("Hollow") < hollow - 100,
              String(format: "the shell is rebuilt with it open: %.0f mm³ from %.0f", volume("Hollow"), hollow))
        check(window.stepBack() && session.referencePick == nil && session.selection == [feature("Hollow").id],
              "Escape ends the picking and leaves the shell selected")
        await settle()
        check(session.shownUpTo.isEmpty && drawn("Hollow").tip == feature("Hollow").id, "and the view is rolled forward again")

        // MARK: The edges a fillet rounds

        let round = volume("Round")
        let rounds = inspector("Round")
        check(session.listedElements(of: feature("Round"), in: document.contents).isEmpty,
              "the edge a fillet rounds is not on the model as the fillet leaves it")
        press(rounds.edgesPickButton)
        await settle()
        check(session.shownUpTo == [feature("Block").id] && drawn("Round").tip == feature("Block").id,
              "picking a fillet's edges rolls the view back to the solid before the fillet")
        check(session.subSelection == [edge("Round", up, east)], "where the edge it rounds is there, and lit")
        // One of the list picked again: the rest of the list is lit still.
        press(rounds.blendEdgeReplaceButton(0))
        await settle()
        check(session.isPicking("edges.0", of: feature("Round").id) && session.shownUpTo == [feature("Block").id]
              && session.subSelection == [edge("Round", up, east)],
              "the target beside an edge listed shows it too, rolled back the same")
        press(inspector("Round").edgesPickButton)
        await settle()
        check(click(edge("Hollow", north, east)) && feature("Round").listedEdges?.count == 1 && session.referenceRefusal != nil,
              "an edge of another solid is refused: \(session.referenceRefusal ?? "")")
        check(click(face("Hollow", north)) && faces("Round").isEmpty && session.referenceRefusal != nil,
              "and so is a face of one: \(session.referenceRefusal ?? "")")
        check(click(edge("Round", north, east)) && feature("Round").listedEdges?.count == 2, "a click on an edge of the fillet's solid adds it")
        // A face is every edge round it, said as the face.
        check(click(face("Round", down)) && faces("Round").count == 1 && feature("Round").listedEdges?.count == 2,
              "a click on a face of it takes the face whole: \(faces("Round").map(\.title).joined(separator: ", "))")
        check(session.subSelection.contains(face("Round", down)), "and the face is lit with the edges")
        check(click(face("Round", down)) && faces("Round").isEmpty && feature("Round").listedEdges?.count == 2,
              "a second click on the face takes it off again")
        await settle()
        check(session.state(of: feature("Round").id)?.error == nil && volume("Round") < round - 1,
              String(format: "the fillet is rebuilt with both: %.1f mm³ from %.1f", volume("Round"), round))
        check(session.subSelection.count == 2 && session.shownUpTo == [feature("Block").id],
              "both its edges are lit on the solid before it, after the build")
        await picture("edges", inspector: "Round")
        check(window.confirm() && session.referencePick == nil, "Return ends it")
        await settle()
        check(session.shownUpTo.isEmpty && drawn("Round").tip == feature("Round").id && session.subSelection.isEmpty,
              "and the view is rolled forward to the fillet, nothing lit")

        // A feature taken up by a double-click stays taken up while its
        // edges are picked, and Done ends both.
        session.editFeature(feature("Block").id, in: document.contents)
        await settle()
        check(session.featureEdit?.feature == feature("Block").id && session.shownUpTo == [feature("Block").id],
              "a double-click on the block rolls the view back to it")
        session.endFeatureEdit()
        session.editFeature(feature("Round").id, in: document.contents)
        press(inspector("Round").edgesPickButton)
        await settle()
        check(session.featureEdit?.feature == feature("Round").id && session.shownUpTo == [feature("Block").id],
              "the fillet taken up by a double-click stays taken up while its edges are picked")
        session.endFeatureEdit()
        await settle()
        check(session.referencePick == nil && session.shownUpTo.isEmpty, "and Done ends the picking with it, the view forward again")

        // MARK: What a feature picked made, lit

        func lit(_ name: String) -> Set<DimensionalSubElement> {
            session.selection = [feature(name).id]
            return session.featureLighting(in: document.contents)
        }
        func names(_ elements: Set<DimensionalSubElement>) -> [String] {
            elements.compactMap { element -> String? in
                guard case let .face(number) = element.element,
                      let solid = session.feature(ofPart: element.objectID) else { return nil }
                return session.state(of: solid)?.topology?.faces[number - 1].names.joined(separator: "+")
            }.sorted()
        }
        let roundLit = lit("Round")
        check(roundLit.count >= 2 && roundLit.allSatisfy { $0.objectID == drawn("Round").part }
              && names(roundLit).allSatisfy { $0.contains("Round.") },
              "the fillet picked lights the rounds it made: \(names(roundLit).joined(separator: ", "))")
        let blockLit = lit("Block")
        check(!blockLit.isEmpty && blockLit.isDisjoint(with: roundLit) && blockLit.allSatisfy { $0.objectID == drawn("Round").part },
              "the block it is built on, picked, lights the block's own faces on the fillet's solid: \(blockLit.count)")
        check(lit("Spare").isEmpty && session.selectedParts == [drawn("Spare").part],
              "a solid nothing is built on is lit whole, as it was")
        session.selectBody(containing: feature("Round").id, in: document.contents)
        check(session.featureLighting(in: document.contents).isEmpty, "and so is a body picked whole")
        session.bodySelection = []
        check(lit("Round") == roundLit, "its last feature picked by its own row lights the rounds again")
        session.subSelection = [face("Round", down)]
        check(session.featureLighting(in: document.contents).isEmpty, "with a face picked, only what is picked is lit")
        session.subSelection = []
        await lightPicture("lit", selecting: "Round")

        // MARK: The solid a move moves

        let mover = inspector("Moved")
        let choices = mover.solidChoices(now: feature("Post").id).map(\.name)
        check(choices.contains("Spare") && choices.contains("Post") && !choices.contains("Late") && !choices.contains("Block"),
              "the menu offers the solids built before it that nothing has used up: \(choices.joined(separator: ", "))")
        press(mover.solidPickButton { $0.retarget(to: $1) })
        check(click(face("Late", up)) && feature("Moved").target == feature("Post").id && session.referenceRefusal != nil,
              "a solid built after it is refused: \(session.referenceRefusal ?? "")")
        check(click(face("Moved", up)) && feature("Moved").target == feature("Post").id && session.referencePick == nil,
              "a click on its own solid leaves it as it is, and is the one click")
        press(inspector("Moved").solidPickButton { $0.retarget(to: $1) })
        check(click(face("Spare", up)) && feature("Moved").target == feature("Spare").id && session.referencePick == nil,
              "a click on another solid has the move move that one, and ends the picking")
        await settle()
        check(session.state(of: feature("Moved").id)?.error == nil && abs(volume("Moved") - 1200) < 1,
              String(format: "it is built from it: %.0f mm³", volume("Moved")))

        // MARK: What a plane is made from

        press(inspector("Above").datumPickButton)
        let made = click(face("Round", east))
        if case let .datum(above) = feature("Above").kind, case let .face(from)? = above.references.first {
            check(made && above.references.count == 1 && from.names.contains("Block.u_max"),
                  "a click on a face makes the plane from that face instead: \(from.title)")
        } else {
            check(false, "a click on a face makes the plane from that face instead")
        }
        check(session.referencePick != nil, "more can be picked for it")

        // MARK: What a mate holds a thing to

        func lowest(_ name: String) -> Float {
            let part = drawn(name).part
            return session.model.parts.first { $0.id == part }?.mesh.vertices.map(\.position.z).min() ?? .nan
        }
        await settle()
        await settle()
        let sat = lowest("Lid")
        press(inspector("Seat").matePickButton(held: false))
        let onStep = click(face("Step", up))
        if case let .mate(seat) = feature("Seat").kind, case let .face(to) = seat.target.what {
            check(onStep && to.names == ["Step.end"] && session.referencePick == nil,
                  "a click on another face holds the mate's thing to that face instead: \(to.title)")
        } else {
            check(false, "a click on another face holds the mate's thing to that face instead")
        }
        await settle()
        await settle()
        check(session.state(of: feature("Seat").id)?.error == nil && abs(sat - 10) < 0.01 && abs(lowest("Lid") - 16) < 0.01,
              String(format: "and the lid, which sat on the shelf at %.2f, sits on the step at %.2f", sat, lowest("Lid")))
        press(inspector("Seat").matePickButton(held: true))
        check(click(face("Step", up)) && session.referenceRefusal != nil && session.referencePick != nil,
              "what the other end is already is refused for this one: \(session.referenceRefusal ?? "")")
        session.endReferencePick()

        // MARK: Letting go

        session.selection = [feature("Late").id]
        check(session.referencePick == nil, "selecting something else ends the picking")
        press(inspector("Held").loadedPickButton)
        press(inspector("Held").loadedPickButton)
        check(session.referencePick == nil, "and so does the button, pressed again")

        print("Dimensional: scenario \(failures == 0 ? "passed" : "failed with \(failures) wrong")")
        exit(failures == 0 ? 0 : 1)

        /// The canvas with `name` picked in the history: what it made, lit.
        func lightPicture(_ name: String, selecting shown: String) async {
            session.selection = [feature(shown).id]
            var appearance = CanvasScene.Appearance(
                drawStyle: session.viewpoint.drawStyle, selection: session.selectedParts,
                subSelection: session.featureLighting(in: document.contents), hovered: nil, hiddenPart: nil
            )
            appearance.isLight = Self.isLight
            appearance.lines = session.viewpoint.lines
            guard let canvas = try? await CanvasSnapshot.render(
                session.model, viewpoint: session.viewpoint, appearance: appearance, size: size
            ) else { fail("the canvas drew nothing") }
            let path = "\(output)-\(name).png"
            CanvasSnapshot.writePNG(canvas, to: URL(fileURLWithPath: path))
            print("Dimensional: wrote \(path)")
        }

        /// The window as it stands: the canvas with what is lit, and the
        /// feature's inspector beside it with the hint at its top.
        func picture(_ name: String, inspector shown: String, gizmo: Bool = false) async {
            var appearance = CanvasScene.Appearance(drawStyle: session.viewpoint.drawStyle, selectedObjects: session.selectedParts)
            appearance.isLight = Self.isLight
            appearance.lines = session.viewpoint.lines
            for element in session.subSelection {
                appearance.selectedElements[element.objectID, default: []].insert(element.element)
            }
            session.selection = [feature(shown).id]
            let handles = CanvasHandles(
                gizmo: gizmo ? session.placementGizmo(in: document.contents) : nil, held: session.gizmoHold?.handle, hovered: nil, arrow: nil
            )
            let layer = HandleLayer()
            let viewpoint = session.viewpoint
            guard let canvas = try? await CanvasSnapshot.render(
                session.model, viewpoint: viewpoint, appearance: appearance, size: size,
                over: { camera in
                    layer.sync(handles, camera: camera, viewpoint: viewpoint, model: session.model, size: size)
                    return layer.root
                }
            ) else { fail("the canvas drew nothing") }
            let view = HStack(spacing: 0) {
                ZStack(alignment: .top) {
                    Image(decorative: canvas, scale: 1).resizable().frame(width: size.width, height: size.height)
                    if let hold = session.gizmoHold, let gizmo = handles.gizmo {
                        GizmoReadout(gizmo: gizmo, hold: hold, viewpoint: viewpoint, model: session.model)
                    }
                }
                .frame(width: size.width, height: size.height)
                Divider()
                Form {
                    InspectorHint()
                    inspector(shown)
                }
                .formStyle(.grouped)
                .environment(\.inspectorHint, HintSource { window.hintCard })
                .frame(width: 360)
            }
            .environment(\.colorScheme, Self.isLight ? .light : .dark)
            let whole = CGSize(width: size.width + 361, height: size.height)
            let host = NSHostingView(rootView: view.frame(width: whole.width, height: whole.height)
                .background(Color(nsColor: .windowBackgroundColor)))
            host.frame = CGRect(origin: .zero, size: whole)
            let frame = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            frame.contentView = host
            host.layoutSubtreeIfNeeded()
            try? await Task.sleep(for: .milliseconds(500))
            guard let drawn = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { fail("nothing was drawn") }
            host.cacheDisplayLessGlass(in: host.bounds, to: drawn)
            guard let image = drawn.cgImage else { fail("nothing was drawn") }
            let path = "\(output)-\(name).png"
            CanvasSnapshot.writePNG(image, to: URL(fileURLWithPath: path))
            print("Dimensional: wrote \(path)")
        }
    }
}
#endif

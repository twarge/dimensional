// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

#if DEBUG && os(macOS)
import AppKit
import DimensionalCore
import RealityKit
import SwiftUI
import simd

extension SnapshotLauncher {
    /// The handles that need no tool in hand, used the way the canvas uses
    /// them — the same session calls a click, a press and a drag make — on a
    /// plate 60 × 60 × 10 with a boss drawn on its top face: Fillet offered
    /// for the edges round the picked top face; the arrow on the fillet
    /// pulled in a millimeter, which grows its radius and keeps the round
    /// under the arrow, then pulled again and let go with Escape, which
    /// leaves it; and Move/Rotate on the plate's sketch and on the boss's,
    /// which lies on the face, each dragged 5 mm along an arrow of its gizmo,
    /// what is built from them going with them; and Chamfer offered for the
    /// boss's round top, its arrow halfway across the bevel. Says what each
    /// step did, fails on anything that did not, and writes pictures of the
    /// arrows and the gizmo: out-1-fillet.png … out-4-chamfer.png.
    ///
    ///     DIMENSIONAL_SCENARIO=handles DIMENSIONAL_SNAPSHOT=out Dimensional
    @MainActor
    static func handlesScenario(output: String) async {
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
        func settle() async {
            session.rebuild(document.contents, fileName: "Scenario")
            try? await Task.sleep(for: .milliseconds(20))
            while session.isBuilding { try? await Task.sleep(for: .milliseconds(5)) }
        }
        func screen(_ point: SIMD3<Double>) -> CGPoint {
            guard let at = session.viewpoint.project(SIMD3<Float>(point), in: size, model: session.model) else {
                fail("\(point) is off screen")
            }
            return at
        }
        /// The middle of what a feature built.
        func middle(_ id: UUID) -> SIMD3<Double>? {
            session.state(of: id)?.info.map { ($0.min + $0.max) / 2 }
        }
        func number(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(0...2))) }
        var step = 0
        /// The canvas as the window draws it, with the fillet's arrow or the
        /// gizmo on what is selected, and the size beside a held arrow.
        func shot(_ name: String) async {
            step += 1
            var appearance = CanvasScene.Appearance(drawStyle: session.viewpoint.drawStyle, selectedObjects: session.selectedParts)
            appearance.isLight = Self.isLight
            appearance.lines = session.viewpoint.lines
            let arrow = session.blendArrow(in: document.contents)
            let handles = CanvasHandles(
                gizmo: session.placementGizmo(in: document.contents), held: session.gizmoHold?.handle, hovered: nil,
                arrow: arrow.map { CanvasHandles.ToolArrow(center: $0.anchor, axis: $0.axis, isHeld: session.blendHold != nil) }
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
                if session.blendHold != nil, let arrow {
                    let readout = BlendReadout(arrow: arrow, viewpoint: session.viewpoint, model: session.model)
                    let host = NSHostingView(rootView: readout.frame(width: size.width, height: size.height))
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
                let path = "\(output)-\(step)-\(name).png"
                CanvasSnapshot.writePNG(image, to: URL(fileURLWithPath: path))
                print("Dimensional: wrote \(path)")
            } catch {
                fail(error.localizedDescription)
            }
        }

        // The plate.
        var outline = Feature.Sketch()
        let corners = [SIMD2(0.0, 0), SIMD2(60, 0), SIMD2(60, 60), SIMD2(0, 60)]
        for index in 0..<4 { outline.add(.line(from: corners[index], to: corners[(index + 1) % 4])) }
        let sketch = document.contents.add(.sketch(outline), named: "Sketch")
        var extrude = Feature.Extrude(sketch: sketch.id)
        extrude.extent = .length(10)
        let pad = document.contents.add(.extrude(extrude), named: "Pad")
        await settle()
        session.viewpoint.fit(session.model.bounds)
        session.viewpoint.azimuth += 0.25
        guard let plate = session.evaluation.partID(of: pad.id),
              let top = session.model.parts.first(where: { $0.id == plate })?.mesh.vertices
                  .first(where: { $0.normal.z > 0.99 })?.faceID,
              let topName = session.state(of: pad.id)?.topology?.reference(toFace: Int(top))
        else { fail("the plate has no top face") }

        // A boss on the top face, a solid of its own.
        var circle = Feature.Sketch()
        circle.add(.circle(center: SIMD2(0, 0), radius: 5))
        circle.attachment = Feature.Sketch.Attachment(face: topName)
        let bossSketch = document.contents.add(.sketch(circle), named: "Boss Sketch")
        var bossExtrude = Feature.Extrude(sketch: bossSketch.id)
        bossExtrude.extent = .length(5)
        let boss = document.contents.add(.extrude(bossExtrude), named: "Boss")
        await settle()
        check(session.state(of: boss.id)?.error == nil, "the boss built on the top face")

        // MARK: Fillet from a face

        guard let part = session.evaluation.partID(of: pad.id),
              let face = session.model.parts.first(where: { $0.id == part })?.mesh.vertices
                  .first(where: { $0.normal.z > 0.99 })?.faceID
        else { fail("the plate's top face is gone") }
        session.subSelection = [DimensionalSubElement(objectID: part, element: .face(Int(face)))]
        guard let picked = session.blendEdges, let rounding = session.pickedBlend else {
            fail("Fillet is not offered with the top face picked")
        }
        check(picked.target == pad.id && picked.edges.count == 4,
              "Fillet is offered for the edges round the top face: \(picked.edges.count) of them")
        // What is made says the face, as it was picked, not the edges it has now.
        check(rounding.target == pad.id && rounding.faces.count == 1 && rounding.edges.isEmpty,
              "and the fillet made is of the face whole: \(rounding.faces.map(\.title).joined(separator: ", "))")
        // Fillet and Chamfer share a tile, each in its menu.
        let faceRail = DocumentView(document: document, session: session).railItems.flatMap { [$0.id] + $0.menu.map(\.id) }
        check(faceRail.contains("fillet") && faceRail.contains("chamfer"), "the rail has Fillet and Chamfer for the face")
        let fillet = document.contents.add(.fillet(rounding), named: "Fillet")
        session.subSelection = []
        session.selection = [fillet.id]
        await settle()
        check(session.state(of: fillet.id)?.error == nil, "the four edges rounded: \(session.state(of: fillet.id)?.error ?? "built")")
        await shot("fillet")

        // MARK: The fillet's arrow

        guard let arrow = session.blendArrow(in: document.contents) else { fail("no arrow on the selected fillet") }
        check(arrow.axis.z < -0.5, "the arrow points down into the plate: \(arrow.axis)")
        check(session.blendPress(at: screen(arrow.anchor), in: size, contents: document.contents),
              "the arrow is taken hold of")
        let inward = screen(arrow.anchor + arrow.axis)
        session.blendDrag(to: inward, in: size, ended: false)
        // The preview, not the document, which a rebuild would put back.
        try? await Task.sleep(for: .milliseconds(20))
        while session.isBuilding { try? await Task.sleep(for: .milliseconds(5)) }
        await shot("fillet-held")
        session.blendDrag(to: inward, in: size, ended: true)
        await settle()
        func radius() -> Double {
            if case let .fillet(blend) = document.contents.feature(fillet.id)?.kind { blend.size } else { -1 }
        }
        check(abs(radius() - 3.4) < 0.15, "pulled 1 mm in, the radius is \(number(radius())) mm")
        check(session.state(of: fillet.id)?.error == nil, "and it built")
        if let after = session.blendArrow(in: document.contents) {
            let off = simd_distance(after.anchor, arrow.anchor + arrow.axis)
            check(off < 0.3, "the round is still under the arrow: \(number(off)) mm off")
        } else {
            check(false, "the arrow is back on the bigger round")
        }
        guard let again = session.blendArrow(in: document.contents) else { fail("the arrow went") }
        let before = document.contents
        _ = session.blendPress(at: screen(again.anchor), in: size, contents: document.contents)
        session.blendDrag(to: screen(again.anchor + again.axis), in: size, ended: false)
        check(session.cancelBlendDrag(), "Escape lets go of the arrow")
        check(document.contents == before, "and leaves the radius at \(number(radius())) mm")
        await settle()

        // MARK: Move/Rotate on sketches

        /// Drags the gizmo on what is selected 5 mm along its first arrow,
        /// and says how far `built` went the way the arrow points.
        func dragGizmo(_ what: String, moving built: UUID) async {
            guard let gizmo = session.placementGizmo(in: document.contents) else {
                check(false, "Move/Rotate put a gizmo on \(what)")
                return
            }
            let projection = session.viewpoint.screenProjection(in: size, model: session.model)
            let way = gizmo.way(0, projection)
            let grab = SIMD3<Float>(gizmo.origin)
                + way * ((PlacementGizmo.arrowStart + PlacementGizmo.arrowLength / 2) * gizmo.unitsPerPoint(projection))
            let at = screen(SIMD3<Double>(grab))
            guard session.gizmoPress(at: at, in: size, contents: document.contents) else {
                check(false, "the gizmo on \(what) is taken hold of")
                return
            }
            let from = middle(built)
            let to = screen(SIMD3<Double>(grab) + SIMD3<Double>(way) * 5)
            session.gizmoDrag(to: to, in: size, ended: false, snaps: true)
            session.gizmoDrag(to: to, in: size, ended: true, snaps: true)
            await settle()
            guard let from, let now = middle(built) else {
                check(false, "what is built from \(what) is still there: \(session.state(of: built)?.error ?? "")")
                return
            }
            let went = now - from
            check(simd_distance(went, SIMD3<Double>(way) * 5) < 0.6,
                  "dragged 5 mm, what is built from \(what) went \(number(simd_dot(went, SIMD3<Double>(way)))) mm along the arrow")
        }

        session.selection = [sketch.id]
        check(session.placementGizmo(in: document.contents) == nil, "a sketch selected shows no gizmo until asked")
        let sketchRail = DocumentView(document: document, session: session).railItems
        check(sketchRail.contains { $0.id == "move" }, "the rail has Move/Rotate for the sketch")
        check(sketchRail.first { $0.id == "exportSketch" }?.menu.map(\.title) == ["DXF", "SVG"],
              "and Export Sketch, as DXF or SVG")
        session.movingSketch = sketch.id
        await shot("sketch-gizmo")

        // In every style and projection the gizmo stands where the camera
        // draws it, in front of the model. A parallel view in Visualized
        // is the one apart: its eye stands far back, for the sun's
        // shadows, with its near plane out by the model.
        do {
            let was = session.viewpoint
            for style in [Viewpoint.DrawStyle.shaded, .visualized] {
                for projection in [Viewpoint.Projection.perspective, .orthographic] {
                    session.viewpoint.drawStyle = style
                    session.viewpoint.projection = projection
                    var viewpoint = session.viewpoint
                    viewpoint.aspect = Float(size.width / size.height)
                    let camera = Entity()
                    CanvasScene.applyCamera(to: camera, viewpoint: viewpoint, model: session.model)
                    let layer = HandleLayer()
                    layer.sync(
                        CanvasHandles(gizmo: session.placementGizmo(in: document.contents), held: nil, hovered: nil),
                        camera: camera, viewpoint: viewpoint, model: session.model, size: size
                    )
                    let what = "\(style) and \(projection)"
                    guard let stands = layer.gizmoStands else {
                        check(false, "in \(what) the gizmo is shown")
                        continue
                    }
                    let eye = camera.position(relativeTo: nil)
                    let forward = simd_normalize(camera.convert(direction: SIMD3(0, 0, -1), to: nil))
                    let near = camera.components[PerspectiveCameraComponent.self]?.near
                        ?? camera.components[OrthographicCameraComponent.self]?.near ?? 0
                    let far = camera.components[PerspectiveCameraComponent.self]?.far
                        ?? camera.components[OrthographicCameraComponent.self]?.far ?? 0
                    let depth = simd_dot(stands - eye, forward)
                    let model = simd_dot(session.model.bounds.center - eye, forward) - session.model.bounds.radius
                    check(depth > near && depth < far && depth < model,
                          "in \(what) the gizmo stands in what the camera draws, in front of the model: \(number(Double(depth))) between \(number(Double(near))) and \(number(Double(min(far, model))))")
                    await shot("gizmo-\(style)-\(projection)")
                }
            }
            session.viewpoint = was
        }
        await dragGizmo("the plate's sketch", moving: fillet.id)
        if case let .sketch(moved) = document.contents.feature(sketch.id)?.kind {
            check(moved.plane.position != .zero, "the plate's sketch moved on its plane: \(moved.plane.position)")
        }

        session.selection = [bossSketch.id]
        check(session.movingSketch == nil, "selecting something else puts the plate's gizmo away")
        session.movingSketch = bossSketch.id
        await dragGizmo("the boss's sketch, on the face", moving: boss.id)
        if case let .sketch(moved) = document.contents.feature(bossSketch.id)?.kind {
            check(moved.attachment?.face == topName, "the boss's sketch still lies on the top face")
            check(moved.attachment.map { simd_length($0.placement.position) > 4 } ?? false,
                  "moved across the face: \(moved.attachment?.placement.position ?? .zero)")
        }

        // MARK: A chamfer round a circle

        guard let bossPart = session.evaluation.partID(of: boss.id),
              let bossTop = session.model.parts.first(where: { $0.id == bossPart })?.mesh.vertices
                  .first(where: { $0.normal.z > 0.99 })?.faceID
        else { fail("the boss has no top face") }
        session.selection = []
        session.subSelection = [DimensionalSubElement(objectID: bossPart, element: .face(Int(bossTop)))]
        guard let rim = session.blendEdges, let beveling = session.pickedBlend else {
            fail("Chamfer is not offered with the boss's top picked")
        }
        check(rim.target == boss.id && rim.edges.count == 1, "the boss's top has one edge to bevel: \(rim.edges.count)")
        check(beveling.faces.count == 1 && beveling.edges.isEmpty, "and the chamfer made is of that face whole")
        let chamfer = document.contents.add(.chamfer(beveling), named: "Chamfer")
        session.subSelection = []
        session.selection = [chamfer.id]
        await settle()
        check(session.state(of: chamfer.id)?.error == nil, "the boss's rim beveled: \(session.state(of: chamfer.id)?.error ?? "built")")
        if let arrow = session.blendArrow(in: document.contents), let info = session.state(of: boss.id)?.info {
            let axisLine = SIMD2((info.min.x + info.max.x) / 2, (info.min.y + info.max.y) / 2)
            let out = simd_distance(SIMD2(arrow.anchor.x, arrow.anchor.y), axisLine)
            check(out > 4 && out < 5, "the arrow stands on the bevel, \(number(out)) mm out from the boss's axis")
            check(arrow.axis.z < -0.6 && arrow.axis.z > -0.8, "and points in at 45°: \(arrow.axis)")
            await shot("chamfer")
        } else {
            check(false, "an arrow on the chamfer")
        }

        // MARK: Move to Face

        // The boss's sketch, from the plate's top to its side: the plate's
        // flat face that looks along −X.
        guard let sideHit = session.model.parts.lazy.compactMap({ part in
            part.mesh.vertices.first(where: { $0.normal.x < -0.99 }).map { (part.id, Int($0.faceID)) }
        }).first else { fail("the plate has no side looking along −X") }
        let side = DimensionalSubElement(objectID: sideHit.0, element: .face(sideHit.1))
        let plateLow = session.model.parts.first(where: { $0.id == sideHit.0 })?.mesh.vertices
            .map(\.position.x).min() ?? 0
        session.selection = [bossSketch.id]
        session.subSelection = [side]
        let toSide = DocumentView(document: document, session: session).railItems.first { $0.id == "moveToFace" }
        check(toSide?.isEnabled == true, "the rail has Move to Face for the boss's sketch and the side: \(toSide?.help ?? "none")")
        session.attachSketch(bossSketch.id, action: "Move to Face")
        await settle()
        check(session.state(of: boss.id)?.error == nil && session.state(of: chamfer.id)?.error == nil,
              "the boss, and its chamfer, built on the side: \(session.state(of: boss.id)?.error ?? session.state(of: chamfer.id)?.error ?? "built")")
        if let info = session.state(of: boss.id)?.info {
            check(info.min.x < Double(plateLow) - 4.5 && info.max.x < Double(plateLow) + 0.5,
                  "the boss stands out of the side: x from \(number(info.min.x)) to \(number(info.max.x)), the side at \(number(Double(plateLow)))")
        }
        await shot("moved-to-face")

        // The plate's own sketch cannot go on the plate.
        guard let topHit = session.model.parts.first(where: { $0.id == sideHit.0 })?.mesh.vertices
            .first(where: { $0.normal.z > 0.99 })?.faceID else { fail("the plate has no top") }
        session.selection = [sketch.id]
        session.subSelection = [DimensionalSubElement(objectID: sideHit.0, element: .face(Int(topHit)))]
        let onItself = DocumentView(document: document, session: session).railItems.first { $0.id == "moveToFace" }
        check(onItself?.isEnabled == false && onItself?.help?.contains("made from") == true,
              "and not the plate's own sketch on the plate: \(onItself?.help ?? "no item")")
        session.selection = []
        session.subSelection = []

        // MARK: A sketch as DXF and SVG

        // A plate with rounded ends, a hole and a spline, and a center line
        // that is construction and stays out of the files.
        var slot = Feature.Sketch()
        slot.add(.line(from: SIMD2(0, 0), to: SIMD2(40, 0)))
        var right = SketchGeometry(kind: .arc, center: SIMD2(40, 10), radius: 10, startAngle: -.pi / 2, endAngle: .pi / 2)
        right.start = SIMD2(40, 0)
        right.end = SIMD2(40, 20)
        slot.add(right)
        slot.add(.line(from: SIMD2(40, 20), to: SIMD2(0, 20)))
        var left = SketchGeometry(kind: .arc, center: SIMD2(0, 10), radius: 10, startAngle: .pi / 2, endAngle: 3 * .pi / 2)
        left.start = SIMD2(0, 20)
        left.end = SIMD2(0, 0)
        slot.add(left)
        slot.add(.circle(center: SIMD2(0, 10), radius: 4))
        var wave = SketchGeometry(kind: .spline)
        wave.points = [SIMD2(14, 6), SIMD2(20, 14), SIMD2(26, 6), SIMD2(32, 14)]
        slot.add(wave)
        slot.add(.line(from: SIMD2(-10, 10), to: SIMD2(50, 10), construction: true))
        for format in SketchExportFormat.allCases {
            let path = "\(output)-slot.\(format.fileExtension)"
            try? SketchExport.file(slot.geometry, as: format).write(toFile: path, atomically: true, encoding: .utf8)
            print("Dimensional: wrote \(path)")
        }

        // MARK: A body picked whole

        // Option-click on the plate, or its row in the list, picks its
        // whole body: the inspector shows the body, the rail adds no Move,
        // and the gizmo on it moves the body, its sketches with it, by the
        // body's own placement, with nothing added to the history.
        guard let plateBody = document.contents.body(containing: pad.id), plateBody.isShown else { fail("the plate is no body") }
        /// The middle of what a feature's solid is drawn as, in the document.
        func drawnMiddle(_ id: UUID) -> SIMD3<Double>? {
            let ids = Set(session.evaluation.partIDs(of: id))
            var bounds = DimensionalBounds()
            for part in session.model.parts where ids.contains(part.id) && !part.isSketch {
                for vertex in part.mesh.vertices { bounds.expand(to: vertex.position) }
            }
            return bounds.isEmpty ? nil : SIMD3<Double>(bounds.center)
        }
        session.selectBody(containing: pad.id, in: document.contents)
        check(session.selection == [plateBody.tip] && session.bodySelection == [plateBody.tip] && session.subSelection.isEmpty,
              "Option-click picks the plate's whole body")
        // Shift and Command each add to what is picked, or take out what
        // was, on a click as in a lasso; Option alone picks a body, and with
        // either of them adds one.
        let held: [(CanvasModifiers, String)] = [([], "a plain click"), (.shift, "Shift"), (.command, "Command"), (.option, "Option")]
        check(held.allSatisfy { $0.0.extendsSelection == ($0.0 == .shift || $0.0 == .command) },
              "Shift and Command add to the selection, a plain click and Option do not: "
                  + held.filter(\.0.extendsSelection).map(\.1).joined(separator: ", "))
        check(held.allSatisfy { $0.0.picksBody == ($0.0 == .option) },
              "Option picks a body, and a plain click, Shift and Command do not: "
                  + held.filter(\.0.picksBody).map(\.1).joined(separator: ", "))
        let addsBody: [CanvasModifiers] = [[.option, .shift], [.option, .command]]
        check(addsBody.allSatisfy { $0.picksBody && $0.extendsSelection },
              "Option-Shift and Option-Command add a body")
        session.selectBody(containing: pad.id, in: document.contents, adding: true)
        check(session.selection.isEmpty && session.bodySelection.isEmpty, "and again on the same body take it out")
        session.selectBody(containing: pad.id, in: document.contents, adding: true)
        check(session.selection == [plateBody.tip] && session.bodySelection == [plateBody.tip],
              "and once more put it back, whole")
        check(!DocumentView(document: document, session: session).railItems.contains { $0.id == "move" },
              "the rail has no Move to add, the gizmo being up")
        let historyLength = document.contents.features.count
        if let gizmo = session.placementGizmo(in: document.contents), let before = drawnMiddle(plateBody.tip) {
            check(gizmo.body == plateBody.base, "the gizmo stands on the body")
            check(session.blendArrow(in: document.contents) == nil, "and not the arrow of the fillet the body ends in")
            await shot("body-gizmo")
            let projection = session.viewpoint.screenProjection(in: size, model: session.model)
            let way = gizmo.way(0, projection)
            let grab = SIMD3<Float>(gizmo.origin)
                + way * ((PlacementGizmo.arrowStart + PlacementGizmo.arrowLength / 2) * gizmo.unitsPerPoint(projection))
            if session.gizmoPress(at: screen(SIMD3<Double>(grab)), in: size, contents: document.contents) {
                let to = screen(SIMD3<Double>(grab) + SIMD3<Double>(way) * 5)
                session.gizmoDrag(to: to, in: size, ended: false, snaps: true)
                session.gizmoDrag(to: to, in: size, ended: true, snaps: true)
                await settle()
                let went = (drawnMiddle(plateBody.tip) ?? before) - before
                check(simd_distance(went, SIMD3<Double>(way) * 5) < 0.6,
                      "dragged 5 mm, the plate went \(number(simd_dot(went, SIMD3<Double>(way)))) mm along the arrow")
                check(document.contents.feature(plateBody.base)?.bodyPlacement.map { simd_length($0.position) > 4 } == true,
                      "by the body's placement: \(document.contents.feature(plateBody.base)?.bodyPlacement?.position ?? .zero)")
                check(document.contents.features.count == historyLength, "and nothing was added to the history")
            } else {
                check(false, "the gizmo on the body is taken hold of")
            }
        } else {
            check(false, "the body picked whole has a gizmo")
        }

        // MARK: One thing active

        // A part made active is the one thing active; a body made active
        // (a double-click on its row) takes over from it, and what is made
        // next still goes into the body's part; changing a feature of
        // another body makes that body active.
        let holder = document.contents.add(.part(Feature.Part()), named: "Part")
        var square = Feature.Sketch()
        square.plane = Placement(position: SIMD3(120, 0, 0))
        for index in 0..<4 { square.add(.line(from: corners[index] / 3, to: corners[(index + 1) % 4] / 3)) }
        let inPart = document.contents.add(.sketch(square), named: "Sketch")
        var block = Feature.Extrude(sketch: inPart.id)
        block.extent = .length(8)
        let blockPad = document.contents.add(.extrude(block), named: "Block")
        for id in [inPart.id, blockPad.id] {
            if let index = document.contents.features.firstIndex(where: { $0.id == id }) { document.contents.features[index].container = holder.id }
        }
        await settle()
        let contents = document.contents
        guard let blockBody = contents.body(containing: blockPad.id)?.base else { fail("the block is no body") }
        session.makeActive(part: holder.id)
        check(session.chosenPart(in: contents) == holder.id && session.activeBody(in: contents) == nil,
              "a part made active is the only thing active")
        session.makeActive(body: blockBody)
        check(session.chosenPart(in: contents) == nil && session.activeBody(in: contents) == blockBody,
              "a body made active takes over from the part")
        check(session.activePart(in: contents) == holder.id, "and what is made next still goes into its part")
        session.editFeature(pad.id, in: contents)
        check(session.activeBody(in: contents) == plateBody.base && session.chosenPart(in: contents) == nil,
              "changing a feature of the plate makes the plate's body active")
        session.cancelAnyTool()
        session.endFeatureEdit()

        print("Dimensional: \(failures == 0 ? "every check passed" : "\(failures) checks failed")")
        exit(failures == 0 ? 0 : 1)
    }
}
#endif

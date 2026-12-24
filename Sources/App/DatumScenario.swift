// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

#if DEBUG && os(macOS)
import AppKit
import DimensionalCore
import SwiftUI
import simd

extension SnapshotLauncher {
    /// Datum planes, axes and points made as the rail makes them, from what
    /// is picked, on a block with a round boss: an offset plane from a side
    /// face, a plane at an angle about the top's front edge, a plane
    /// through three corners, the boss's axis, the center of its top, and a
    /// midplane the boss is mirrored in. A sketch is begun on the offset
    /// plane and padded; the block made longer carries the plane, the
    /// sketch and the pad with it. Each picture is the canvas with the list
    /// of features and the inspector beside it.
    ///
    ///     DIMENSIONAL_SCENARIO=datums DIMENSIONAL_SNAPSHOT=out Dimensional
    ///         → out-1-datums.png, out-2-corners.png, out-3-sketch.png, out-4-taller.png
    @MainActor
    static func datumScenario(output: String) async {
        var failures = 0
        func check(_ isTrue: Bool, _ what: String) {
            print("Dimensional: \(isTrue ? "ok" : "FAILED"): \(what)")
            if !isTrue { failures += 1 }
        }
        func fail(_ why: String) -> Never {
            print("Dimensional: scenario failed: \(why)")
            exit(1)
        }
        guard var contents = try? DocumentContents(script: """
        Body = body() {
          block = box(length = 40, width = 30, height = 10, position = [20, 15, 5])
          top = sketch(on = block.end) {
            c = circle(center = [28, 15], radius = 5)
          }
          boss = extrude(top, length = 12)
        }
        """) else { fail("the block did not read") }
        let session = DocumentSession()
        session.commit = { _, change in change(&contents) }
        func settle() async {
            session.documentChanged(to: contents)
            session.rebuild(contents, fileName: "Datums")
            try? await Task.sleep(for: .milliseconds(20))
            while session.isBuilding { try? await Task.sleep(for: .milliseconds(5)) }
        }
        func feature(_ name: String) -> Feature? { contents.features.first { $0.name == name || $0.label == name } }
        /// The drawn solid, and the number of its face carrying `name`.
        func face(_ name: String) -> DimensionalSubElement? {
            guard let boss = feature("boss"), let part = session.evaluation.partID(of: boss.id),
                  let topology = session.state(of: boss.id)?.topology,
                  let index = topology.faces.firstIndex(where: { $0.names.contains(name) }) else { return nil }
            return DimensionalSubElement(objectID: part, element: .face(index + 1))
        }
        func edge(_ a: String, _ b: String) -> DimensionalSubElement? {
            guard let boss = feature("boss"), let part = session.evaluation.partID(of: boss.id),
                  let topology = session.state(of: boss.id)?.topology,
                  let mesh = session.model.parts.first(where: { $0.id == part })?.mesh else { return nil }
            // The drawn edge between the two faces: numbered as the mesh
            // numbers its edges, whose faces the topology gives.
            let wanted = Set([a, b])
            for number in 1...max(Int(mesh.edgeIDs.max() ?? 0), 1) {
                guard let reference = topology.edgeReference(number) else { continue }
                if Set([reference.a.name, reference.b.name]) == wanted { return DimensionalSubElement(objectID: part, element: .edge(number)) }
            }
            return nil
        }
        func corner(_ faces: [String]) -> PickedCorner? {
            guard let boss = feature("boss"), let topology = session.state(of: boss.id)?.topology,
                  let index = topology.vertices.firstIndex(where: { vertex in
                      Set(faces).isSubset(of: Set(vertex.faces.flatMap { topology.names(ofFace: $0) }))
                  }),
                  let reference = topology.reference(toVertex: index + 1) else { return nil }
            return PickedCorner(feature: boss.id, corner: reference, at: SIMD3<Float>(topology.vertices[index].at))
        }
        func lastDatum() -> Feature? { contents.features.last { $0.isDatum } }
        func change(_ name: String, _ body: (inout Feature.Datum) -> Void) {
            guard let index = contents.features.firstIndex(where: { $0.name == name }),
                  case var .datum(datum) = contents.features[index].kind else { return }
            body(&datum)
            contents.features[index].kind = .datum(datum)
        }

        await settle()
        guard let block = feature("block"), feature("boss") != nil else { fail("the block was not built") }

        // A side face alone: a plane offset from it.
        session.selection = []; session.subSelection = Set([face("block.u_max")].compactMap { $0 })
        session.addDatum(.plane)
        guard let offset = lastDatum() else { fail("no plane was made from a face") }
        change(offset.name) { $0.offset = 8 }
        await settle()
        check(session.state(of: offset.id)?.datumMethods.first == .offset, "a face alone makes an offset plane")
        check(
            session.state(of: offset.id).flatMap(\.datum).map { abs($0.center.x - 48) < 1e-6 && abs($0.direction.x - 1) < 1e-9 } == true,
            "the plane is 8 out from the side at x = 40"
        )

        // The top's front edge and the top: a plane at an angle about it.
        session.selection = []; session.subSelection = Set([edge("block.v_min", "block.end"), face("block.end")].compactMap { $0 })
        session.addDatum(.plane)
        guard let angled = lastDatum(), angled.id != offset.id else { fail("no plane was made from an edge and a face") }
        change(angled.name) { $0.angle = 30 }
        await settle()
        check(session.state(of: angled.id)?.datumMethods.first == .angle, "an edge and a face make a plane at an angle")

        // Three corners: a plane through them.
        session.selection = []; session.subSelection = []
        session.pickedCorners = [
            corner(["block.v_min", "block.u_min", "block.start"]), corner(["block.u_max", "block.v_max", "block.end"]),
            corner(["block.v_max", "block.u_min", "block.start"]),
        ].compactMap { $0 }
        check(session.pickedCorners.count == 3, "three corners are picked")
        session.addDatum(.plane)
        guard let slant = lastDatum(), slant.id != angled.id else { fail("no plane was made from three corners") }

        // The boss's round side: its axis. The rim of its top: its center.
        session.selection = []; session.subSelection = Set([face("boss.c")].compactMap { $0 })
        session.addDatum(.axis)
        guard let axis = lastDatum(), axis.datum?.kind == .axis else { fail("no axis was made from the boss") }
        session.selection = []; session.subSelection = Set([edge("boss.c", "boss.end")].compactMap { $0 })
        session.addDatum(.point)
        guard let center = lastDatum(), center.datum?.kind == .point else { fail("no point was made from the boss's rim") }

        // The block's ends: a plane midway between them, and the boss
        // mirrored in it.
        session.selection = []; session.subSelection = Set([face("block.u_max"), face("block.u_min")].compactMap { $0 })
        session.addDatum(.plane)
        guard let middle = lastDatum(), middle.id != slant.id else { fail("no midplane was made") }
        session.selection = []
        await settle()
        check(session.state(of: slant.id)?.datumMethods.first == .threePoints, "three corners make a plane through them")
        check(session.state(of: axis.id)?.datumMethods.first == .cylinderAxis, "a round face makes its axis")
        check(
            session.state(of: axis.id).flatMap(\.datum).map { abs($0.center.x - 28) < 1e-6 && abs($0.center.y - 15) < 1e-6 } == true,
            "the axis is at the boss's center"
        )
        check(
            session.state(of: center.id).flatMap(\.datum).map { simd_distance($0.frame.position, SIMD3(28, 15, 22)) < 1e-6 } == true,
            "the point is the center of the boss's top"
        )
        check(session.state(of: middle.id)?.datumMethods.first == .midplane, "two faces make a midplane")
        for datum in [offset, angled, slant, axis, center, middle] {
            check(session.state(of: datum.id)?.error == nil, "\(datum.label) built")
        }

        let size = CGSize(width: 900, height: 640)
        var viewpoint = session.viewpoint
        viewpoint.look(azimuth: -0.65, elevation: 0.5)
        viewpoint.fit(session.model.bounds)
        var shot = 0
        func picture(_ name: String, inspecting: UUID?, corners: Bool = false) async {
            await settle()
            shot += 1
            var appearance = CanvasScene.Appearance()
            appearance.isLight = true
            guard var canvas = try? await CanvasSnapshot.render(session.model, viewpoint: viewpoint, appearance: appearance, size: size) else {
                fail("the canvas was not drawn")
            }
            if corners {
                let host = NSHostingView(rootView: DatumCornerOverlay(session: session, viewpoint: viewpoint)
                    .frame(width: size.width, height: size.height).environment(\.colorScheme, .light))
                host.frame = CGRect(origin: .zero, size: size)
                let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
                window.contentView = host
                host.layoutSubtreeIfNeeded()
                try? await Task.sleep(for: .milliseconds(200))
                if let drawn = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                    host.cacheDisplayLessGlass(in: host.bounds, to: drawn)
                    if let over = drawn.cgImage, let context = CGContext(
                        data: nil, width: canvas.width, height: canvas.height, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                    ) {
                        let whole = CGRect(x: 0, y: 0, width: canvas.width, height: canvas.height)
                        context.draw(canvas, in: whole)
                        context.draw(over, in: whole)
                        canvas = context.makeImage() ?? canvas
                    }
                }
            }
            session.selection = inspecting.map { [$0] } ?? []
            let inspected = contents.feature(inspecting)
            let view = HStack(spacing: 0) {
                FeatureList(contents: contents, session: session, toggleHidden: { _ in }, toggleSuppressed: { _ in }, delete: { _ in })
                    .frame(width: 250)
                Divider()
                Image(decorative: canvas, scale: CGFloat(canvas.width) / size.width)
                    .frame(width: size.width, height: size.height)
                Divider()
                Form {
                    if let inspected {
                        FeatureInspector(
                            feature: inspected, contents: contents, state: session.state(of: inspected.id),
                            session: session, editSketch: { _ in }, update: { _, _ in }
                        )
                    }
                }
                .formStyle(.grouped)
                .frame(width: 320)
            }
            .frame(width: size.width + 572, height: size.height)
            .background(Color(nsColor: .windowBackgroundColor))
            .environment(\.colorScheme, .light)
            let host = NSHostingView(rootView: view)
            host.appearance = NSAppearance(named: .aqua)
            host.frame = CGRect(origin: .zero, size: CGSize(width: size.width + 572, height: size.height))
            let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            try? await Task.sleep(for: .milliseconds(400))
            guard let drawn = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { fail("nothing was drawn") }
            host.cacheDisplayLessGlass(in: host.bounds, to: drawn)
            guard let image = drawn.cgImage else { fail("nothing was drawn") }
            let path = "\(output)-\(shot)-\(name).png"
            CanvasSnapshot.writePNG(image, to: URL(fileURLWithPath: path))
            print("Dimensional: wrote \(path)")
        }

        // The mirror in the midplane.
        contents.add(.mirror({ var m = Feature.Mirror(target: feature("boss")!.id); m.planeDatum = middle.id; return m }()), named: "Mirror")
        await settle()
        if let mirror = feature("Mirror"), let info = session.state(of: mirror.id)?.info {
            check(abs(info.min.x - 0) < 1e-6 && abs(info.max.x - 40) < 1e-6, "the block mirrored in its midplane fills the same length")
        } else {
            check(false, "the mirror built")
        }
        await picture("datums", inspecting: angled.id)

        // Picking corners for a plane, two picked so far.
        session.datumTool = .plane
        session.pickedCorners = Array([
            corner(["block.v_min", "block.u_min", "block.end"]), corner(["block.v_min", "block.u_max", "block.end"]),
        ].compactMap { $0 })
        await picture("corners", inspecting: slant.id, corners: true)
        session.cancelDatum()

        // A sketch on the offset plane, as Sketch with it selected starts
        // one, and a pad from it.
        session.selection = [offset.id]
        session.subSelection = []
        session.startSketch()
        guard let editing = session.editing, let sketchIndex = contents.features.firstIndex(where: { $0.id == editing.featureID }),
              case var .sketch(sketch) = contents.features[sketchIndex].kind else { fail("no sketch was begun on the plane") }
        check(sketch.datum?.datum == offset.id, "the sketch is on the plane")
        session.finishSketch()
        let corners: [SIMD2<Double>] = [SIMD2(-4, 2), SIMD2(4, 2), SIMD2(4, 8), SIMD2(-4, 8)]
        for index in 0..<4 { sketch.add(.line(from: corners[index], to: corners[(index + 1) % 4])) }
        contents.features[sketchIndex].kind = .sketch(sketch)
        guard let pad = contents.sweep(editing.featureID, as: .pad) else { fail("the sketch did not pad") }
        await settle()
        let padded = session.state(of: pad.id)?.info
        check(padded.map { abs($0.min.x - 48) < 1e-6 } == true, "the pad starts on the plane, 8 out from the side")
        await picture("sketch", inspecting: offset.id)

        // The block made longer from the end it starts at, which stays where
        // it is: the plane, the sketch on it and the pad go with the side.
        guard let blockIndex = contents.features.firstIndex(where: { $0.id == block.id }), case var .box(box) = block.kind else {
            fail("no block")
        }
        let corner = box.corner
        box.length = 50
        box.corner = corner
        contents.features[blockIndex].kind = .box(box)
        await settle()
        check(session.state(of: pad.id)?.info.map { abs($0.min.x - 58) < 1e-6 } == true, "the pad follows the side out to x = 58")
        // The pad is a solid of its own, so the plane it stands on is no
        // part of the block's body: it is written after the body, and is
        // off the side as the body ends up. The plane the body is
        // mirrored in is made from the body and the body from it, and is
        // in its braces. Outside them the side is named through the body,
        // and inside by the block alone.
        let lines = contents.script.split(separator: "\n")
        let written = lines.first { $0.contains("datumPlane([Body.block.u_max], offset = 8") } ?? ""
        check(written.hasPrefix("Plane = datumPlane([Body.block.u_max], offset = 8)"),
              "the plane is written as an offset of the side, outside the body: \(written)")
        check(lines.contains { $0.hasPrefix("  ") && $0.contains("= datumPlane([block.u_max, block.u_min])") },
              "the plane the body is mirrored in is written in the body's braces")
        await picture("taller", inspecting: pad.id)

        print("Dimensional: script:\n" + contents.script)
        print("Dimensional: \(failures == 0 ? "all checks passed" : "\(failures) checks FAILED")")
        exit(failures == 0 ? 0 : 1)
    }
}
#endif

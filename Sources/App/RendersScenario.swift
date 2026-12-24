// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

#if DEBUG && os(macOS)
import AppKit
import DimensionalCore
import SwiftUI

extension SnapshotLauncher {
    /// Where things are, after renders became things the document keeps:
    /// Section View with the other ways of looking, on the right rail, and
    /// not Render; the model's Add with the solids and a file and no more;
    /// a render added as a frame on the view the canvas has, which goes on
    /// turning under it; the frame's camera worked out from the canvas's
    /// and back; its picture made when the view stops and dropped when it
    /// moves; the lock, the shapes and the pixels; the way back to the
    /// view the model had; a study begun from the sidebar's +. With
    /// pictures of the window as it stands at each: out-1-model.png,
    /// out-2-sidebar.png, out-3-frame.png (the frame on the model, the
    /// picture not yet up), out-4-render.png (the picture in the frame),
    /// and the ray-traced picture itself, out-5-traced.png.
    ///
    ///     DIMENSIONAL_SCENARIO=renders DIMENSIONAL_SNAPSHOT=out Dimensional
    @MainActor
    static func rendersScenario(output: String) async {
        let document = DimensionalDocument()
        let session = DocumentSession()
        session.commit = { _, change in change(&document.contents) }
        let canvasSize = CGSize(width: 1100, height: 760)
        let inspectorWidth: CGFloat = 300
        session.viewpoint.aspect = Float(canvasSize.width / canvasSize.height)
        // As the canvas tells it, in a window.
        session.renderCanvas = canvasSize
        session.renderClearance = 0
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
        var window: DocumentView { DocumentView(document: document, session: session) }
        var renders: [ExportRender] { document.contents.exports.renders }
        func ids(_ items: [RailItem]) -> [String] { items.map(\.id) }

        // A plate with a block and a ball on it.
        var outline = Feature.Sketch()
        let corners = [SIMD2(0.0, 0), SIMD2(80, 0), SIMD2(80, 60), SIMD2(0, 60)]
        for index in 0..<4 { outline.add(.line(from: corners[index], to: corners[(index + 1) % 4])) }
        let sketch = document.contents.add(.sketch(outline), named: "Sketch")
        var extrude = Feature.Extrude(sketch: sketch.id)
        extrude.extent = .length(8)
        let pad = document.contents.add(.extrude(extrude), named: "Plate")
        var box = Feature.Box()
        box.corner = Placement(position: SIMD3(10, 10, 8))
        let block = document.contents.add(.box(box), named: "Block")
        var sphere = Feature.Sphere()
        sphere.placement = Placement(position: SIMD3(55, 30, 18))
        let ball = document.contents.add(.sphere(sphere), named: "Ball")
        for (id, material) in [(pad.id, PartMaterial.aluminum), (block.id, .brass), (ball.id, .glass)] {
            if let index = document.contents.features.firstIndex(where: { $0.id == id }) {
                document.contents.features[index].material = material
            }
        }
        await settle()
        guard session.model.parts.count == 3 else { fail("the model has \(session.model.parts.count) solids, not 3") }
        session.viewpoint.azimuth = 0.7
        session.viewpoint.elevation = 0.45

        /// A view in a window ordered in, far off the screen and never in
        /// front: a view's tasks, which make a render's picture, run only
        /// in a window that is.
        func stage(_ over: some View, width: CGFloat) -> (host: NSView, holder: NSWindow) {
            let size = CGSize(width: width, height: canvasSize.height)
            let host = NSHostingView(rootView: over
                .environment(\.colorScheme, isLight ? .light : .dark)
                .frame(width: size.width, height: size.height))
            host.frame = CGRect(origin: .zero, size: size)
            let holder = NSWindow(
                contentRect: CGRect(origin: CGPoint(x: -6000, y: -6000), size: size), styleMask: [.borderless],
                backing: .buffered, defer: false
            )
            holder.isOpaque = false
            holder.backgroundColor = .clear
            holder.contentView = host
            holder.orderFrontRegardless()
            host.layoutSubtreeIfNeeded()
            return (host, holder)
        }
        /// A picture of a staged view, over the canvas as it would be
        /// under it, or over the window's ground where there is none.
        func capture(_ name: String, _ host: NSView, canvas: CGImage?) {
            let size = host.bounds.size
            let scale: CGFloat = canvas.map { CGFloat($0.width) / canvasSize.width } ?? 2
            guard let drawn = host.bitmapImageRepForCachingDisplay(in: host.bounds),
                  let context = CGContext(
                      data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8,
                      bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  )
            else { fail("the window could not be drawn") }
            host.cacheDisplayLessGlass(in: host.bounds, to: drawn)
            context.setFillColor(isLight ? .white : CGColor(gray: 0.12, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: context.width, height: context.height))
            // The canvas is at the window's left, its foot at the foot.
            if let canvas { context.draw(canvas, in: CGRect(x: 0, y: 0, width: canvas.width, height: canvas.height)) }
            if let over = drawn.cgImage {
                context.draw(over, in: CGRect(x: 0, y: 0, width: context.width, height: context.height))
            }
            guard let image = context.makeImage() else { fail("the picture could not be made") }
            let path = "\(output)-\(name).png"
            CanvasSnapshot.writePNG(image, to: URL(fileURLWithPath: path))
            print("Dimensional: wrote \(path)")
        }
        /// The window as it stands: the canvas, what floats over it, and
        /// the inspector beside it.
        func shot(_ name: String, canvas: CGImage?, _ over: some View, width: CGFloat, wait: Int = 400) async {
            let (host, holder) = stage(over, width: width)
            defer { holder.orderOut(nil) }
            try? await Task.sleep(for: .milliseconds(wait))
            capture(name, host, canvas: canvas)
        }
        /// The model as the canvas has it now, drawn as the canvas draws.
        func canvasPicture() async -> CGImage? {
            var appearance = CanvasScene.Appearance()
            appearance.isLight = isLight
            appearance.drawStyle = session.viewpoint.drawStyle
            return try? await CanvasSnapshot.render(
                session.model, viewpoint: session.viewpoint, appearance: appearance,
                size: CGSize(width: canvasSize.width * 2, height: canvasSize.height * 2)
            )
        }
        func wait(_ milliseconds: Int) async { try? await Task.sleep(for: .milliseconds(milliseconds)) }
        /// Waits for something to come true, a few seconds at most.
        func until(_ seconds: Double = 6, _ isTrue: () -> Bool) async -> Bool {
            let end = Date().addingTimeInterval(seconds)
            while !isTrue(), Date() < end { try? await Task.sleep(for: .milliseconds(25)) }
            return isTrue()
        }
        /// The rails, as lists of what is on them: the window's own are
        /// glass, which a picture made off screen leaves out.
        func rails() -> some View {
            func rail(_ items: [RailItem]) -> some View {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(items) { item in
                        Label(item.subtitle.map { "\(item.title) · \($0)" } ?? item.title, symbol: item.symbol)
                            .font(.system(size: 12, weight: item.isOn ? .semibold : .regular))
                            .foregroundStyle(item.isEnabled ? Color.primary : Color.secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(RoundedRectangle(cornerRadius: 6).fill(item.isOn ? Color.accentColor.opacity(0.35) : Color.gray.opacity(0.18)))
                    }
                }
                .padding(12)
            }
            return ZStack {
                rail(window.railItems + window.railFooter)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                rail(window.viewItems)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
            }
        }
        func inspector() -> some View {
            InspectorView(
                contents: document.contents, session: session, update: { _, _ in },
                changeRender: { id, action, change in window.changeRender(id, action, change) }
            )
            .frame(width: inspectorWidth, height: canvasSize.height)
            .background(Color(nsColor: .windowBackgroundColor))
        }

        // MARK: The rails

        // Section View and the Ruler are ways of looking: on the right,
        // with Home and Display, and Drag Parts and Snap after them.
        // Render is not a tile any more.
        check(window.workbench == .idle, "nothing is in hand")
        let right = ids(window.viewItems)
        check(right == ["home", "display", "section", "ruler", "parts.drag", "parts.snap"],
              "the right rail is Home, Display, Section View, the Ruler, Drag Parts and Snap: \(right)")
        check(window.allCommands.contains { $0.id == "inspector" }, "the inspector is no tile there, and is still found by name")
        let left = window.railItems + window.railFooter
        check(!ids(left).contains("section"), "Section View is not on the left rail")
        check(!ids(left).contains("ruler"), "the Ruler is not on the left rail")
        check(!window.allCommands.contains { $0.id == "render" }, "Render is not a tile")
        check(window.allCommands.filter { $0.id == "section" }.count == 1, "Section View is found by name once")

        // Add is the solids and a file: what is made from the model is the
        // sidebar's to add.
        let add = left.first { $0.id == "add" }?.menu.map(\.id) ?? []
        check(
            add == ["add.box", "add.cylinder", "add.sphere", "add.cone", "add.torus", "add.wedge", "add.ellipsoid",
                    "add.tetrahedron", "add.octahedron", "add.dodecahedron", "add.icosahedron",
                    "add.fastener", "add.lens", "add.cylinderLens", "import"],
            "Add offers the solids and a file: \(add)"
        )

        // With something selected it is still on the right.
        session.selection = [block.id]
        check(window.workbench == .selection && ids(window.viewItems).contains("section"),
              "with a solid selected Section View is still on the right")
        check(!ids(window.railItems + window.railFooter).contains("section"), "and not on the left")
        check(ids(window.viewItems).contains("ruler") && !ids(window.railItems + window.railFooter).contains("ruler"),
              "and so is the Ruler")
        session.selection = []

        // Turned on from there, its controls stand at the foot of that rail.
        window.viewItems.first { $0.id == "section" }?.action()
        // The cut comes in from outside the model: there at once, where it
        // cuts nothing, and at the middle when it has slid in.
        check(session.section != nil && session.sectionGoal != nil, "the tile starts a cut sliding in")
        check(window.viewItems.first { $0.id == "section" }?.isOn == true, "and says it is on from the start")
        _ = await until { session.sectionGoal == nil }
        while session.isBuilding { try? await Task.sleep(for: .milliseconds(5)) }
        check(session.section != nil, "the tile cuts the model open")
        do {
            let cut = session.section ?? SectionPlane()
            let axis = cut.axis.index, range = session.sectionRange(cut.axis)
            check(abs(cut.position - Double(session.model.bounds.center[axis])) < 1e-6
                || abs(cut.position - (range.lowerBound + range.upperBound) / 2) < 1,
                  "through its middle: \(cut.position)")
            // Square to the axis the camera looks most nearly along, the
            // cut face turned to it.
            let toEye = SIMD3<Double>((session.viewGoal ?? session.viewpoint).direction)
            check(cut == SectionPlane(facing: toEye, through: SIMD3<Double>(session.model.bounds.center)),
                  "facing the camera: square to \(cut.axis.title), flipped \(cut.isFlipped)")
            check((cut.normal * toEye).sum() > 0.5, "its cut face turned to the eye: \(cut.normal) for \(toEye)")
            // From the home view that is Y, flipped.
            var home = Viewpoint()
            home.apply(.dimetric)
            let front = SectionPlane(facing: SIMD3<Double>(home.direction), through: .zero)
            check(front.squareAxis == .y && front.isFlipped, "and from the Dimetric view, square to Y and flipped")
        }
        check(window.viewItems.first { $0.id == "section" }?.isOn == true, "and says it is on")
        do {
            let canvas = await canvasPicture()
            await shot("1-model", canvas: canvas, HStack(spacing: 0) {
                rails()
                    .overlay(alignment: .bottomTrailing) {
                        // As `modelCanvas` places it.
                        if let section = session.section {
                            SectionBar(
                                section: .constant(section), range: session.sectionRange, onClose: {}
                            )
                            .padding(.trailing, 64)
                            .padding(.bottom, 8)
                        }
                    }
                    .frame(width: canvasSize.width, height: canvasSize.height)
                inspector()
            }, width: canvasSize.width + inspectorWidth)
        }
        window.viewItems.first { $0.id == "section" }?.action()
        check(window.viewItems.first { $0.id == "section" }?.isOn == false, "pressed again the tile says it is off at once")
        check(session.section != nil, "while the cut slides out")
        _ = await until { session.sectionGoal == nil }
        while session.isBuilding { try? await Task.sleep(for: .milliseconds(5)) }
        check(session.section == nil, "the tile closes the section again")

        // MARK: The frame's camera

        // What is in a frame on the canvas is what the frame's own camera
        // sees: every point of the model lands in the frame's picture
        // where it lands on the canvas, so the picture can be faded in
        // over the model with nothing moving. For both projections, a
        // frame wider than tall and one taller, and a canvas on its side.
        do {
            let model = session.model
            let bounds = model.bounds
            var points = [bounds.center]
            for x in [bounds.min.x, bounds.max.x] {
                for y in [bounds.min.y, bounds.max.y] {
                    for z in [bounds.min.z, bounds.max.z] { points.append(SIMD3(x, y, z)) }
                }
            }
            var worst: CGFloat = 0
            var roundTrip = true
            for projection in Viewpoint.Projection.allCases {
                for canvas in [canvasSize, CGSize(width: 620, height: 900)] {
                    for (fraction, aspect) in [(0.7, 1.5), (0.5, 0.75), (0.31, 2.0)] as [(CGFloat, CGFloat)] {
                        var view = session.viewpoint
                        view.projection = projection
                        view.aspect = Float(canvas.width / canvas.height)
                        view.zoom = 0.8
                        view.target = bounds.center + SIMD3(3, -2, 1)
                        let framed = view.framed(fraction: Float(fraction), aspect: Float(aspect), in: model)
                        let rect = RenderFrame.rect(fraction: fraction, aspect: aspect, in: canvas)
                        for point in points {
                            guard let on = view.project(point, in: canvas, model: model),
                                  let inFrame = framed.project(point, in: rect.size, model: model) else { continue }
                            worst = max(worst, hypot(on.x - rect.minX - inFrame.x, on.y - rect.minY - inFrame.y))
                        }
                        let back = framed.unframed(fraction: Float(fraction), aspect: view.aspect, in: model)
                        if !back.isSameCamera(as: view, in: model) || abs(back.zoom - view.zoom) > 1e-3 { roundTrip = false }
                    }
                }
            }
            check(worst < 0.05, "what is in the frame is what the frame's camera sees, to \(String(format: "%.4f", worst)) of a point")
            check(roundTrip, "and the canvas's view is had back from the frame's")

            // Dragging the frame: held to its shape from any handle, and
            // free to change it; never past the room there is.
            let start: (fraction: CGFloat, aspect: CGFloat) = (0.5, 1.5)
            let middle = CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2)
            let corner = RenderFrame.dragged(
                .bottomTrailing, to: CGPoint(x: middle.x + 360, y: middle.y + 240), from: start, isFree: false,
                in: canvasSize, clearance: 0
            )
            check(abs(corner.aspect - 1.5) < 1e-9 && abs(corner.fraction * canvasSize.height - 480) < 0.01,
                  "a corner dragged out grows a held frame in its shape: \(Int(corner.fraction * canvasSize.height)) points tall")
            let side = RenderFrame.dragged(
                .leading, to: CGPoint(x: middle.x - 150, y: middle.y + 90), from: start, isFree: false,
                in: canvasSize, clearance: 0
            )
            check(abs(side.aspect - 1.5) < 1e-9 && abs(side.fraction * canvasSize.height - 200) < 0.01,
                  "a side dragged in shrinks it in its shape")
            let free = RenderFrame.dragged(
                .trailing, to: CGPoint(x: middle.x + 190, y: middle.y), from: start, isFree: true,
                in: canvasSize, clearance: 0
            )
            check(abs(free.fraction - 0.5) < 1e-9 && abs(free.aspect - 1) < 1e-9, "a free frame's side changes its shape and not its height")
            let far = RenderFrame.dragged(
                .topLeading, to: CGPoint(x: -4000, y: -4000), from: start, isFree: false, in: canvasSize, clearance: 0
            )
            let room = RenderFrame.room(in: canvasSize, clearance: 0)
            check(far.fraction * canvasSize.height <= room.height + 0.01 && far.fraction * canvasSize.height * 1.5 <= room.width + 0.01,
                  "and a frame is never dragged past the room for it")
        }

        // The shapes, and the pixels that keep them.
        do {
            var sized = ExportRender(name: "Sized", azimuth: 0, elevation: 0)
            check(sized.ratio == .sixteenNine, "1920 × 1080 is 16:9")
            sized.hold(to: .threeTwo)
            check(sized.width == 1920 && sized.height == 1280 && sized.ratio == .threeTwo, "held to 3:2 it is 1920 × 1280")
            sized.resize(across: 1000)
            check(sized.width == 1000 && sized.height == 667 && sized.ratio == .threeTwo,
                  "1000 across is 667 down, still 3:2: \(sized.width) × \(sized.height)")
            sized.resize(down: 1200)
            check(sized.width == 1800 && sized.height == 1200, "1200 down is 1800 across: \(sized.width) × \(sized.height)")
            (sized.width, sized.height) = (sized.height, sized.width)
            check(sized.isUpright && sized.ratio == .threeTwo, "on its side it is 3:2 still, upright")
            sized.resize(across: 800)
            check(sized.width == 800 && sized.height == 1200, "and 800 across is 1200 down: \(sized.width) × \(sized.height)")
            sized.resize(across: 20000)
            check(sized.height == 8192 && sized.width == 5461, "neither side goes past what a picture can be: \(sized.width) × \(sized.height)")
            sized.reshape(to: 1.9)
            check(sized.ratio == nil && sized.height == Int((8192 / 1.9).rounded()), "a shape that is no ratio has none: \(sized.width) × \(sized.height)")
        }

        // MARK: A render

        // The frame, the model under it and the inspector beside it, in a
        // window, following the document as the app's own window does.
        struct Stage: View {
            var document: DimensionalDocument
            var session: DocumentSession
            var window: () -> DocumentView

            var body: some View {
                ZStack {
                    if let render = document.contents.render(session.openRender) {
                        RenderFrameView(render: render, session: session) { action, change in
                            window().changeRender(render.id, action, change)
                        }
                    }
                }
            }
        }
        let before = session.viewpoint
        let (stageHost, stageWindow) = stage(HStack(spacing: 0) {
            Stage(document: document, session: session, window: { window })
                .overlay { Watching { rails() } }
                .frame(width: canvasSize.width, height: canvasSize.height)
            Watching { inspector() }
        }, width: canvasSize.width + inspectorWidth)

        // Added as a frame on the view the canvas has: nothing moves.
        let opened = Date()
        window.newRender()
        guard let first = renders.first else { fail("no render was added") }
        check(renders.count == 1 && first.name == "Render", "+ Render adds a render: \(renders.map(\.name))")
        check(first.isRayTraced && first.look == .rayTraced, "ray traced")
        check(first.width == 1920 && first.height == 1280 && first.ratio == .threeTwo, "3:2, 1920 × 1280: \(first.summary)")
        check(session.openRender == first.id && window.workbench == .render, "and it is open")
        check(ids(window.railItems) == ["done", "name", "render.lock", "render.save"],
              "its rail is Done, its name, the lock and Save Picture: \(ids(window.railItems))")
        check(window.viewItems.isEmpty, "and nothing on the right: \(ids(window.viewItems))")
        let fit = RenderFrame.fit(aspect: first.aspect, in: canvasSize, clearance: 0)
        check(first.fieldOfView < 45 && abs(first.azimuth - 0.7) < 1e-5 && abs(first.elevation - 0.45) < 1e-5,
              "it looks from where the canvas looks, through a longer lens: \(String(format: "%.1f", first.fieldOfView))°")
        check(await until { session.renderFraction != nil }, "its frame is laid on the canvas")
        await wait(900)
        check(abs((session.renderFraction ?? 0) - fit) < 1e-3,
              "in the room there is: \(Int((session.renderFraction ?? 0) * canvasSize.height)) points tall of \(Int(canvasSize.height))")
        check(session.viewpoint.isSameCamera(as: before, in: session.model) && session.viewpoint.fieldOfView == 45,
              "and the canvas's view is as it was")
        check(renders.first == first, "the render is as it was made: opening it changed nothing")
        check(session.viewpoint.drawStyle == .visualized, "the model under the frame is drawn in the studio the picture is of")
        capture("3-frame", stageHost, canvas: await canvasPicture())

        // Left alone, its picture is made and put up in the frame.
        let pictured = await until(30) { session.renderPictures[first.id]?.key == first.key }
        check(pictured, "left alone, its picture is made, \(Int(Date().timeIntervalSince(opened) * 1000)) ms after it was added")
        if let shown = session.renderPictures[first.id] {
            let across = Int((session.renderFraction ?? 0) * canvasSize.height * first.aspect * 2)
            check(abs(shown.image.width - across) <= 8, "as big as its frame is on the screen: \(shown.image.width) pixels across for \(across)")
        }
        await wait(700)
        capture("4-render", stageHost, canvas: await canvasPicture())

        // It is the document's: written with it and read back.
        let saved = DocumentPackage(document.contents)
        check(saved.files[DocumentPackage.exportsFile] != nil, "the render is kept in the package")
        // The text keeps no id for a render: one read back is the same but for that.
        let read = (try? DocumentPackage(files: saved.files).contents().exports.renders) ?? []
        let asWritten = read.count == renders.count && zip(read, renders).allSatisfy { read, written in
            var read = read
            read.id = written.id
            return read == written
        }
        check(asWritten, "and read back as it was")

        // The view turned under the frame: the picture is dropped, and
        // when the view stops the render is of where it stopped.
        session.renderPictures[first.id] = nil
        session.viewpoint.azimuth = 1.3
        session.viewpoint.zoom *= 0.8
        await wait(120)
        check(renders.first?.azimuth == first.azimuth, "while the view moves the render waits")
        check(await until { abs((renders.first?.azimuth ?? 0) - 1.3) < 1e-5 }, "the view turned, the render looks from where it stopped")
        if let turned = renders.first, let fraction = session.renderFraction {
            let seen = session.viewpoint.framed(fraction: Float(fraction), aspect: Float(turned.aspect), in: session.model)
            check(seen.isSameCamera(as: RenderPicture.viewpoint(of: turned), in: session.model), "through the frame, exactly")
            check(await until(30) { session.renderPictures[first.id]?.key == turned.key }, "and its picture is made again")
        }

        // Locked, nothing turns it: not the view cube, and what does turn
        // the canvas is put back.
        window.railItems.first { $0.id == "render.lock" }?.action()
        check(renders.first?.isLocked == true, "the lock locks it")
        check(await until { session.holdsView }, "and the view is held")
        check(window.railItems.first { $0.id == "render.lock" }?.isOn == true, "the rail says so")
        let locked = renders.first
        let held = session.viewpoint
        session.turnView(to: .top)
        session.fitAll()
        await wait(200)
        check(session.viewpoint == held, "a standard view and a fit leave a locked view alone")
        session.viewpoint.azimuth += 0.5
        check(await until { session.viewpoint.isSameCamera(as: held, in: session.model) }, "a view turned all the same goes back")
        check(renders.first == locked, "and the render has not changed")
        window.railItems.first { $0.id == "render.lock" }?.action()
        check(renders.first?.isLocked == false, "unlocked again")
        check(await until { !session.holdsView }, "the view is let go")

        // Its shape and its size, as the controls under the frame and the
        // inspector's change them.
        func sizing() -> RenderSizing {
            guard let render = document.contents.render(first.id) else { fail("the render is gone") }
            return RenderSizing(render: render, session: session) { action, change in window.changeRender(first.id, action, change) }
        }
        let wide = session.viewpoint
        let longSide = (session.renderFraction ?? 0) * canvasSize.height * first.aspect
        sizing().ratio.wrappedValue = .sixteenNine
        check(renders.first?.summary == "1920 × 1080 · Ray Traced", "held to 16:9: \(renders.first?.summary ?? "")")
        if let now = renders.first, let fraction = session.renderFraction {
            check(abs(fraction * canvasSize.height * now.aspect - longSide) < 0.5, "its frame keeps its longer side")
            let seen = session.viewpoint.framed(fraction: Float(fraction), aspect: Float(now.aspect), in: session.model)
            check(seen.isSameCamera(as: RenderPicture.viewpoint(of: now), in: session.model), "and the render is of the frame still")
        }
        await wait(700)
        check(session.viewpoint.isSameCamera(as: wide, in: session.model), "the canvas has not moved for it")
        sizing().isUpright.wrappedValue = true
        check(renders.first?.width == 1080 && renders.first?.height == 1920, "turned on its side: \(renders.first?.summary ?? "")")
        if let now = renders.first, let fraction = session.renderFraction {
            check(fraction <= RenderFrame.fit(aspect: now.aspect, in: canvasSize, clearance: 0) + 1e-6, "its frame fits the room upright")
            let seen = session.viewpoint.framed(fraction: Float(fraction), aspect: Float(now.aspect), in: session.model)
            check(seen.isSameCamera(as: RenderPicture.viewpoint(of: now), in: session.model), "and the render is of it")
        }
        sizing().isUpright.wrappedValue = false
        sizing().across.wrappedValue = 1280
        check(renders.first?.width == 1280 && renders.first?.height == 720, "1280 across is 720 down: \(renders.first?.summary ?? "")")
        sizing().down.wrappedValue = 900
        check(renders.first?.width == 1600 && renders.first?.height == 900, "900 down is 1600 across: \(renders.first?.summary ?? "")")
        sizing().ratio.wrappedValue = nil
        check(renders.first?.isFreeform == true && renders.first?.ratio == nil && renders.first?.width == 1600, "freed, it keeps its size")
        sizing().ratio.wrappedValue = .threeTwo
        check(renders.first?.isFreeform == false && renders.first?.height == 1067, "and held again: \(renders.first?.summary ?? "")")
        window.changeRender(first.id, "Change Render Style") { $0.look = .drawn(.shaded) }
        check(renders.first?.isRayTraced == false && renders.first?.style == "shaded", "its style is changed: \(renders.first?.summary ?? "")")
        check(await until { session.viewpoint.drawStyle == .shaded }, "and the model under the frame is drawn that way")
        if let drawn = renders.first {
            check(await until(20) { session.renderPictures[first.id]?.key == drawn.key }, "a drawn render's picture is made too")
        }

        // Its projection, changed in the inspector: the canvas goes to it.
        window.changeRender(first.id, "Change Render Projection") { $0.projection = "orthographic" }
        check(await until { session.viewpoint.projection == .orthographic }, "made parallel in the inspector, the canvas is turned to it")
        await wait(1200)
        check(renders.first?.projection == "orthographic", "and stays so")
        window.changeRender(first.id, "Change Render Projection") { $0.projection = "perspective" }
        check(await until { session.viewpoint.projection == .perspective }, "and back")
        await wait(1200)
        window.changeRender(first.id, "Change Render Style") { $0.look = .rayTraced }

        // Done goes back to the model, looked at and drawn as it was.
        check(window.stepBack() && session.openRender == nil && window.workbench == .idle, "Escape goes back to the model")
        check(session.viewpoint.drawStyle == before.drawStyle, "drawn as it was, at once")
        check(await until { session.viewpoint.isSameCamera(as: before, in: session.model) && session.viewpoint.fieldOfView == 45 },
              "and looked at as it was before the render, after a moment")
        check(session.renderFraction == nil && !session.holdsView, "with no frame on it")

        // Opened again, the canvas is turned to it, and it is as it was left.
        let asLeft = renders.first
        window.openRender(first.id)
        check(await until { session.renderFraction != nil }, "opened again, its frame is laid")
        // The canvas glides there, for as long as the pace in Settings
        // makes a glide: waited out, and not for a time that may be less.
        _ = await until { session.viewGoal == nil }
        await wait(100)
        if let asLeft, let fraction = session.renderFraction {
            let seen = session.viewpoint.framed(fraction: Float(fraction), aspect: Float(asLeft.aspect), in: session.model)
            check(seen.isSameCamera(as: RenderPicture.viewpoint(of: asLeft), in: session.model), "the canvas is turned to its view")
            check(session.viewpoint.fieldOfView == 45, "at the canvas's own lens, as it was framed")
            check(renders.first == asLeft, "and opening it changed nothing of it")
        }

        // Put away while its picture is being made and opened again, the
        // picture goes on from where it was; finished, it is not made again.
        if let traced = renders.first, traced.isRayTraced, LiveRayTracer.isAvailable {
            func picture() -> RenderShown? { session.renderPictures[first.id].flatMap { $0.isOf(traced, session.model) ? $0 : nil } }
            /// Keeps the main thread from everything else.
            func holdUp(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }
            func comeBack() async {
                session.openRender = nil
                _ = await until { session.viewGoal == nil }
                await wait(300)
                window.openRender(first.id)
                // Held up on the way, longer than a view is still for
                // before it is taken for a render's.
                _ = await until { session.viewGoal != nil }
                await wait(60)
                holdUp(0.6)
                _ = await until { session.viewGoal == nil && session.renderFraction != nil }
                await wait(100)
            }
            let settled = RenderPicture.settled
            RenderPicture.settled = 192
            defer { RenderPicture.settled = settled }
            check(await until(60) { picture() != nil }, "its picture is made")
            if let begun = session.renderTracing?.tracer, picture()?.isFinished == false {
                await comeBack()
                let passes = picture()?.passes ?? 0
                await wait(600)
                check(session.renderTracing?.tracer === begun || picture()?.isFinished == true,
                      "put away and opened again, its picture goes on from \(passes) passes, and is not begun again")
                check((picture()?.passes ?? 0) >= passes, "and is never a coarser one")
            }
            check(renders.first == traced, "a glide held up on its way leaves the render as it was")
            check(await until(180) { picture()?.isFinished == true }, "its picture is finished")
            let finished = picture()?.image
            await comeBack()
            await wait(1500)
            check(finished != nil && picture()?.image === finished && session.renderTracing == nil,
                  "finished, and opened again, it is the picture it was, and nothing is made")
            // For this process alone, as an argument would set it: nothing
            // is written to the person's settings.
            let given = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
            func light(_ lighting: CanvasLighting?) {
                var arguments = given
                if let lighting { arguments[CanvasLighting.preference] = lighting.rawValue }
                UserDefaults.standard.removeVolatileDomain(forName: UserDefaults.argumentDomain)
                UserDefaults.standard.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
            }
            light(CanvasLighting.current == .sunset ? .studio : .sunset)
            check(picture() == nil, "under other lighting it is not the picture any more")
            light(nil)
            check(picture() != nil, "and under its own it is")

            // From a drawing the canvas is at the render's view at once,
            // and back to a drawing it is the model's at once.
            window.modelCommands.newDrawing?()
            check(session.openRender == nil && session.viewGoal == nil && session.viewpoint.isSameCamera(as: before, in: session.model),
                  "a drawing opened, the model behind it is looked at as it was, with no glide")
            await wait(400)
            var glided = false
            window.openRender(first.id)
            for _ in 0 ..< 60 {
                if session.viewGoal != nil { glided = true }
                await wait(10)
            }
            let fraction = session.renderFraction ?? 0
            check(!glided && session.viewpoint.framed(fraction: Float(fraction), aspect: Float(traced.aspect), in: session.model)
                .isSameCamera(as: RenderPicture.viewpoint(of: traced), in: session.model),
                "from a drawing, the canvas is at the render's view with no glide")
            check(picture()?.image === finished, "and its picture is the one it had")
            document.contents.drawings.removeAll()
        }

        // One made before there were frames looks through the canvas's
        // own lens: the canvas sees wider, to show its frame.
        var old = ExportRender(name: "Old", viewpoint: before, isLight: isLight, size: canvasSize)
        old.id = UUID()
        window.edit("Add Render") { $0.exports.renders.append(old) }
        window.openRender(old.id)
        check(await until { session.openRender == old.id && session.renderFraction != nil }, "a render from before there were frames opens")
        await wait(1200)
        if let fraction = session.renderFraction {
            check(session.viewpoint.fieldOfView > 46, "the canvas sees wider to show it: \(String(format: "%.1f", session.viewpoint.fieldOfView))°")
            let seen = session.viewpoint.framed(fraction: Float(fraction), aspect: Float(old.aspect), in: session.model)
            check(seen.isSameCamera(as: RenderPicture.viewpoint(of: old), in: session.model), "and its frame shows what it showed")
            check(document.contents.render(old.id) == old, "it is not changed by being opened")
        }
        session.openRender = nil
        check(await until { session.viewpoint.isSameCamera(as: before, in: session.model) && session.viewpoint.fieldOfView == 45 },
              "and the model is looked at as it was, through its own lens")
        window.deleteRender(old.id)

        // A render is of the model whole: one opened on a model cut open
        // shows no cut under its frame, and the cut is there again when
        // the render is put away.
        do {
            func caps() -> Int { session.model.parts.filter(\.isSectionCap).count }
            let cut = SectionPlane(axis: .x, position: Double(session.model.bounds.center.x))
            session.section = cut
            check(await until { session.isBuiltCut && !session.isBuilding } && caps() > 0, "cut open, the model is drawn cut")
            check(session.isSectioned && window.viewCommands.toggleSection != nil, "and Section View says so")
            window.openRender(first.id)
            check(session.shownSection == nil, "a render opened, there is no cut to draw")
            check(await until { !session.isBuiltCut && !session.isBuilding } && caps() == 0, "and the model under its frame is whole")
            check(session.section == cut, "the cut is kept for the model")
            check(!session.isSectioned && window.viewCommands.toggleSection == nil, "Section View is off, and is not turned on there")
            session.toggleSection()
            check(session.section == cut && session.sectionGoal == nil, "nor does its key move the cut")
            session.openRender = nil
            check(session.shownSection == cut && session.isSectioned, "put away, the cut is the model's again")
            check(await until { session.isBuiltCut && !session.isBuilding } && caps() > 0, "and the model is drawn cut where it was")
            session.section = nil
            check(await until { !session.isBuiltCut && !session.isBuilding }, "the cut closed, the model is whole")
            _ = await until { session.viewGoal == nil }
        }

        // One thing is up at a time.
        window.openRender(first.id)
        window.modelCommands.newDrawing?()
        if let sheet = document.contents.drawings.first {
            check(session.openDrawing == sheet.id && session.openRender == nil, "a drawing added and opened puts the render away")
            window.openRender(first.id)
            check(session.openDrawing == nil && session.openRender == first.id, "and a render opened puts the drawing away")
        }

        // A copy, under a name of its own; and taken out again.
        window.duplicateRender(first.id)
        check(renders.map(\.name) == ["Render", "Render 2"], "a copy has a name of its own: \(renders.map(\.name))")
        check(session.openRender == renders.last?.id, "and is the one open")
        if let copy = renders.last {
            window.changeRender(copy.id, "Change Render Style") { $0.look = .drawn(.visualized) }
            window.changeRender(copy.id, "Rename Render") { $0.name = "Top" }
            window.changeRender(copy.id, "Change Render View") { $0.elevation = 1.2 }
        }
        window.newRender()
        check(renders.map(\.name) == ["Render", "Top", "Render 2"], "the next is named past those there are: \(renders.map(\.name))")
        if let last = renders.last { window.deleteRender(last.id) }
        check(renders.count == 2 && session.openRender == nil, "a render deleted is gone, and the model is back")
        stageWindow.orderOut(nil)

        // The pictures themselves, whole: drawn, and ray traced where this Mac can.
        if let render = renders.first {
            do {
                let drawn = try await RenderPicture.drawn(render, of: session.model, scale: 0.5)
                let half = RenderPicture.size(of: render, scale: 0.5)
                check(drawn.width == half.width && drawn.height == half.height,
                      "a render is drawn at its size: \(drawn.width) × \(drawn.height) at half")
            } catch {
                check(false, "a render is drawn: \(error.localizedDescription)")
            }
            do {
                let start = Date()
                var steps = 0
                let made = try await RenderPicture.traced(render, of: session.model, scale: 0.5, passes: 256) { _, _ in steps += 1 }
                let half = RenderPicture.size(of: render, scale: 0.5)
                check(made.width == half.width && made.height == half.height && steps > 1,
                      "and ray traced, sharpening as it goes: \(steps) pictures, 256 passes in \(Int(Date().timeIntervalSince(start) * 1000)) ms")
                let path = "\(output)-5-traced.png"
                CanvasSnapshot.writePNG(made, to: URL(fileURLWithPath: path))
                print("Dimensional: wrote \(path)")
            } catch {
                print("Dimensional: this Mac does not ray trace (\(error)); the render is drawn instead")
                let fallen = try? await RenderPicture.finished(render, of: session.model)
                check(fallen != nil, "a ray-traced render is drawn where there is nothing to ray trace with")
            }
        }

        // MARK: The sidebar

        // The small pictures, as the window makes them a moment after a
        // change, of the rows that show them.
        await settle()
        for render in renders { session.exporter.show(Exporter.previewKey(render)) }
        session.exporter.refreshPreviews(of: session)
        for _ in 0..<400 {
            try? await Task.sleep(for: .milliseconds(50))
            if !session.exporter.isPreviewing, renders.allSatisfy({ session.exporter.previews[Exporter.previewKey($0)] != nil }) { break }
        }
        check(renders.allSatisfy { session.exporter.previews[Exporter.previewKey($0)] != nil }, "each render has its small picture")

        // A drawing's is made from the solids the window built, only while
        // a row shows it, and again only when what it draws has changed,
        // the old one standing until the new one comes.
        let plate = document.contents.body(containing: pad.id)?.tip ?? pad.id
        let sheet = document.contents.addDrawing(of: [plate], extents: SIMD3(80, 60, 8))
        let sheetKey = Exporter.previewKey(drawing: sheet.id)
        await settle()
        session.exporter.refreshPreviews(of: session)
        await wait(1500)
        check(session.exporter.previews[sheetKey] == nil, "a drawing's small picture is not made while no row shows it")
        session.exporter.show(sheetKey)
        session.exporter.refreshPreviews(of: session)
        var started = Date()
        let sheetMade = await until { session.exporter.previews[sheetKey] != nil }
        let firstSheet = session.exporter.previews[sheetKey]
        check(sheetMade, "and is made once one does, \(Int(Date().timeIntervalSince(started) * 1000)) ms after it is asked for")
        // Renamed, a render draws nothing new on the sheet.
        let named = document.contents.exports.renders[0].name
        document.contents.exports.renders[0].name = "Renamed"
        await settle()
        session.exporter.refreshPreviews(of: session)
        await wait(1200)
        _ = await until { !session.exporter.isPreviewing }
        check(session.exporter.previews[sheetKey] === firstSheet, "a change the drawing does not show leaves its picture as it was")
        // The plate made thicker is drawn again.
        func thick(_ millimeters: Double) {
            guard let index = document.contents.features.firstIndex(where: { $0.id == pad.id }) else { return }
            extrude.extent = .length(millimeters)
            document.contents.features[index].kind = .extrude(extrude)
        }
        thick(12)
        await settle()
        session.exporter.refreshPreviews(of: session)
        started = Date()
        var gap = false
        while Date().timeIntervalSince(started) < 10, session.exporter.previews[sheetKey] === firstSheet {
            await wait(10)
            if session.exporter.previews[sheetKey] == nil { gap = true }
        }
        check(session.exporter.previews[sheetKey] !== firstSheet && !gap,
              "a change it shows draws it again, \(Int(Date().timeIntervalSince(started) * 1000)) ms after, its old picture up until then")
        session.exporter.hide(sheetKey)
        thick(8)
        document.contents.exports.renders[0].name = named
        document.contents.drawings.removeAll { $0.id == sheet.id }
        await settle()

        // A document kept with a study open is built in the study's
        // colors; a render of it is of the model without them, as a
        // render opened in the window shuts the study.
        if let heated = try? DocumentContents(script: thermalExample) {
            var headless = Headless(contents: heated, name: "Thermal")
            func marked(_ model: DimensionalModel) -> Bool {
                model.parts.contains { !$0.warmth.isEmpty || $0.isStudyGlyph || $0.isThermalSlice || $0.isUnpicked }
            }
            let studied = await headless.built().model
            let rendered = await headless.renderedModel()
            check(heated.openStudy != nil && marked(studied), "a document kept with its study open is built in its colors")
            check(!rendered.parts.isEmpty && !marked(rendered), "and a render of it is of the model without them")
            let made = try? await headless.image(ExportRender(name: "Heated", azimuth: 0.6, elevation: 0.4), scale: 0.2)
            check(made != nil, "and is drawn")
        } else {
            check(false, "the thermal example reads")
        }

        // A study, begun from the +.
        window.addStudy(.heat)
        check(document.contents.features.contains { if case .thermal = $0.kind { true } else { false } }, "+ Thermal Study begins one")
        window.addStudy(.stress)
        check(document.contents.features.contains { if case .structural(.study) = $0.kind { true } else { false } },
              "+ Stress Study begins one")
        window.addStudy(.light)
        check(
            document.contents.features.contains { if case .source = $0.kind { true } else { false } }
                && document.contents.features.contains { if case .detector = $0.kind { true } else { false } },
            "+ Optical Study adds a light source and a detector"
        )
        let detectors = document.contents.features.count { if case .detector = $0.kind { true } else { false } }
        window.addStudy(.light)
        check(document.contents.features.count { if case .detector = $0.kind { true } else { false } } == detectors,
              "and a second only another source")
        await settle()
        session.selection = []
        session.activeSection = nil

        if let render = renders.first {
            window.openRender(render.id)
            let list = FeatureList(
                contents: document.contents, session: session,
                toggleHidden: { _ in }, toggleSuppressed: { _ in }, delete: { _ in }
            )
            await shot("2-sidebar", canvas: nil, VStack(spacing: 0) {
                // The + is the sidebar's toolbar's, in the window; set here
                // over the list as it stands there.
                HStack {
                    Spacer()
                    SidebarAddMenu(newDrawing: {}, newBOM: {}, newRender: {}, addStudy: { _ in })
                        .menuStyle(.borderlessButton)
                        .labelStyle(.iconOnly)
                        .fixedSize()
                }
                .padding(.horizontal, 12)
                .frame(height: 38)
                list
            }
            .background(Color(nsColor: .windowBackgroundColor)), width: 280)
        }

        print("Dimensional: \(failures == 0 ? "every check passed" : "\(failures) checks failed")")
        exit(failures == 0 ? 0 : 1)
    }
}
#endif

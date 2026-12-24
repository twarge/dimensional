// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

#if DEBUG && os(macOS)
import AppKit
import DimensionalCore
import SwiftUI
import simd

extension SnapshotLauncher {
    /// Records the camera as it moves, the way the window moves it — the
    /// same session calls — and writes what it saw: the view coming round
    /// to face a new sketch on a block's top, squared to it again after an orbit, six
    /// times nearer, then the view cube turning
    /// the view from Top to Right (through the pole) and from Isometric to
    /// Front. Every step the camera takes is kept with when it was taken,
    /// and afterwards a few of them, evenly spread in time, are drawn —
    /// the canvas and the sketch's grid over it — in a strip. Beside each
    /// strip goes a table of the steps: how long each was, the grid's
    /// spacing, the projection, and where a corner of the block and a
    /// point of the grid were on screen, so that a jump shows as a number.
    ///
    ///     DIMENSIONAL_SCENARIO=glide DIMENSIONAL_SNAPSHOT=out Dimensional
    ///         → out-sketch.png, out-sketch.txt, out-toptoright.png, …
    @MainActor
    static func glideScenario(output: String) async {
        func fail(_ why: String) -> Never {
            print("Dimensional: scenario failed: \(why)")
            exit(1)
        }
        var contents = DocumentContents()
        var box = Feature.Box()
        box.length = 60
        box.width = 40
        box.height = 30
        box.corner = .identity
        _ = contents.add(.box(box), named: "Block")
        let session = DocumentSession()
        session.commit = { _, change in change(&contents) }
        let size = CGSize(width: 480, height: 320)
        session.viewpoint.aspect = Float(size.width / size.height)
        func settle() async {
            session.rebuild(contents, fileName: "Scenario")
            while session.isBuilding { try? await Task.sleep(for: .milliseconds(5)) }
        }
        await settle()

        struct Tick {
            var time: Double
            var viewpoint: Viewpoint
        }
        /// Starts a move and keeps every view it passes through.
        func record(for seconds: Double, _ start: () -> Void) async -> [Tick] {
            var ticks = [Tick(time: 0, viewpoint: session.viewpoint)]
            let began = ContinuousClock.now
            func now() -> Double {
                let elapsed = ContinuousClock.now - began
                return Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) * 1e-18
            }
            start()
            var last = session.viewpoint
            while now() < seconds {
                if session.viewpoint != last {
                    last = session.viewpoint
                    ticks.append(Tick(time: now(), viewpoint: last))
                }
                try? await Task.sleep(for: .microseconds(500))
            }
            return ticks
        }

        func frame(_ viewpoint: Viewpoint, plane: SketchPlane?) async -> CGImage? {
            var appearance = CanvasScene.Appearance(drawStyle: viewpoint.drawStyle, selectedObjects: [])
            appearance.isLight = Self.isLight
            appearance.lines = viewpoint.lines
            guard let canvas = try? await CanvasSnapshot.render(
                session.model, viewpoint: viewpoint, appearance: appearance, size: size
            ) else { return nil }
            guard let plane else { return canvas }
            let overlay = SketchGridOverlay(plane: plane, viewpoint: viewpoint, model: session.model)
                .frame(width: size.width, height: size.height)
                .environment(\.colorScheme, Self.isLight ? .light : .dark)
            let renderer = ImageRenderer(content: overlay)
            renderer.scale = CGFloat(canvas.width) / size.width
            renderer.isOpaque = false
            guard let grid = renderer.cgImage,
                  let context = CGContext(
                      data: nil, width: canvas.width, height: canvas.height, bitsPerComponent: 8, bytesPerRow: 0,
                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  )
            else { return canvas }
            let whole = CGRect(x: 0, y: 0, width: canvas.width, height: canvas.height)
            context.draw(canvas, in: whole)
            context.draw(grid, in: whole)
            return context.makeImage()
        }

        /// The strip of frames and the table of steps.
        func write(_ name: String, _ ticks: [Tick], plane: SketchPlane?, duration: Double) async {
            let corner = session.model.bounds.max
            let gridPoint = plane.map { $0.origin + $0.xAxis * 10 + $0.yAxis * 10 }
            var table = "# \(name): \(ticks.count) views over \(String(format: "%.0f", (ticks.last?.time ?? 0) * 1000)) ms\n"
            table += "# ms\tgap\tstep\tproj\tcorner x,y\tmoved\tgrid x,y\tmoved\n"
            var lastCorner: SIMD2<Float>?, lastGrid: SIMD2<Float>?
            var gaps: [Double] = [], cornerMoves: [Float] = [], gridMoves: [Float] = []
            var steps: [Float] = []
            for (index, tick) in ticks.enumerated() {
                var viewpoint = tick.viewpoint
                viewpoint.aspect = Float(size.width / size.height)
                let projection = viewpoint.screenProjection(in: size, model: session.model)
                let levels = PlaneGrid.levels(forSpan: viewpoint.visibleHalfHeight(in: session.model))
                let step = levels[0].step
                steps.append(step)
                let mix = levels.map { String(format: "%g×%.2f", $0.step, $0.weight) }.joined(separator: "+")
                let gap = index == 0 ? 0 : (tick.time - ticks[index - 1].time) * 1000
                if index > 0 { gaps.append(gap) }
                let c = projection.project(corner) ?? .zero
                let g = gridPoint.flatMap { projection.project($0) } ?? .zero
                let cm = lastCorner.map { simd_distance($0, c) } ?? 0
                let gm = lastGrid.map { simd_distance($0, g) } ?? 0
                if index > 0 { cornerMoves.append(cm); gridMoves.append(gm) }
                lastCorner = c
                lastGrid = g
                table += String(
                    format: "%.1f\t%.1f\t%@\t%@ %.2f°\t%.1f,%.1f\t%.2f\t%.1f,%.1f\t%.2f\n",
                    tick.time * 1000, gap, mix, viewpoint.projection == .orthographic ? "ortho" : "persp", viewpoint.fieldOfView,
                    c.x, c.y, cm, g.x, g.y, gm
                )
            }
            let mean = gaps.isEmpty ? 0 : gaps.reduce(0, +) / Double(gaps.count)
            let changes = zip(steps, steps.dropFirst()).filter { $0 != $1 }.count
            // The biggest jump between one step and the next against the
            // steps either side: an even move is near 1, a pop far over.
            func jerk(_ moves: [Float]) -> Float {
                guard moves.count > 2 else { return 0 }
                var worst: Float = 0
                for index in moves.indices {
                    let around = [index - 1, index + 1].filter { moves.indices.contains($0) }.map { moves[$0] }
                    let typical = max(around.max() ?? 0, 0.5)
                    worst = max(worst, moves[index] / typical)
                }
                return worst
            }
            let summary = String(
                format: "%@: %d views, gaps mean %.1f ms, max %.1f ms; grid step changed %d times; worst jump corner %.1fx, grid %.1fx; final move corner %.2f px",
                name, ticks.count, mean, gaps.max() ?? 0, changes, jerk(cornerMoves), jerk(gridMoves), cornerMoves.last ?? 0
            )
            table = "# " + summary + "\n" + table
            try? table.write(toFile: "\(output)-\(name).txt", atomically: true, encoding: .utf8)
            print("Dimensional: \(summary)")

            // Eight frames, evenly spread through the move, the last at rest.
            let count = 8
            var images: [CGImage] = []
            for index in 0..<count {
                let at = duration * Double(index) / Double(count - 1)
                let tick = index == count - 1 ? ticks.last! : ticks.min { abs($0.time - at) < abs($1.time - at) }!
                if let image = await frame(tick.viewpoint, plane: plane) { images.append(image) }
            }
            guard let first = images.first else { fail("no frames for \(name)") }
            let columns = 4, rows = (images.count + columns - 1) / columns, gutter = 4
            let width = columns * first.width + (columns - 1) * gutter
            let height = rows * first.height + (rows - 1) * gutter
            guard let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return }
            context.setFillColor(CGColor(gray: 0.5, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            for (index, image) in images.enumerated() {
                let column = index % columns, row = index / columns
                let x = column * (first.width + gutter)
                let y = height - (row + 1) * first.height - row * gutter
                context.draw(image, in: CGRect(x: x, y: y, width: first.width, height: first.height))
            }
            if let strip = context.makeImage() {
                CanvasSnapshot.writePNG(strip, to: URL(fileURLWithPath: "\(output)-\(name).png"))
                print("Dimensional: wrote \(output)-\(name).png")
            }
        }

        // A new sketch on the block's top, from the isometric view it opens in.
        guard let part = session.model.parts.first,
              let top = part.mesh.vertices.first(where: { $0.normal.z > 0.99 })?.faceID
        else { fail("the block has no top face") }
        session.subSelection = [DimensionalSubElement(objectID: part.id, element: .face(Int(top)))]
        guard let placement = session.pickedPlane else { fail("the top face gave no plane") }
        let entry = await record(for: DocumentSession.sketchGlideDuration + 0.25) { session.newSketch(on: placement, host: session.pickedHost) }
        guard let plane = session.editing?.plane else { fail("no sketch opened") }
        await write("sketch", entry, plane: plane, duration: entry.last?.time ?? 0.5)

        // Orbited off the sketch, then squared to it again.
        var drag = OrbitDrag()
        session.viewpoint.orbit(&drag, to: CGSize(width: 60, height: 45))
        let square = await record(for: DocumentSession.turnDuration + 0.25) { session.squareToSketch() }
        await write("square", square, plane: plane, duration: square.last?.time ?? 0.4)

        // Six times nearer, through two or three of the grid's steps: at
        // each, finer lines come in between the ones there, which stay.
        var nearer = session.viewpoint
        nearer.zoom /= 6
        let zoom = await record(for: DocumentSession.sketchGlideDuration + 0.25) { session.glide(to: nearer) }
        await write("zoom", zoom, plane: plane, duration: zoom.last?.time ?? 0.5)

        session.exitSketch()
        await settle()
        session.subSelection = []
        session.viewpoint.fit(session.model.bounds)
        session.viewpoint.projection = .perspective
        session.viewpoint.apply(.top)
        let pole = await record(for: DocumentSession.turnDuration + 0.25) { session.turnView(to: .right) }
        await write("toptoright", pole, plane: nil, duration: pole.last?.time ?? 0.4)

        session.viewpoint.apply(.isometric)
        let front = await record(for: DocumentSession.turnDuration + 0.25) { session.turnView(to: .front) }
        await write("isotofront", front, plane: nil, duration: front.last?.time ?? 0.4)
        exit(0)
    }
}
#endif

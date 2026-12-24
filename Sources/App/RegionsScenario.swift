// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

#if DEBUG && os(macOS)
import AppKit
import DimensionalCore
import SwiftUI
import simd

extension SnapshotLauncher {
    /// Picks regions of a sketch and extrudes them, the way the window does
    /// it — the same session calls the canvas makes as the pointer moves and
    /// clicks. The sketch is a plate 60 by 40 with two circles crossing in
    /// it: four regions, the plate round them, two crescents and the lens
    /// between. The sketch selected, the lens is hovered and clicked, a
    /// crescent shift-clicked to it, and the two pulled 15 up; the other
    /// crescent is shift-clicked on while the arrow is in hand. Done, the
    /// sketch is still there, and its plate is pulled 5 up on its own.
    /// Checks the volumes, and writes the window's canvas, rails and all, at
    /// each step.
    ///
    ///     DIMENSIONAL_SCENARIO=regions DIMENSIONAL_SNAPSHOT=out Dimensional
    ///         → out-1-hover.png, out-2-picked.png, out-3-pulling.png, …
    @MainActor
    static func regionsScenario(output: String) async {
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
        var sketch = Feature.Sketch()
        let corners: [SIMD2<Double>] = [SIMD2(0, 0), SIMD2(60, 0), SIMD2(60, 40), SIMD2(0, 40)]
        for index in corners.indices { sketch.add(.line(from: corners[index], to: corners[(index + 1) % 4])) }
        sketch.add(.circle(center: SIMD2(24, 20), radius: 12))
        sketch.add(.circle(center: SIMD2(36, 20), radius: 12))
        let drawn = document.contents.add(.sketch(sketch), named: "Plate")

        let session = DocumentSession()
        session.commit = { _, change in change(&document.contents) }
        let size = CGSize(width: 1200, height: 800)
        session.viewpoint.aspect = Float(size.width / size.height)
        session.viewpoint.azimuth = 0.5
        session.viewpoint.elevation = 0.75

        func settle() async {
            if session.tool == nil { session.rebuild(document.contents, fileName: "Regions") }
            try? await Task.sleep(for: .milliseconds(20))
            while session.isBuilding { try? await Task.sleep(for: .milliseconds(5)) }
        }
        var step = 0
        func shot(_ name: String) async {
            await settle()
            step += 1
            let viewpoint = session.viewpoint
            var appearance = CanvasScene.Appearance(
                drawStyle: session.viewpoint.drawStyle, selectedObjects: session.selectedParts
            )
            appearance.isLight = Self.isLight
            appearance.lines = session.viewpoint.lines
            do {
                let canvas = try await CanvasSnapshot.render(
                    session.model, viewpoint: viewpoint, appearance: appearance, size: size
                )
                // The regions and the extrusion's panel, drawn as the window
                // draws them over the canvas.
                let regionsOver = session.regionDisplay()
                let over = ZStack(alignment: .bottomLeading) {
                    if let (id, sketch, plane, chosen) = regionsOver {
                        RegionOverlay(
                            regions: session.regions(of: id, sketch), plane: plane, chosen: chosen,
                            hovered: session.hoveredRegion, outlinesAll: session.tool != nil,
                            viewpoint: viewpoint, model: session.model
                        )
                    }
                    if let tool = session.tool {
                        ExtrudePanel(tool: tool, failure: session.toolFailure) { _ in }
                            .padding(16)
                    }
                }
                .frame(width: size.width, height: size.height)
                .environment(\.colorScheme, Self.isLight ? .light : .dark)
                let renderer = ImageRenderer(content: over)
                renderer.scale = CGFloat(canvas.width) / size.width
                var image = canvas
                if let drawn = renderer.cgImage,
                   let context = CGContext(
                       data: nil, width: canvas.width, height: canvas.height, bitsPerComponent: 8, bytesPerRow: 0,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                   ) {
                    let whole = CGRect(x: 0, y: 0, width: canvas.width, height: canvas.height)
                    context.draw(canvas, in: whole)
                    context.draw(drawn, in: whole)
                    image = context.makeImage() ?? canvas
                }
                let path = "\(output)-\(step)-\(name).png"
                CanvasSnapshot.writePNG(image, to: URL(fileURLWithPath: path))
                print("Dimensional: wrote \(path)")
            } catch {
                fail(error.localizedDescription)
            }
        }
        /// Where a point of the sketch is on screen.
        func onScreen(_ point: SIMD2<Double>) -> CGPoint {
            guard let at = session.viewpoint.project(SIMD3<Float>(Float(point.x), Float(point.y), 0), in: size, model: session.model) else {
                fail("(\(point.x), \(point.y)) is off screen")
            }
            return at
        }
        func volume(of id: UUID) -> Double { session.state(of: id)?.info?.volume ?? -1 }

        // The areas the volumes are checked against, from the curves.
        let r = 12.0, d = 12.0
        let lens = 2 * r * r * acos(d / (2 * r)) - d / 2 * (4 * r * r - d * d).squareRoot()
        let circle = Double.pi * r * r
        let crescent = circle - lens
        let plate = 60 * 40 - (2 * circle - lens)

        await settle()
        session.fitAll()
        session.selection = [drawn.id]
        await settle()
        let regions = SketchRegions(sketch)
        check(regions.regions.count == 4, "the plate, two crescents and the lens: \(regions.regions.map(\.id.description))")

        // Hovered: the lens lights up.
        let lensPoint = onScreen(SIMD2(30, 20))
        session.regionHover(at: lensPoint, in: size)
        check(session.hoveredRegion?.description == "[e4, e5]", "the lens is under the pointer (\(session.hoveredRegion?.description ?? "none"))")
        await shot("hover")

        // Clicked, and a crescent shift-clicked to it.
        check(session.regionClick(at: lensPoint, in: size, extending: false), "a click on the lens takes it")
        let leftPoint = onScreen(SIMD2(16, 20))
        check(session.regionClick(at: leftPoint, in: size, extending: true), "a shift-click on the left crescent adds it")
        session.regionHover(at: leftPoint, in: size)
        check(session.chosenRegions.count == 2, "two regions are picked")
        check(session.selection == [drawn.id], "and the sketch is still the one selected")
        await shot("picked")

        // Extruded: the two, which are the left circle.
        session.beginExtrude(in: document.contents)
        guard session.tool != nil else { fail("Extrude did not start") }
        check(session.tool?.regions.count == 2, "the extrusion takes the regions picked")
        session.updateTool { $0.distance = 15 }
        await settle()
        let pad = session.tool!.feature.id
        check(session.toolFailure == nil, "it builds (\(session.toolFailure ?? ""))")
        check(abs(volume(of: pad) - circle * 15) < 0.05, String(format: "it is the left circle, 15 high: %.3f", volume(of: pad)))
        session.regionHover(at: onScreen(SIMD2(44, 20)), in: size)
        await shot("pulling")

        // The right crescent, shift-clicked on with the arrow in hand.
        check(session.regionClick(at: onScreen(SIMD2(44, 20)), in: size, extending: true), "a shift-click adds the right crescent")
        await settle()
        check(
            abs(volume(of: pad) - (circle + crescent) * 15) < 0.05,
            String(format: "now both circles, 15 high: %.3f", volume(of: pad))
        )
        await shot("more")

        session.finishTool()
        await settle()
        guard case let .extrude(made)? = document.contents.feature(pad)?.kind else { fail("the extrusion was not made") }
        check(made.regions.count == 3, "the extrusion keeps its three regions")
        check(document.contents.script.contains("regions = [["), "and they are written in the document")
        check(session.state(of: drawn.id)?.isConsumed == false, "the sketch is left for its other regions")
        await shot("done")

        // The plate alone, pulled 5 up from the same sketch.
        session.selection = [drawn.id]
        session.regionHover(at: onScreen(SIMD2(5, 5)), in: size)
        check(session.regionClick(at: onScreen(SIMD2(5, 5)), in: size, extending: false), "a click on the plate takes it")
        session.beginExtrude(in: document.contents)
        guard let second = session.tool?.feature.id else { fail("the second extrude did not start") }
        session.updateTool { $0.distance = 5 }
        await settle()
        check(abs(volume(of: second) - plate * 5) < 0.05, String(format: "the plate round them, 5 high: %.3f", volume(of: second)))
        await shot("plate")
        session.finishTool()
        await settle()
        check(document.contents.features.count == 3, "two extrusions of one sketch")
        await shot("both")

        print("Dimensional: \(failures == 0 ? "all checks passed" : "\(failures) check(s) failed")")
        exit(failures == 0 ? 0 : 1)
    }
}
#endif

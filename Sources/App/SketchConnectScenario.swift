// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

#if DEBUG && os(macOS)
import AppKit
import DimensionalCore
import SwiftUI
import simd

extension SnapshotLauncher {
    /// Drags what is in a sketch the way the canvas does — the same press
    /// and drag calls — and checks that what is dragged is caught by what it
    /// comes near and joined to it when let go: a line's end brought to
    /// another line's start, held there a little further out than it was
    /// caught from; an end dragged with nothing caught, as with Command
    /// held; and a line carried whole whose end meets a point. Then that a
    /// drawing tool's pointer keeps what it has snapped to as far, and that
    /// a click lands where the marker was. Writes a picture of the end
    /// caught, with its marker. With DIMENSIONAL_HAPTICS=1 each arrival
    /// prints the tick it asked for.
    ///
    ///     DIMENSIONAL_SCENARIO=sketchconnect DIMENSIONAL_SNAPSHOT=out Dimensional   → out-caught.png
    @MainActor
    static func sketchConnectScenario(output: String) async {
        var contents = DocumentContents()
        let session = DocumentSession()
        var steps = [String]()
        session.commit = { action, change in
            let before = contents
            change(&contents)
            if contents != before { steps.append(action) }
        }
        var failures = 0
        func check(_ isTrue: Bool, _ what: String) {
            print("Dimensional: \(isTrue ? "ok" : "FAILED"): \(what)")
            if !isTrue { failures += 1 }
        }
        func fail(_ why: String) -> Never {
            print("Dimensional: scenario failed: \(why)")
            exit(1)
        }
        func isClose(_ a: SIMD2<Double>, _ b: SIMD2<Double>) -> Bool { simd_distance(a, b) < 1e-4 }
        var pieces: [SketchGeometry] { session.editing?.geometry ?? [] }
        var constraints: [SketchConstraint] { session.working?.constraints ?? [] }
        func line(_ from: SIMD2<Double>, _ to: SIMD2<Double>) {
            let drew = session.changeSketch("Line") { sketch in
                guard let plan = SketchPlanner.line(from: SketchSnap(from), to: SketchSnap(to), base: sketch.geometry.count)
                else { return }
                try sketch.draw(plan)
            }
            if !drew { fail("a line could not be drawn") }
        }

        func picture(_ name: String) async {
            // Nothing is rebuilt for it: the drag is still in hand, and a
            // rebuild would take the sketch in again as the document has it.
            guard let editing = session.editing else { fail("no sketch to draw") }
            var drawn = DimensionalBounds()
            for piece in editing.geometry {
                for point in piece.polyline() { drawn.expand(to: SIMD3<Float>(Float(point.x), Float(point.y), 0)) }
            }
            var viewpoint = session.viewpoint
            viewpoint.aspect = 1.5
            viewpoint.apply(.top)
            viewpoint.fit(drawn)
            viewpoint.zoom = 1.2
            let isLight = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua
            var appearance = CanvasScene.Appearance()
            appearance.isLight = isLight
            appearance.fade = 1
            do {
                var image = try await CanvasSnapshot.render(session.model, viewpoint: viewpoint, appearance: appearance)
                let renderer = ImageRenderer(content: SketchOverlay(
                    session: editing, pointer: session.pointer, viewpoint: viewpoint, model: session.model
                ).frame(width: CGFloat(image.width), height: CGFloat(image.height))
                    .environment(\.colorScheme, isLight ? .light : .dark))
                if let overlay = renderer.cgImage,
                   let context = CGContext(
                       data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                   ) {
                    let whole = CGRect(x: 0, y: 0, width: image.width, height: image.height)
                    context.draw(image, in: whole)
                    context.draw(overlay, in: whole)
                    image = context.makeImage() ?? image
                }
                let path = "\(output)-\(name).png"
                CanvasSnapshot.writePNG(image, to: URL(fileURLWithPath: path))
                print("Dimensional: wrote \(path)")
            } catch {
                fail(error.localizedDescription)
            }
        }

        session.newSketch(on: PrincipalPlane.xy.placement)
        guard session.editing != nil else { fail("no sketch was opened") }
        line(SIMD2(1, 1), SIMD2(10, 4))
        line(SIMD2(20, 6), SIMD2(30, 12))
        session.editing?.tool = .select
        check(pieces.count == 2 && constraints.isEmpty, "two lines apart, with nothing between them")

        // The first line's end, taken to the second's start.
        guard session.sketchPress(at: SIMD2(10, 4), tolerance: 0.5) else { fail("the line's end would not move") }
        session.sketchDrag(to: SIMD2(15, 5), ended: false)
        check(session.pointer.caught == nil && isClose(pieces[0].end, SIMD2(15, 5)), "clear of everything, the end goes with the pointer")
        session.sketchDrag(to: SIMD2(19.7, 6.2), ended: false)
        check(session.pointer.caught?.label == "Point" && isClose(pieces[0].end, SIMD2(20, 6)),
              "a third of a millimeter from the other line's start, it is caught by it: \(session.pointer.caught?.label ?? "nothing")")
        check(constraints.isEmpty && steps.last == "Line", "and nothing is joined or written down while it is held")
        await picture("caught")
        session.sketchDrag(to: SIMD2(19.4, 5.9), ended: false)
        check(session.pointer.caught?.label == "Point" && isClose(pieces[0].end, SIMD2(20, 6)), "and kept a little further out than it was caught from")
        session.sketchDrag(to: SIMD2(19.4, 5.9), ended: true)
        check(constraints.map(\.kind) == [.coincident] && steps.last == "Connect",
              "let go there, the two are joined, as one step: \(steps.last ?? "none")")
        check(isClose(pieces[0].end, pieces[1].start) && isClose(pieces[1].start, SIMD2(20, 6)) && isClose(pieces[1].end, SIMD2(30, 12)),
              "at the second line's start, which has not moved")
        check(session.pointer.caught == nil, "and the marker is put away")

        // The second line's far end, dragged onto the X axis and off it
        // again with nothing catching it, as Command has it.
        guard session.sketchPress(at: SIMD2(30, 12), tolerance: 0.5) else { fail("the far end would not move") }
        session.sketchDrag(to: SIMD2(33, 0.2), ended: false, snaps: false)
        check(session.pointer.caught == nil && isClose(pieces[1].end, SIMD2(33, 0.2)), "dragged freely, the far end is not caught by the axis it is beside")
        session.sketchDrag(to: SIMD2(33, 3), ended: true, snaps: false)
        check(constraints.count == 1 && steps.last == "Move", "and letting go only moves it")

        // A third line carried whole: its start comes to the first line's.
        line(SIMD2(40, 20), SIMD2(50, 26))
        session.editing?.tool = .select
        guard session.sketchPress(at: SIMD2(45, 23), tolerance: 0.5) else { fail("the third line would not move") }
        session.sketchDrag(to: SIMD2(30, 15), ended: false)
        check(session.pointer.caught == nil, "carried across the sketch, it is caught by nothing on the way")
        session.sketchDrag(to: SIMD2(6.2, 4.1), ended: true)
        check(constraints.count == 2 && constraints.last?.kind == .coincident && steps.last == "Connect",
              "let go with its start by the first line's, they are joined: \(steps.last ?? "none")")
        check(isClose(pieces[2].start, pieces[0].start) && isClose(pieces[2].end - pieces[2].start, SIMD2(10, 6)),
              "and the line is as long and lies as it did")

        // The line tool's pointer by the second line's far end, at (33, 3):
        // caught from within half a millimeter, kept to three quarters.
        let far = SketchSnap.Target.point(SketchElement(geometry: 1, point: .end))
        session.editing?.tool = .line
        session.sketchHover(at: SIMD2(33.6, 3.3), tolerance: 0.5)
        check(session.pointer.snap?.target == nil, "come upon from 0.67 mm off, the far end does not catch the line tool's pointer")
        session.sketchHover(at: SIMD2(33.3, 3.2), tolerance: 0.5)
        check(session.pointer.snap?.target == far, "from 0.36 mm it does: \(session.pointer.snap?.label ?? "nothing")")
        session.sketchHover(at: SIMD2(33.6, 3.3), tolerance: 0.5)
        check(session.pointer.snap?.target == far && session.pointer.snap.map { isClose($0.point, SIMD2(33, 3)) } == true,
              "and back out at 0.67 mm it is kept")
        session.sketchHover(at: SIMD2(33.9, 3.4), tolerance: 0.5)
        check(session.pointer.snap?.target == nil, "a millimeter off it is let go")
        session.sketchHover(at: SIMD2(33.3, 3.2), tolerance: 0.5)
        session.sketchHover(at: SIMD2(33.6, 3.3), tolerance: 0.5)
        session.sketchClick(at: SIMD2(33.62, 3.31), tolerance: 0.5, count: 1)
        session.sketchHover(at: SIMD2(40, 10), tolerance: 0.5)
        session.sketchClick(at: SIMD2(40, 10), tolerance: 0.5, count: 1)
        session.sketchClick(at: SIMD2(40, 10), tolerance: 0.5, count: 2)
        check(pieces.count == 4 && isClose(pieces[3].start, SIMD2(33, 3)) && isClose(pieces[3].end, SIMD2(40, 10)),
              "a click where it was kept starts the line on the far end, where the marker was")
        check(constraints.count == 3 && constraints.last?.kind == .coincident
              && constraints.last?.elements.contains(SketchElement(geometry: 1, point: .end)) == true,
              "and joins it to it")
        // A click the pointer was not just shown at is on its own.
        session.editing?.tool = .line
        session.sketchHover(at: SIMD2(10.6, 6.8), tolerance: 0.5)
        check(session.pointer.snap?.target == .point(SketchElement(geometry: 2, point: .end)), "the pointer snapped to the third line's end, at (11, 7)")
        session.sketchClick(at: SIMD2(11.6, 7.3), tolerance: 0.5, count: 1)
        check(session.editing?.pending.first?.target == nil
              && session.editing?.pending.first.map { isClose($0.point, SIMD2(11.6, 7.3)) } == true,
              "a click over a millimeter from there, 0.67 mm from that end, lands where it is")
        session.editing?.tool = .select

        print("Dimensional: \(failures == 0 ? "every check passed" : "\(failures) checks failed")")
        exit(failures == 0 ? 0 : 1)
    }
}
#endif

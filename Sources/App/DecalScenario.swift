// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

#if DEBUG && os(macOS)
import AppKit
import DimensionalCore
import SwiftUI
import simd

extension SnapshotLauncher {
    /// Places a decal by pointing, the way the window does it — the same
    /// session methods the canvas calls — on a document that has one: a
    /// click selects it, its picture drags it, a corner sizes it, the knob
    /// turns it, and a drag let go with Escape leaves it where it was.
    /// Writes a picture of the canvas with the handles over it at each
    /// step, and says what each drag made of the decal.
    ///
    ///     DIMENSIONAL_SCENARIO=decal DIMENSIONAL_SNAPSHOT=out Dimensional plate.dimensional   → out-1-idle.png …
    @MainActor
    static func decalScenario(output: String, input: String?) async {
        func fail(_ why: String) -> Never {
            print("Dimensional: scenario failed: \(why)")
            exit(1)
        }
        guard let input, let opened = try? DocumentContents.open(URL(fileURLWithPath: input)) else {
            fail("no document with a decal to open")
        }
        let document = DimensionalDocument()
        document.contents = opened.contents
        let session = DocumentSession()
        var steps = [String]()
        session.commit = { action, change in
            let before = document.contents
            change(&document.contents)
            if document.contents != before { steps.append(action) }
        }
        let size = CGSize(width: 1200, height: 800)
        session.viewpoint.aspect = Float(size.width / size.height)
        let isLight = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua

        func wait() async {
            try? await Task.sleep(for: .milliseconds(20))
            while session.isBuilding { try? await Task.sleep(for: .milliseconds(5)) }
        }
        /// The document as it stands is what is shown.
        func settle() async {
            session.rebuild(document.contents, fileName: "Scenario")
            await wait()
        }
        var step = 0
        func shot(_ name: String) async {
            await wait()
            step += 1
            var appearance = CanvasScene.Appearance(
                drawStyle: session.viewpoint.drawStyle, selectedObjects: session.selectedParts
            )
            appearance.isLight = isLight
            appearance.lines = session.viewpoint.lines
            do {
                let canvas = try await CanvasSnapshot.render(
                    session.model, viewpoint: session.viewpoint, appearance: appearance, size: size
                )
                var image = canvas
                if let placed = session.placedDecal {
                    let over = DecalHandles(
                        session: session, placement: placed.placement, viewpoint: session.viewpoint,
                        isHeld: session.decalHold != nil
                    )
                    .frame(width: size.width, height: size.height)
                    let renderer = ImageRenderer(content: over)
                    renderer.scale = CGFloat(canvas.width) / size.width
                    if let handles = renderer.cgImage,
                       let context = CGContext(
                           data: nil, width: canvas.width, height: canvas.height, bitsPerComponent: 8, bytesPerRow: 0,
                           space: CGColorSpace(name: CGColorSpace.sRGB)!,
                           bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                       ) {
                        let whole = CGRect(x: 0, y: 0, width: canvas.width, height: canvas.height)
                        context.draw(canvas, in: whole)
                        context.draw(handles, in: whole)
                        image = context.makeImage() ?? canvas
                    }
                }
                let path = "\(output)-\(step)-\(name).png"
                CanvasSnapshot.writePNG(image, to: URL(fileURLWithPath: path))
                print("Dimensional: wrote \(path)")
            } catch {
                fail(error.localizedDescription)
            }
        }
        func decal() -> (id: UUID, decal: Feature.Decal) {
            for feature in document.contents.features {
                if case let .decal(decal) = feature.kind { return (feature.id, decal) }
            }
            fail("the document has no decal")
        }
        func say(_ what: String) {
            let now = decal().decal
            print(String(
                format: "Dimensional: %@: offset [%.2f, %.2f], width %.2f, rotation %.1f — steps: %@",
                what, now.offset.x, now.offset.y, now.width, now.rotation, steps.joined(separator: ", ")
            ))
        }
        /// Where a place on the decal's face is on screen.
        func screen(_ place: SIMD2<Double>) -> CGPoint {
            guard let placed = session.placedDecal,
                  let point = session.viewpoint.project(SIMD3<Float>(placed.placement.point(at: place)), in: size, model: session.model)
            else { fail("the decal's face is off screen") }
            return point
        }
        /// Presses at one point and drags to another, by way of the middle.
        /// Stops with the button still down for `then`, and lets go after.
        func drag(from: CGPoint, to: CGPoint, snaps: Bool = true, then: (() async -> Void)? = nil) async {
            guard session.decalPress(at: from, in: size, contents: document.contents) else {
                fail("nothing of the decal was taken hold of at \(from)")
            }
            session.decalDrag(to: CGPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2), in: size, ended: false, snaps: snaps)
            session.decalDrag(to: to, in: size, ended: false, snaps: snaps)
            await then?()
            session.decalDrag(to: to, in: size, ended: true, snaps: snaps)
            await settle()
        }

        /// Turns the view round to where a place on the decal's face is
        /// looked at most squarely: on a cylinder what is to be taken hold
        /// of may have gone round the back.
        func look(at place: SIMD2<Double>) {
            guard let placed = session.placedDecal, placed.placement.frame.radius != nil else { return }
            let (position, normal) = placed.placement.frame.point(at: place)
            let from = session.viewpoint.azimuth
            var best = (azimuth: from, facing: Float.infinity)
            for turn in 0..<24 {
                session.viewpoint.azimuth = from + Float(turn) * .pi / 12
                let projection = session.viewpoint.screenProjection(in: size, model: session.model)
                let facing = simd_dot(projection.ray(toward: SIMD3<Float>(position)).direction, SIMD3<Float>(normal))
                if facing < best.facing - 1e-4 { best = (session.viewpoint.azimuth, facing) }
            }
            session.viewpoint.azimuth = best.azimuth
        }

        await settle()
        session.viewpoint.fit(session.model.bounds)
        if let style = ProcessInfo.processInfo.environment["DIMENSIONAL_SNAPSHOT_STYLE"].flatMap(Viewpoint.DrawStyle.init(rawValue:)) {
            session.viewpoint.drawStyle = style
        }
        let (id, start) = decal()
        await shot("idle")

        // A click on the picture selects it; one on the solid beside it is
        // still the solid's.
        guard let patch = session.model.parts.flatMap(\.decals).first(where: { $0.id == id }),
              let middle = session.viewpoint.project(SIMD3<Float>(patch.placement.point(at: patch.placement.offset)), in: size, model: session.model)
        else { fail("the decal is not drawn") }
        print("Dimensional: a click in a corner of the canvas is the decal's: \(session.decalClick(at: CGPoint(x: 5, y: 5), in: size))")
        guard session.decalClick(at: middle, in: size), session.selection == [id] else { fail("a click on the decal did not select it") }
        await shot("selected")

        // Its picture drags it: here 9 across and 5 up.
        let placement = patch.placement
        await drag(from: screen(placement.offset), to: screen(placement.offset + SIMD2(9.02, 5.03))) {
            await shot("moving")
        }
        say("moved")
        // Back to near the middle of the face, where it stops on it.
        var now = decal().decal
        await drag(from: screen(now.offset), to: screen(SIMD2(0.3, now.offset.y)))
        say("moved to near the middle across")

        // A corner sizes it, the corner across from it staying put.
        guard let placed = session.placedDecal else { fail("the decal is no longer the one selected") }
        let corner = placed.placement.corners[2]
        let across = placed.placement.corners[0]
        look(at: corner)
        await drag(from: screen(corner), to: screen(across + (corner - across) * 0.6)) {
            await shot("sizing")
        }
        say("sized to six tenths")

        // The knob turns it, in steps of fifteen degrees.
        guard let sized = session.placedDecal else { fail("the decal is no longer the one selected") }
        look(at: sized.placement.offset)
        let projection = session.viewpoint.screenProjection(in: size, model: session.model)
        let stem = session.decalHandles(of: sized.placement, in: projection).stem
        let knob = sized.placement.turnHandle(stem: stem)
        let reach = knob - sized.placement.offset
        // A little short of a sixth of a turn.
        let turned = sized.placement.offset + SIMD2(
            reach.x * cos(0.95) - reach.y * sin(0.95), reach.x * sin(0.95) + reach.y * cos(0.95)
        )
        await drag(from: screen(knob), to: screen(turned)) {
            await shot("turning")
        }
        say("turned")

        // Held, moved and let go with Escape: nothing changes.
        now = decal().decal
        let count = steps.count
        guard session.decalPress(at: screen(now.offset), in: size, contents: document.contents) else {
            fail("the decal could not be taken hold of again")
        }
        session.decalDrag(to: screen(now.offset + SIMD2(4, 4)), in: size, ended: false, snaps: true)
        await shot("held")
        guard session.cancelDecalDrag() else { fail("there was no drag to cancel") }
        session.decalDrag(to: screen(now.offset + SIMD2(6, 6)), in: size, ended: true, snaps: true)
        await settle()
        guard decal().decal == now, steps.count == count else { fail("Escape did not leave the decal as it was") }
        say("after Escape")
        await shot("done")
        print("Dimensional: it began at offset [\(start.offset.x), \(start.offset.y)], width \(start.width), rotation \(start.rotation)")
        exit(0)
    }
}
#endif

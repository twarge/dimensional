// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

#if DEBUG && os(macOS)
import AppKit
import DimensionalCore
import SwiftUI
import simd

extension SnapshotLauncher {
    /// Measures in the model the way the window does: a box 40 × 30 × 20
    /// and a rod of radius 10 and 35 tall standing 70 along, both of
    /// aluminum. The two tops picked say how far apart they are and how
    /// far apart their planes; the rod's rim alone its size; the ruler from
    /// a corner of the box to the rim; and the two solids picked whole what
    /// they weigh together, with the center of mass marked. Checks each
    /// against what it is known to be, and writes a picture of the window's
    /// canvas, rails and inspector at each step.
    ///
    ///     DIMENSIONAL_SCENARIO=measure DIMENSIONAL_SNAPSHOT=out Dimensional
    ///         → out-1-faces.png, out-2-circle.png, out-3-ruler.png, out-4-mass.png
    @MainActor
    static func measureScenario(output: String) async {
        var failures = 0
        func check(_ isTrue: Bool, _ what: String) {
            print("Dimensional: \(isTrue ? "ok" : "FAILED"): \(what)")
            if !isTrue { failures += 1 }
        }
        func fail(_ why: String) -> Never {
            print("Dimensional: scenario failed: \(why)")
            exit(1)
        }

        let isLight = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua
        let document = DimensionalDocument()
        var box = Feature.Box()
        (box.length, box.width, box.height) = (40, 30, 20)
        var rod = Feature.Cylinder()
        (rod.radius, rod.height) = (10, 35)
        rod.base = Placement(position: SIMD3(70, 15, 0))
        box.corner = .identity
        let boxFeature = document.contents.add(.box(box), named: "Box")
        let rodFeature = document.contents.add(.cylinder(rod), named: "Rod")
        for index in document.contents.features.indices { document.contents.features[index].material = .aluminum }

        let session = DocumentSession()
        session.commit = { _, change in change(&document.contents) }
        let canvasSize = CGSize(width: 1000, height: 760)
        let inspectorWidth: CGFloat = 340
        session.viewpoint.aspect = Float(canvasSize.width / canvasSize.height)
        session.viewpoint.look(azimuth: -0.65, elevation: 0.45)

        func settle() async {
            session.rebuild(document.contents, fileName: "Measure")
            try? await Task.sleep(for: .milliseconds(20))
            while session.isBuilding { try? await Task.sleep(for: .milliseconds(5)) }
            await session.remeasure()
        }
        await settle()

        guard let boxPart = session.evaluation.partID(of: boxFeature.id),
              let rodPart = session.evaluation.partID(of: rodFeature.id),
              let boxSource = session.evaluation.partSources[boxPart],
              let rodSource = session.evaluation.partSources[rodPart],
              let boxSolid = await session.evaluator.builtSolid(of: boxSource.feature),
              let rodSolid = await session.evaluator.builtSolid(of: rodSource.feature)
        else { fail("the solids did not build") }

        /// The drawn number of the first face or edge of `source` whose
        /// measurement `matches`.
        func number(
            of source: PartSource, _ solid: KernelSolid, edges: Bool = false,
            _ matches: (ModelMeasurement.Entity) -> Bool
        ) -> Int? {
            let ids = edges ? (source.topology?.edges.map(\.id) ?? []) : (source.topology?.faces.map(\.id) ?? [])
            for (index, id) in ids.enumerated() {
                guard let id else { continue }
                let pick = edges ? MeasurePick(solid: 0, edges: [id], placement: source.placement)
                    : MeasurePick(solid: 0, faces: [id], placement: source.placement)
                if let found = try? Kernel.measure([pick], of: [solid]), let entity = found.picks.first?.first,
                   matches(entity) { return index + 1 }
            }
            return nil
        }
        guard let boxTop = number(of: boxSource, boxSolid, {
                  if case let .plane(o, n, _, _) = $0 { n.z > 0.99 && abs(o.z - 20) < 1e-6 } else { false }
              }),
              let rodTop = number(of: rodSource, rodSolid, {
                  if case let .plane(o, n, _, _) = $0 { n.z > 0.99 && abs(o.z - 35) < 1e-6 } else { false }
              }),
              let rim = number(of: rodSource, rodSolid, edges: true, {
                  if case let .arc(c, _, _, _, _, _, _, _) = $0 { abs(c.z - 35) < 1e-6 } else { false }
              }),
              let corner = boxSource.topology?.vertices.firstIndex(where: {
                  simd_distance(boxSource.placement?.place($0.at) ?? $0.at, SIMD3(40, 30, 20)) < 1e-6
              })
        else { fail("the faces, the rim or the corner were not found") }

        func rows() -> [String: Double] {
            Dictionary((session.measurement?.rows ?? []).map { ($0.title, $0.value) }) { a, _ in a }
        }
        var step = 0
        func shot(_ name: String) async {
            await settle()
            step += 1
            let viewpoint = session.viewpoint
            var appearance = CanvasScene.Appearance(drawStyle: viewpoint.drawStyle, selectedObjects: session.selectedParts)
            appearance.isLight = isLight
            appearance.lines = viewpoint.lines
            for element in session.subSelection {
                appearance.selectedElements[element.objectID, default: []].insert(element.element)
            }
            let size = CGSize(width: canvasSize.width + inspectorWidth, height: canvasSize.height)
            do {
                let canvas = try await CanvasSnapshot.render(
                    session.model, viewpoint: viewpoint, appearance: appearance, size: canvasSize
                )
                let over = HStack(spacing: 0) {
                    DocumentView(document: document, session: session).chrome
                    .frame(width: canvasSize.width, height: canvasSize.height)
                    InspectorView(contents: document.contents, session: session, update: { _, _ in })
                        .frame(width: inspectorWidth, height: canvasSize.height)
                        .background(Color(nsColor: .windowBackgroundColor))
                }
                .environment(\.colorScheme, isLight ? .light : .dark)
                .frame(width: size.width, height: size.height)
                let host = NSHostingView(rootView: over)
                host.frame = CGRect(origin: .zero, size: size)
                let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
                window.isOpaque = false
                window.backgroundColor = .clear
                window.contentView = host
                host.layoutSubtreeIfNeeded()
                try? await Task.sleep(for: .milliseconds(150))
                let scale = CGFloat(canvas.width) / canvasSize.width
                let width = Int(size.width * scale), height = canvas.height
                guard let drawn = host.bitmapImageRepForCachingDisplay(in: host.bounds),
                      let context = CGContext(
                          data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                      )
                else { fail("the window could not be drawn") }
                host.cacheDisplayLessGlass(in: host.bounds, to: drawn)
                context.draw(canvas, in: CGRect(x: 0, y: 0, width: canvas.width, height: canvas.height))
                // What is measured, drawn over the canvas as the window draws
                // it; a window's picture of itself leaves out its Canvas.
                let overlay = ImageRenderer(content: MeasureOverlay(session: session, viewpoint: viewpoint)
                    .environment(\.colorScheme, isLight ? .light : .dark)
                    .frame(width: canvasSize.width, height: canvasSize.height))
                overlay.scale = scale
                if let drawnOver = overlay.cgImage {
                    context.draw(drawnOver, in: CGRect(x: 0, y: 0, width: canvas.width, height: canvas.height))
                }
                if let chrome = drawn.cgImage { context.draw(chrome, in: CGRect(x: 0, y: 0, width: width, height: height)) }
                guard let image = context.makeImage() else { fail("the picture could not be made") }
                let path = "\(output)-\(step)-\(name).png"
                CanvasSnapshot.writePNG(image, to: URL(fileURLWithPath: path))
                print("Dimensional: wrote \(path)")
            } catch {
                fail(error.localizedDescription)
            }
        }

        // The two tops: 15 apart in height, and nearest 25 apart (20 across,
        // 15 up).
        session.subSelection = [
            DimensionalSubElement(objectID: boxPart, element: .face(boxTop)),
            DimensionalSubElement(objectID: rodPart, element: .face(rodTop)),
        ]
        await shot("faces")
        let faces = rows()
        check(abs((faces["Between planes"] ?? 0) - 15) < 1e-6, "the tops' planes are 15 apart: \(faces["Between planes"] ?? -1)")
        check(abs((faces["Distance"] ?? 0) - 25) < 1e-6, "the tops are nearest 25 apart: \(faces["Distance"] ?? -1)")
        check(session.measurement?.line(unit: .millimeter) != nil, "the distance is drawn")

        // The rim alone.
        session.subSelection = [DimensionalSubElement(objectID: rodPart, element: .edge(rim))]
        await shot("circle")
        let circle = rows()
        check(abs((circle["Diameter"] ?? 0) - 20) < 1e-9, "the rim is 20 across: \(circle["Diameter"] ?? -1)")
        check(session.measurement?.line(unit: .millimeter)?.label == "⌀20 mm", "the rim's diameter is drawn")

        // The ruler, from the box's corner to the rim, in inches.
        session.subSelection = []
        session.toggleRuler()
        session.ruler = [.corner(part: boxPart, vertex: corner + 1), .element(DimensionalSubElement(objectID: rodPart, element: .edge(rim)))]
        session.subSelection = [DimensionalSubElement(objectID: rodPart, element: .edge(rim))]
        session.lengthUnit = .inch
        await shot("ruler")
        let ruler = rows()
        // The corner (40, 30, 20) to the rim round (70, 15, 35), radius 10.
        let across = hypot(30.0, -15.0) - 10
        let expected = hypot(across, 15)
        check(abs((ruler["Distance"] ?? 0) - expected) < 1e-6, "the corner is \(expected) from the rim: \(ruler["Distance"] ?? -1)")
        check(session.measurement?.text(unit: .inch).contains(" in") == true, "the ruler says inches")
        session.ruler = nil
        session.lengthUnit = .millimeter

        // Both solids picked whole: what they weigh together.
        session.subSelection = []
        session.selection = [boxFeature.id, rodFeature.id]
        session.showsCenterOfMass = true
        await shot("mass")
        let density = PartMaterial.aluminum.properties.density * 1e-9
        let boxMass = 24000 * density, rodMass = Double.pi * 100 * 35 * density
        let center = (SIMD3<Double>(20, 15, 10) * boxMass + SIMD3<Double>(70, 15, 17.5) * rodMass) / (boxMass + rodMass)
        if let mass = session.massProperties(of: session.weighedParts.parts)?.properties {
            check(abs(mass.mass - (boxMass + rodMass)) < 1e-9 * mass.mass, "the two weigh \(mass.mass) kg")
            check(simd_distance(mass.center, center) < 1e-6, "their center of mass is \(mass.center)")
            // The box about its own center's z, the rod about its axis, and
            // each shifted to the center of both.
            let izz = boxMass * (1600 + 900) / 12 + boxMass * simd_length_squared(SIMD2(20 - center.x, 15 - center.y))
                + rodMass * 100 / 2 + rodMass * simd_length_squared(SIMD2(70 - center.x, 15 - center.y))
            check(abs(mass.inertia[2][2] - izz) < 1e-6 * izz, "Izz about their center is \(mass.inertia[2][2]), not \(izz)")
        } else {
            check(false, "the two solids are weighed")
        }
        print(failures == 0 ? "Dimensional: measure scenario passed" : "Dimensional: measure scenario: \(failures) failed")
        exit(failures == 0 ? 0 : 1)
    }
}
#endif

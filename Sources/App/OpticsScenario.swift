// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

#if DEBUG && os(macOS)
import AppKit
import DimensionalCore
import SwiftUI
import simd

extension SnapshotLauncher {
    /// An optical bench as the window shows it: the sidebar, the rays drawn
    /// through the lens in their colors, and the Inspector of a source (its
    /// first-order figures and its own spot) or of the detector (the spot of
    /// everything that reached it, and the focus). Of the document given, or
    /// of `Tests/Fixtures/Optics.dimensional`: a point source, a stop, a
    /// biconvex N-BK7 singlet and a detector that follows focus.
    ///
    ///     DIMENSIONAL_SCENARIO=optics DIMENSIONAL_SNAPSHOT=out Dimensional [model]   → out-source.png, out-detector.png
    ///
    /// The first-order figures and the spot are printed as well, to set
    /// against the lens equation.
    @MainActor
    static func opticsScenario(output: String, input: String?) async {
        func fail(_ why: String) -> Never {
            print("Dimensional: scenario failed: \(why)")
            exit(1)
        }
        let example = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Tests/Fixtures/Optics.dimensional")
        let url = input.map { URL(fileURLWithPath: $0) } ?? example
        let contents: DocumentContents
        do {
            contents = try DocumentContents.open(url).contents
        } catch {
            fail(error.localizedDescription)
        }
        let sources = contents.features.filter { if case .source = $0.kind { true } else { false } }
        guard let source = sources.first else { fail("the document has no light source") }
        let detector = contents.features.first { if case .detector = $0.kind { true } else { false } }

        let session = DocumentSession()
        session.documentChanged(to: contents)
        session.rebuild(contents, fileName: url.lastPathComponent)
        let began = Date()
        while session.evaluation.optics == nil || session.evaluation.states[source.id] == nil {
            guard Date().timeIntervalSince(began) < 180 else { fail("the light was not followed") }
            try? await Task.sleep(for: .milliseconds(100))
        }
        guard let analysis = session.evaluation.optics else { fail("no light") }
        if let problem = analysis.problem { fail(problem) }
        report(analysis, contents: contents)
        for scope in session.values.scopes.values {
            for note in scope.notes where note.isProblem { print("Dimensional: value problem, line \(note.line): \(note.text)") }
        }
        for (place, formula) in session.values.formulas where formula.error != nil {
            print("Dimensional: formula problem at \(place): \(formula.error ?? "")")
        }

        let canvasSize = CGSize(width: 900, height: 560)
        let evaluation = await Evaluator().evaluate(contents)
        let shots: [(name: String, shown: Feature, azimuth: Float, elevation: Float)] = [
            ("source", source, 0.42, 0.28),
            ("detector", detector ?? source, 0, 0),
        ]
        for shot in shots {
            var viewpoint = Viewpoint()
            viewpoint.fit(evaluation.model.bounds)
            viewpoint.zoom = shot.elevation == 0 ? 0.62 : 0.56
            viewpoint.look(azimuth: shot.azimuth, elevation: shot.elevation)
            var appearance = CanvasScene.Appearance()
            appearance.isLight = isOpticsCanvasLight
            let image: CGImage
            do {
                image = try await CanvasSnapshot.render(evaluation.model, viewpoint: viewpoint, appearance: appearance, size: canvasSize)
            } catch {
                fail("the canvas drew nothing: \(error)")
            }
            session.selection = [shot.shown.id]
            session.activeSection = .light
            let window = HStack(spacing: 0) {
                FeatureList(contents: contents, session: session, toggleHidden: { _ in }, toggleSuppressed: { _ in }, delete: { _ in })
                    .frame(width: 250)
                Divider()
                Image(decorative: image, scale: 1).resizable().frame(width: canvasSize.width, height: canvasSize.height)
                Divider()
                Form {
                    FeatureInspector(
                        feature: shot.shown, contents: contents, state: session.evaluation.states[shot.shown.id],
                        session: session, editSketch: { _ in }, update: { _, _ in }
                    )
                }
                .formStyle(.grouped)
                .frame(width: 380)
            }
            let path = "\(output)-\(shot.name).png"
            let size = CGSize(width: 250 + canvasSize.width + 380 + 2, height: 1500)
            CanvasSnapshot.writePNG(await opticsPicture(window, size: size), to: URL(fileURLWithPath: path))
            print("Dimensional: wrote \(path)")
        }
        exit(0)
    }

    /// What first-order optics says, and what the traced rays did, printed.
    private static func report(_ analysis: OpticalAnalysis, contents: DocumentContents) {
        func label(_ id: UUID) -> String { contents.features.first { $0.id == id }.map(\.label) ?? "?" }
        for order in analysis.firstOrder {
            print(String(
                format: "Dimensional: %@ at %.1f nm: %d lens, f = %.4f mm, back focus %.4f mm, object %.4f mm, image %.4f mm past the last vertex, m = %.5f",
                label(order.source), order.wavelength, order.lenses, order.focalLength ?? .nan,
                order.backFocalDistance ?? .nan, order.objectDistance ?? .nan, order.imageDistance ?? .nan,
                order.magnification ?? .nan
            ))
            for color in order.colors {
                print(String(format: "Dimensional:   %.1f nm: image %.4f mm past the last vertex", color.wavelength, color.imageDistance))
            }
            if let image = order.image, let plate = analysis.detectorPlacement {
                print(String(format: "Dimensional:   detector %.4f mm from the paraxial image, along its facing", simd_dot(plate.position - image, plate.zAxis)))
            }
        }
        print("Dimensional: rays \(analysis.rays.count): detector \(analysis.count(.detector)), stopped \(analysis.count(.stopped)), escaped \(analysis.count(.escaped)), lost \(analysis.count(.lost))")
        if let plate = analysis.detectorPlacement {
            print(String(format: "Dimensional: detector at [%.4f, %.4f, %.4f], moved itself %.4f mm",
                         plate.position.x, plate.position.y, plate.position.z, analysis.focusMove ?? 0))
        }
        guard let spot = analysis.spot else { return }
        for id in Set(spot.points.map(\.source)).sorted(by: { label($0) < label($1) }) {
            let own = SpotDiagram(points: spot.points.filter { $0.source == id }, launched: 0)
            print(String(format: "Dimensional: %@ spot: %d rays, centroid (%.5f, %.5f) mm, RMS radius %.2f µm, furthest %.2f µm",
                         label(id), own.points.count, own.centroid.x, own.centroid.y, own.rmsRadius * 1000, own.geometricRadius * 1000))
            for wavelength in own.wavelengths where own.wavelengths.count > 1 {
                let color = own.only(wavelength)
                print(String(format: "Dimensional:   %.1f nm: centroid (%.5f, %.5f) mm, RMS radius %.2f µm",
                             wavelength, color.centroid.x, color.centroid.y, color.rmsRadius * 1000))
            }
        }
        let best = spot.bestFocus
        print(String(format: "Dimensional: sharpest %.5f mm from the detector, RMS about each image there %.2f µm", best.shift, best.rmsRadius * 1000))
    }

    @MainActor
    private static var isOpticsCanvasLight: Bool {
        NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua
    }

    /// A view drawn in a borderless window of its own, as it would be on
    /// screen: forms and lists draw nothing through ImageRenderer.
    @MainActor
    private static func opticsPicture(_ view: some View, size: CGSize) async -> CGImage {
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height)
            .background(Color(nsColor: .windowBackgroundColor)))
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        try? await Task.sleep(for: .milliseconds(600))
        guard let drawn = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
            print("Dimensional: scenario failed: nothing was drawn")
            exit(1)
        }
        host.cacheDisplayLessGlass(in: host.bounds, to: drawn)
        guard let image = drawn.cgImage else {
            print("Dimensional: scenario failed: nothing was drawn")
            exit(1)
        }
        return image
    }
}
#endif

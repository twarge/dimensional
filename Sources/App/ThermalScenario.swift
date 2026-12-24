// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

#if DEBUG && os(macOS)
import AppKit
import DimensionalCore
import SwiftUI

extension SnapshotLauncher {
    /// A thermal study as the window shows it: the sidebar with the study
    /// under Heat, the model cut open and colored by temperature with the
    /// legend and a few temperatures read off it as the pointer would, and
    /// the study's settings and report in the Inspector. Of the document
    /// given, or of the example in `docs/design/thermal.md`: a heater held
    /// at 150 °C on a nylon standoff in a closed aluminum box.
    ///
    ///     DIMENSIONAL_SCENARIO=thermal DIMENSIONAL_SNAPSHOT=out Dimensional [model]   → out-cut.png, out-outside.png
    ///
    /// DIMENSIONAL_SNAPSHOT_SELECT names the feature whose Inspector is
    /// shown, a heat load say, in place of the study's.
    ///
    /// DIMENSIONAL_SNAPSHOT_SECTION cuts it where it says ("y:40:flip"), in
    /// place of across y a little before the middle.
    @MainActor
    static func thermalScenario(output: String, input: String?) async {
        func fail(_ why: String) -> Never {
            print("Dimensional: scenario failed: \(why)")
            exit(1)
        }
        var contents: DocumentContents
        do {
            contents = try input.map { try DocumentContents.open(URL(fileURLWithPath: $0)).contents }
                ?? DocumentContents(script: thermalExample)
        } catch {
            fail(error.localizedDescription)
        }
        guard let study = contents.features.first(where: { if case .thermal = $0.kind { true } else { false } }) else {
            fail("the document has no thermal study")
        }

        // The window's own session, for the sidebar and the Inspector.
        let session = DocumentSession()
        session.documentChanged(to: contents)
        session.rebuild(contents, fileName: input.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "Thermal.dimensional")
        let shown = ProcessInfo.processInfo.environment["DIMENSIONAL_SNAPSHOT_SELECT"]
            .flatMap { label in contents.features.first { $0.label == label } } ?? study
        session.selection = [shown.id]
        session.activeSection = .heat
        let began = Date()
        while session.evaluation.thermal == nil || session.evaluation.states[study.id] == nil {
            guard Date().timeIntervalSince(began) < 180 else { fail("the study was not solved") }
            try? await Task.sleep(for: .milliseconds(100))
        }
        guard let analysis = session.evaluation.thermal else { fail("no study") }
        if let problem = analysis.problem { fail(problem) }
        for body in analysis.bodies {
            print(String(
                format: "Dimensional: %@: mean %.2f °C, %.2f to %.2f °C, gives %.4f W",
                body.label, body.mean ?? .nan, body.min ?? .nan, body.max ?? .nan, body.power
            ))
        }
        if let air = analysis.mediumRange { print(String(format: "Dimensional: air inside: %.2f °C", air.mean)) }
        print(String(
            format: "Dimensional: heat in %.4f W, out %.4f W, %d × %d × %d cells of %.3f mm, %d steps",
            analysis.powerIn, analysis.powerOut, analysis.grid.cells.x, analysis.grid.cells.y, analysis.grid.cells.z,
            analysis.grid.spacing, analysis.iterations
        ))

        let bounds = session.model.bounds
        // Across y, a little before the middle: in the example, just in
        // front of the standoff, so that its whole length shows.
        var cut = SectionPlane(axis: .y, position: Double(bounds.min.y + (bounds.max.y - bounds.min.y) * 0.41), isFlipped: true)
        if let parts = ProcessInfo.processInfo.environment["DIMENSIONAL_SNAPSHOT_SECTION"]?.split(separator: ":"),
           parts.count >= 2, let axis = SectionPlane.Axis(rawValue: parts[0].lowercased()), let position = Double(parts[1]) {
            cut = SectionPlane(axis: axis, position: position, isFlipped: parts.dropFirst(2).contains("flip"))
        }
        let canvasSize = CGSize(width: 900, height: 640)
        for (name, section) in [("cut", Optional(cut)), ("outside", nil)] {
            let evaluation = await Evaluator().evaluate(contents, section: section)
            var viewpoint = Viewpoint()
            viewpoint.fit(evaluation.model.bounds)
            viewpoint.look(azimuth: -0.6, elevation: 0.45)
            var appearance = CanvasScene.Appearance()
            appearance.isLight = isLightCanvas
            let image: CGImage
            do {
                image = try await CanvasSnapshot.render(evaluation.model, viewpoint: viewpoint, appearance: appearance, size: canvasSize)
            } catch {
                fail("the canvas drew nothing: \(error)")
            }
            // Temperatures read where the pointer might rest: on a grid
            // over the picture, the first few that land on different parts.
            var probes = [ThermalProbe]()
            var seen = Set<String>()
            for y in stride(from: 0.2, through: 0.85, by: 0.05) {
                for x in stride(from: 0.2, through: 0.8, by: 0.05) {
                    let point = CGPoint(x: canvasSize.width * x, y: canvasSize.height * y)
                    guard let probe = ThermalProbe.read(
                        at: point, in: canvasSize, viewpoint: viewpoint, model: evaluation.model, evaluation: evaluation
                    ), let part = probe.part, !seen.contains(part) else { continue }
                    seen.insert(part)
                    probes.append(probe)
                }
            }
            let canvas = ZStack(alignment: .topLeading) {
                Image(decorative: image, scale: 1).resizable().frame(width: canvasSize.width, height: canvasSize.height)
                ForEach(Array(probes.enumerated()), id: \.offset) { _, probe in
                    Circle().fill(.white).stroke(.black, lineWidth: 1).frame(width: 7, height: 7)
                        .offset(x: probe.location.x - 3.5, y: probe.location.y - 3.5)
                    ThermalProbeTag(probe: probe)
                }
                if let range = analysis.range {
                    ThermalLegend(range: range).padding(16)
                        .frame(width: canvasSize.width, height: canvasSize.height, alignment: .bottomTrailing)
                }
            }
            .frame(width: canvasSize.width, height: canvasSize.height)
            .environment(\.colorScheme, isLightCanvas ? .light : .dark)
            let window = HStack(spacing: 0) {
                FeatureList(contents: contents, session: session, toggleHidden: { _ in }, toggleSuppressed: { _ in }, delete: { _ in })
                    .frame(width: 250)
                Divider()
                canvas
                Divider()
                Form {
                    FeatureInspector(
                        feature: shown, contents: contents, state: session.evaluation.states[shown.id], session: session,
                        editSketch: { _ in }, update: { _, _ in }
                    )
                }
                .formStyle(.grouped)
                .frame(width: 360)
            }
            let path = "\(output)-\(name).png"
            CanvasSnapshot.writePNG(await thermalPicture(window, size: CGSize(width: 250 + 900 + 360 + 2, height: 940)), to: URL(fileURLWithPath: path))
            print("Dimensional: wrote \(path): " + probes.map { "\($0.part ?? "?") \(ThermalReport.degrees($0.temperature))" }.joined(separator: ", "))
        }
        exit(0)
    }

    @MainActor
    private static var isLightCanvas: Bool {
        NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua
    }

    /// A view drawn in a borderless window of its own, as it would be on
    /// screen: forms and lists draw nothing through ImageRenderer.
    @MainActor
    private static func thermalPicture(_ view: some View, size: CGSize) async -> CGImage {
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

    /// The example of `docs/design/thermal.md`, as in
    /// `Tests/Fixtures/Thermal.dimensional`.
    static let thermalExample = """
    Enclosure = body(material = "aluminum") {
      Outside = box(length = 100, width = 80, height = 50, position = [50, 40, 25])
      Inside = box(length = 96, width = 76, height = 46, position = [50, 40, 25], union = false)
      Hollow = cut(Inside)
    }
    Standoff = cylinder(radius = 5, height = 20, position = [50, 40, 12], material = "nylon")
    Heater = box(length = 20, width = 20, height = 10, position = [50, 40, 27], material = "aluminum")
    Study = thermal(medium = "air", ambient = 25, boundary = surfaces, film = 8, resolution = 160) {
      Hold = heat(Heater, temperature = 150)
    }
    """
}
#endif

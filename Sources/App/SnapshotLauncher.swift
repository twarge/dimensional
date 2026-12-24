// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

#if DEBUG && os(macOS)
import AppKit
import DimensionalCore
import SwiftUI
import simd

extension NSView {
    /// What the view draws of itself, into `picture`: `cacheDisplay`, with
    /// the Liquid Glass of the tool buttons left out, which is how a
    /// scenario or a probe pictures a view that is not on the screen.
    ///
    /// Drawn this way a view's layers go one over another into the one
    /// bitmap, and the layer that gives a glass its shape (`CASDFLayer`)
    /// draws nothing there but clears what was drawn before it. A rail of
    /// buttons over a sheet so left only what came after its last button,
    /// one glyph on an empty picture. The glass was never in these
    /// pictures, so nothing is lost by hiding those layers while one is
    /// taken: a button is its symbol with no tile behind it.
    func cacheDisplayLessGlass(in rect: NSRect, to picture: NSBitmapImageRep) {
        var hidden = [CALayer]()
        if let shape = NSClassFromString("CASDFLayer") {
            func hide(_ layer: CALayer) {
                if layer.isKind(of: shape) {
                    if !layer.isHidden {
                        layer.isHidden = true
                        hidden.append(layer)
                    }
                    return
                }
                for under in layer.sublayers ?? [] { hide(under) }
            }
            if let layer { hide(layer) }
        }
        cacheDisplay(in: rect, to: picture)
        for layer in hidden { layer.isHidden = false }
    }
}

/// Renders a file to a picture and quits, for checking what the canvas draws
/// from a script: a screen capture needs permissions an automated run lacks.
///
///     DIMENSIONAL_SNAPSHOT=out.png Dimensional.app/Contents/MacOS/Dimensional model.FCStd
///
/// The picture is the canvas's own (see `CanvasSnapshot`). Inert unless the
/// variable is set, and absent from a release build.
final class SnapshotLauncher: NSObject, NSApplicationDelegate {
    /// Made before the application launches, which is when a debug build
    /// is told to leave the windows open when it last quit closed, and not
    /// to keep its own for next time. It shares its bundle identifier, and
    /// so its saved windows, with the release build, and is what every
    /// probe, scenario and test launches: each would otherwise open again
    /// whatever was last left open, by hand or by an earlier run, each
    /// window building its own model on the main thread. Set in the
    /// volatile argument domain, so nothing is written to the defaults.
    /// DIMENSIONAL_RESTORE_WINDOWS=1 restores them as a release build does.
    override init() {
        super.init()
        guard ProcessInfo.processInfo.environment["DIMENSIONAL_RESTORE_WINDOWS"] == nil else { return }
        var arguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        arguments["ApplePersistenceIgnoreState"] = true
        arguments["NSQuitAlwaysKeepsWindows"] = false
        UserDefaults.standard.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let environment = ProcessInfo.processInfo.environment
        // DIMENSIONAL_SNAPSHOT_APPEARANCE is light or dark, for a picture
        // in either whatever the system is set to: this process alone is
        // told, and the system's setting is left as it is. Several, as in
        // "dark,light", draw the one scene in each in turn and keep the
        // last, which is what a window does when the system changes over.
        if environment["DIMENSIONAL_SNAPSHOT"] != nil, let last = Self.appearances.last {
            NSApp.appearance = NSAppearance(named: last ? .aqua : .darkAqua)
        }
        // DIMENSIONAL_SCENARIO=cube draws the view cube alone, from a few
        // sides, in a row.
        if let output = environment["DIMENSIONAL_SNAPSHOT"], environment["DIMENSIONAL_SCENARIO"] == "cube" {
            Task { @MainActor in
                let views: [(Float, Float)] = [(0.785, 0.615), (0.3, 0.2), (2.6, -0.5), (0, 0), (0, 1.5708), (-0.785, 0)]
                let row = HStack(spacing: 8) {
                    ForEach(views.indices, id: \.self) { index in
                        var viewpoint = Viewpoint()
                        let _ = viewpoint.look(azimuth: views[index].0, elevation: views[index].1)
                        ViewCube(viewpoint: viewpoint) { _ in }
                    }
                }
                .padding(12)
                .background(Self.palette.canvasColor)
                .environment(\.colorScheme, Self.isLight ? .light : .dark)
                let renderer = ImageRenderer(content: row)
                renderer.scale = 3
                if let image = renderer.nsImage, let tiff = image.tiffRepresentation,
                   let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                    try? png.write(to: URL(fileURLWithPath: output))
                }
                exit(0)
            }
            return
        }
        if let output = environment["DIMENSIONAL_SNAPSHOT"], environment["DIMENSIONAL_SCENARIO"] == "sketch" {
            Task { @MainActor in await Self.sketchScenario(output: output) }
            return
        }
        if let output = environment["DIMENSIONAL_SNAPSHOT"], environment["DIMENSIONAL_SCENARIO"] == "drawingdriving" {
            Task { @MainActor in await Self.drawingDrivingScenario(output: output) }
            return
        }
        if let output = environment["DIMENSIONAL_SNAPSHOT"], environment["DIMENSIONAL_SCENARIO"] == "intentdimensions" {
            Task { @MainActor in await Self.intentDimensionsScenario(output: output) }
            return
        }
        if let output = environment["DIMENSIONAL_SNAPSHOT"], environment["DIMENSIONAL_SCENARIO"] == "sketchsection" {
            Task { @MainActor in await Self.sketchSectionScenario(output: output) }
            return
        }
        if let output = environment["DIMENSIONAL_SNAPSHOT"], environment["DIMENSIONAL_SCENARIO"] == "sketchtools" {
            Task { @MainActor in await Self.sketchToolsScenario(output: output) }
            return
        }
        if let output = environment["DIMENSIONAL_SNAPSHOT"], environment["DIMENSIONAL_SCENARIO"] == "sketchpatterns" {
            Task { @MainActor in await Self.sketchPatternsScenario(output: output) }
            return
        }
        if let output = environment["DIMENSIONAL_SNAPSHOT"], environment["DIMENSIONAL_SCENARIO"] == "sketchconnect" {
            Task { @MainActor in await Self.sketchConnectScenario(output: output) }
            return
        }
        if let output = environment["DIMENSIONAL_SNAPSHOT"], environment["DIMENSIONAL_SCENARIO"] == "smartdimension" {
            Task { @MainActor in await Self.smartDimensionScenario(output: output) }
            return
        }
        if let output = environment["DIMENSIONAL_SNAPSHOT"], environment["DIMENSIONAL_SCENARIO"] == "drawing" {
            let input = CommandLine.arguments.dropFirst().first(where: { !$0.hasPrefix("-") })
            Task { @MainActor in await Self.drawingScenario(output: output, input: input) }
            return
        }
        if let output = environment["DIMENSIONAL_SNAPSHOT"], environment["DIMENSIONAL_SCENARIO"] == "sectionline" {
            let input = CommandLine.arguments.dropFirst().first(where: { !$0.hasPrefix("-") })
            Task { @MainActor in await Self.drawingScenario(output: output, input: input, cutting: true) }
            return
        }
        if let output = environment["DIMENSIONAL_SNAPSHOT"], environment["DIMENSIONAL_SCENARIO"] == "breaks" {
            let input = CommandLine.arguments.dropFirst().first(where: { !$0.hasPrefix("-") })
            Task { @MainActor in await Self.drawingScenario(output: output, input: input, breaking: true) }
            return
        }
        if let output = environment["DIMENSIONAL_SNAPSHOT"], environment["DIMENSIONAL_SCENARIO"] == "decal" {
            let input = CommandLine.arguments.dropFirst().first(where: { !$0.hasPrefix("-") })
            Task { @MainActor in await Self.decalScenario(output: output, input: input) }
            return
        }
        if let output = environment["DIMENSIONAL_SNAPSHOT"], environment["DIMENSIONAL_SCENARIO"] == "bom" {
            let input = CommandLine.arguments.dropFirst().first { !$0.hasPrefix("-") }
            Task { @MainActor in await Self.bomScenario(output: output, input: input) }
            return
        }
        if let output = environment["DIMENSIONAL_SNAPSHOT"], environment["DIMENSIONAL_SCENARIO"] == "thermal" {
            let input = CommandLine.arguments.dropFirst().first { !$0.hasPrefix("-") }
            Task { @MainActor in await Self.thermalScenario(output: output, input: input) }
            return
        }
        if let output = environment["DIMENSIONAL_SNAPSHOT"], environment["DIMENSIONAL_SCENARIO"] == "studyparts" {
            Task { @MainActor in await Self.studyPartsScenario(output: output) }
            return
        }
        if let output = environment["DIMENSIONAL_SNAPSHOT"], environment["DIMENSIONAL_SCENARIO"] == "studypictures" {
            Task { @MainActor in await Self.studyPicturesScenario(output: output) }
            return
        }
        if let output = environment["DIMENSIONAL_SNAPSHOT"], environment["DIMENSIONAL_SCENARIO"] == "structural" {
            let input = CommandLine.arguments.dropFirst().first { !$0.hasPrefix("-") }
            Task { @MainActor in await Self.structuralScenario(output: output, input: input) }
            return
        }
        if let output = environment["DIMENSIONAL_SNAPSHOT"], environment["DIMENSIONAL_SCENARIO"] == "mechanical" {
            Task { @MainActor in await Self.mechanicalScenario(output: output) }
            return
        }
        if let output = environment["DIMENSIONAL_SNAPSHOT"], environment["DIMENSIONAL_SCENARIO"] == "optics" {
            let input = CommandLine.arguments.dropFirst().first { !$0.hasPrefix("-") }
            Task { @MainActor in await Self.opticsScenario(output: output, input: input) }
            return
        }
        if let output = environment["DIMENSIONAL_SNAPSHOT"], environment["DIMENSIONAL_SCENARIO"] == "values" {
            Task { @MainActor in await Self.valuesScenario(output: output) }
            return
        }
        if let output = environment["DIMENSIONAL_SNAPSHOT"], environment["DIMENSIONAL_SCENARIO"] == "calciumpanel" {
            Task { @MainActor in await Self.calciumPanelScenario(output: output) }
            return
        }
        if let output = environment["DIMENSIONAL_SNAPSHOT"], environment["DIMENSIONAL_SCENARIO"] == "featuretools" {
            Task { @MainActor in await Self.featureToolsScenario(output: output) }
            return
        }
        if let output = environment["DIMENSIONAL_SNAPSHOT"], environment["DIMENSIONAL_SCENARIO"] == "sidebar" {
            Task { @MainActor in await Self.sidebarScenario(output: output) }
            return
        }
        if let output = environment["DIMENSIONAL_SNAPSHOT"], environment["DIMENSIONAL_SCENARIO"] == "crumb" {
            Task { @MainActor in await Self.crumbScenario(output: output) }
            return
        }
        if let output = environment["DIMENSIONAL_SNAPSHOT"], environment["DIMENSIONAL_SCENARIO"] == "isolation" {
            Task { @MainActor in await Self.isolationScenario(output: output) }
            return
        }
        if let output = environment["DIMENSIONAL_SNAPSHOT"], environment["DIMENSIONAL_SCENARIO"] == "references" {
            Task { @MainActor in await Self.referencesScenario(output: output) }
            return
        }
        if let output = environment["DIMENSIONAL_SNAPSHOT"], environment["DIMENSIONAL_SCENARIO"] == "renders" {
            Task { @MainActor in await Self.rendersScenario(output: output) }
            return
        }
        if let output = environment["DIMENSIONAL_SNAPSHOT"], environment["DIMENSIONAL_SCENARIO"] == "drawinglayout" {
            let input = CommandLine.arguments.dropFirst().first(where: { !$0.hasPrefix("-") })
            Task { @MainActor in await Self.drawingLayoutScenario(output: output, input: input) }
            return
        }
        if let output = environment["DIMENSIONAL_SNAPSHOT"], environment["DIMENSIONAL_SCENARIO"] == "materials" {
            Task { @MainActor in await Self.materialsScenario(output: output) }
            return
        }
        if let output = environment["DIMENSIONAL_SNAPSHOT"], environment["DIMENSIONAL_SCENARIO"] == "handles" {
            Task { @MainActor in await Self.handlesScenario(output: output) }
            return
        }
        if let output = environment["DIMENSIONAL_SNAPSHOT"], environment["DIMENSIONAL_SCENARIO"] == "assembly" {
            let input = CommandLine.arguments.dropFirst().first { !$0.hasPrefix("-") }
            Task { @MainActor in await Self.assemblyScenario(output: output, input: input) }
            return
        }
        if let output = environment["DIMENSIONAL_SNAPSHOT"], environment["DIMENSIONAL_SCENARIO"] == "assemble" {
            Task { @MainActor in await Self.assembleScenario(output: output) }
            return
        }
        if let output = environment["DIMENSIONAL_SNAPSHOT"], environment["DIMENSIONAL_SCENARIO"] == "regions" {
            Task { @MainActor in await Self.regionsScenario(output: output) }
            return
        }
        if let output = environment["DIMENSIONAL_SNAPSHOT"], environment["DIMENSIONAL_SCENARIO"] == "datums" {
            Task { @MainActor in await Self.datumScenario(output: output) }
            return
        }
        if let output = environment["DIMENSIONAL_SNAPSHOT"], environment["DIMENSIONAL_SCENARIO"] == "measure" {
            Task { @MainActor in await Self.measureScenario(output: output) }
            return
        }
        if let output = environment["DIMENSIONAL_SNAPSHOT"], environment["DIMENSIONAL_SCENARIO"] == "rebuild" {
            let input = CommandLine.arguments.dropFirst().first { !$0.hasPrefix("-") }
            Task { @MainActor in await Self.rebuildScenario(output: output, input: input) }
            return
        }
        if let output = environment["DIMENSIONAL_SNAPSHOT"], environment["DIMENSIONAL_SCENARIO"] == "glide" {
            Task { @MainActor in await Self.glideScenario(output: output) }
            return
        }
        if environment["DIMENSIONAL_SNAPSHOT"] != nil, DemoScenario.isAsked {
            // The rest is the demo's window's: DemoScenario.run.
            Task { @MainActor in await DemoScenario.start() }
            return
        }
        if let output = environment["DIMENSIONAL_SNAPSHOT"], environment["DIMENSIONAL_SCENARIO"] == "direct" {
            Task { @MainActor in await Self.directScenario(output: output) }
            return
        }
        guard let output = environment["DIMENSIONAL_SNAPSHOT"],
              let input = CommandLine.arguments.dropFirst().first(where: { !$0.hasPrefix("-") })
        else { return }
        Task { @MainActor in
            do {
                let url = URL(fileURLWithPath: input)
                let opened = try DocumentContents.open(url)
                // DIMENSIONAL_SNAPSHOT_SECTION cuts the model open: an axis, a
                // position along it, and "flip" for the other side — "y:12.5:flip".
                var section: SectionPlane?
                if let parts = environment["DIMENSIONAL_SNAPSHOT_SECTION"]?.split(separator: ":"), parts.count >= 2,
                   let axis = SectionPlane.Axis(rawValue: parts[0].lowercased()), let position = Double(parts[1]) {
                    section = SectionPlane(axis: axis, position: position, isFlipped: parts.dropFirst(2).contains("flip"))
                }
                var evaluation = await Evaluator().evaluate(
                    opened.contents, fileName: url.lastPathComponent, section: section
                )
                for warning in evaluation.model.warnings { print("Dimensional: \(warning)") }
                var viewpoint = Viewpoint()
                viewpoint.fit(evaluation.model.bounds)
                if let preset = environment["DIMENSIONAL_SNAPSHOT_VIEW"].flatMap(ViewPreset.init(rawValue:)) {
                    viewpoint.apply(preset)
                }
                // DIMENSIONAL_SNAPSHOT_PROJECTION is perspective or orthographic.
                if let projection = environment["DIMENSIONAL_SNAPSHOT_PROJECTION"].flatMap(Viewpoint.Projection.init(rawValue:)) {
                    viewpoint.projection = projection
                }
                // DIMENSIONAL_SNAPSHOT_FINISHES colors faces by their finish.
                if environment["DIMENSIONAL_SNAPSHOT_FINISHES"] != nil { viewpoint.showsFinishes = true }
                // DIMENSIONAL_SNAPSHOT_ZOOM multiplies the zoom, which is
                // larger further away: 2 moves the camera out, 0.5 in.
                if let zoom = environment["DIMENSIONAL_SNAPSHOT_ZOOM"].flatMap(Float.init) { viewpoint.zoom *= zoom }
                var appearance = CanvasScene.Appearance()
                appearance.isLight = Self.isLight
                appearance.showsFinishes = viewpoint.showsFinishes
                // DIMENSIONAL_SNAPSHOT_STYLE picks the draw style: wireframe,
                // xray, shaded, visualized.
                if let style = environment["DIMENSIONAL_SNAPSHOT_STYLE"].flatMap(Viewpoint.DrawStyle.init(rawValue:)) {
                    viewpoint.drawStyle = style
                    appearance.drawStyle = style
                }
                // DIMENSIONAL_SNAPSHOT_LINES is what a style of surfaces
                // draws over them: any of edges, hidden, sketches. Decals
                // are drawn unless it says nodecals.
                if let lines = environment["DIMENSIONAL_SNAPSHOT_LINES"] {
                    viewpoint.lines = Viewpoint.Lines(
                        edges: lines.contains("edges"), hiddenEdges: lines.contains("hidden"),
                        sketches: lines.contains("sketches"), decals: !lines.contains("nodecals")
                    )
                }
                appearance.lines = viewpoint.lines
                if let part = evaluation.model.parts.first, let face = environment["DIMENSIONAL_SNAPSHOT_FACE"].flatMap(Int.init) {
                    // As the window lights it: in wireframe, by its edges.
                    var picked: Set<DimensionalSubElement> = [DimensionalSubElement(objectID: part.id, element: .face(face))]
                    if viewpoint.drawStyle == .wireframe {
                        picked = DocumentSession.lit(picked, in: evaluation.model, evaluation: evaluation)
                    }
                    appearance.selectedElements = [part.id: Set(picked.map(\.element))]
                }
                // DIMENSIONAL_SNAPSHOT_PICKED=whole has the first part picked
                // whole, as a body picked in the list is.
                if let part = evaluation.model.parts.first, environment["DIMENSIONAL_SNAPSHOT_PICKED"] == "whole" {
                    appearance.selectedObjects = [part.id]
                }
                // DIMENSIONAL_SNAPSHOT_HOVER puts the pointer over a face of
                // the first part, lit as the canvas lights it.
                if let part = evaluation.model.parts.first, let face = environment["DIMENSIONAL_SNAPSHOT_HOVER"].flatMap(Int.init) {
                    appearance.hovered = DimensionalSubElement(objectID: part.id, element: .face(face))
                    if viewpoint.drawStyle == .wireframe {
                        appearance.hoverEdges = [
                            part.id: DocumentSession.edges(around: face, of: part.id, in: evaluation.model, evaluation: evaluation)
                        ]
                    }
                }
                // DIMENSIONAL_SNAPSHOT_SKETCH names a sketch to show as the
                // editor shows it: looked at square on, with the overlay.
                var overlay: SketchSession?
                if let wanted = environment["DIMENSIONAL_SNAPSHOT_SKETCH"],
                   let feature = opened.contents.features.first(where: { $0.isSketch && $0.label == wanted }),
                   case let .sketch(sketch) = feature.kind {
                    let session = DocumentSession()
                    session.beginSketch(feature.id, label: feature.label, sketch: sketch)
                    viewpoint = session.viewpoint
                    overlay = session.editing
                    // Cut open at the sketch's plane, as the editor has it
                    // unless Settings say not to (`-sketchSection NO`).
                    let cut = SectionPlane.shown(
                        chosen: section, sketch: overlay?.plane, cutsAtSketch: session.cutsAtSketch,
                        model: evaluation.model.bounds
                    )
                    if cut != section {
                        evaluation = await Evaluator().evaluate(opened.contents, fileName: url.lastPathComponent, section: cut)
                    }
                    if let part = evaluation.partID(of: feature.id) { appearance.hiddenPart = part }
                    appearance.faintCuts = true
                    if let solver = overlay?.solver {
                        print("Dimensional: \(feature.label): \(SolverStatus.describe(solver).0)")
                    }
                }
                var image: CGImage
                // DIMENSIONAL_SNAPSHOT_RAYTRACE is the ray-traced still
                // instead, after that many passes.
                // DIMENSIONAL_SNAPSHOT_OPTICS is what the inspector says of the
                // light instead: the rays' ends, the spot and its focus.
                if environment["DIMENSIONAL_SNAPSHOT_OPTICS"] != nil {
                    // A form does not draw off screen; its rows in a stack do.
                    let renderer = ImageRenderer(content: VStack(alignment: .leading, spacing: 6) {
                        OpticsReport(analysis: evaluation.optics, source: nil)
                    }.padding(12).frame(width: 300).background(Color(nsColor: .windowBackgroundColor)))
                    renderer.scale = 2
                    guard let drawn = renderer.cgImage else { throw CanvasSnapshot.Failure.noImage }
                    image = drawn
                } else if environment["DIMENSIONAL_SNAPSHOT_THERMAL"] != nil {
                    // DIMENSIONAL_SNAPSHOT_THERMAL is what the inspector says
                    // of a thermal study instead.
                    let renderer = ImageRenderer(content: VStack(alignment: .leading, spacing: 6) {
                        ThermalReport(analysis: evaluation.thermal, part: nil)
                    }.padding(12).frame(width: 320).background(Color(nsColor: .windowBackgroundColor)))
                    renderer.scale = 2
                    guard let drawn = renderer.cgImage else { throw CanvasSnapshot.Failure.noImage }
                    image = drawn
                } else if let stopped = environment["DIMENSIONAL_SNAPSHOT_LIVETRACE"].flatMap(Int.init) {
                    // DIMENSIONAL_SNAPSHOT_LIVETRACE is the canvas's own ray
                    // tracing instead (`LiveRayTracer`), with whatever is
                    // selected marked: the frame it shows that many frames
                    // after the view stopped, having been turned to where
                    // it is over DIMENSIONAL_SNAPSHOT_LIVETRACE_TURNED
                    // frames, as it is while it is worked in.
                    // DIMENSIONAL_SNAPSHOT_LIVETRACE_MOVED=0.5,0,0.2 has
                    // the first solid dragged that far meanwhile, in the
                    // model's radii, as the canvas draws a thing held; and
                    // DIMENSIONAL_SNAPSHOT_LIVETRACE_MOVED_PARTS the first
                    // so many, every other one twice as far.
                    // DIMENSIONAL_SNAPSHOT_LIVETRACE_FADED draws the solids
                    // left where they are fainter, as those outside the
                    // part a thing is dragged in are.
                    viewpoint.aspect = 1.5
                    var moves: [Int: simd_float4x4] = [:]
                    if let far = environment["DIMENSIONAL_SNAPSHOT_LIVETRACE_MOVED"]?.split(separator: ",").compactMap({ Float($0) }),
                       far.count == 3 {
                        let radius = evaluation.model.bounds.radius
                        let solids = evaluation.model.parts.filter { !$0.isSketch }
                        let count = environment["DIMENSIONAL_SNAPSHOT_LIVETRACE_MOVED_PARTS"].flatMap(Int.init) ?? 1
                        for (index, part) in solids.prefix(count).enumerated() {
                            var move = matrix_identity_float4x4
                            move.columns.3 = SIMD4(SIMD3(far[0], far[1], far[2]) * radius * (index % 2 == 0 ? 1 : 2), 1)
                            moves[part.id] = move
                        }
                    }
                    var faded = Set<Int>()
                    if environment["DIMENSIONAL_SNAPSHOT_LIVETRACE_FADED"] != nil {
                        faded = Set(evaluation.model.parts.filter { !$0.isSketch && moves[$0.id] == nil }.map(\.id))
                    }
                    image = try LiveRayTracer.still(
                        model: evaluation.model, viewpoint: viewpoint, hiddenPart: appearance.hiddenPart,
                        marks: LiveRayTracer.Marks(
                            selectedObjects: appearance.selectedObjects,
                            selectedElements: appearance.selectedElements, hovered: appearance.hovered,
                            faded: faded
                        ),
                        isLight: appearance.isLight, width: 1800, height: 1200,
                        turned: environment["DIMENSIONAL_SNAPSHOT_LIVETRACE_TURNED"].flatMap(Int.init) ?? 0,
                        stopped: stopped, moves: moves
                    )
                } else if let passes = environment["DIMENSIONAL_SNAPSHOT_RAYTRACE"].flatMap(Int.init) {
                    viewpoint.aspect = 1.5
                    let tracer = try RayTracer(
                        model: evaluation.model, viewpoint: viewpoint, hiddenPart: appearance.hiddenPart,
                        width: 900, height: 600
                    )
                    let began = Date()
                    while tracer.samples < passes { await tracer.accumulate(passes: 8) }
                    NSLog("Dimensional: ray traced %d passes in %.2f s", tracer.samples, Date().timeIntervalSince(began))
                    guard let traced = tracer.image() else { throw CanvasSnapshot.Failure.noImage }
                    image = traced
                } else {
                    // The one scene through every appearance asked for.
                    let scene = CanvasScene()
                    for isLight in Self.appearances.dropLast() {
                        var earlier = appearance
                        earlier.isLight = isLight
                        _ = try await CanvasSnapshot.render(
                            evaluation.model, viewpoint: viewpoint, appearance: earlier, scene: scene
                        )
                    }
                    image = try await CanvasSnapshot.render(
                        evaluation.model, viewpoint: viewpoint, appearance: appearance, scene: scene
                    )
                }
                if let overlay {
                    let size = CGSize(width: image.width, height: image.height)
                    let renderer = ImageRenderer(content: SketchOverlay(
                        session: overlay, pointer: SketchPointer(), viewpoint: viewpoint, model: evaluation.model
                    ).frame(width: size.width, height: size.height)
                        .environment(\.colorScheme, Self.isLight ? .light : .dark))
                    renderer.scale = 1
                    if let drawn = renderer.cgImage,
                       let context = CGContext(
                           data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                           space: CGColorSpace(name: CGColorSpace.sRGB)!,
                           bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                       ) {
                        let whole = CGRect(x: 0, y: 0, width: image.width, height: image.height)
                        context.draw(image, in: whole)
                        context.draw(drawn, in: whole)
                        image = context.makeImage() ?? image
                    }
                }
                CanvasSnapshot.writePNG(image, to: URL(fileURLWithPath: output))
                print("Dimensional: wrote \(output), \(evaluation.model.parts.count) part(s), highlights \(CanvasMaterials.highlightsAvailable)")
                exit(0)
            } catch {
                print("Dimensional: snapshot failed: \(error)")
                exit(1)
            }
        }
    }

    /// The appearances asked for, in order: true for light.
    private static let appearances: [Bool] = (ProcessInfo.processInfo.environment["DIMENSIONAL_SNAPSHOT_APPEARANCE"] ?? "")
        .split(separator: ",").compactMap { $0 == "light" ? true : $0 == "dark" ? false : nil }

    /// Whether the pictures are of the light canvas: as asked, or else as
    /// the system has it.
    @MainActor
    static var isLight: Bool {
        appearances.last ?? (NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua)
    }

    @MainActor
    private static var palette: CanvasPalette { .of(light: isLight) }

    /// Makes a drawing the way the window does — the same session and the
    /// same sheet view — of a small bracket, or of the model named: the
    /// usual four views, then a section of Front. Writes a picture of the
    /// sheet with its rails at each step, in the light and in the dark, the
    /// sheet as PDF and SVG, and the document as a package to open again.
    ///
    ///     DIMENSIONAL_SCENARIO=drawing DIMENSIONAL_SNAPSHOT=out Dimensional [model]
    ///
    /// With `cutting`, it stops after the views and makes sections by
    /// pointing instead, through the steps the sheet's gestures take: a
    /// cutting line drawn between two middles of Front and the section
    /// dragged out by an arrow, then a free line and a section below.
    ///
    ///     DIMENSIONAL_SCENARIO=sectionline DIMENSIONAL_SNAPSHOT=out Dimensional [model]
    @MainActor
    private static func drawingScenario(output: String, input: String?, cutting: Bool = false, breaking: Bool = false) async {
        func fail(_ why: String) -> Never {
            print("Dimensional: scenario failed: \(why)")
            exit(1)
        }
        let document = DimensionalDocument()
        do {
            if let input {
                document.contents = try DocumentContents.open(URL(fileURLWithPath: input)).contents
            } else {
                document.contents = try DocumentContents(script: """
                Body = body() {
                  block = box(length = 60, width = 40, height = 12, position = [30, 20, 6])
                  drill = cylinder(radius = 8, height = 12, position = [32, 20, 6], union = false)
                  plate = cut(drill)
                  boss = cylinder(radius = 6, height = 22, position = [11, 20, 23], union = false)
                  bracket = union(boss)
                }
                """)
            }
        } catch {
            fail(error.localizedDescription)
        }
        let session = DocumentSession()
        let size = CGSize(width: 1300, height: 860)
        func settle() async {
            session.rebuild(document.contents, fileName: "Scenario")
            session.refreshDrawing(in: document.contents)
            try? await Task.sleep(for: .milliseconds(30))
            while session.isBuilding || session.isProjecting { try? await Task.sleep(for: .milliseconds(10)) }
        }
        func change(_ change: (inout Drawing) -> Void) {
            guard let index = document.contents.drawings.firstIndex(where: { $0.id == session.openDrawing }) else { return }
            change(&document.contents.drawings[index])
        }
        var step = 0
        func shot(_ name: String, dark: Bool = false) async {
            await settle()
            step += 1
            guard let drawing = document.contents.drawing(session.openDrawing) else { fail("no drawing is open") }
            let window = DocumentView(document: document, session: session)
            let content = DrawingSheetView(drawing: drawing, session: session) { _, _ in }
                .overlay { window.drawingChrome }
                .frame(width: size.width, height: size.height)
                .background(Color(nsColor: .windowBackgroundColor))
                .environment(\.colorScheme, dark ? .dark : .light)
            let host = NSHostingView(rootView: content)
            host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            host.frame = CGRect(origin: .zero, size: size)
            let frame = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            frame.contentView = host
            host.layoutSubtreeIfNeeded()
            try? await Task.sleep(for: .milliseconds(200))
            guard let drawn = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { fail("nothing was drawn") }
            host.cacheDisplayLessGlass(in: host.bounds, to: drawn)
            guard let image = drawn.cgImage else { fail("nothing was drawn") }
            let path = "\(output)-\(step)-\(name).png"
            CanvasSnapshot.writePNG(image, to: URL(fileURLWithPath: path))
            print("Dimensional: wrote \(path)")
        }

        await settle()
        // Of every solid that stands on its own, as New Drawing has it
        // with nothing selected.
        let solids = document.contents.features.filter {
            !$0.isSketch && !$0.isPart && session.state(of: $0.id)?.isConsumed == false && session.state(of: $0.id)?.error == nil
        }.map(\.id)
        guard !solids.isEmpty else { fail("there is no solid to draw") }
        let began = Date()
        let made = document.contents.addDrawing(of: solids, extents: session.extents(of: solids), date: "2026-01-01")
        session.openDrawing = made.id
        session.picksProjections = true
        await shot("projections")
        // Tipped up a quarter turn by the arrow above Front, and back.
        if let index = document.contents.drawings.firstIndex(where: { $0.id == made.id }) {
            let extents = session.extents(of: solids)
            document.contents.drawings[index].turn(.up, extents: extents)
            await settle()
            await shot("turned")
            document.contents.drawings[index] = made
            await settle()
        }
        var lines = 0, hidden = 0
        for view in session.drawingGeometry.views.values {
            lines += view.lines.count
            hidden += view.lines.count { $0.isHidden }
        }
        print(String(
            format: "Dimensional: %d views, %d lines of which %d hidden, in %.2f s",
            session.drawingGeometry.views.count, lines, hidden, Date().timeIntervalSince(began)
        ))

        session.picksProjections = false
        guard let front = made.view(showing: .front) else { fail("the drawing has no front view") }
        if breaking {
            // The sheet itself, drawn straight, and the bands a press takes
            // hold of outlined.
            let geometry = session.drawingGeometry
            func sheetShot(_ name: String) {
                guard let drawing = document.contents.drawing(session.openDrawing) else { fail("the drawing went away") }
                let sheet = drawing.resolved(in: geometry).rendered(geometry)
                let perMillimeter = 5.0
                let width = Int(sheet.size.x * perMillimeter), height = Int(sheet.size.y * perMillimeter)
                guard let context = CGContext(
                    data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                ) else { fail("no room to draw the sheet") }
                context.setFillColor(.white)
                context.fill(CGRect(x: 0, y: 0, width: width, height: height))
                context.scaleBy(x: perMillimeter, y: perMillimeter)
                sheet.draw(in: context, ink: .black)
                context.setStrokeColor(CGColor(red: 0.9, green: 0.3, blue: 0.1, alpha: 1))
                context.setLineWidth(0.2)
                for band in sheet.breakBands {
                    context.stroke(CGRect(
                        x: band.extent.low.x, y: band.extent.low.y, width: band.extent.size.x, height: band.extent.size.y
                    ))
                }
                guard let image = context.makeImage() else { fail("nothing was drawn") }
                let path = "\(output)-sheet-\(name).png"
                CanvasSnapshot.writePNG(image, to: URL(fileURLWithPath: path))
                print("Dimensional: wrote \(path) at \(Drawing.scaleText(drawing.scale)), \(drawing.breaks.map { "\($0.axis.rawValue) \($0.from)–\($0.to)" })")
            }
            // A break across Front where the part is plain, and what is in
            // line with it, picked.
            var added: Drawing.Break?
            change { added = $0.addBreak(on: front.id, along: .x, in: geometry) }
            guard let made = added else { fail("Front could not be broken along x") }
            session.drawingBreak = made.id
            await shot("break")
            sheetShot("break")
            // Taken off again, and broken instead to fit a larger scale.
            change { drawing in drawing.changeBreaks(in: geometry) { $0.breaks = [] } }
            var fitted: Double?
            change { drawing in
                fitted = drawing.breakToFit(front.id, along: .x, in: geometry)
                drawing.arrangeDimensions(in: geometry)
            }
            if fitted == nil { print("Dimensional: no larger scale fits") }
            session.drawingBreak = nil
            await shot("break-fit")
            sheetShot("fit")
            // A section along the part, broken with it, hatched up to its
            // break lines.
            change { drawing in
                guard let cut = drawing.addSection(of: front.id, axis: .z, in: geometry) else { return }
                drawing.changeBreaks(in: geometry) { drawing in
                    for index in drawing.breaks.indices { drawing.breaks[index].views.append(cut.id) }
                }
            }
            await settle()
            sheetShot("section")
            exit(0)
        }
        if cutting {
            var drawing: Drawing {
                guard let drawing = document.contents.drawing(session.openDrawing) else { fail("the drawing went away") }
                return drawing
            }
            // As big as `DrawingSheetView` draws the sheet at this size.
            let paper = made.sheet.extent
            let reach = SectionReach(perPoint: 1 / min((size.width - 170) / paper.x, (size.height - 120) / paper.y))
            let lines = session.drawingGeometry
            guard let box = lines.views[front.id] else { fail("Front has no lines") }
            let scale = made.scale
            // The tool taken up, and the pointer near the middle of an
            // edge at the top of Front, a few points off it.
            session.toggleSectioning()
            // The middles of two edges, one above the other, as near the
            // middle of Front as there are.
            let middles = drawing.references(in: lines).filter { $0.view == front.id && $0.kind == .middle }
            let column = middles.filter { other in middles.contains { $0 != other && abs($0.position.x - other.position.x) < 1e-6 } }
            let across = column.map { abs($0.position.x - front.position.x) }.min() ?? 0
            let stack = column.filter { abs(abs($0.position.x - front.position.x) - across) < 1e-6 }.sorted { $0.position.y > $1.position.y }
            guard let above = stack.first, let below = stack.last, stack.count > 1 else { fail("Front has no two middles in line") }
            let off = SIMD2(3, 2) * reach.perPoint
            session.sectionHover(at: above.position + off)
            await shot("cut-hover")
            // Pressed there and dragged to the edge below.
            guard let line = session.sectionPress(at: above.position + off, reach: reach) else { fail("the press took hold of nothing") }
            session.sectionDrag(line, to: below.position - off)
            await shot("cut-line")
            session.sectionRelease(line, at: below.position - off, dragged: true, in: drawing, reach: reach) { _, edit in change(edit) }
            guard let drawn = session.sectionDraft?.line else { fail("no cutting line was drawn") }
            guard drawn.caught.count == 2, abs(drawn.from.x - above.position.x) < 1e-6 else { fail("the line was not caught by both edges") }
            print("Dimensional: cutting line square to \(drawn.axis.title) at \(drawn.position), caught by \(drawn.caught.map(\.kind.title))")
            // The pointer over the arrow on the right, where the sheet has
            // room, which is then dragged out that way.
            guard let arrow = session.sectionArrows(reach: reach).first(where: { $0.side * drawn.across.x > 0 }) else { fail("the line has no arrows") }
            session.sectionHover(at: arrow.at)
            await shot("cut-arrows")
            guard let hold = session.sectionPress(at: arrow.at, reach: reach), case .arrow = hold else { fail("the arrow was not taken hold of") }
            let out = SIMD2(front.position.x + (box.high.x * scale + Drawing.gap) * 2.2, arrow.at.y + 9)
            session.sectionDrag(hold, to: out)
            await shot("cut-placing")
            await shot("cut-placing-dark", dark: true)
            session.sectionRelease(hold, at: out, dragged: true, in: drawing, reach: reach) { _, edit in change(edit) }
            guard !session.sectioning, let first = drawing.view(session.drawingView), let cut = first.section
            else { fail("the section was not set down") }
            guard abs(first.position.y - front.position.y) < 1e-9, cut.isFlipped == (drawing.angle == .first)
            else { fail("the section is not in line with Front, or looks the wrong way") }
            print("Dimensional: section \(first.name) square to \(cut.axis.title) at \(cut.position), flipped \(cut.isFlipped), at \(first.position)")
            await shot("cut-section")

            // Again, away from every corner and middle: a level line at a
            // round height, and its section dragged out above.
            session.toggleSectioning()
            let from = front.position + SIMD2(box.low.x * 0.62, box.low.y * 0.43) * scale
            let to = front.position + SIMD2(box.high.x * 0.7, box.low.y * 0.5) * scale
            session.sectionHover(at: from)
            guard let free = session.sectionPress(at: from, reach: reach) else { fail("the press took hold of nothing") }
            session.sectionDrag(free, to: to)
            await shot("cut-free")
            session.sectionRelease(free, at: to, dragged: true, in: drawing, reach: reach) { _, edit in change(edit) }
            guard let level = session.sectionDraft?.line, level.caught.isEmpty else { fail("the free line was not drawn") }
            print("Dimensional: free line square to \(level.axis.title) at \(level.position)")
            // Escape lets the line go and then the tool; taken up again,
            // the same line is drawn by two clicks.
            session.sectionEscape()
            guard session.sectioning, session.sectionDraft?.line == nil else { fail("Escape did not let go of the line alone") }
            guard let click = session.sectionPress(at: from, reach: reach) else { fail("the click took hold of nothing") }
            session.sectionRelease(click, at: from, dragged: false, in: drawing, reach: reach) { _, edit in change(edit) }
            guard session.sectionDraft?.start != nil, session.sectionDraft?.line == nil else { fail("a click did not begin a line") }
            session.sectionHover(at: to)
            guard let second = session.sectionPress(at: to, reach: reach) else { fail("the second click took hold of nothing") }
            session.sectionRelease(second, at: to, dragged: false, in: drawing, reach: reach) { _, edit in change(edit) }
            guard session.sectionDraft?.line == level else { fail("two clicks did not draw the line a drag did") }
            guard let up = session.sectionArrows(reach: reach).first(where: { $0.side * level.across.y > 0 }),
                  let upper = session.sectionPress(at: up.at, reach: reach)
            else { fail("the level line has no arrow above it") }
            let over = SIMD2(up.at.x + 12, front.position.y + (box.high.y * scale + Drawing.gap) * 2.4)
            session.sectionDrag(upper, to: over)
            await shot("cut-above")
            session.sectionRelease(upper, at: over, dragged: true, in: drawing, reach: reach) { _, edit in change(edit) }
            guard let last = drawing.view(session.drawingView), last.section != nil, abs(last.position.x - front.position.x) < 1e-9
            else { fail("the second section was not set down over Front") }
            session.drawingView = nil
            await shot("cut-done")
            await shot("cut-done-dark", dark: true)

            // The first section dragged out and up: out, it goes alone;
            // up, its row comes with it and Top stays where it was.
            let top = drawing.view(showing: .top)?.position
            change { $0.move(view: first.id, to: first.position + SIMD2(12, 16), within: 6 * reach.perPoint) }
            guard let carried = drawing.view(first.id), let moved = drawing.view(front.id),
                  abs(carried.position.y - moved.position.y) < 1e-9, abs(moved.position.y - front.position.y - 16) < 1e-9,
                  abs(moved.position.x - front.position.x) < 1e-9, drawing.view(showing: .top)?.position == top
            else { fail("the section did not carry its row") }
            session.drawingView = first.id
            await shot("cut-row")
            session.drawingView = nil

            // A sloped cut: the second section makes way, and a line is
            // drawn from one corner of Front to another.
            change { $0.remove(view: last.id) }
            await settle()
            session.toggleSectioning()
            let corners = drawing.references(in: session.drawingGeometry).filter { $0.view == front.id && $0.kind == .corner }
            guard let low = corners.min(by: { $0.position.x + $0.position.y < $1.position.x + $1.position.y }),
                  let far = corners.max(by: { $0.position.x + $0.position.y * 0.01 < $1.position.x + $1.position.y * 0.01 })
            else { fail("Front has no corners") }
            session.sectionHover(at: low.position + off)
            guard let slant = session.sectionPress(at: low.position + off, reach: reach) else { fail("the press took hold of nothing") }
            session.sectionDrag(slant, to: far.position - off)
            await shot("cut-slope-line")
            session.sectionRelease(slant, at: far.position - off, dragged: true, in: drawing, reach: reach) { _, edit in change(edit) }
            guard let sloped = session.sectionDraft?.line, sloped.tilt != 0, sloped.caught.count == 2 else { fail("no sloped line was drawn") }
            print("Dimensional: sloped line \(sloped.tilt)° off square to \(sloped.axis.title)")
            guard let outward = session.sectionArrows(reach: reach).first(where: { $0.side * sloped.across.y > 0 }),
                  let pull = session.sectionPress(at: outward.at, reach: reach)
            else { fail("the sloped line has no arrow above it") }
            let beyond = outward.at + sloped.across * outward.side * 82 + SIMD2(6, 0)
            session.sectionDrag(pull, to: beyond)
            await shot("cut-slope-placing")
            session.sectionRelease(pull, at: beyond, dragged: true, in: drawing, reach: reach) { _, edit in change(edit) }
            guard let aslant = drawing.view(session.drawingView), aslant.section?.tilt == sloped.tilt else { fail("the sloped section was not set down") }
            session.drawingView = nil
            await shot("cut-slope-done")
            await shot("cut-slope-done-dark", dark: true)
            guard let sheet = drawing.rendered(session.drawingGeometry).pdf() else { fail("the sheet did not make a PDF") }
            try? sheet.write(to: URL(fileURLWithPath: output + ".pdf"))
            print("Dimensional: \(drawing.views.count) views; wrote \(output).pdf")
            exit(0)
        }
        let geometry = session.drawingGeometry
        var section: UUID?
        change { section = $0.addSection(of: front.id, axis: .x, in: geometry)?.id }
        guard let section else { fail("Front could not be cut") }
        session.drawingView = section
        await shot("section")
        session.drawingView = nil
        let drawn = session.drawingGeometry
        // The drawing dimensions itself from here, and has none of its own.
        var dimensions = 0
        change {
            $0.setAutomatic(true, in: drawn)
            dimensions = $0.resolved(in: drawn).dimensions.count
            if !$0.dimensions.isEmpty { fail("a drawing that dimensions itself kept dimensions of its own") }
        }
        print("Dimensional: \(dimensions) dimensions")
        await shot("dimensions")
        // How it sets lengths out is all there is to change.
        for scheme in [Drawing.Scheme.chain, .ordinate] {
            change { $0.scheme = scheme }
            await shot(scheme.rawValue)
        }
        // A dimension by hand, and the sheet as it is while the next one's
        // edge is picked: the others are the drawing's own from then on.
        change { $0.scheme = .baseline }
        if let top = made.view(showing: .top), let edge = drawn.shapes[top.id]?.first(where: { $0.isWholeCircle }),
           let side = drawn.shapes[top.id]?.first(where: { !$0.isWholeCircle }) {
            change {
                $0.ownDimensions(in: drawn)
                _ = $0.addDimension(of: [side], on: top.id, at: top.position + SIMD2(-42, 0), in: drawn)
            }
            session.measuring = true
            session.measured = [edge]
            session.measuredView = top.id
            // And with the pointer off to one side of it: the dimension a
            // press there would set down.
            session.measurePointer = top.position + SIMD2(26, 22)
            await shot("measure")
            session.measuring = false
        }
        await shot("dark", dark: true)

        guard let drawing = document.contents.drawing(session.openDrawing) else { fail("the drawing went away") }
        let sheet = drawing.rendered(session.drawingGeometry)
        do {
            guard let pdf = sheet.pdf() else { fail("the sheet did not make a PDF") }
            try pdf.write(to: URL(fileURLWithPath: output + ".pdf"))
            try Data(sheet.svg().utf8).write(to: URL(fileURLWithPath: output + ".svg"))
            // Saved and opened again, the drawing is what it was.
            let package = URL(fileURLWithPath: output + ".dimensional")
            try? FileManager.default.removeItem(at: package)
            try DocumentPackage(document.contents).write(to: package)
            let reopened = try DocumentContents.open(package).contents
            guard reopened.drawings.count == 1, DocumentPackage(reopened).files == DocumentPackage(document.contents).files
            else { fail("the drawing did not come back from the package as it was saved") }
            print("Dimensional: wrote \(output).pdf, .svg and .dimensional, which opens to the same drawing")
        } catch {
            fail(error.localizedDescription)
        }
        exit(0)
    }

    /// Models by pointing, the way the window does it — the same session
    /// methods the canvas and the rails call — from an empty document: a
    /// plane picked, a rectangle drawn, the sketch pulled into a block by
    /// its arrow, then a circle on the block's top pushed in as a hole.
    /// Writes a picture of the window's canvas, rails and all, at each step.
    ///
    ///     DIMENSIONAL_SCENARIO=direct DIMENSIONAL_SNAPSHOT=out Dimensional   → out-1-idle.png …
    @MainActor
    private static func directScenario(output: String) async {
        let document = DimensionalDocument()
        let session = DocumentSession()
        session.commit = { _, change in change(&document.contents) }
        let size = CGSize(width: 1200, height: 800)
        session.viewpoint.aspect = Float(size.width / size.height)

        func settle() async {
            // Whatever is being shown: the document, or a tool's preview of it.
            if session.tool == nil { session.rebuild(document.contents, fileName: "Scenario") }
            try? await Task.sleep(for: .milliseconds(20))
            while session.isBuilding { try? await Task.sleep(for: .milliseconds(5)) }
        }
        var step = 0
        func shot(_ name: String) async {
            await settle()
            step += 1
            // One view for the canvas and what is drawn over it, though the
            // camera may be on its way somewhere.
            let viewpoint = session.viewpoint
            var appearance = CanvasScene.Appearance(
                drawStyle: session.viewpoint.drawStyle, selectedObjects: session.selectedParts
            )
            appearance.isLight = Self.isLight
            appearance.lines = session.viewpoint.lines
            for element in session.subSelection {
                appearance.selectedElements[element.objectID, default: []].insert(element.element)
            }
            if let editing = session.editing { appearance.hiddenPart = session.evaluation.partID(of: editing.featureID) }
            do {
                let canvas = try await CanvasSnapshot.render(
                    session.model, viewpoint: viewpoint, appearance: appearance, size: size
                )
                let over = ZStack {
                    if let editing = session.editing {
                        SketchGridOverlay(plane: editing.plane, viewpoint: viewpoint, model: session.model)
                        SketchOverlay(session: editing, pointer: session.pointer, viewpoint: viewpoint, model: session.model)
                    }
                    DocumentView(document: document, session: session).chrome
                }
                .frame(width: size.width, height: size.height)
                let host = NSHostingView(rootView: over)
                host.frame = CGRect(origin: .zero, size: size)
                let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
                window.isOpaque = false
                window.backgroundColor = .clear
                window.contentView = host
                host.layoutSubtreeIfNeeded()
                try? await Task.sleep(for: .milliseconds(120))
                var image = canvas
                if let drawn = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                    host.cacheDisplayLessGlass(in: host.bounds, to: drawn)
                    if let chrome = drawn.cgImage,
                       let context = CGContext(
                           data: nil, width: canvas.width, height: canvas.height, bitsPerComponent: 8, bytesPerRow: 0,
                           space: CGColorSpace(name: CGColorSpace.sRGB)!,
                           bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                       ) {
                        let whole = CGRect(x: 0, y: 0, width: canvas.width, height: canvas.height)
                        context.draw(canvas, in: whole)
                        context.draw(chrome, in: whole)
                        image = context.makeImage() ?? canvas
                    }
                }
                let path = "\(output)-\(step)-\(name).png"
                CanvasSnapshot.writePNG(image, to: URL(fileURLWithPath: path))
                print("Dimensional: wrote \(path)")
            } catch {
                print("Dimensional: scenario failed: \(error.localizedDescription)")
                exit(1)
            }
        }
        func volume() -> String {
            let solids = document.contents.features.filter { !$0.isSketch && session.state(of: $0.id)?.isConsumed == false }
            return solids.map { String(format: "%@ %.3f", $0.label, session.state(of: $0.id)?.info?.volume ?? -1) }
                .joined(separator: ", ")
        }
        func fail(_ why: String) -> Never {
            print("Dimensional: scenario failed: \(why)")
            exit(1)
        }
        /// Takes hold of the arrow and pulls it to `distance`.
        func pull(to distance: Double) async {
            // The view comes round to show the arrow from the side at the
            // pace Settings gives it, a second unless that is changed, and
            // until it has the arrow points at the eye: wait for it to rest.
            if let normal = session.tool?.normal {
                var facing = session.viewpoint.direction, still = 0
                for _ in 0..<300 {
                    let isEndOn = abs(simd_dot(facing, SIMD3<Float>(normal))) > 0.92
                    if !isEndOn, still >= 4 { break }
                    try? await Task.sleep(for: .milliseconds(30))
                    let now = session.viewpoint.direction
                    still = simd_distance(now, facing) < 1e-6 ? still + 1 : 0
                    facing = now
                }
            }
            guard let tool = session.tool, let handle = session.toolHandle(in: size) else { fail("no arrow to pull") }
            guard session.toolPress(at: handle, in: size) else { fail("the arrow could not be taken hold of") }
            let end = tool.anchor + tool.normal * distance
            guard let to = session.viewpoint.project(SIMD3<Float>(end), in: size, model: session.model) else {
                fail("the pull ends off screen")
            }
            session.toolDrag(to: CGPoint(x: (handle.x + to.x) / 2, y: (handle.y + to.y) / 2), in: size, ended: false)
            session.toolDrag(to: to, in: size, ended: true)
            await settle()
        }

        await shot("idle")
        // The empty scene's axes and floor, drawn to a picture of their own
        // as the grids below are.
        do {
            let overlay = EmptySceneOverlay(viewpoint: session.viewpoint, model: session.model)
                .frame(width: size.width, height: size.height)
                .background(Self.palette.canvasColor)
                .environment(\.colorScheme, Self.isLight ? .light : .dark)
            let renderer = ImageRenderer(content: overlay)
            renderer.scale = 2
            if let tiff = renderer.nsImage?.tiffRepresentation,
               let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                try? png.write(to: URL(fileURLWithPath: output + "-empty.png"))
            }
        }

        // Sketch: the three planes are offered; the level one is taken.
        session.startSketch()
        let side = DocumentSession.tileSize(forRadius: session.viewpoint.radius(in: session.model))
        let corners = PrincipalPlane.xy.tile(size: side, toward: session.viewpoint.direction)
        let center = corners.reduce(SIMD3<Float>.zero, +) / 4
        guard let tile = session.viewpoint.project(center, in: size, model: session.model) else { fail("no plane tile on screen") }
        session.planeHover(at: tile, in: size)
        print("Dimensional: plane under the pointer: \(session.planePick?.hovered?.planeName ?? "none")")
        await shot("plane")
        // The overlay is not part of the canvas's picture, so the grid of
        // the hovered plane is drawn to one of its own.
        if let pick = session.planePick {
            let overlay = PlanePickOverlay(pick: pick, viewpoint: session.viewpoint, model: session.model)
                .frame(width: size.width, height: size.height)
                .background(Self.palette.canvasColor)
                .environment(\.colorScheme, Self.isLight ? .light : .dark)
            let renderer = ImageRenderer(content: overlay)
            renderer.scale = 2
            if let tiff = renderer.nsImage?.tiffRepresentation,
               let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                try? png.write(to: URL(fileURLWithPath: output + "-grid.png"))
            }
        }
        guard session.planeClick(at: tile, in: size, face: nil), session.editing != nil else { fail("no sketch opened on the plane") }
        // The view turns to face the plane, the grid on it all the way:
        // drawn to pictures of their own, as the plane's grid is above.
        func gridShot(_ name: String) {
            guard let editing = session.editing else { return }
            let viewpoint = session.viewpoint
            let overlay = ZStack {
                SketchGridOverlay(plane: editing.plane, viewpoint: viewpoint, model: session.model)
                SketchOverlay(session: editing, pointer: session.pointer, viewpoint: viewpoint, model: session.model)
            }
            .frame(width: size.width, height: size.height)
            .background(Self.palette.canvasColor)
            .environment(\.colorScheme, Self.isLight ? .light : .dark)
            let renderer = ImageRenderer(content: overlay)
            renderer.scale = 2
            if let tiff = renderer.nsImage?.tiffRepresentation,
               let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                try? png.write(to: URL(fileURLWithPath: "\(output)-grid-\(name).png"))
            }
        }
        try? await Task.sleep(for: .milliseconds(150))
        gridShot("turning")
        try? await Task.sleep(for: .milliseconds(600))
        gridShot("square")

        session.editing?.tool = .rectangle
        session.sketchClick(at: SIMD2(-10, -10), tolerance: 0.5, count: 1)
        session.sketchClick(at: SIMD2(10, 10), tolerance: 0.5, count: 1)
        session.editing?.tool = .select
        session.editing?.selected = [.curve(0), .curve(2)]
        print("Dimensional: rectangle: \(session.editing?.geometry.count ?? 0) pieces, \(session.editing?.constraints.count ?? 0) constraints")
        await shot("sketch")
        gridShot("sketch")

        session.exitSketch()
        await shot("selected")

        // Where clicks go in the window: the rails are drawn over the
        // canvas's input layer, and must take their own and no others.
        do {
            let stack = ZStack {
                CanvasInputLayer(ignoring: .zero, dragTracksPointer: false) { _ in }
                DocumentView(document: document, session: session).chrome
            }
            .frame(width: size.width, height: size.height)
            let host = NSHostingView(rootView: stack)
            host.frame = CGRect(origin: .zero, size: size)
            let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            try? await Task.sleep(for: .milliseconds(150))
            func under(_ x: CGFloat, _ y: CGFloat) -> String {
                // From the top left, as the pictures are.
                let point = host.isFlipped ? CGPoint(x: x, y: y) : CGPoint(x: x, y: size.height - y)
                guard let view = host.hitTest(point) else { return "nothing" }
                return view is CanvasInputView ? "the canvas" : view === host ? "the rails" : String(describing: type(of: view))
            }
            print("Dimensional: a click in the middle of the canvas goes to \(under(600, 400))")
            print("Dimensional: a click beside the rail, on the canvas, goes to \(under(300, 200))")
            print("Dimensional: a click on the Extrude tile goes to \(under(22, 351))")
        }

        document.contents.values = "height = 8.6 mm"
        session.beginExtrude(in: document.contents)
        guard session.tool != nil else { fail("the sketch could not be extruded") }
        await shot("extrude")
        await pull(to: 5)
        print(String(format: "Dimensional: pulled to %.2f — %@", session.tool?.distance ?? 0, session.tool?.resultTitle ?? ""))
        // The distance typed in the panel as a named value, worked out as
        // the panel's field works it out, and kept with the block.
        guard let tool = session.tool,
              let typed = try? ValueContext(contents: tool.contents, feature: tool.feature.id).entry("height", unit: "mm")
        else { fail("the panel could not work out a named value") }
        session.updateTool { $0.distance = typed.value; $0.distanceFormula = typed.formula }
        print(String(format: "Dimensional: typed height — %.2f, kept as %@", session.tool?.distance ?? 0, session.tool?.distanceFormula ?? "nothing"))
        await shot("pulled")

        // The distance beside the arrow, typed over in place: a click there
        // goes to the label and not the canvas, opens the field the sketch
        // dimensions are typed in, and Return hands what was typed to the
        // tool as the panel's field does.
        do {
            session.updateTool { $0.distance = 5; $0.distanceFormula = nil }
            await settle()
            guard let tool = session.tool,
                  let from = session.viewpoint.project(SIMD3<Float>(tool.anchor), in: size, model: session.model),
                  let to = session.viewpoint.project(SIMD3<Float>(tool.tip), in: size, model: session.model)
            else { fail("the arrow is off screen") }
            let label = CGPoint(x: (from.x + to.x) / 2 + 34, y: (from.y + to.y) / 2)
            // The arrow and its label alone, as the window draws them over
            // the canvas (pictures made off screen leave such overlays out).
            let handle = ZStack {
                CanvasInputLayer(ignoring: .zero, dragTracksPointer: false) { _ in }
                Watching { if let tool = session.tool {
                    ExtrudeHandle(
                        tool: tool, viewpoint: session.viewpoint, model: session.model,
                        isEditing: Binding(get: { session.editsToolDistance }, set: { session.editsToolDistance = $0 })
                    ) { session.updateTool($0) }
                    .environment(\.valueContext, ValueContext(contents: tool.contents, feature: tool.feature.id, report: session.values))
                } }
            }
            .frame(width: size.width, height: size.height)
            let host = NSHostingView(rootView: handle)
            host.frame = CGRect(origin: .zero, size: size)
            let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
            window.contentView = host
            window.makeKeyAndOrderFront(nil)
            host.layoutSubtreeIfNeeded()
            try? await Task.sleep(for: .milliseconds(200))
            func under(_ at: CGPoint) -> String {
                // `hitTest` takes the point in the window's own, unflipped terms.
                host.hitTest(CGPoint(x: at.x, y: size.height - at.y)) is CanvasInputView ? "the canvas" : "the label"
            }
            print("Dimensional: a click on the distance label goes to \(under(label)); on the arrow's head, to \(under(to))")
            /// Opens the label and waits for its field to take the keyboard.
            func open() async -> NSTextView {
                session.editsToolDistance = true
                for _ in 0..<40 {
                    try? await Task.sleep(for: .milliseconds(25))
                    if let field = window.firstResponder as? NSTextView { return field }
                }
                fail("the distance label did not open for typing")
            }
            let field = await open()
            print("Dimensional: distance label opened with \(field.string)")
            field.selectAll(nil)
            field.insertText("height + 1 mm", replacementRange: field.selectedRange())
            field.insertNewline(nil)
            try? await Task.sleep(for: .milliseconds(100))
            await settle()
            print(String(format: "Dimensional: typed over the label — %.2f, kept as %@, still open: %@",
                         session.tool?.distance ?? 0, session.tool?.distanceFormula ?? "nothing",
                         session.editsToolDistance ? "yes" : "no"))
            // Escape gives up and changes nothing.
            let again = await open()
            print("Dimensional: opened again with \(again.string)")
            again.selectAll(nil)
            again.insertText("99", replacementRange: again.selectedRange())
            again.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
            try? await Task.sleep(for: .milliseconds(100))
            print(String(format: "Dimensional: Escape on the label — %.2f, still open: %@",
                         session.tool?.distance ?? 0, session.editsToolDistance ? "yes" : "no"))
            window.orderOut(nil)
            // Back to the value the rest of the scenario expects.
            session.updateTool { $0.distance = typed.value; $0.distanceFormula = typed.formula }
        }
        session.finishTool()
        await settle()
        print("Dimensional: block: \(volume()) (expected \(20.0 * 20 * 8.6))")
        await shot("block")
        // The block follows the value it was given.
        do { var changed = document.contents; changed.values = "height = 10 mm"; _ = changed.resolveValues(); document.contents = changed }
        await settle()
        print("Dimensional: block at height = 10 mm: \(volume()) (expected \(20.0 * 20 * 10))")
        do { var changed = document.contents; changed.values = "height = 8.6 mm"; _ = changed.resolveValues(); document.contents = changed }
        await settle()

        // A hole: a circle on the top face, pushed in.
        guard let part = session.model.parts.first(where: { !$0.isSketch }),
              let top = part.mesh.vertices.first(where: { $0.normal.z > 0.99 })?.faceID
        else { fail("the block has no top face") }
        session.selection = []
        session.subSelection = [DimensionalSubElement(objectID: part.id, element: .face(Int(top)))]
        await shot("face")
        session.startSketch()
        guard session.editing != nil else { fail("no sketch opened on the face") }
        session.editing?.tool = .circle
        session.sketchClick(at: SIMD2(0, 0), tolerance: 0.5, count: 1)
        session.sketchClick(at: SIMD2(4, 0), tolerance: 0.5, count: 1)
        session.exitSketch()
        await settle()
        session.beginExtrude(in: document.contents)
        guard session.tool != nil else { fail("the circle could not be extruded") }
        await pull(to: -3)
        print(String(format: "Dimensional: pushed to %.2f — %@%@", session.tool?.distance ?? 0, session.tool?.resultTitle ?? "",
                     session.toolFailure.map { " — \($0)" } ?? ""))
        await shot("pushed")
        session.finishTool()
        await settle()
        print(String(format: "Dimensional: with the hole: \(volume()) (expected %.3f)", 20.0 * 20 * 8.6 - Double.pi * 16 * 3))
        for feature in document.contents.features { print("Dimensional: history: \(feature.label) (\(feature.kindTitle))") }
        await shot("hole")
        exit(0)
    }

    /// Drives the sketch editor the way the window does — the same session
    /// methods the canvas and the bar call — on a plate made for the purpose:
    /// a sketch on its top face, a rectangle and a circle drawn with clicks,
    /// dimensions, a drag, and the result pocketed into the plate.
    ///
    ///     DIMENSIONAL_SCENARIO=sketch DIMENSIONAL_SNAPSHOT=out.png Dimensional
    @MainActor
    private static func sketchScenario(output: String) async {
        var contents = DocumentContents()
        var box = Feature.Box()
        box.length = 60
        box.width = 40
        box.height = 8
        box.corner = .identity
        _ = contents.add(.box(box), named: "Plate")

        let session = DocumentSession()
        session.commit = { _, change in change(&contents) }
        func settle() async {
            session.rebuild(contents, fileName: "Scenario")
            while session.isBuilding { try? await Task.sleep(for: .milliseconds(5)) }
        }
        func say(_ step: String) {
            let editing = session.editing
            let status = editing?.solver.map { SolverStatus.describe($0).0 } ?? "no sketch open"
            let refused = session.sketchFailure.map { " — refused: \($0)" } ?? ""
            print("Dimensional: \(step): \(editing?.geometry.count ?? 0) pieces, \(editing?.constraints.count ?? 0) constraints, \(status)\(refused)")
        }
        func click(_ x: Double, _ y: Double) { session.sketchClick(at: SIMD2(x, y), tolerance: 0.5, count: 1) }
        func pick(_ elements: [SketchElement], then command: SketchConstraintCommand) {
            session.editing?.tool = .select
            session.editing?.selected = elements
            session.constrain(command)
        }

        await settle()
        // The plate's top: the flat face that looks up.
        guard let part = session.model.parts.first,
              let top = part.mesh.vertices.first(where: { $0.normal.z > 0.99 })?.faceID
        else {
            print("Dimensional: scenario failed: the plate has no top face")
            exit(1)
        }
        session.subSelection = [DimensionalSubElement(objectID: part.id, element: .face(Int(top)))]
        guard let plane = session.pickedPlane else {
            print("Dimensional: scenario failed: the top face gave no plane")
            exit(1)
        }
        session.newSketch(on: plane, host: session.pickedHost)
        print("Dimensional: sketch plane at z = \(plane.position.z), normal \(plane.zAxis)")

        session.editing?.tool = .rectangle
        click(10.2, 9.7)
        click(41, 30.4)
        say("rectangle")
        session.editing?.tool = .circle
        click(25, 20)
        click(30, 20)
        say("circle")

        pick([.curve(0)], then: .distance)
        pick([.curve(1)], then: .distance)
        pick([.curve(4)], then: .radius)
        say("three dimensions")
        pick([.curve(0)], then: .horizontal)
        say("a constraint the rectangle already holds")

        // Round the dimensions off, as typing them in the inspector would.
        _ = session.changeSketch("Change Dimension") { sketch in
            for constraint in sketch.constraints where constraint.isDimensional {
                try sketch.setDatum(constraint.type == "Radius" ? 6 : (constraint.value > 25 ? 30 : 20), constraint: constraint.id)
            }
        }
        say("dimensions set to 30 x 20, R6")

        // Drag the rectangle by a corner, then the circle by its center.
        session.editing?.tool = .select
        if let corner = session.editing?.geometry.first?.start {
            _ = session.sketchPress(at: corner, tolerance: 0.5)
            session.sketchDrag(to: SIMD2(12, 8), ended: false)
            session.sketchDrag(to: SIMD2(15, 10), ended: true)
        }
        if let center = session.editing?.geometry.last?.center {
            _ = session.sketchPress(at: center, tolerance: 0.5)
            session.sketchDrag(to: SIMD2(30, 20), ended: true)
        }
        say("after dragging")
        if let pieces = session.editing?.geometry {
            let corner = pieces[0].start, circle = pieces[4]
            print(String(format: "Dimensional: rectangle from (%.3f, %.3f), %.3f wide; circle at (%.3f, %.3f) r %.3f",
                         corner.x, corner.y, simd_distance(pieces[0].start, pieces[0].end),
                         circle.center.x, circle.center.y, circle.radius))
        }

        // A dimension's number: dragged somewhere else, then double-clicked
        // and typed over.
        if let editing = session.editing,
           let constraint = editing.constraints.first(where: { $0.type == "Distance" }),
           let layout = SketchDimensionLayout(constraint, in: editing.geometry, unitsPerPoint: 0.5 / 8) {
            _ = session.sketchPress(at: layout.label, tolerance: 0.5)
            session.sketchDrag(to: layout.label + SIMD2(4, -6), ended: true)
            let moved = session.editing?.constraints.first { $0.id == constraint.id }?.labelOffset
            print("Dimensional: dimension \(constraint.id) dragged: offset \(moved.map { String(format: "(%.2f, %.2f)", $0.x, $0.y) } ?? "none")")
            let at = layout.label + SIMD2(4, -6)
            session.sketchClick(at: at, tolerance: 0.5, count: 1)
            session.sketchClick(at: at, tolerance: 0.5, count: 2)
            print("Dimensional: double-click opens dimension \(session.editing?.editingDimension.map(String.init) ?? "none")")
            // As typed into the field: a calculation, kept.
            let typed = "=\(constraint.value) + 2 * 2"
            session.finishDimensionEdit(try? Calculator.entry(typed, unit: constraint.unit))
            let after = session.editing?.constraints.first { $0.id == constraint.id }
            print(String(
                format: "Dimensional: typed %@ over %.1f: now %.1f, keeping %@",
                typed, constraint.value, after?.value ?? -1, after?.formula ?? "nothing"
            ))
            // And back, for the pocket's volume below.
            _ = session.changeSketch("Change Dimension") {
                try $0.setDatum(constraint.value, constraint: constraint.id)
                $0.setFormula(nil, constraint: constraint.id)
            }
        }

        await settle()
        let editing = session.editing
        let viewpoint = session.viewpoint
        var appearance = CanvasScene.Appearance()
        appearance.isLight = Self.isLight
        if let id = editing?.featureID { appearance.hiddenPart = session.evaluation.partID(of: id) }

        // Pocket it into the plate, as Model ▸ Pocket does: onto the body
        // whose face the sketch was started on.
        if let sketch = editing?.featureID {
            session.finishSketch()
            let body = session.sketchHosts[sketch].flatMap { contents.body(containing: $0)?.base }
            guard let made = contents.sweep(sketch, as: .pocket, onto: body ?? session.activeBody(in: contents)) else {
                print("Dimensional: scenario failed: no body to pocket")
                exit(1)
            }
            if case var .extrude(extrude) = made.kind, let index = contents.features.firstIndex(where: { $0.id == made.id }) {
                extrude.extent = .length(5)
                contents.features[index].kind = .extrude(extrude)
            }
            await settle()
            let state = session.state(of: made.id)
            let expected = 60.0 * 40 * 8 - (30 * 20 - Double.pi * 36) * 5
            print(String(format: "Dimensional: pocketed: volume %.3f (expected %.3f)%@",
                         state?.info?.volume ?? -1, expected, state?.error.map { " error: \($0)" } ?? ""))
            func show(_ node: FeatureNode, depth: Int) {
                let pad = String(repeating: "  ", count: depth)
                switch node.content {
                case let .body(label, _, _): print("Dimensional: tree: \(pad)▾ \(label)")
                case let .feature(feature): print("Dimensional: tree: \(pad)\(feature.label) (\(feature.kindTitle))")
                case .constraints: print("Dimensional: tree: \(pad)▾ Constraints")
                }
                for child in node.children { show(child, depth: depth + 1) }
            }
            for node in contents.tree { show(node, depth: 0) }
        }

        do {
            var image = try await CanvasSnapshot.render(session.model, viewpoint: viewpoint, appearance: appearance)
            if let editing {
                let size = CGSize(width: image.width, height: image.height)
                let renderer = ImageRenderer(content: SketchOverlay(
                    session: editing, pointer: SketchPointer(), viewpoint: viewpoint, model: session.model
                ).frame(width: size.width, height: size.height)
                    .environment(\.colorScheme, Self.isLight ? .light : .dark))
                if let drawn = renderer.cgImage,
                   let context = CGContext(
                       data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                   ) {
                    let whole = CGRect(x: 0, y: 0, width: image.width, height: image.height)
                    context.draw(image, in: whole)
                    context.draw(drawn, in: whole)
                    image = context.makeImage() ?? image
                }
            }
            CanvasSnapshot.writePNG(image, to: URL(fileURLWithPath: output))
            print("Dimensional: wrote \(output)")
            exit(0)
        } catch {
            print("Dimensional: scenario failed: \(error.localizedDescription)")
            exit(1)
        }
    }
}
#endif

#if DEBUG
import Foundation
/// Turns the view of a window's document by itself and says how it went:
///
///     DIMENSIONAL_SPIN=6 Dimensional model.FCStd
///
/// The seconds to turn for. What it prints is the time between frames
/// drawn and between turns of the main thread, which is what orbiting by
/// hand feels like, measured, and how many times the window was made
/// again meanwhile: a turn is the canvas's business, and a window that
/// follows it makes its toolbar, rails and lists again at every step.
///
/// With `DIMENSIONAL_SPIN_CHECK=1` it is a test, which `make spin` runs:
/// it fails if the window was made again more than a few times, or if a
/// turn of the main thread took, at the median, more than
/// `DIMENSIONAL_SPIN_LIMIT_MS` (25, where a frame is 16.7).
@MainActor
enum SpinProbe {
    static let seconds = ProcessInfo.processInfo.environment["DIMENSIONAL_SPIN"].flatMap(Double.init)
    static var isAsked: Bool { seconds != nil }
    static var frames: [TimeInterval] = []
    /// The times the window's body has run.
    static var windowsMade = 0
    private static var isRunning = false
    private static let isCheck = ProcessInfo.processInfo.environment["DIMENSIONAL_SPIN_CHECK"] != nil
    private static let limit = ProcessInfo.processInfo.environment["DIMENSIONAL_SPIN_LIMIT_MS"].flatMap(Double.init) ?? 25
    /// The window made again this often in a spin is one that follows it:
    /// a handful is whatever else happened by, hundreds is every step.
    private static let windowsAllowed = 5

    static func run(_ session: DocumentSession) async {
        guard let seconds, !isRunning else { return }
        isRunning = true
        while !session.hasBuilt || session.isBuilding || session.model.parts.isEmpty {
            try? await Task.sleep(for: .milliseconds(200))
        }
        if let style = ProcessInfo.processInfo.environment["DIMENSIONAL_SPIN_STYLE"].flatMap(Viewpoint.DrawStyle.init(rawValue:)) {
            session.viewpoint.drawStyle = style
        }
        // DIMENSIONAL_SPIN_EDGES draws the edges too, to see whether they keep
        // with the surfaces as the view turns.
        if ProcessInfo.processInfo.environment["DIMENSIONAL_SPIN_EDGES"] != nil { session.viewpoint.lines.edges = true }
        // DIMENSIONAL_SPIN_FILLS has the window fill its screen first: what
        // a picture costs goes by how big the canvas is.
        #if os(macOS)
        if ProcessInfo.processInfo.environment["DIMENSIONAL_SPIN_FILLS"] != nil,
           let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }), let screen = window.screen {
            window.setFrame(screen.visibleFrame, display: true)
        }
        #endif
        // Longer, for what is made after the build: DIMENSIONAL_SPIN_SETTLE.
        let settle = ProcessInfo.processInfo.environment["DIMENSIONAL_SPIN_SETTLE"].flatMap(Double.init) ?? 3
        try? await Task.sleep(for: .seconds(settle))
        // DIMENSIONAL_SPIN_RENDERS has a ray-traced render of the model
        // sharpen meanwhile, as one left open in another window does: it
        // has the same graphics to do it with, and is to leave the view
        // that turns its frames.
        var rendering: (tracer: RayTracer, task: Task<Void, Never>, before: Int)?
        if ProcessInfo.processInfo.environment["DIMENSIONAL_SPIN_RENDERS"] != nil,
           let tracer = try? RayTracer(model: session.model, viewpoint: session.viewpoint, width: 2400, height: 1200) {
            let task = Task {
                while !Task.isCancelled { await tracer.accumulate(passes: tracer.samples < 64 ? 8 : 64) }
            }
            // With the view still, to say how fast it sharpens left alone.
            try? await Task.sleep(for: .seconds(3))
            rendering = (tracer, task, tracer.samples)
        }
        FileHandle.standardError.write(Data("spin: begins\n".utf8))
        frames = []
        windowsMade = 0
        var turns: [TimeInterval] = []
        let began = Date()
        var last = began
        while Date().timeIntervalSince(began) < seconds {
            session.viewpoint.azimuth += 0.02
            try? await Task.sleep(for: .milliseconds(4))
            let now = Date()
            turns.append(now.timeIntervalSince(last))
            last = now
        }
        func said(_ name: String, _ times: [TimeInterval]) -> String {
            let sorted = times.sorted()
            guard !sorted.isEmpty else { return "\(name): none" }
            let mean = sorted.reduce(0, +) / Double(sorted.count)
            return String(
                format: "%@: %d in %.1f s, mean %.1f ms, median %.1f ms, 95%% %.1f ms, worst %.1f ms",
                name, sorted.count, seconds, mean * 1000, sorted[sorted.count / 2] * 1000,
                sorted[min(sorted.count - 1, sorted.count * 95 / 100)] * 1000, sorted.last! * 1000
            )
        }
        let triangles = session.model.parts.reduce(0) { $0 + $1.mesh.triangleCount }
        var report = "spin: \(session.model.parts.count) parts, \(triangles) triangles\n"
            + said("spin: frames", frames) + "\n" + said("spin: turns", turns) + "\n"
            + "spin: the window was made again \(windowsMade) times in \(turns.count) turns\n"
        if let rendering {
            let during = rendering.tracer.samples - rendering.before
            try? await Task.sleep(for: .seconds(2))
            let after = rendering.tracer.samples - rendering.before - during
            rendering.task.cancel()
            report += "spin: a render made \(rendering.before) passes in the 3 s before, \(during) meanwhile "
                + "and \(after) in the 2 s after\n"
        }
        var failed = false
        if isCheck {
            let median = turns.isEmpty ? 0 : turns.sorted()[turns.count / 2] * 1000
            if windowsMade > windowsAllowed {
                report += "spin: FAILED: the window follows the view; something in its body reads the viewpoint\n"
                failed = true
            }
            if median > limit {
                report += String(format: "spin: FAILED: a turn takes %.1f ms at the median, over %.0f ms\n", median, limit)
                failed = true
            }
            if !failed { report += "spin: passed\n" }
        }
        FileHandle.standardError.write(Data(report.utf8))
        exit(failed ? 1 : 0)
    }
}

/// Drags a thing of a window's document about by itself, as a hand does,
/// and says what each step of the drag cost:
///
///     DIMENSIONAL_DRAG=4 Dimensional model.dimensional
///
/// The seconds to drag for. It presses on the first solid that can be
/// moved, takes it round a circle, and lets it go. What it prints is the
/// time between frames drawn, how long the main thread worked in each
/// step, and how many times the window and the canvas were made again:
/// a drag is the canvas's business, a matrix a step, and anything else
/// that follows it is paid for at every step.
///
/// With `DIMENSIONAL_DRAG_CHECK=1` it is a test: it fails if the window
/// or the canvas was made again more than a few times, or the main thread
/// worked, at the median, for more than `DIMENSIONAL_DRAG_LIMIT_MS` (4) a
/// step, or if letting go made the window over for more than the change
/// itself: that once, and not again as the build begins and comes in.
/// `DIMENSIONAL_DRAG_STYLE` sets the draw style; in Visualized,
/// where the picture is ray traced through the drag, the thread that
/// makes it says each second how many frames it made, how long each took
/// and the longest a step took it to take up (`RayTraceDriver`).
/// `DIMENSIONAL_DRAG_SNAPS=0` drags with nothing lined up, and
/// `DIMENSIONAL_DRAG_DROPS` picks it up and puts it down that many times
/// more; it is then slid by an arrow of the gizmo that comes up, and
/// `DIMENSIONAL_DRAG_SHOT=out` pictures the window held, held by the arrow
/// and put down. `DIMENSIONAL_DRAG_GLIDE=1` then takes it back where it
/// stood in one step of the document, which the canvas glides it to
/// (MateGlide.swift). `DIMENSIONAL_DRAG_IN_PART=1` drags a thing of a part
/// made active and nothing of the document's own, so that what is outside
/// the part is drawn fainter meanwhile. Letting go edits the document:
/// give it a copy.
@MainActor
enum DragProbe {
    static let seconds = ProcessInfo.processInfo.environment["DIMENSIONAL_DRAG"].flatMap(Double.init)
    static var isAsked: Bool { seconds != nil }
    /// The times the canvas's own body has run.
    static var canvasesMade = 0
    private static var isRunning = false
    private static let isCheck = ProcessInfo.processInfo.environment["DIMENSIONAL_DRAG_CHECK"] != nil
    private static let limit = ProcessInfo.processInfo.environment["DIMENSIONAL_DRAG_LIMIT_MS"].flatMap(Double.init) ?? 4

    static func run(_ session: DocumentSession) async {
        guard let seconds, !isRunning else { return }
        isRunning = true
        func say(_ text: String) { FileHandle.standardError.write(Data("drag: \(text)\n".utf8)) }
        /// The window as the screen has it, where `DIMENSIONAL_DRAG_SHOT`
        /// says to put its pictures.
        func shot(_ name: String) {
            #if os(macOS)
            guard let output = ProcessInfo.processInfo.environment["DIMENSIONAL_DRAG_SHOT"],
                  let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }) else { return }
            let capture = Process()
            capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            capture.arguments = ["-x", "-o", "-l", "\(window.windowNumber)", "\(output)-\(name).png"]
            try? capture.run()
            capture.waitUntilExit()
            #endif
        }
        while !session.hasBuilt || session.isBuilding || session.model.parts.isEmpty {
            try? await Task.sleep(for: .milliseconds(200))
        }
        let environment = ProcessInfo.processInfo.environment
        if let style = environment["DIMENSIONAL_DRAG_STYLE"].flatMap(Viewpoint.DrawStyle.init(rawValue:)) {
            session.viewpoint.drawStyle = style
        }
        try? await Task.sleep(for: .seconds(3))
        let size = session.renderCanvas
        guard size.width > 0 else {
            say("FAILED: the canvas has no size")
            exit(1)
        }
        session.dragsParts = true
        let stoodAs = session.current
        let snaps = environment["DIMENSIONAL_DRAG_SNAPS"] != "0"
        // Snap on the rail is off until it is turned on. It is on here, so
        // that lining up is in what is timed, and what the rail was left at
        // is put back for the next launch.
        let snapLeftAt = UserDefaults.standard.object(forKey: Preference.snapsParts)
        session.snapsParts = snaps
        UserDefaults.standard.set(snapLeftAt, forKey: Preference.snapsParts)
        // A point of a solid nothing is in front of, whose thing can be
        // moved: in the document, or failing that in a part of it made
        // active, as a part's own things are moved.
        var pressed: CGPoint?
        let scopes: [UUID?] = (environment["DIMENSIONAL_DRAG_IN_PART"] == nil ? [nil] : [])
            + session.current.features.filter(\.isPart).map(\.id)
        search: for scope in scopes {
            if let scope { session.makeActive(part: scope) }
            for part in session.model.parts where !part.isSketch {
                let mesh = part.mesh
                let triangles = mesh.indices.count / 3
                for triangle in stride(from: 0, to: triangles, by: max(1, triangles / 40)) {
                    let corners = (0..<3).map { mesh.vertices[Int(mesh.indices[triangle * 3 + $0])].position }
                    guard let at = session.viewpoint.project((corners[0] + corners[1] + corners[2]) / 3, in: size, model: session.model),
                          CGRect(origin: .zero, size: size).insetBy(dx: 120, dy: 120).contains(at) else { continue }
                    if session.thingPress(at: at, in: size, contents: session.current) {
                        pressed = at
                        break search
                    }
                }
            }
        }
        guard let pressed else {
            say("FAILED: nothing here can be dragged")
            exit(1)
        }
        // What it can be lined up with is read in the background.
        try? await Task.sleep(for: .seconds(1))
        let triangles = session.model.parts.reduce(0) { $0 + $1.localMesh.triangleCount }
        say("\(session.model.parts.count) parts, \(triangles) triangles, \(session.viewpoint.drawStyle.rawValue), "
            + "holding \(session.thingHold?.label ?? "nothing"), with \(session.thingHold?.drawn.carried.count ?? 0) solids going along")
        SpinProbe.frames = []
        SpinProbe.windowsMade = 0
        canvasesMade = 0
        CanvasScene.debugSyncs = 0
        var steps: [(took: TimeInterval, worked: TimeInterval, moved: TimeInterval)] = []
        let began = Date()
        var last = began, worked = MainThreadWatch.workedSoFar()
        while Date().timeIntervalSince(began) < seconds {
            let angle = Date().timeIntervalSince(began) * 2
            let point = CGPoint(x: pressed.x + 80 * sin(angle), y: pressed.y + 80 * (1 - cos(angle)))
            let before = MainThreadWatch.workedSoFar()
            session.thingDrag(to: point, in: size, ended: false, snaps: snaps)
            let moved = MainThreadWatch.workedSoFar() - before
            try? await Task.sleep(for: .milliseconds(8))
            let now = Date(), working = MainThreadWatch.workedSoFar()
            steps.append((now.timeIntervalSince(last), working - worked, moved))
            last = now
            worked = working
        }
        func said(_ name: String, _ times: [TimeInterval]) -> String {
            let sorted = times.sorted()
            guard !sorted.isEmpty else { return "\(name): none" }
            let mean = sorted.reduce(0, +) / Double(sorted.count)
            return String(
                format: "%@: %d, mean %.2f ms, median %.2f ms, 95%% %.2f ms, worst %.1f ms",
                name, sorted.count, mean * 1000, sorted[sorted.count / 2] * 1000,
                sorted[min(sorted.count - 1, sorted.count * 95 / 100)] * 1000, sorted.last! * 1000
            )
        }
        say(said("frames", SpinProbe.frames))
        say(said("steps by the clock", steps.map(\.took)))
        say(said("the main thread working in a step", steps.map(\.worked)))
        say(said("of that, in the session's own move", steps.map(\.moved)))
        say("the window was made again \(SpinProbe.windowsMade) times, the canvas \(canvasesMade), "
            + "and the scene gone over \(CanvasScene.debugSyncs), in \(steps.count) steps")
        shot("held")
        // Let go: the one build of where it was put. Then picked up and
        // put down again, DIMENSIONAL_DRAG_DROPS times, the first drop
        // being the one that makes the gizmo.
        let made = SpinProbe.windowsMade, canvases = canvasesMade
        var at = pressed
        let drops = 1 + (environment["DIMENSIONAL_DRAG_DROPS"].flatMap(Int.init) ?? 0)
        for drop in 0..<drops {
            if drop > 0 {
                guard session.thingPress(at: at, in: size, contents: session.current) else {
                    say("drop \(drop): nothing under the pointer to pick up again")
                    break
                }
                for step in 1...6 {
                    session.thingDrag(to: CGPoint(x: at.x + CGFloat(step) * 4, y: at.y), in: size, ended: false, snaps: snaps)
                    try? await Task.sleep(for: .milliseconds(8))
                }
            }
            let to = CGPoint(x: at.x + (drop == 0 ? 60 : drop % 2 == 0 ? 30 : -30), y: at.y + (drop == 0 ? 40 : 0))
            let watch = MainThreadWatch()
            session.thingDrag(to: to, in: size, ended: true, snaps: false)
            await watch.until { !session.isBuilding && session.draggedParts.isEmpty }
            say("let go and built: " + watch.report)
            at = to
        }
        let madeOver = SpinProbe.windowsMade - made
        say("the window was made over \(madeOver) times")
        // And by an arrow of the gizmo that came up where it was put down.
        var byArrow = 0
        if let stood = session.placementGizmo(in: session.current) {
            let seen = session.viewpoint.screenProjection(in: size, model: session.model)
            let perPoint = Double(stood.unitsPerPoint(seen))
            let along = SIMD3<Double>(stood.way(0, seen))
            func screen(_ points: Double) -> CGPoint? {
                session.viewpoint.project(SIMD3<Float>(stood.origin + along * (points * perPoint)), in: size, model: session.model)
            }
            let middle = Double(PlacementGizmo.arrowStart + PlacementGizmo.arrowLength / 2)
            if let from = screen(middle), let to = screen(middle + 100),
               session.gizmoPress(at: from, in: size, contents: session.current) {
                try? await Task.sleep(for: .seconds(1))
                canvasesMade = 0
                var work: [TimeInterval] = []
                let began = Date()
                var worked = MainThreadWatch.workedSoFar()
                while Date().timeIntervalSince(began) < min(seconds, 2) {
                    let part = CGFloat(0.5 - 0.5 * cos(Date().timeIntervalSince(began) * 3))
                    let point = CGPoint(x: from.x + (to.x - from.x) * part, y: from.y + (to.y - from.y) * part)
                    session.gizmoDrag(to: point, in: size, ended: false, snaps: snaps)
                    try? await Task.sleep(for: .milliseconds(8))
                    let working = MainThreadWatch.workedSoFar()
                    work.append(working - worked)
                    worked = working
                }
                byArrow = canvasesMade
                say(said("by the gizmo's arrow, the main thread working in a step", work) + ", the canvas made again \(byArrow) times")
                session.gizmoDrag(to: to, in: size, ended: false, snaps: false)
                try? await Task.sleep(for: .milliseconds(100))
                shot("arrow")
                let watch = MainThreadWatch()
                session.gizmoDrag(to: to, in: size, ended: true, snaps: false)
                await watch.until { !session.isBuilding && session.draggedParts.isEmpty }
                say("the arrow let go and built: " + watch.report)
                try? await Task.sleep(for: .milliseconds(300))
                shot("put")
            } else {
                say("the gizmo's arrow was not taken hold of")
            }
        } else {
            say("no gizmo came up where it was put down")
        }
        // The thing taken back where it stood, as one step of the document
        // that the canvas glides it to, as a mate's change does (MateGlide):
        // moved by the canvas with nothing in hand, and built on the way.
        if environment["DIMENSIONAL_DRAG_GLIDE"] != nil, session.current != stoodAs {
            let from = session.current
            session.commit?("Move Back") { $0 = stoodAs }
            session.glideThings(from: from, to: stoodAs)
            let going = session.thingGlide?.ways.count ?? 0
            let watch = MainThreadWatch()
            var steps = 0, built = 0.0
            let began = Date()
            await watch.until {
                if !session.draggedParts.isEmpty { steps += 1 }
                if built == 0, steps > 0, !session.isBuilding { built = Date().timeIntervalSince(began) }
                if steps == 8 { shot("gliding") }
                return session.thingGlide == nil && !session.isBuilding && session.draggedParts.isEmpty
            }
            say(String(format: "glided back: %d things, drawn moved for %d turns, built %.2f s in: ", going, steps, built) + watch.report)
            try? await Task.sleep(for: .milliseconds(300))
            shot("glided")
        }
        var failed = false
        if isCheck {
            let work = steps.map(\.worked).sorted()
            let median = work.isEmpty ? 0 : work[work.count / 2] * 1000
            if made > 5 || canvases > 5 || byArrow > 5 {
                say("FAILED: the window follows the drag; something in a view's body reads the hold")
                failed = true
            }
            if madeOver > 2 * drops {
                say("FAILED: letting go makes the window over and over; something in its body reads the build")
                failed = true
            }
            if median > limit {
                say(String(format: "FAILED: a step keeps the main thread %.1f ms at the median, over %.0f ms", median, limit))
                failed = true
            }
            if !failed { say("passed") }
        }
        exit(failed ? 1 : 0)
    }
}

/// Makes a drawing of a window's document, as New Drawing does, and says
/// how long the main thread was kept from turning while it was made:
///
///     DIMENSIONAL_DRAWING_PROBE=1 Dimensional model.dimensional
///
/// It waits for the model, then watches the main thread from the moment
/// the drawing is made until its views are worked out and laid out on the
/// sheet, with a second more to see it drawn. The user is to be able to go
/// on working meanwhile, so no turn should take longer than a frame and a
/// half. The turns until the sheet is first drawn, in which it takes the
/// model's place in the window, are said apart: that is the window being
/// made over, not the drawing being worked out.
///
/// Each turn is timed twice: by the clock, which is what the user sees,
/// and by the time the main thread itself was working in it, which is what
/// this app is answerable for. A machine busy with other things stretches
/// the first and not the second.
///
/// With `DIMENSIONAL_DRAWING_PROBE_CHECK=1` it is a test, which `make
/// drawing-spin` runs: it fails if in any turn after those the main
/// thread worked for longer than `DIMENSIONAL_SPIN_LIMIT_MS` (25, where a
/// frame is 16.7), or if the drawing was not made.
@MainActor
enum DrawingProbe {
    nonisolated static let isAsked = ProcessInfo.processInfo.environment["DIMENSIONAL_DRAWING_PROBE"] != nil
    private static let isCheck = ProcessInfo.processInfo.environment["DIMENSIONAL_DRAWING_PROBE_CHECK"] != nil
    /// When the sheet was first drawn: the end of the frame in which it
    /// took the model's place, however many of the probe's turns that frame
    /// was cut into. Set from the sheet's Canvas, which draws on the main
    /// thread.
    nonisolated(unsafe) private static var firstDrawn: Date?
    nonisolated static func sheetDrawn() {
        if firstDrawn == nil { firstDrawn = Date() }
    }
    private static let limit = ProcessInfo.processInfo.environment["DIMENSIONAL_SPIN_LIMIT_MS"].flatMap(Double.init) ?? 25
    private static var isRunning = false

    static func run(_ session: DocumentSession, makeDrawing: @escaping () -> Void) async {
        guard isAsked, !isRunning else { return }
        isRunning = true
        func say(_ text: String) { FileHandle.standardError.write(Data("drawing: \(text)\n".utf8)) }
        while !session.hasBuilt || session.isBuilding || session.model.parts.isEmpty {
            try? await Task.sleep(for: .milliseconds(200))
        }
        try? await Task.sleep(for: .seconds(2))
        let triangles = session.model.parts.reduce(0) { $0 + $1.mesh.triangleCount }
        say("\(session.model.parts.count) parts, \(triangles) triangles")
        var turns: [(at: TimeInterval, took: TimeInterval, worked: TimeInterval)] = []
        let began = Date()
        var worked = MainThreadWatch.workedSoFar()
        makeDrawing()
        var last = began
        var projected: TimeInterval?
        while true {
            try? await Task.sleep(for: .milliseconds(4))
            let now = Date(), working = MainThreadWatch.workedSoFar()
            turns.append((now.timeIntervalSince(began), now.timeIntervalSince(last), working - worked))
            last = now
            worked = working
            if projected == nil, session.openDrawing != nil, !session.isProjecting, !session.drawingGeometry.views.isEmpty {
                projected = now.timeIntervalSince(began)
            }
            if let projected, now.timeIntervalSince(began) > projected + 1 { break }
            if now.timeIntervalSince(began) > 600 {
                say("FAILED: the drawing was not made in ten minutes")
                exit(1)
            }
        }
        var lines = 0
        for view in session.drawingGeometry.views.values { lines += view.lines.count }
        // The window made over for the sheet: every turn until the one the
        // sheet was first drawn in. The probe's own wakes can fall between
        // SwiftUI's update of the views and AppKit's layout of the window,
        // which are one frame.
        let drawnAt = firstDrawn.map { $0.timeIntervalSince(began) } ?? 0
        let swap = max(1, (turns.firstIndex { $0.at >= drawnAt } ?? 0) + 1)
        let putUp = turns.prefix(swap).reduce((took: 0.0, worked: 0.0)) { ($0.took + $1.took, $0.worked + $1.worked) }
        let rest = turns.dropFirst(swap)
        let times = rest.map(\.took).sorted()
        let work = rest.map(\.worked).sorted()
        let slow = rest.filter { $0.took * 1000 > limit || $0.worked * 1000 > limit }
        say(String(
            format: "%d views, %d lines, %d dimensions, made in %.2f s; the sheet put up in %.0f ms (%.0f ms working)",
            session.drawingGeometry.views.count, lines, session.drawingLaidOut?.resolved.dimensions.count ?? 0,
            projected ?? 0, putUp.took * 1000, putUp.worked * 1000
        ))
        say(String(
            format: "then %d turns, median %.1f ms, 95%% %.1f ms, worst %.1f ms; the main thread working at worst %.1f ms",
            times.count, times[times.count / 2] * 1000, times[min(times.count - 1, times.count * 95 / 100)] * 1000,
            times.last! * 1000, work.last! * 1000
        ))
        for turn in slow.sorted(by: { $0.took > $1.took }).prefix(8) {
            say(String(format: "  %.0f ms (%.0f ms working) at %.2f s", turn.took * 1000, turn.worked * 1000, turn.at))
        }
        var failed = false
        if isCheck {
            if session.drawingGeometry.views.isEmpty || lines == 0 {
                say("FAILED: the drawing has no lines")
                failed = true
            }
            if let worst = work.last, worst * 1000 > limit {
                say(String(format: "FAILED: the main thread worked for %.0f ms at a stretch while the drawing was made, over %.0f ms", worst * 1000, limit))
                failed = true
            }
            if !failed { say("passed") }
        }
        exit(failed ? 1 : 0)
    }
}

/// Watches the main thread while a window's document is opened and built,
/// and while an edit to it is built again, and says how long it was kept
/// from turning:
///
///     DIMENSIONAL_EDIT_PROBE=1 Dimensional model.dimensional
///
/// The edit suppresses the last feature that is not a sketch and then
/// takes that back, each built in turn, which is what changing a feature
/// costs when the whole history after it must follow.
@MainActor
enum EditProbe {
    static let isAsked = ProcessInfo.processInfo.environment["DIMENSIONAL_EDIT_PROBE"] != nil
    private static var isRunning = false

    static func run(_ session: DocumentSession) async {
        guard isAsked, !isRunning else { return }
        isRunning = true
        func say(_ text: String) { FileHandle.standardError.write(Data("edit: \(text)\n".utf8)) }
        let watch = MainThreadWatch()
        await watch.until { session.hasBuilt && !session.isBuilding && !session.model.parts.isEmpty }
        say("opened and built: " + watch.report)
        try? await Task.sleep(for: .seconds(1))
        guard let last = session.current.features.last(where: { !$0.isSketch && !$0.isPart }) else {
            say("nothing to edit")
            exit(1)
        }
        for (name, suppressed) in [("suppressed", true), ("back", false)] {
            let watch = MainThreadWatch()
            #if DEBUG
            let made = SpinProbe.windowsMade
            #endif
            session.commit?("Probe") { contents in
                guard let index = contents.features.firstIndex(where: { $0.id == last.id }) else { return }
                contents.features[index].isSuppressed = suppressed
            }
            await watch.until { !session.isBuilding }
            var times = ""
            #if DEBUG
            times = ", the window made over \(SpinProbe.windowsMade - made) times"
            #endif
            say("\(last.name) \(name), built again: " + watch.report + times)
            try? await Task.sleep(for: .seconds(1))
        }
        exit(0)
    }
}

#if os(macOS)
/// Tries things in the app's own window, where a view's surroundings are
/// what they are — the toolbar the canvas runs under, the split view, the
/// events as the application sends them — and writes what the window
/// drew of itself (all but the model and the glass), then quits:
///
///     DIMENSIONAL_WINDOW_PROBE=render DIMENSIONAL_PROBE_OUTPUT=out Dimensional model.dimensional
///     DIMENSIONAL_WINDOW_PROBE=sheet DIMENSIONAL_PROBE_OUTPUT=out Dimensional model.dimensional
///     DIMENSIONAL_WINDOW_PROBE=sidebar DIMENSIONAL_PROBE_OUTPUT=out Dimensional model.dimensional
///     DIMENSIONAL_WINDOW_PROBE=stress DIMENSIONAL_PROBE_OUTPUT=out Dimensional bracket.dimensional
///     DIMENSIONAL_WINDOW_PROBE=pickmenu DIMENSIONAL_PROBE_OUTPUT=out Dimensional Stack.dimensional
///     DIMENSIONAL_WINDOW_PROBE=drop DIMENSIONAL_PROBE_FILE=part.step Dimensional model.dimensional
///     DIMENSIONAL_WINDOW_PROBE=droprows Dimensional bracket.dimensional
///     DIMENSIONAL_WINDOW_PROBE=clip Dimensional bracket.dimensional
///     DIMENSIONAL_WINDOW_PROBE=stop Dimensional model.dimensional
///
/// `render` adds a render and waits for its picture: out-render.png is
/// the frame as it lies under the real toolbar; then leaves it. `sheet`
/// adds a drawing, says what a scroll over the sheet is sent to and
/// whether the sheet takes it, and presses Return while its views are
/// being chosen. `sidebar` clicks in the sidebar as a
/// person does: a row's name, and again after a pause; a render's small
/// picture, and its name. `drop` drags the file it is given, as the
/// Finder does, over the sidebar's rows and the room under them, the
/// canvas and the inspector, and lets go: each is to take it, once, and to
/// refuse a file that is no model. `droprows` drags rows of the tree
/// the same way: into a part and out of it, to either side of another
/// row, onto itself, and a material onto a solid's row. `clip` sends Copy,
/// Paste and Cut as the Edit menu does (TreeClipboard.swift). `stop`
/// builds the model again whole, stops it with Escape, and clicks beside
/// the word that says so and then on it, which builds it. Each changes
/// the document it is given, and comes in front to be clicked in: give it a copy.
@MainActor
enum WindowProbe {
    /// What a probe's checks got wrong. An object and not a local variable
    /// a nested function sets: with two cases of the switch below written
    /// that way, the compiler took each one's variable for never set, and
    /// said its `exit(1)` would never be reached.
    private final class Tally {
        var wrong = 0
    }

    private static let asked = ProcessInfo.processInfo.environment["DIMENSIONAL_WINDOW_PROBE"]
    private static let output = ProcessInfo.processInfo.environment["DIMENSIONAL_PROBE_OUTPUT"] ?? "probe"
    private static var isRunning = false

    static func run(_ view: DocumentView) async {
        guard let asked, !isRunning else { return }
        isRunning = true
        let session = view.session
        func say(_ text: String) { FileHandle.standardError.write(Data("probe: \(text)\n".utf8)) }
        func rest(_ milliseconds: Int) async { try? await Task.sleep(for: .milliseconds(milliseconds)) }
        func until(_ seconds: Double, _ isTrue: () -> Bool) async -> Bool {
            let end = Date().addingTimeInterval(seconds)
            while !isTrue(), Date() < end { await rest(25) }
            return isTrue()
        }
        _ = await until(30) { session.hasBuilt && !session.isBuilding && !session.model.parts.isEmpty }
        await rest(1000)
        guard let window = NSApp.windows.first(where: { $0.toolbar != nil && $0.isVisible }),
              let frame = window.contentView?.superview else {
            say("no window with a toolbar")
            exit(1)
        }
        func drawn() -> NSBitmapImageRep? {
            guard let drawn = frame.bitmapImageRepForCachingDisplay(in: frame.bounds) else { return nil }
            frame.cacheDisplayLessGlass(in: frame.bounds, to: drawn)
            return drawn
        }
        func write(_ picture: NSBitmapImageRep?, _ name: String) {
            guard let image = picture?.cgImage else { return }
            CanvasSnapshot.writePNG(image, to: URL(fileURLWithPath: "\(output)-\(name).png"))
            say("wrote \(output)-\(name).png")
        }
        /// The window as the screen has it, glass and canvas and all, which
        /// what the window draws of itself leaves out: by `screencapture`,
        /// of this window alone. Nothing is written where that is not
        /// allowed.
        func shot(_ name: String) {
            let capture = Process()
            capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            capture.arguments = ["-x", "-o", "-l", "\(window.windowNumber)", "\(output)-\(name)-screen.png"]
            try? capture.run()
            capture.waitUntilExit()
            say("screen: \(output)-\(name)-screen.png (\(capture.terminationStatus))")
        }
        /// Every fourth pixel each way of a picture `shot` took, as red,
        /// green and blue; empty where there is no such picture.
        func sampled(_ name: String) -> [SIMD3<Int>] {
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: "\(output)-\(name)-screen.png")),
                  let picture = NSBitmapImageRep(data: data), let bytes = picture.bitmapData else { return [] }
            let each = picture.bitsPerPixel / 8, first = picture.bitmapFormat.contains(.alphaFirst) ? 1 : 0
            guard each >= 3 else { return [] }
            var found = [SIMD3<Int>]()
            for y in stride(from: 0, to: picture.pixelsHigh, by: 4) {
                for x in stride(from: 0, to: picture.pixelsWide, by: 4) {
                    let at = y * picture.bytesPerRow + x * each + first
                    found.append(SIMD3(Int(bytes[at]), Int(bytes[at + 1]), Int(bytes[at + 2])))
                }
            }
            return found
        }
        /// The part of the window that is in a color, and not white, black
        /// or a gray: nil with no picture of the screen to go by.
        func colored(_ name: String) -> Double? {
            let pixels = sampled(name)
            guard !pixels.isEmpty else { return nil }
            return Double(pixels.count { $0.max() - $0.min() > 60 }) / Double(pixels.count)
        }
        /// The part of the window that differs between two pictures of it.
        func changed(_ one: String, _ other: String) -> Double? {
            let a = sampled(one), b = sampled(other)
            guard !a.isEmpty, a.count == b.count else { return nil }
            return Double(zip(a, b).count { pair in
                let apart = pair.0 &- pair.1
                return max(abs(apart.x), abs(apart.y), abs(apart.z)) > 12
            }) / Double(a.count)
        }
        func percent(_ share: Double?) -> String { share.map { String(format: "%.1f %%", $0 * 100) } ?? "not pictured" }
        say("window \(Int(window.frame.width)) × \(Int(window.frame.height))")
        // A covered window's canvas is not drawn, so a picture of it off
        // the screen needs the window in sight: in front of the others,
        // without the application taking the keyboard, when asked for.
        if ProcessInfo.processInfo.environment["DIMENSIONAL_PROBE_IN_SIGHT"] != nil {
            window.orderFrontRegardless()
            await rest(600)
        }
        switch asked {
        case "shot":
            // The window as it is on screen, canvas and all — and after a
            // look through X-ray and through the wireframe, the same again:
            // a surface that was seen through used to stay flat white.
            _ = await until(30) { !session.isBuilding }
            // DIMENSIONAL_PROBE_PICK names features, with commas between,
            // whose bodies are picked first: what the window shows of a
            // picked body is in the picture.
            let contents = view.document.contents
            for (index, name) in (ProcessInfo.processInfo.environment["DIMENSIONAL_PROBE_PICK"] ?? "")
                .split(separator: ",").enumerated() {
                guard let feature = contents.features.first(where: { $0.name == name }) else { continue }
                session.selectBody(containing: feature.id, in: contents, adding: index > 0)
            }
            // DIMENSIONAL_PROBE_STYLE is the draw style it is pictured in:
            // wireframe, xray, shaded, visualized.
            if let asked = ProcessInfo.processInfo.environment["DIMENSIONAL_PROBE_STYLE"]
                .flatMap(Viewpoint.DrawStyle.init(rawValue:)) {
                session.viewpoint.drawStyle = asked
            }
            await rest(1500)
            shot("window")
            let style = session.viewpoint.drawStyle
            var failed = false
            for other in [Viewpoint.DrawStyle.xray, .wireframe] where other != style {
                session.viewpoint.drawStyle = other
                await rest(1000)
                shot(other.title)
                session.viewpoint.drawStyle = style
                await rest(1000)
                shot("after-\(other.title)")
                let differs = changed("window", "after-\(other.title)")
                let isSame = differs.map { $0 < 0.015 } ?? true
                say((isSame ? "ok: " : "FAILED: ") + "back from \(other.title) the window is as it was: \(percent(differs)) of it differs")
                if !isSame { failed = true }
            }
            if failed { exit(1) }
        case "render":
            let before = session.viewpoint
            view.newRender()
            let began = Date()
            _ = await until(5) { session.renderFraction != nil }
            say("canvas \(Int(session.renderCanvas.width)) × \(Int(session.renderCanvas.height)), under the toolbar by \(Int(session.renderClearance))")
            say("frame \(Int((session.renderFraction ?? 0) * session.renderCanvas.height)) points tall")
            let made = await until(40) { !session.renderPictures.isEmpty }
            say(made ? "picture up \(Int(Date().timeIntervalSince(began) * 1000)) ms after the render was added" : "no picture in 40 s")
            await rest(900)
            say("the canvas \(session.viewpoint.isSameCamera(as: before, in: session.model) ? "has not moved" : "MOVED") for the new render")
            write(drawn(), "render")
            session.openRender = nil
            await rest(1200)
            say("after leaving, the view is \(session.viewpoint.isSameCamera(as: before, in: session.model) ? "as it was" : "NOT as it was")")
            write(drawn(), "left")
        case "sheet":
            view.modelCommands.newDrawing?()
            _ = await until(5) { session.openDrawing != nil }
            _ = await until(60) { !session.isProjecting }
            await rest(1200)
            say("choosing views: \(session.picksProjections)")
            // Over the sheet: the middle of what is between the sidebar
            // and the inspector is the middle of the window, near enough.
            let point = NSPoint(x: window.frame.width * 0.5, y: window.frame.height * 0.42)
            var chain = [String]()
            var scrollers = [NSScrollView]()
            var under = window.contentView?.hitTest(point)
            while let hit = under {
                chain.append(String(describing: type(of: hit)))
                if let scroller = hit as? NSScrollView { scrollers.append(scroller) }
                under = hit.superview
            }
            say("a scroll there is sent to: \(chain.prefix(6).joined(separator: " < ")) < …")
            say("scroll views it is inside: \(scrollers.map { String(describing: type(of: $0)) })")
            func views<T: NSView>(_ kind: T.Type, in view: NSView) -> [T] {
                ((view as? T).map { [$0] } ?? []) + view.subviews.flatMap { views(kind, in: $0) }
            }
            // A scroll made here has no window to it, as the trackpad's
            // own has, so none is sent, and the sheet's lines are not in
            // what the window draws of itself: what is asked is what the
            // sheet asks of each scroll, whether it is the sheet's to take.
            guard let content = window.contentView,
                  let catcher = views(ScrollCatcher.CatcherView.self, in: content).first else {
                say("the sheet has nothing that catches scrolling")
                exit(1)
            }
            say("the sheet is inside each of them itself: \(scrollers.allSatisfy { catcher.isDescendant(of: $0) })")
            say("a scroll over the sheet is the sheet's: \(catcher.takes(point))")
            say("and one over the sidebar is not: \(!catcher.takes(NSPoint(x: 60, y: window.frame.height * 0.42)))")

            // Return, with the views being chosen.
            if let key = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
                isARepeat: false, keyCode: 36
            ) {
                NSApp.sendEvent(key)
                await rest(300)
                say("after Return, choosing views: \(session.picksProjections); the drawing is \(session.openDrawing == nil ? "CLOSED" : "still up")")
            }
        case "drop", "droprows":
            await FileDropProbe.run(view, in: window, rowsOnly: asked == "droprows", say: say)
        case "clip":
            await ClipProbe.run(view, in: window, say: say)
        case "sidebar":
            func views<T: NSView>(_ kind: T.Type, in view: NSView) -> [T] {
                ((view as? T).map { [$0] } ?? []) + view.subviews.flatMap { views(kind, in: $0) }
            }
            /// A click as the mouse's own is sent: the button down, and
            /// its coming up there for whatever follows the mouse to find.
            func click(_ point: NSPoint, count: Int = 1) async {
                func mouse(_ type: NSEvent.EventType) -> NSEvent? {
                    NSEvent.mouseEvent(
                        with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                        windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: count, pressure: 1
                    )
                }
                guard let down = mouse(.leftMouseDown), let up = mouse(.leftMouseUp) else { return }
                NSApp.postEvent(up, atStart: false)
                NSApp.sendEvent(down)
                await rest(200)
            }
            func escape() async {
                guard let key = NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, characters: "\u{1b}",
                    charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53
                ) else { return }
                NSApp.sendEvent(key)
                await rest(300)
            }
            func middle(of view: NSView) -> NSPoint { view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil) }
            var field: NSTextView? { window.firstResponder as? NSTextView }
            let pause = Int((NSEvent.doubleClickInterval + 0.4) * 1000)
            if !NSApp.isActive { NSApp.activate() }
            window.makeKeyAndOrderFront(nil)
            await rest(600)
            say("the app is \(NSApp.isActive ? "in front" : "NOT in front"), its window \(window.isKeyWindow ? "has the keys" : "has NOT the keys")")
            guard let content = window.contentView else { exit(1) }

            // A row's name: a click picks the row; a second, after a
            // pause, types over the name; a double click does not.
            let names = views(NameMarkView.self, in: content)
            say("\(names.count) names in the sidebar, \(names.filter { $0.isReady() }.count) of a row picked alone")
            if let name = names.first(where: { !$0.isReady() }) {
                await click(middle(of: name))
                await rest(pause)
                say("a click on a name picks its row: \(name.isReady()); types over nothing: \(!session.isRenamingRow && field == nil)")
                await click(middle(of: name))
                say("a second click, at once, types over nothing yet: \(!session.isRenamingRow)")
                await rest(pause)
                say("after a pause the name is up to be typed over: \(session.isRenamingRow), “\(field?.string ?? "no field")”")
                write(drawn(), "sidebar-name")
                await escape()
                say("Escape leaves it: \(!session.isRenamingRow && field == nil)")
                await click(middle(of: name))
                await click(middle(of: name), count: 2)
                await rest(pause)
                say("a double click types over nothing: \(!session.isRenamingRow && field == nil)")
                if session.editing != nil { say("(the double click opened the sketch, as it does)") }
            } else {
                say("no name to click")
            }

            // A render: its small picture opens it, as its name does.
            session.selection = []
            view.newRender()
            guard let render = view.document.contents.exports.renders.last else {
                say("no render was added")
                exit(1)
            }
            _ = await until(40) { session.exporter.previews[Exporter.previewKey(render)] != nil }
            session.openRender = nil
            await rest(1500)
            guard let table = views(NSTableView.self, in: content).first(where: { !views(NameMarkView.self, in: $0).isEmpty }) else {
                say("the sidebar has no list")
                exit(1)
            }
            let tall = (0..<table.numberOfRows).map { table.rect(ofRow: $0) }.last { $0.height > 60 }
            guard let row = tall else {
                say("no row with a small picture: \((0..<table.numberOfRows).map { Int(table.rect(ofRow: $0).height) })")
                write(drawn(), "sidebar")
                exit(1)
            }
            table.scrollToVisible(row)
            await rest(300)
            func inRow(_ x: CGFloat, _ y: CGFloat) -> NSPoint { table.convert(NSPoint(x: row.minX + x, y: row.minY + y), to: nil) }
            let onPicture = inRow(min(row.width * 0.5, 110), row.height * 0.62), onName = inRow(58, 13)
            write(drawn(), "sidebar")
            await click(onPicture)
            say("a click on a render's small picture opens it: \(session.openRender == render.id)")
            await rest(pause)
            await click(onPicture)
            say("and on the picture of the one open goes back to the model: \(session.openRender == nil)")
            await rest(pause)
            await click(onName)
            say("a click on its name opens it too: \(session.openRender == render.id); types over nothing: \(!session.isRenamingRow)")
            await rest(pause)
            await click(onName)
            await rest(400)
            say("a second click on the name, after a pause, types over it: \(session.renamingRow == render.id), “\(field?.string ?? "no field")”; still open: \(session.openRender == render.id)")
            write(drawn(), "sidebar-render-name")
            await escape()
            say("Escape leaves it: \(!session.isRenamingRow)")
        case "stress":
            // The stress study's tile on the right rail, there while the
            // study is open and leaving it; and the Solve tile beside it,
            // saying how far a solve has got while one runs.
            func study() -> Feature? {
                view.document.contents.features.first { if case .structural(.study) = $0.kind { true } else { false } }
            }
            func tile() -> RailItem? { view.viewItems.first { $0.id == "stress" } }
            func solveTile() -> RailItem? { view.viewItems.first { $0.id == "solve" } }
            let tally = Tally()
            func check(_ isTrue: Bool, _ what: String) {
                say((isTrue ? "ok: " : "FAILED: ") + what)
                if !isTrue { tally.wrong += 1 }
            }
            guard let found = study(), let first = tile() else {
                say("FAILED: no stress study, or no Stress tile on the right rail")
                exit(1)
            }
            // What the tile was a switch for: a click on it leaves the
            // study, and with the study shut, there being no tile, the
            // study is opened as by its row.
            func toggle() {
                if let tile = tile() { tile.action() } else { view.openStudy(found.id) }
            }
            // The spinners there are in the window, and how far each is
            // to be seen: its own alpha and every layer's above it.
            func spinners() -> [String] {
                func all(in view: NSView) -> [NSProgressIndicator] {
                    ((view as? NSProgressIndicator).map { [$0] } ?? []) + view.subviews.flatMap { all(in: $0) }
                }
                return all(in: frame).map { spinner in
                    var opacity = Float(spinner.alphaValue)
                    var above: NSView? = spinner
                    while let view = above {
                        opacity *= view.layer?.presentation()?.opacity ?? view.layer?.opacity ?? 1
                        above = view.superview
                    }
                    let place = spinner.convert(spinner.bounds, to: nil)
                    return "at (\(Int(place.midX)), \(Int(place.midY))) \(spinner.isHiddenOrHasHiddenAncestor ? "hidden" : "not hidden"), opacity \(opacity)"
                }
            }
            say("drawn \(session.look.drawStyle.title), \(session.look.projection), edges \(session.look.lines.edges), hidden edges \(session.look.lines.hiddenEdges), by finish \(session.look.showsFinishes)")
            say("the window is \(window.occlusionState.contains(.visible) ? "in sight" : "covered"), \(window.isKeyWindow ? "key" : "not key"); the application is \(NSApp.isActive ? "in front" : "behind another"); on \(window.screen?.localizedName ?? "no screen"), headroom \(window.screen?.maximumExtendedDynamicRangeColorComponentValue ?? 0)")
            check(spinners().isEmpty, "nothing in the window is spinning with nothing being built: \(spinners())")
            // A document with results up opens on the study's own view, if
            // it has one, and is not edited by being opened: where the
            // canvas stands then is no view to keep.
            await rest(800)
            if let own = found.studyView {
                check(own.isSame(as: session.viewpoint, section: session.section, in: session.model),
                      "the document opens on the study's view: azimuth \(session.viewpoint.azimuth), elevation \(session.viewpoint.elevation), \(session.section.map { "cut \($0.axis.title) at \($0.position)" } ?? "whole")")
            }
            check(study()?.studyView == found.studyView && !window.isDocumentEdited,
                  "opening it kept nothing for the study, and edited nothing")
            // What the kernel found is kept outside the document, where a
            // folder is given for it (`DIMENSIONAL_STUDY_CACHE`): opened a
            // second time, nothing is solved.
            if let cache = StudyCache.forWindows {
                cache.settle()
                let tally = cache.tally
                say("studies kept in \(cache.directory.lastPathComponent): found \(tally.found), solved \(tally.solved), written \(tally.written)"
                    + String(format: "; %.0f ms making keys, %.2f s solving", tally.keying * 1000, tally.solving))
                if ProcessInfo.processInfo.environment["DIMENSIONAL_PROBE_CACHED"] != nil {
                    check(tally.found >= 1 && tally.solved == 0, "opened again, the stresses were read back and nothing was solved")
                    check(session.evaluation.structural?.problem == nil && session.evaluation.structural?.maxStress != nil,
                          "and they are whole: up to \(session.evaluation.structural?.maxStress.map { String(format: "%.4f", $0) } ?? "none") MPa")
                } else {
                    say("stress up to \(session.evaluation.structural?.maxStress.map { String(format: "%.4f", $0) } ?? "none") MPa")
                }
            }
            if ProcessInfo.processInfo.environment["DIMENSIONAL_PROBE_OPENING"] != nil {
                shot("study-opened")
                // Looked at from somewhere else, that is the study's view
                // from then on: nothing for Undo to take back, and
                // something for the document to save.
                func near(_ a: Float, _ b: Float) -> Bool { abs(remainder(a - b, 2 * .pi)) < 1e-3 }
                session.turnView(toAzimuth: 1.0, elevation: 0.5)
                _ = await until(10) { session.viewGoal == nil }
                _ = await until(5) { study()?.studyView.map { near($0.azimuth, 1.0) } ?? false }
                check(study()?.studyView.map { near($0.azimuth, 1.0) && near($0.elevation, 0.5) } ?? false,
                      "turned, the study's view is where the canvas came to rest")
                check(study()?.studyView?.section == found.studyView?.section, "with the cut it had")
                check(window.undoManager?.canUndo == false, "with nothing for Undo to take back")
                // The document the platform keeps is the one that is told:
                // a window that saves itself shows no dot for it.
                let open = window.windowController?.document as? NSDocument
                check(open?.isDocumentEdited == true, "and something for the document to save")
                // Which it does by itself, as it saves any other change.
                func statement() -> Substring {
                    let url = open?.fileURL?.appendingPathComponent("model.cadmium")
                    let text = url.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
                    return text.split(separator: "\n").first { $0.hasPrefix("Study = ") } ?? ""
                }
                let asked = Date()
                _ = await until(40) { open?.isDocumentEdited == false && statement().contains("azimuth = 57.29") }
                check(open?.isDocumentEdited == false && statement().contains("azimuth = 57.29"),
                      "left to itself the document saves it, \(String(format: "%.0f", Date().timeIntervalSince(asked))) s on: \(statement())")
                if tally.wrong > 0 { exit(1) }
                say("every check passed")
                exit(0)
            }
            check(first.isOn && first.subtitle == "Shown", "the Stress tile is on the right rail, and says the results are shown")
            check(solveTile() != nil && solveTile()?.progress?.read() == nil, "beside it the Solve tile, with nothing being solved its symbol")
            check(session.model.parts.contains { !$0.warmth.isEmpty }, "the parts are in the colors of the results")
            write(drawn(), "stress-shown")
            shot("stress-shown")
            // And on the screen: the parts take up far more of the window
            // than the arrows and the legend do.
            let shownColor = colored("stress-shown")
            check(shownColor.map { $0 > 0.05 } ?? true, "on screen the parts are in those colors: \(percent(shownColor)) of the window is colored")

            // Solved again on a finer grid, as a window solves: apart from
            // the build, which is over at once, watched as it goes.
            session.solvesStudiesInBuild = false
            session.solvesStudies = true
            var samples = [(time: Double, share: Double?, tile: RailProgress?)]()
            var midway: NSBitmapImageRep?
            view.edit("Change Resolution") { contents in
                guard let index = contents.features.firstIndex(where: { $0.id == found.id }),
                      case var .structural(.study(changed)) = contents.features[index].kind else { return }
                changed.resolution = Int(ProcessInfo.processInfo.environment["DIMENSIONAL_PROBE_RESOLUTION"] ?? "") ?? 160
                contents.features[index].kind = .structural(.study(changed))
            }
            let began = Date()
            _ = await until(120) { session.solvingStudy == found.id }
            check(session.solvingStudy == found.id && !session.isBuilding,
                  "the build is over before the study is solved, \(String(format: "%.2f", Date().timeIntervalSince(began))) s on: the model is not kept waiting")
            check(session.evaluation.structural?.isSolved == false && !session.model.parts.contains { !$0.warmth.isEmpty },
                  "and the parts are in their own colors until it is")
            check(solveTile()?.subtitle == "Solving", "the Solve tile says it is solving")
            while session.solvingStudy != nil, Date().timeIntervalSince(began) < 900 {
                samples.append((Date().timeIntervalSince(began), session.studyProgress, solveTile()?.progress?.read()))
                if midway == nil, let share = session.studyProgress, share > 0.4, share < 0.9 {
                    // Long enough for the ring to have come up.
                    await rest(350)
                    midway = drawn()
                    shot("stress-solving")
                    check(spinners().isEmpty, "and nothing spins elsewhere while the tile says it: \(spinners())")
                    say("pictured at \(Int((session.studyProgress ?? 0) * 100)) %")
                }
                await rest(10)
            }
            _ = await until(60) { !session.isBuilding && session.model.parts.contains { !$0.warmth.isEmpty } }
            let took = Date().timeIntervalSince(began)
            write(midway, "stress-solving")
            let shares = samples.compactMap(\.share)
            check(shares.count > 5, "how far the solving has got was told \(Set(shares).count) times over \(String(format: "%.1f", took)) s")
            check(zip(shares, shares.dropFirst()).allSatisfy { $0 <= $1 }, "and never went back")
            check((shares.first ?? 1) < 0.2 && (shares.last ?? 0) > 0.9, "from \(Int((shares.first ?? 0) * 100)) % to \(Int((shares.last ?? 0) * 100)) %")
            check(samples.allSatisfy { sample in sample.share.map { sample.tile == .share($0) } ?? true },
                  "and the Solve tile showed just how far it had got")
            // How even it was: where the clock stood at each quarter.
            if let start = samples.first(where: { $0.share != nil })?.time, let end = samples.last?.time, end > start {
                let quarters = [0.08, 0.12, 0.25, 0.5, 0.75].map { mark -> String in
                    let at = samples.first { ($0.share ?? 0) >= mark }?.time ?? end
                    return "\(Int(mark * 100)) % of the ring at \(Int((at - start) / (end - start) * 100)) % of the time"
                }
                say("solving: " + quarters.joined(separator: ", "))
            }
            await rest(600)
            check(session.studyProgress == nil && solveTile()?.progress?.read() == nil && solveTile()?.subtitle == "Up to Date",
                  "once solved the tile is its symbol again, and says the study is up to date")
            check(session.model.parts.contains { !$0.warmth.isEmpty }, "and the parts are in the colors of what was found")

            // A click on it leaves the study: the results come off the
            // parts, with no solving again, and the tile goes. Opened
            // again, they are back.
            toggle()
            _ = await until(5) { study()?.isHidden == true }
            var solvedAgain = false
            let hidBegan = Date()
            while Date().timeIntervalSince(hidBegan) < 3 || session.isBuilding {
                if session.studyProgress != nil { solvedAgain = true }
                await rest(10)
                if Date().timeIntervalSince(hidBegan) > 120 { break }
            }
            check(study()?.isHidden == true && tile() == nil && solveTile() == nil, "a click on the tile leaves the study, and the Stress and Solve tiles go")
            check(session.evaluation.structural?.isShown == false && !session.model.parts.contains { !$0.warmth.isEmpty },
                  "the parts are in their own colors")
            check(!solvedAgain, "nothing was solved again for it")
            write(drawn(), "stress-hidden")
            await rest(400)
            shot("stress-hidden")
            let hiddenColor = colored("stress-hidden")
            check(hiddenColor.map { $0 < 0.02 } ?? true, "and on screen they are: \(percent(hiddenColor)) of the window is colored")
            toggle()
            _ = await until(5) { study()?.isHidden == false }
            _ = await until(60) { !session.isBuilding && session.model.parts.contains { !$0.warmth.isEmpty } }
            check(tile()?.isOn == true && session.model.parts.contains { !$0.warmth.isEmpty }, "opened again, the tile is back, and the results with it")
            await rest(400)
            shot("stress-again")
            let againColor = colored("stress-again")
            check(againColor.map { $0 > 0.05 } ?? true, "on screen too: \(percent(againColor)) of the window is colored")
            // Cut through, the face the section makes is in the results'
            // colors with the rest; hidden, it is hatched as any cut is;
            // shown again, colored again.
            func caps() -> [DimensionalPart] { session.model.parts.filter(\.isSectionCap) }
            let bounds = session.model.bounds
            session.section = SectionPlane(axis: .y, position: Double(bounds.center.y), isFlipped: true)
            _ = await until(60) { !session.isBuilding && !caps().isEmpty }
            check(!caps().isEmpty && caps().allSatisfy { !$0.warmth.isEmpty }, "with a section on, the cut face is in the results' colors")
            await rest(400)
            shot("stress-cut")
            let cutColor = colored("stress-cut")
            check(cutColor.map { $0 > 0.05 } ?? true, "on screen: \(percent(cutColor)) of the window is colored")
            // MARK: The study's own view

            // The cut was made with the results up, so it is the study's,
            // and so is where the canvas is turned to: both are written
            // with the study once the canvas rests, and nothing is built
            // again for that.
            let cutPlane = SectionPlane(axis: .y, position: Double(bounds.center.y), isFlipped: true)
            func turns(_ a: Float, _ b: Float) -> Bool { abs(remainder(a - b, 2 * .pi)) < 1e-3 }
            func along(_ plane: SectionPlane?) -> Double? { plane.map { simd_dot($0.origin - cutPlane.origin, cutPlane.normal) } }
            func words(_ view: StudyView?) -> String {
                guard let view else { return "no view" }
                let cut = view.section.map { "cut \($0.axis.title) at \(String(format: "%.2f", $0.position))\($0.isFlipped ? ", the other side" : "")" } ?? "whole"
                return String(format: "azimuth %.3f, elevation %.3f, zoom %.2f, ", view.azimuth, view.elevation, view.zoom) + cut
            }
            check(session.viewedStudy == found.id, "the canvas is in the study's view while its results are up")
            say("undo: grouping level \(window.undoManager?.groupingLevel ?? -1) with the last edit some seconds old")
            // Where the model was being looked at from when the results
            // were last put up: the canvas has not been turned since.
            let before = session.viewpoint
            session.turnView(toAzimuth: 2.0, elevation: 0.9)
            _ = await until(10) { session.viewGoal == nil }
            var builtForIt = false
            let turned = Date()
            while Date().timeIntervalSince(turned) < 1.5 {
                if session.studyProgress != nil { builtForIt = true }
                await rest(10)
            }
            let kept = study()?.studyView
            check(kept.map { turns($0.azimuth, 2.0) && turns($0.elevation, 0.9) } ?? false,
                  "where the canvas comes to rest is kept with the study: \(words(kept))")
            check(kept?.section.map { $0.axis == .y && $0.isFlipped && abs($0.position - cutPlane.position) < 1e-6 } ?? false,
                  "and the cut it was made with")
            check(!builtForIt && !session.isBuilding, "nothing is solved again for that, nor built")
            let text = view.document.contents.script
            check(text.contains("section = { normal = [0, -1, 0], offset = ") && text.contains("azimuth = "),
                  "the study says so in the document: " + (text.split(separator: "\n").first { $0.contains("stress(") }.map(String.init) ?? "no study"))
            check((try? DocumentContents(script: text))?.features.first { $0.isStudyHead }?.studyView == kept, "and is read back with the same view")

            // Out of the study the cut slides out, as the camera goes back
            // to where the model was looked at from before.
            toggle()
            _ = await until(5) { study()?.isHidden == true }
            _ = await until(5) { session.sectionGoal != nil }
            check(session.sectionGoal != nil && session.section != nil && tile() == nil, "hidden, the study's cut starts out of the model")
            check(session.viewGoal.map { turns($0.azimuth, before.azimuth) && turns($0.elevation, before.elevation) } ?? false,
                  "and the camera for where the model was looked at from")
            var out = [Double]()
            let left = Date()
            while session.sectionGoal != nil, Date().timeIntervalSince(left) < 30 {
                if let far = along(session.section), out.last != far { out.append(far) }
                await rest(4)
            }
            _ = await until(60) { !session.isBuilding }
            check(session.section == nil && caps().isEmpty, "and is gone when it is out")
            check(out.count >= 3 && zip(out, out.dropFirst()).allSatisfy { $0 < $1 },
                  "having gone step by step the way it cuts away: \(out.count) places, the last \(String(format: "%.1f", out.last ?? 0)) off")
            _ = await until(10) { session.viewGoal == nil }
            check(turns(session.viewpoint.azimuth, before.azimuth) && turns(session.viewpoint.elevation, before.elevation)
                && session.viewedStudy == nil, "the camera arrives there")
            await rest(600)
            check(study()?.studyView == kept, "and the study's view is as it was kept")

            // The model's own cut, with the results hidden, is hatched as
            // any cut is; and the model's own view is its own.
            session.section = cutPlane
            _ = await until(60) { !session.isBuilding && !caps().isEmpty }
            check(!caps().isEmpty && caps().allSatisfy(\.warmth.isEmpty), "cut with the results hidden, the cut face is its own")
            await rest(400)
            shot("stress-cut-hidden")
            let cutHidden = colored("stress-cut-hidden")
            check(cutHidden.map { $0 < 0.02 } ?? true, "on screen: \(percent(cutHidden)) of the window is colored")
            session.section = nil
            var own = session.viewpoint
            own.look(azimuth: 0.3, elevation: 0.4)
            session.glide(to: own, duration: 0)
            _ = await until(60) { !session.isBuilding && caps().isEmpty }
            await rest(600)
            check(study()?.studyView == kept, "turning the model with the results hidden is not the study's to keep")

            // Into the study: the camera glides to the study's view and its
            // cut slides in from outside the model, in the one move.
            toggle()
            // Looked for closely: the cut is clear of the model only as the
            // move begins.
            let pressed = Date()
            while session.viewGoal == nil, Date().timeIntervalSince(pressed) < 5 { await rest(2) }
            let entry = session.section
            check(study()?.isHidden == false
                && (session.viewGoal.map { turns($0.azimuth, 2.0) && turns($0.elevation, 0.9) } ?? false), "shown, the camera sets off for the study's view")
            check(session.sectionGoal.map { $0 == kept?.section } ?? false, "and the study's cut for its place")
            let low = SIMD3<Double>(bounds.min), high = SIMD3<Double>(bounds.max)
            // On a busy Mac the first look may come some steps in: then it is
            // the slide's own start that cuts nothing, and the cut seen is
            // on its way in from there.
            let start = SectionSlide(from: nil, to: kept?.section, bounds: session.model.bounds).plane(at: 0)
            let seen = along(entry) ?? .nan, from = along(start) ?? .nan
            let clear = { (plane: SectionPlane?) in plane.map { $0.reach(low: low, high: high).ahead <= 0 } ?? false }
            check(clear(entry) || (clear(start) && seen <= from),
                  "from where it cuts nothing: \(String(format: "%.1f", from)) off, seen first \(String(format: "%.1f", seen)) off\(clear(entry) ? "" : ", some steps in")")
            var inward = [Double](), azimuths = [Float]()
            let entered = Date()
            var pictured = 0
            while session.sectionGoal != nil || session.viewGoal != nil, Date().timeIntervalSince(entered) < 30 {
                if let far = along(session.section), inward.last != far { inward.append(far) }
                if azimuths.last != session.viewpoint.azimuth { azimuths.append(session.viewpoint.azimuth) }
                let share = Date().timeIntervalSince(entered) / DocumentSession.sketchGlideDuration
                let marks = [0.3, 0.5, 0.7]
                if pictured < marks.count, marks[pictured] < share {
                    pictured += 1
                    shot("study-in-\(pictured)")
                }
                await rest(4)
            }
            check(inward.count >= 3 && zip(inward, inward.dropFirst()).allSatisfy { $0 > $1 },
                  "it comes in step by step: \(inward.count) places from \(String(format: "%.1f", inward.first ?? 0)) off")
            check(azimuths.count >= 3, "as the camera turns: \(azimuths.count) places")
            _ = await until(60) { !session.isBuilding && caps().allSatisfy { !$0.warmth.isEmpty } && !caps().isEmpty }
            check(turns(session.viewpoint.azimuth, 2.0) && turns(session.viewpoint.elevation, 0.9), "the camera arrives at the study's view")
            check(session.section == kept?.section, "and the cut at its place")
            await rest(600)
            shot("stress-cut-again")
            let cutAgain = colored("stress-cut-again")
            check(!caps().isEmpty && caps().allSatisfy { !$0.warmth.isEmpty } && (cutAgain.map { $0 > 0.05 } ?? true),
                  "the cut face colored again: \(percent(cutAgain)) of the window")
            check(study()?.studyView == kept, "arriving there is nothing new to keep")

            // And out again, to the model as it was left.
            toggle()
            _ = await until(5) { study()?.isHidden == true }
            _ = await until(5) { session.viewGoal != nil }
            check(session.viewGoal.map { turns($0.azimuth, 0.3) && turns($0.elevation, 0.4) } ?? false, "hidden, the camera sets off for the model's own view")
            _ = await until(30) { session.viewGoal == nil && session.sectionGoal == nil }
            _ = await until(60) { !session.isBuilding }
            check(turns(session.viewpoint.azimuth, 0.3) && turns(session.viewpoint.elevation, 0.4) && session.section == nil,
                  "and arrives there, whole")
            await rest(600)
            check(study()?.studyView == kept, "the study's view still its own")

            // Turned in the study, that is the study's view: kept on the
            // study, and no step of Undo's.
            toggle()
            _ = await until(5) { study()?.isHidden == false }
            _ = await until(5) { session.viewGoal != nil }
            _ = await until(30) { session.viewGoal == nil && session.sectionGoal == nil }
            _ = await until(60) { !session.isBuilding }
            await rest(600)
            let step = window.undoManager?.undoActionName
            session.turnView(toAzimuth: 1.0, elevation: 0.5)
            _ = await until(10) { session.viewGoal == nil }
            _ = await until(5) { study()?.studyView.map { turns($0.azimuth, 1.0) } ?? false }
            check(study()?.studyView.map { turns($0.azimuth, 1.0) && turns($0.elevation, 0.5) } ?? false,
                  "turned again in the study, that is kept: \(words(study()?.studyView))")
            check(study()?.studyView?.section == kept?.section, "with the cut it has")
            check(window.undoManager?.undoActionName == step, "and is no step of Undo's, which still names: \(step ?? "nothing")")
            // A view the study is given some other way — its statement
            // changed in the file, or by an edit — is where the canvas
            // goes. Once the window has heard of the view kept.
            await rest(500)
            view.edit("Set Study View") { contents in
                guard let index = contents.features.firstIndex(where: { $0.id == found.id }) else { return }
                contents.features[index].studyView = kept
            }
            check(study()?.studyView == kept && study()?.isHidden == false, "the study is given another view by an edit")
            _ = await until(5) { session.viewGoal != nil }
            _ = await until(30) { session.viewGoal == nil }
            check(turns(session.viewpoint.azimuth, 2.0) && turns(session.viewpoint.elevation, 0.9), "and the canvas goes to it")
            await rest(600)
            check(study()?.studyView == kept, "where it stays")

            // What Undo takes back leaves the look as it is. A part is
            // renamed, as a step of its own — nothing in a probe is an
            // event, so the undo manager is told where the step ends — and
            // the study turned after it: Undo takes the name back, and the
            // study is still looked at from where it was turned to.
            let undo = window.undoManager
            undo?.groupsByEvent = false
            undo?.beginUndoGrouping()
            view.edit("Rename Probe") { contents in
                if let first = contents.features.first { contents.rename(first.id, to: "Probe renamed") }
            }
            undo?.endUndoGrouping()
            undo?.groupsByEvent = true
            _ = await until(120) { !session.isBuilding }
            session.turnView(toAzimuth: 1.4, elevation: 0.6)
            _ = await until(10) { session.viewGoal == nil }
            _ = await until(5) { study()?.studyView.map { turns($0.azimuth, 1.4) } ?? false }
            let looked = study()?.studyView
            check(looked.map { turns($0.azimuth, 1.4) && turns($0.elevation, 0.6) } ?? false, "turned once more: \(words(looked))")
            let edited = view.document.contents
            check(edited.features.first?.label == "Probe renamed" && undo?.canUndo == true, "after a part was renamed")
            // The steps before the rename can still be one open step, with
            // no event to end them, and the rename a step within it: then
            // only the rename is taken back, and not the study's opening
            // with it.
            if let undo, undo.groupingLevel > 0 { undo.undoNestedGroup() } else { undo?.undo() }
            await rest(300)
            check(view.document.contents.features.first?.label != "Probe renamed", "Undo takes back the name")
            check(study()?.studyView == looked, "and leaves the study looked at as it is: \(words(study()?.studyView))")
            _ = await until(30) { session.viewGoal == nil && session.sectionGoal == nil }
            _ = await until(120) { !session.isBuilding }
            await rest(600)
            check(turns(session.viewpoint.azimuth, 1.4) && turns(session.viewpoint.elevation, 0.6), "the canvas where it was")
            check(study()?.studyView == looked, "and nothing new kept for it")
            undo?.redo()
            await rest(300)
            check(view.document.contents.features.first?.label == "Probe renamed" && study()?.studyView == looked,
                  "Redo gives the name again, the look still as it is")
            _ = await until(120) { !session.isBuilding }

            // MARK: One thing worked in at a time

            // Open, the study is what the rail works in, with Done first;
            // and whatever else is taken up shuts it, as opening it puts
            // away whatever else was up (StudyMode.swift).
            func studies() -> [Feature] { view.document.contents.features.filter(\.isStressStudy) }
            func open() -> [UUID] { studies().filter { !$0.isHidden && !$0.isSuppressed }.map(\.id) }
            session.selection = []
            session.subSelection = []
            await rest(300)
            check(open() == [found.id] && view.activeSection == .stress, "open, the study is what is worked in, with nothing picked")
            check(view.railItems.first?.id == "done" && view.railItems.first?.symbol == "xmark",
                  "and the rail's first tile is Done, an x: \(view.railItems.first.map { "\($0.title), \($0.symbol)" } ?? "none")")
            // A bill of materials put up shuts it.
            view.newBOM()
            _ = await until(5) { open().isEmpty }
            check(session.openBOM != nil && open().isEmpty && view.activeSection == nil, "a bill of materials put up shuts the study")
            _ = await until(120) { !session.isBuilding }
            check(session.evaluation.structural?.isShown == false && !session.model.parts.contains { !$0.warmth.isEmpty },
                  "and its results are off the parts")
            // The study's row picked opens it, and puts the table away.
            session.selection = [found.id]
            _ = await until(5) { open() == [found.id] && session.openBOM == nil }
            check(open() == [found.id] && session.openBOM == nil, "its row picked opens it again, and puts the table away")
            _ = await until(120) { !session.isBuilding }
            // A sketch begun shuts it, while its plane is still being
            // chosen, and the Stress tile goes; and opened, it puts that
            // away.
            session.selection = []
            await rest(300)
            session.startSketch()
            _ = await until(5) { open().isEmpty }
            check(session.planePick != nil && open().isEmpty && tile() == nil, "a sketch begun shuts it, and the Stress tile goes")
            _ = await until(120) { !session.isBuilding }
            toggle()
            _ = await until(5) { open() == [found.id] && session.planePick == nil }
            check(open() == [found.id] && session.planePick == nil, "opened, the sketch is let go")
            _ = await until(120) { !session.isBuilding }
            // Shut with its row picked, the row is let go, so that a click
            // on it is a change and opens it again. A fixture's row picked
            // while the study is shut opens the study it is solved with.
            session.selection = [found.id]
            await rest(300)
            toggle()
            _ = await until(5) { open().isEmpty }
            await rest(300)
            check(open().isEmpty && session.selection.isDisjoint(with: studies().map(\.id)), "shut, nothing of it is left picked")
            if let fixture = view.document.contents.features.first(where: { $0.isStructural && !$0.isStressStudy }) {
                _ = await until(120) { !session.isBuilding }
                session.selection = [fixture.id]
                _ = await until(5) { open() == [found.id] }
                check(open() == [found.id], "a fixture or a load picked opens the study it is solved with")
            }
            // A second study added is the one open, and the first is
            // shut: one at a time. It is the one solved, with nothing
            // of the first's: the fixtures and loads are each study's own.
            view.edit("Add Stress Study") { contents in
                _ = contents.add(.structural(.study(Feature.StructuralStudy())), named: "Stress")
            }
            let second = studies().last?.id
            check(studies().count == 2 && second != found.id && open() == [second].compactMap { $0 },
                  "a second study added is the one open, and the first is shut")
            _ = await until(600) { !session.isBuilding && session.evaluation.structural?.study == second }
            let held = view.document.contents
            check(session.evaluation.structural?.study == second && second.map { held.conditions(of: $0).isEmpty } == true
                && held.conditions(of: found.id).count >= 2, "and it is the one solved, the fixtures and loads staying the first's")
            // The first one's row picked opens it and shuts the second.
            session.selection = [found.id]
            _ = await until(5) { open() == [found.id] }
            check(open() == [found.id], "the first study's row picked opens it, and shuts the second")
            _ = await until(600) { !session.isBuilding && session.evaluation.structural?.study == found.id }
            // A heat study added is the one open, and the stress study is
            // shut: one study at a time, of either kind. The stress
            // study's row opens it again and shuts the heat study.
            view.edit("Add Heat Study") { contents in _ = contents.add(.thermal(.inAir), named: "Thermal") }
            let heat = view.document.contents.features.last { $0.isHeatStudy }?.id
            check(heat != nil && view.document.contents.openStudy?.id == heat && open().isEmpty && view.activeSection == .heat,
                  "a heat study added is the one open, and the stress study is shut")
            await rest(500)
            _ = await until(600) { !session.isBuilding }
            await rest(300)
            check(view.railItems.first?.id == "done" && view.railItems.contains { $0.id == "add.heat" },
                  "its rail is the heat study's, with Done first")
            session.selection = [found.id]
            _ = await until(5) { open() == [found.id] }
            check(open() == [found.id] && view.document.contents.openStudy?.id == found.id && view.activeSection == .stress,
                  "the stress study's row opens it again, and shuts the heat study")
            _ = await until(600) { !session.isBuilding && session.evaluation.structural?.study == found.id }
            // Done leaves it: nothing open, nothing picked, the model's
            // rail back.
            view.railItems.first { $0.id == "done" }?.action()
            _ = await until(5) { open().isEmpty }
            await rest(300)
            check(open().isEmpty && session.selection.isEmpty && view.activeSection == nil
                && view.railItems.first?.id != "done", "Done leaves it: no study open, nothing picked, and the model's rail back")
            _ = await until(120) { !session.isBuilding }
            // Something picked in the model: Deselect All is no tile of
            // the rail's, but ⇧⌘A still runs it.
            if let solid = view.drawnSolids.first {
                session.selection = [solid.id]
                await rest(300)
                check(!view.railItems.contains { $0.id == "deselect" }
                    && view.allCommands.contains { $0.id == "deselect" && $0.shortcut != nil },
                      "with something picked in the model, Deselect All is no tile but still has its key")
                check(open().isEmpty, "and picking in the model opens no study")
            }
            if tally.wrong > 0 { exit(1) }
            say("every check passed")
        case "keys":
            // The Tools menu against the keys the canvas takes. It needs
            // the keyboard, so the app comes in front for a few seconds
            // and gives the front back.
            let tally = Tally()
            func expect(_ isTrue: Bool, _ what: String) {
                say("\(isTrue ? "ok" : "FAILED"): \(what)")
                if !isTrue { tally.wrong += 1 }
            }
            let front = NSWorkspace.shared.frontmostApplication
            // Asked for until it is given: the front is another app's to
            // yield, and one in use does not at the first asking. And asked
            // for again at each step, since someone at the Mac takes it back.
            func comeForward() async {
                guard !window.isKeyWindow else { return }
                for _ in 0..<12 where !window.isKeyWindow {
                    NSRunningApplication.current.activate(options: [.activateAllWindows])
                    NSApp.activate(ignoringOtherApps: true)
                    window.makeKeyAndOrderFront(nil)
                    _ = await until(1) { window.isKeyWindow }
                }
                await rest(500)
            }
            await comeForward()
            guard window.isKeyWindow else {
                say("the window has NOT the keys, and nothing can be told without them")
                front?.activate()
                exit(2)
            }
            typealias Listed = (path: String, key: String, modifiers: NSEvent.ModifierFlags, isEnabled: Bool, item: NSMenuItem)
            func listed(_ menu: NSMenu?, under path: String = "") -> [Listed] {
                guard let menu else { return [] }
                // As it is brought up to date before it opens or is asked
                // for a key: SwiftUI fills a menu in when it is needed.
                menu.delegate?.menuNeedsUpdate?(menu)
                menu.update()
                return menu.items.flatMap { item -> [Listed] in
                    let here = path.isEmpty ? item.title : "\(path) ▸ \(item.title)"
                    if let inner = item.submenu { return listed(inner, under: here) }
                    guard !item.isSeparatorItem else { return [] }
                    let modifiers = item.keyEquivalentModifierMask.intersection([.command, .shift, .option, .control])
                    return [(here, item.keyEquivalent, modifiers, item.isEnabled, item)]
                }
            }
            func tools() -> [Listed] { listed(NSApp.mainMenu?.items.first { $0.title == "Tools" }?.submenu) }
            func named(_ key: String, _ modifiers: NSEvent.ModifierFlags) -> String {
                let names = ["\u{1b}": "Esc", "\r": "Return", "\t": "Tab", " ": "Space", "\u{8}": "Delete", "\u{7f}": "Delete"]
                return (modifiers.contains(.control) ? "⌃" : "") + (modifiers.contains(.option) ? "⌥" : "")
                    + (modifiers.contains(.shift) ? "⇧" : "") + (modifiers.contains(.command) ? "⌘" : "")
                    + (names[key] ?? key.uppercased())
            }
            /// A rail's shortcut as a menu item holds it.
            func equivalent(_ shortcut: RailShortcut) -> (String, NSEvent.ModifierFlags) {
                var modifiers = NSEvent.ModifierFlags()
                if shortcut.shift { modifiers.insert(.shift) }
                if shortcut.command { modifiers.insert(.command) }
                return (named(shortcut.key == "delete" ? "\u{8}" : shortcut.key, modifiers), modifiers)
            }
            func type(_ characters: String, code: UInt16, shift: Bool = false) async {
                for kind in [NSEvent.EventType.keyDown, .keyUp] {
                    guard let key = NSEvent.keyEvent(
                        with: kind, location: .zero, modifierFlags: shift ? .shift : [],
                        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                        characters: shift ? characters.uppercased() : characters, charactersIgnoringModifiers: characters,
                        isARepeat: false, keyCode: code
                    ) else { continue }
                    // Through the queue, as a key pressed comes: past the
                    // canvas's monitor, the field being typed in, the menus.
                    NSApp.postEvent(key, atStart: false)
                }
                await rest(450)
            }
            /// An arrow, as the keyboard sends it: its function-key
            /// character, with the modifiers held.
            func arrow(_ code: UInt16, _ modifiers: NSEvent.ModifierFlags = []) async {
                let characters = String(UnicodeScalar(UInt16(code == 123 ? NSLeftArrowFunctionKey
                    : code == 124 ? NSRightArrowFunctionKey : code == 125 ? NSDownArrowFunctionKey : NSUpArrowFunctionKey))!)
                for kind in [NSEvent.EventType.keyDown, .keyUp] {
                    guard let key = NSEvent.keyEvent(
                        with: kind, location: .zero, modifierFlags: modifiers.union([.function, .numericPad]),
                        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                        characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code
                    ) else { continue }
                    NSApp.postEvent(key, atStart: false)
                }
                await rest(450)
            }
            /// The canvas's own keys, from Escape's on: the four, and the
            /// arrows under them.
            func canvasItems(_ menu: [Listed]) -> ArraySlice<Listed> {
                menu.drop { $0.path != "Cancel or Step Back" }
            }
            func settle() async {
                await rest(300)
                _ = await until(30) { !session.isBuilding }
                await comeForward()
                await rest(300)
            }

            // With the canvas in hand: every key a rail's tile shows is in
            // the Tools menu, on the item of the same name.
            window.makeFirstResponder(nil)
            session.selection = []
            await settle()
            expect(view.keyboard.canvasHasKeys, "with no field being typed in, the canvas has the keyboard")
            func against(_ state: String) {
                let menu = tools()
                let keyed = view.allCommands.filter { $0.shortcut != nil && $0.shortcut?.isCanvasKey == false }
                var missing = [String]()
                var seen = Set<String>()
                for item in keyed {
                    guard let shortcut = item.shortcut else { continue }
                    let (name, _) = equivalent(shortcut)
                    // Where two tiles have a key, the one a press runs has it.
                    guard seen.insert(name).inserted else { continue }
                    let holder = keyed.first { $0.shortcut == shortcut && $0.isEnabled } ?? item
                    if !menu.contains(where: { $0.path == holder.title && named($0.key, $0.modifiers) == name && $0.isEnabled == holder.isEnabled }) {
                        missing.append("\(holder.title) \(name)")
                    }
                }
                expect(!keyed.isEmpty && missing.isEmpty,
                      "\(state): the \(seen.count) keys the rails show are the Tools menu's" + (missing.isEmpty ? "" : ", but for \(missing.joined(separator: ", "))"))
                say("  " + menu.map { "\($0.path)\($0.key.isEmpty ? "" : " [\(named($0.key, $0.modifiers))]")\($0.isEnabled ? "" : " (off)")" }.joined(separator: " · "))
            }
            against("nothing selected")
            let canvasKeys = canvasItems(tools()).prefix(4).map { "\($0.path) [\(named($0.key, $0.modifiers))]" }
            expect(canvasKeys == ["Cancel or Step Back [Esc]", "Finish [Return]", "Next Choice [Tab]", "Show or Hide Selection [Space]"],
                  "and the canvas's own four: \(canvasKeys.joined(separator: ", "))")

            // Something selected: Hide is on H, and a press of H hides it
            // once, not once for the canvas and again for the menu.
            guard let solid = session.model.parts.first(where: { !$0.isSketch && !$0.isStudyGlyph }).flatMap({ session.feature(ofPart: $0.id) })
            else {
                say("nothing to select")
                front?.activate()
                exit(1)
            }
            func isHidden() -> Bool { session.current.feature(solid)?.isHidden == true }
            session.selection = [solid]
            await settle()
            against("a solid selected")
            expect(tools().contains { $0.path == "Hide" && $0.key == "h" && $0.isEnabled }, "Hide is on H")
            expect(tools().contains { $0.path == "Show or Hide Selection" && $0.isEnabled }, "and Space's item can be chosen")
            await type("h", code: 4)
            await settle()
            expect(isHidden(), "H hides what is selected, once")
            session.selection = [solid]
            await settle()
            await type(" ", code: 49)
            await settle()
            expect(!isHidden(), "and Space shows it again, once")

            // Chosen from the menu, the same.
            session.selection = [solid]
            await settle()
            if let hide = tools().first(where: { $0.path == "Hide" }), let menu = hide.item.menu {
                menu.performActionForItem(at: menu.index(of: hide.item))
                await settle()
                expect(isHidden(), "Hide chosen from the menu hides it")
                session.selection = [solid]
                await settle()
                await type(" ", code: 49)
                await settle()
                expect(!isHidden(), "and it is shown again")
            } else {
                expect(false, "Hide is in the menu to be chosen")
            }

            // No key is given twice anywhere in the menu bar.
            var owners = [String: [String]]()
            for item in listed(NSApp.mainMenu) where !item.key.isEmpty {
                owners[named(item.key, item.modifiers), default: []].append(item.path)
            }
            let twice = owners.filter { $0.value.count > 1 }
            expect(twice.isEmpty, "no key is two menu items': \(twice.map { "\($0.key) is \($0.value.joined(separator: " and "))" }.sorted().joined(separator: "; "))")

            // The arrows, under the canvas's four: → picks a solid, ↓ goes
            // in to one of its faces and again to one of that face's edges,
            // → goes on round, ↑ comes back out, ⌥→ turns the view.
            session.selection = []
            session.subSelection = []
            await settle()
            let arrowItems = canvasItems(tools()).dropFirst(4)
            expect(arrowItems.count == 14 && arrowItems.allSatisfy { !$0.key.isEmpty && $0.key.unicodeScalars.first.map { $0.value >= 0xF700 } == true },
                   "the Tools menu has the canvas's arrows under its four: \(arrowItems.map(\.path).joined(separator: ", "))")
            func picked() -> String {
                "\(session.selection.count) picked, \(session.subSelection.map(\.element.name).sorted().joined(separator: " "))"
            }
            func isOnly(_ kind: (DimensionalElement) -> Bool) -> Bool {
                session.subSelection.count == 1 && session.subSelection.first.map { kind($0.element) } == true
            }
            func isFace(_ element: DimensionalElement) -> Bool { if case .face = element { true } else { false } }
            func isEdge(_ element: DimensionalElement) -> Bool { if case .edge = element { true } else { false } }
            await arrow(124)
            await settle()
            expect(session.selection.count == 1 && session.subSelection.isEmpty, "→ picks a solid: \(picked())")
            await arrow(125)
            await settle()
            let firstFace = session.subSelection.first
            expect(isOnly(isFace), "↓ goes in to one of its faces: \(picked())")
            await arrow(124)
            await settle()
            expect(isOnly(isFace) && session.subSelection.first != firstFace, "→ goes on to the next face: \(picked())")
            await arrow(125)
            await settle()
            let firstEdge = session.subSelection.first
            expect(isOnly(isEdge), "↓ goes in to one of that face's edges: \(picked())")
            await arrow(124, .shift)
            await settle()
            expect(session.subSelection.count == 2 && session.subSelection.contains { $0 == firstEdge }, "⇧→ adds the next edge: \(picked())")
            await arrow(126)
            await settle()
            await arrow(126)
            await settle()
            expect(session.selection.count == 1 && session.subSelection.isEmpty, "↑ and ↑ come back out to the solid: \(picked())")
            let azimuth = session.viewpoint.azimuth
            await arrow(124, .option)
            await rest(Int(DocumentSession.turnDuration * 1000) + 300)
            expect(abs(remainder(session.viewpoint.azimuth - azimuth, 2 * .pi)) > 0.2, "⌥→ turns the view: \(azimuth) to \(session.viewpoint.azimuth)")
            await type("\u{1b}", code: 53)
            await settle()
            expect(session.selection.isEmpty && session.subSelection.isEmpty, "and Escape lets go of it: \(picked())")

            // A field being typed in has the keys: the menu claims none of
            // the tools', and a letter typed is the field's.
            session.selection = [solid]
            await settle()
            func fields(in view: NSView) -> [NSTextField] {
                ((view as? NSTextField).map { [$0] } ?? []) + view.subviews.flatMap { fields(in: $0) }
            }
            if let content = window.contentView,
               let field = fields(in: content).first(where: { $0.isEditable && $0.window === window && !$0.isHiddenOrHasHiddenAncestor }) {
                let was = field.stringValue
                window.makeFirstResponder(field)
                await rest(500)
                expect(window.firstResponder is NSText && !view.keyboard.canvasHasKeys, "a field typed in takes the keyboard from the canvas")
                let claimed = tools().filter { !$0.key.isEmpty }
                expect(claimed.isEmpty, "the Tools menu then claims no key: \(claimed.map { named($0.key, $0.modifiers) }.joined(separator: " "))")
                expect(tools().contains { $0.path == "Hide" && $0.isEnabled }, "though its items are still there to choose")
                (window.firstResponder as? NSText)?.selectAll(nil)
                await type("h", code: 4)
                await type("5", code: 23)
                let typed = (window.firstResponder as? NSText)?.string ?? ""
                expect(typed == "h5" && !isHidden(), "H and 5 typed there are the field's, and nothing is hidden or turned: “\(typed)”")
                // Left as it was.
                (window.firstResponder as? NSText)?.string = was
                window.makeFirstResponder(nil)
                await settle()
                expect(view.keyboard.canvasHasKeys && tools().contains { $0.key == "h" },
                       "the field left, the keys are the canvas's again\(window.isKeyWindow ? "" : " (the window has lost the front)")")
            } else {
                expect(false, "there is a field to type in")
            }

            // In a sketch the menu is the sketch's rails: its tools and
            // its constraints, and L takes up the line.
            session.selection = []
            await settle()
            view.modelCommands.newSketch(.xy)
            _ = await until(5) { session.editing != nil }
            await settle()
            against("in a sketch")
            await type("l", code: 37)
            expect(session.editing?.tool == .line, "L takes up the line: \(session.editing.map { "\($0.tool)" } ?? "no sketch")")
            expect(tools().contains { $0.path == "Next Choice" && !$0.isEnabled }, "Tab's item is off with no dimension being placed")
            await type("\u{1b}", code: 53)
            await type("\u{1b}", code: 53)
            await settle()
            expect(session.editing == nil, "Escape puts the line down, and again leaves the sketch")

            // With a tool in hand the rails' keys are not asked, and the
            // menu shows none of them; Escape and Return are still its.
            session.selection = []
            await settle()
            await type("s", code: 1)
            await settle()
            say("after S: \(view.workbench)")
            let inHand = tools()
            expect(canvasItems(inHand).prefix(2).allSatisfy { !$0.key.isEmpty }, "with something in hand Escape and Return are the menu's still")
            await type("\u{1b}", code: 53)
            await settle()
            await type("\u{1b}", code: 53)
            await settle()
            say("after Escape: \(view.workbench)")
            front?.activate()
            if tally.wrong > 0 { exit(1) }
            say("every check passed")
        case "stop":
            // A build stopped by Escape, and what was stopped built by a
            // click on the word that says so (`BuildCapsule`).
            let tally = Tally()
            func expect(_ isTrue: Bool, _ what: String) {
                say((isTrue ? "ok: " : "FAILED: ") + what)
                if !isTrue { tally.wrong += 1 }
            }
            if !NSApp.isActive { NSApp.activate() }
            window.makeKeyAndOrderFront(nil)
            await rest(600)
            let parts = session.model.parts.count
            session.buildAgainWhole()
            let slow = await until(60) { session.canStopBuild }
            expect(slow, "a build of the whole model is said to be under way")
            guard slow else { exit(1) }
            guard let key = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: "\u{1b}",
                charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53
            ) else { exit(1) }
            NSApp.sendEvent(key)
            expect(await until(2) { session.isBuildHeld }, "Escape stops it")
            expect(await until(5) { !session.isBuilding }, "and it is over within a moment")
            await rest(1500)
            expect(!session.isBuilding && session.isBuildHeld && session.model.parts.count == parts,
                   "nothing is built since, and the model on screen is the one before: \(session.model.parts.count) parts")
            shot("stopped")
            // The word, clicked where it is drawn: at the foot of the canvas,
            // in the middle, 14 points up and half its height more.
            func views<T: NSView>(_ kind: T.Type, in view: NSView) -> [T] {
                ((view as? T).map { [$0] } ?? []) + view.subviews.flatMap { views(kind, in: $0) }
            }
            guard let content = window.contentView,
                  let canvas = views(CanvasInputView.self, in: content).max(by: { $0.bounds.width < $1.bounds.width })
            else {
                expect(false, "the canvas is there")
                exit(1)
            }
            let foot = canvas.convert(canvas.bounds, to: nil)
            let point = NSPoint(x: foot.midX, y: foot.minY + 14 + 11)
            say("clicking the middle of the canvas's foot, at \(Int(point.x)), \(Int(point.y)) in the window")
            func click(_ at: NSPoint) {
                func mouse(_ type: NSEvent.EventType) -> NSEvent? {
                    NSEvent.mouseEvent(
                        with: type, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                        windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
                    )
                }
                guard let down = mouse(.leftMouseDown), let up = mouse(.leftMouseUp) else { return }
                NSApp.postEvent(up, atStart: false)
                NSApp.sendEvent(down)
            }
            // Beside it, on the canvas: nothing is built.
            click(NSPoint(x: point.x + 150, y: point.y))
            await rest(800)
            expect(session.isBuildHeld && !session.isBuilding, "a click on the canvas beside it builds nothing")
            click(point)
            expect(await until(3) { !session.isBuildHeld }, "a click on it takes it away")
            expect(await until(60) { !session.isBuilding } && session.model.parts.count == parts,
                   "and the model is as the document is: \(session.model.parts.count) parts")
            if tally.wrong > 0 { exit(1) }
            say("every check passed")
        case "pickmenu":
            // The menu of what is under a right-click: CanvasPickMenuProbe.swift.
            if await pickMenu(view, window: window, say: say, shot: shot) > 0 { exit(1) }
            say("every check passed")
        default:
            say("nothing to try called \(asked)")
        }
        exit(0)
    }
}
#endif

/// Says how long after the process began a window's document was first
/// drawn, and how long until it was built, then quits:
///
///     DIMENSIONAL_OPEN_PROBE=1 Dimensional model.dimensional
///
/// A document with its last meshes kept (`MeshCache`) is drawn from those
/// before it is built: the first number is then well under the second.
/// With `save` for the value it saves once built, which keeps the meshes,
/// and quits. A probe keeps them only in a folder it is given, as
/// `DIMENSIONAL_MESH_CACHE=<folder>`.
@MainActor
enum OpenProbe {
    private static let asked = ProcessInfo.processInfo.environment["DIMENSIONAL_OPEN_PROBE"]
    private static var isRunning = false

    static func run(_ session: DocumentSession) async {
        guard let asked, !isRunning else { return }
        isRunning = true
        func say(_ text: String) { FileHandle.standardError.write(Data("open: \(text)\n".utf8)) }
        var read: Double?
        var drawn: Double?
        var built: Double?
        while built == nil {
            try? await Task.sleep(for: .milliseconds(2))
            if read == nil, !session.current.features.isEmpty {
                read = sinceLaunch()
                say(String(format: "read %.2f s after launch", read!))
            }
            let shown = CanvasScene.debugLastModelID
            if drawn == nil, let shown, let interim = session.interim, shown == interim.id {
                drawn = sinceLaunch()
                say(String(format: "first drawn %.2f s after launch, from %d kept mesh(es)", drawn!, interim.parts.count))
            }
            if drawn == nil, let shown, shown == session.model.id, !session.model.parts.isEmpty {
                drawn = sinceLaunch()
                say(String(format: "first drawn %.2f s after launch, from the build", drawn!))
            }
            if session.model.parts.count > 0, !session.isBuilding {
                built = sinceLaunch()
                say(String(format: "built %.2f s after launch, %d part(s)", built!, session.model.parts.count))
            }
            if sinceLaunch() > 600 { say("gave up"); exit(1) }
        }
        if asked == "save" {
            #if os(macOS)
            guard let open = NSDocumentController.shared.documents.first, let url = open.fileURL, let type = open.fileType else {
                say("nothing to save")
                exit(1)
            }
            open.save(to: url, ofType: type, for: .saveOperation) { error in
                say(error.map { "could not save: \($0.localizedDescription)" } ?? "saved")
                exit(error == nil ? 0 : 1)
            }
            return
            #endif
        }
        exit(0)
    }

    /// Seconds since this process began.
    private static func sinceLaunch() -> Double {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.size
        var name: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&name, 4, &info, &size, nil, 0) == 0 else { return 0 }
        let start = info.kp_proc.p_starttime
        let began = Double(start.tv_sec) + Double(start.tv_usec) / 1e6
        return Date().timeIntervalSince1970 - began
    }
}

/// Times the turns of the main thread, by the clock and by the time the
/// thread itself was working in each, until something is so and a second
/// more.
@MainActor
final class MainThreadWatch {
    private(set) var turns: [(at: TimeInterval, took: TimeInterval, worked: TimeInterval)] = []
    private let began = Date()

    func until(_ condition: () -> Bool) async {
        var last = began, worked = Self.workedSoFar()
        var done: Date?
        while true {
            try? await Task.sleep(for: .milliseconds(4))
            let now = Date(), working = Self.workedSoFar()
            turns.append((now.timeIntervalSince(began), now.timeIntervalSince(last), working - worked))
            last = now
            worked = working
            if done == nil, condition() { done = now }
            if let done, now.timeIntervalSince(done) > 1 { break }
            if now.timeIntervalSince(began) > 600 { break }
        }
    }

    /// How long it took, and its worst turns.
    var report: String {
        let took = turns.map(\.took).sorted(), worked = turns.map(\.worked).sorted()
        guard let worst = took.last else { return "no turns" }
        var said = String(
            format: "%.2f s, %d turns, median %.1f ms, worst %.0f ms (main thread working at worst %.0f ms)",
            (turns.last?.at ?? 0) - 1, took.count, took[took.count / 2] * 1000, worst * 1000, (worked.last ?? 0) * 1000
        )
        for turn in turns.filter({ $0.took > 0.025 }).sorted(by: { $0.took > $1.took }).prefix(5) {
            said += String(format: "; %.0f ms at %.2f s", turn.took * 1000, turn.at)
        }
        return said
    }

    /// How long the thread this is called on has been working, user and
    /// system time together, in seconds.
    static func workedSoFar() -> TimeInterval {
        var info = thread_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<thread_basic_info>.size / MemoryLayout<integer_t>.size)
        let thread = mach_thread_self()
        defer { mach_port_deallocate(mach_task_self_, thread) }
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                thread_info(thread, thread_flavor_t(THREAD_BASIC_INFO), $0, &count)
            }
        }
        guard status == KERN_SUCCESS else { return 0 }
        func seconds(_ time: time_value_t) -> TimeInterval { Double(time.seconds) + Double(time.microseconds) / 1e6 }
        return seconds(info.user_time) + seconds(info.system_time)
    }
}

#if os(macOS)
import AppKit
import UniformTypeIdentifiers

/// Saves the document a window has open the way the Save command does, to
/// see the document group read and write it:
///
///     DIMENSIONAL_SAVE_PROBE=1 Dimensional.app/Contents/MacOS/Dimensional Bracket.dimensional
///
/// It waits for the model, hides or shows the last feature as one edit,
/// says whether the document knows it has changed and whether Undo has the
/// edit, saves, and quits. With `undo` for the value the edit is taken back
/// first; with `autosave` nothing saves it but the document group, which is
/// waited for; with a path ending in `.dimensional` the document is saved
/// there instead, which is what an import needs, having no file of its own;
/// with `twice` it is edited and saved a second time; with `autosaves` it is
/// edited and left to be saved six times over while the package is stirred
/// from outside and hidden files come and go in it, and fails if the document
/// is ever read again or is left unsaved. With `watch` nothing
/// is done but to say every few seconds what the document holds, while the
/// package is changed from outside; `watch-edited` makes the edit first, and
/// `watch-edited:Revert` presses that button of the sheet that then asks.
@MainActor
enum SaveProbe {
    private static let asked = ProcessInfo.processInfo.environment["DIMENSIONAL_SAVE_PROBE"]
    private static var isRunning = false

    static func run(_ session: DocumentSession, document: DimensionalDocument) async {
        guard let asked, !isRunning else { return }
        isRunning = true
        func say(_ text: String) { FileHandle.standardError.write(Data("save: \(text)\n".utf8)) }
        while !session.hasBuilt || session.isBuilding {
            try? await Task.sleep(for: .milliseconds(200))
        }
        // Long enough for the Finder's picture of it to be made.
        try? await Task.sleep(for: .seconds(4))
        guard let open = NSDocumentController.shared.documents.first else {
            say("no document is open")
            exit(1)
        }
        say("\(document.contents.features.count) feature(s), at \(document.fileURL?.path ?? "no file"), changed \(open.isDocumentEdited)")
        // A document read again has its features' ids made anew, which is
        // how a reload is told here.
        var first = document.contents.features.first?.id
        var reloads = 0
        func countReloads() {
            let now = document.contents.features.first?.id
            if now != first { reloads += 1 }
            first = now
        }
        if asked.hasPrefix("autosaves") {
            // Edited and left to the document group to save, time after
            // time, while a hidden file in the package is touched, as a
            // service that keeps the package in step with other machines
            // stirs it at any time: the document's own saving is no change
            // from outside, and nothing is to be read again.
            let stirred = document.fileURL?.appendingPathComponent(".stirred")
            if let stirred { try? Data().write(to: stirred) }
            let stirring = Task {
                while !Task.isCancelled, let stirred {
                    try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: stirred.path)
                    try? await Task.sleep(for: .milliseconds(700))
                }
            }
            defer { stirring.cancel() }
            let undo = open.undoManager
            var unsaved = 0
            for round in 1...6 {
                // A file new in the package gives the package a new date,
                // which is no change to the document either: AppKit, which
                // saves nothing over a date it does not know, is to be
                // told it.
                if let package = document.fileURL {
                    let beside = package.appendingPathComponent(".beside-\(round)")
                    try? Data().write(to: beside)
                    try? await Task.sleep(for: .seconds(2))
                    try? FileManager.default.removeItem(at: beside)
                    try? await Task.sleep(for: .seconds(2))
                }
                undo?.groupsByEvent = false
                undo?.beginUndoGrouping()
                session.commit?("Probe") { contents in
                    if let last = contents.features.indices.last { contents.features[last].isHidden.toggle() }
                }
                undo?.endUndoGrouping()
                undo?.groupsByEvent = true
                for _ in 0..<150 where open.isDocumentEdited {
                    try? await Task.sleep(for: .milliseconds(200))
                    countReloads()
                }
                for _ in 0..<10 {
                    try? await Task.sleep(for: .milliseconds(200))
                    countReloads()
                }
                if open.isDocumentEdited { unsaved += 1 }
                say("round \(round): changed \(open.isDocumentEdited), read again \(reloads) time(s)")
            }
            if let stirred { try? FileManager.default.removeItem(at: stirred) }
            // The first edit may wait longer than this for its save.
            if unsaved > 1 {
                say("FAILED: left to itself it was not saved, \(unsaved) time(s) of 6")
                exit(1)
            }
            say(reloads == 0 ? "passed" : "FAILED: its own saving was taken for a change from outside")
            exit(reloads == 0 ? 0 : 1)
        }
        if asked.hasPrefix("watch") {
            // Changed from outside while it is open, with or without an
            // edit of its own not yet saved.
            if asked.hasPrefix("watch-edited") {
                let undo = open.undoManager
                undo?.groupsByEvent = false
                undo?.beginUndoGrouping()
                session.commit?("Probe") { contents in
                    if let last = contents.features.indices.last { contents.features[last].isHidden.toggle() }
                }
                undo?.endUndoGrouping()
                undo?.groupsByEvent = true
            }
            // `watch-edited:Revert` presses that button of whatever sheet
            // comes up to ask.
            let answer = asked.split(separator: ":").dropFirst().first.map(String.init)
            var answered = false
            for _ in 0..<10 {
                try? await Task.sleep(for: .seconds(3))
                let sheet = NSApp.windows.compactMap(\.attachedSheet).first
                var texts = [String]()
                var buttons = [NSButton]()
                func gather(_ view: NSView) {
                    if let button = view as? NSButton { buttons.append(button) }
                    else if let text = view as? NSTextField, !text.stringValue.isEmpty { texts.append(text.stringValue) }
                    view.subviews.forEach(gather)
                }
                if let content = sheet?.contentView { gather(content) }
                countReloads()
                say("watching: \(document.contents.features.count) feature(s), changed \(open.isDocumentEdited), read again \(reloads) time(s)"
                    + (sheet == nil ? "" : ", asked \(texts) \(buttons.map(\.title))"))
                if !answered, let answer, let button = buttons.first(where: { $0.title == answer }) {
                    answered = true
                    say("pressing \(answer)")
                    // From the run loop, as a click comes, not from here.
                    Timer.scheduledTimer(withTimeInterval: 0.1, repeats: false) { _ in
                        MainActor.assumeIsolated { button.performClick(nil) }
                    }
                }
            }
            exit(0)
        }
        // The edit is one undo group, begun and ended here. In a window
        // the undo manager does that itself, round the event the edit came
        // in; nothing here is an event. The group's closing is what tells
        // the document group there is something to save.
        let undo = open.undoManager
        undo?.groupsByEvent = false
        undo?.beginUndoGrouping()
        session.commit?("Probe") { contents in
            if let last = contents.features.indices.last { contents.features[last].isHidden.toggle() }
        }
        undo?.endUndoGrouping()
        undo?.groupsByEvent = true
        try? await Task.sleep(for: .milliseconds(500))
        say("after an edit: changed \(open.isDocumentEdited), can undo \(open.undoManager?.canUndo ?? false) '\(open.undoManager?.undoActionName ?? "")'")
        if asked == "undo" {
            let edited = document.contents
            open.undoManager?.undo()
            try? await Task.sleep(for: .milliseconds(500))
            say("after undo: taken back \(document.contents != edited), changed \(open.isDocumentEdited), can redo \(open.undoManager?.canRedo ?? false)")
        }
        if asked == "autosave" {
            // Nothing saves it but the document group itself.
            for _ in 0..<10 where open.isDocumentEdited {
                try? await Task.sleep(for: .seconds(3))
            }
            say("left to itself: changed \(open.isDocumentEdited)")
            exit(0)
        }
        let elsewhere = asked.hasSuffix(".dimensional") ? URL(fileURLWithPath: asked) : nil
        guard let url = elsewhere ?? open.fileURL else {
            say("nowhere to save")
            exit(1)
        }
        open.save(
            to: url, ofType: UTType.dimensionalDocument.identifier,
            for: elsewhere == nil ? .saveOperation : .saveAsOperation
        ) { error in
            say(error.map { "failed: \($0)" } ?? "saved \(url.path), changed \(open.isDocumentEdited)")
            if asked == "twice", error == nil {
                Task { @MainActor in
                    undo?.groupsByEvent = false
                    undo?.beginUndoGrouping()
                    session.commit?("Probe") { contents in
                        if let last = contents.features.indices.last { contents.features[last].isHidden.toggle() }
                    }
                    undo?.endUndoGrouping()
                    undo?.groupsByEvent = true
                    try? await Task.sleep(for: .seconds(1))
                    open.save(to: url, ofType: UTType.dimensionalDocument.identifier, for: .saveOperation) { error in
                        say(error.map { "failed again: \($0)" } ?? "saved again, changed \(open.isDocumentEdited)")
                        let status: Int32 = error == nil ? 0 : 1
                        Task { @MainActor in
                            try? await Task.sleep(for: .seconds(1))
                            exit(status)
                        }
                    }
                }
                return
            }
            // After whatever the save still has to tidy away.
            let status: Int32 = error == nil ? 0 : 1
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1))
                exit(status)
            }
        }
    }
}
#endif
#endif

#if DEBUG && os(macOS)
/// A drag of files as one from the Finder comes to a view.
private final class FileDrag: NSObject, NSDraggingInfo {
    let pasteboard = NSPasteboard(name: NSPasteboard.Name("com.twarge.app.dimensional.drop-probe.\(getpid())"))
    let window: NSWindow
    let point: NSPoint

    init(_ dragged: [any NSPasteboardWriting], to point: NSPoint, in window: NSWindow) {
        self.window = window
        self.point = point
        super.init()
        pasteboard.clearContents()
        pasteboard.writeObjects(dragged)
    }

    var draggingDestinationWindow: NSWindow? { window }
    var draggingSourceOperationMask: NSDragOperation { [.copy, .link, .generic] }
    var draggingLocation: NSPoint { point }
    var draggedImageLocation: NSPoint { point }
    var draggedImage: NSImage? { nil }
    var draggingPasteboard: NSPasteboard { pasteboard }
    var draggingSource: Any? { nil }
    /// One drag told from the next, as a list does.
    let draggingSequenceNumber = Int.random(in: 1...1_000_000_000)
    var draggingFormation = NSDraggingFormation.default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    func enumerateDraggingItems(
        options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass],
        searchOptions: [NSPasteboard.ReadingOptionKey: Any], using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void
    ) {
        var isDone = ObjCBool(false)
        for (index, item) in (pasteboard.pasteboardItems ?? []).enumerated() {
            block(NSDraggingItem(pasteboardWriter: item), index, &isDone)
            if isDone.boolValue { return }
        }
    }
    func resetSpringLoading() {}
}

/// The window probe's `drop`.
@MainActor
enum FileDropProbe {
    static func run(_ view: DocumentView, in window: NSWindow, rowsOnly: Bool, say: (String) -> Void) async {
        guard let path = rowsOnly ? "" : ProcessInfo.processInfo.environment["DIMENSIONAL_PROBE_FILE"],
              let content = window.contentView, let frame = content.superview else {
            say("DIMENSIONAL_PROBE_FILE names no file")
            exit(1)
        }
        let file = URL(fileURLWithPath: path)
        let other = FileManager.default.temporaryDirectory.appendingPathComponent("drop-probe.txt")
        try? Data("no model".utf8).write(to: other)
        func views<T: NSView>(_ kind: T.Type, in view: NSView) -> [T] {
            ((view as? T).map { [$0] } ?? []) + view.subviews.flatMap { views(kind, in: $0) }
        }
        /// The view AppKit gives a drag at a point: the deepest, the front
        /// ones first, that is registered for something it carries.
        func target(_ point: NSPoint, _ types: Set<NSPasteboard.PasteboardType>, in view: NSView) -> NSView? {
            guard !view.isHidden, view.bounds.contains(view.convert(point, from: nil)) else { return nil }
            for inner in view.subviews.reversed() {
                if let found = target(point, types, in: inner) { return found }
            }
            // SwiftUI's are registered for data of any kind (`public.data`).
            let isRegistered = view.registeredDraggedTypes.contains { wanted in
                types.contains { type in
                    if type == wanted { return true }
                    guard let type = UTType(type.rawValue), let wanted = UTType(wanted.rawValue) else { return false }
                    return type.conforms(to: wanted)
                }
            }
            return isRegistered ? view : nil
        }
        /// Takes a drag to a point and lets go there. What came of it.
        func letGo(_ drag: FileDrag, at point: NSPoint) async -> String {
            let types = Set(drag.pasteboard.types ?? [])
            guard let target = target(point, types, in: frame) else { return "no view there takes it" }
            var offered = target.draggingEntered(drag)
            // A view with no say of its own in this keeps its first
            // answer, which AppKit's own drag remembers and this does not.
            let updated = #selector(NSDraggingDestination.draggingUpdated(_:))
            let hasSay = type(of: target).instanceMethod(for: updated) != NSView.instanceMethod(for: updated)
            for _ in 0..<5 where hasSay {
                try? await Task.sleep(for: .milliseconds(40))
                offered = target.draggingUpdated(drag)
            }
            let did = "\(type(of: target)) offers \(offered.rawValue)"
            if offered.isEmpty {
                target.draggingExited(drag)
            } else if target.prepareForDragOperation(drag), target.performDragOperation(drag) {
                target.concludeDragOperation(drag)
                return did + ", took it"
            }
            return did
        }
        var wrong = 0
        func drop(_ urls: [URL], at point: NSPoint, _ place: String, makes: Int? = nil, isTaken: Bool) async {
            let before = view.document.contents.features.count
            let did = await letGo(FileDrag(urls.map { $0 as NSURL }, to: point, in: window), at: point)
            for _ in 0..<60 where view.document.contents.features.count == before && did.hasSuffix("took it") {
                try? await Task.sleep(for: .milliseconds(50))
            }
            if did.hasSuffix("took it") { try? await Task.sleep(for: .milliseconds(400)) }
            let made = view.document.contents.features.count - before
            let isRight = makes.map { $0 == made } ?? ((made > 0) == isTaken)
            if !isRight { wrong += 1 }
            say("\(isRight ? "ok" : "WRONG") \(place), \(urls.map(\.pathExtension).joined(separator: " and ")): \(made) features made; \(did)")
            // As it was, for the next.
            if made > 0 {
                window.undoManager?.undo()
                try? await Task.sleep(for: .milliseconds(300))
            }
        }
        func middle(of view: NSView) -> NSPoint { view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil) }
        /// The sidebar's rows, and the room under them.
        func inSidebar() -> [(String, NSPoint)] {
            guard let table = views(NSTableView.self, in: content).first else { return [] }
            var places = [(String, NSPoint)]()
            for row in 0..<min(table.numberOfRows, 12) {
                let rect = table.convert(table.rect(ofRow: row), to: nil)
                // One scrolled out of sight cannot be dropped on.
                guard content.convert(content.bounds, to: nil).contains(NSPoint(x: rect.midX, y: rect.midY)) else { continue }
                places.append(("the sidebar's row \(row)", NSPoint(x: rect.midX, y: rect.midY)))
            }
            if let scroll = table.enclosingScrollView {
                let rect = scroll.convert(scroll.bounds, to: nil)
                places.append(("the foot of the sidebar", NSPoint(x: rect.midX, y: rect.minY + 12)))
            }
            return places
        }
        var places = inSidebar()
        if let canvas = views(CanvasInputView.self, in: content).first {
            let rect = canvas.convert(canvas.bounds, to: nil)
            places.append(("the middle of the canvas", middle(of: canvas)))
            places.append(("the canvas's corner", NSPoint(x: rect.minX + rect.width * 0.2, y: rect.minY + rect.height * 0.2)))
            places.append(("the canvas's left rail", NSPoint(x: rect.minX + 28, y: rect.midY)))
            if window.frame.width - rect.maxX > 100 {
                places.append(("the inspector", NSPoint(x: (rect.maxX + window.frame.width) / 2, y: rect.midY)))
            }
        }
        // A row goes where it is let go of: into a part on the middle of
        // the part's row, out of every part under the last row, and before
        // or after another row on that row's upper or lower edge, where the
        // document can have it there. A material goes to the solid whose
        // row it is let go of on.
        if rowsOnly {
            let parts = view.document.contents.features.filter(\.isPart).map(\.id)
            guard let solid = view.document.contents.bodies.map(\.tip).first(where: { !parts.contains($0) }) else { exit(1) }
            var holder: UUID?
            view.edit("New Part") { holder = $0.add(.part(Feature.Part()), named: "Holder").id }
            view.edit("Take out of Its Part") { $0.move([solid], into: nil) }
            // Every row at the top shut, so that there is room under the
            // last of them, and after a row is not into it.
            let all = view.document.contents.tree.map(\.id)
            view.session.expandedRows.subtract(all)
            view.session.collapsedRows.formUnion(all)
            try? await Task.sleep(for: .milliseconds(800))
            /// The row at the top of the tree that a feature is in.
            func row(of id: UUID) -> String? {
                func find(_ nodes: [FeatureNode]) -> String? {
                    for node in nodes {
                        if case let .feature(feature) = node.content, feature.isPart {
                            if feature.id == id { return node.id }
                            if let found = find(node.children) { return found }
                        } else if node.features.contains(id) {
                            return node.id
                        }
                    }
                    return nil
                }
                return find(view.document.contents.tree)
            }
            /// Where a row is, in the window: a point `part` of the way down it.
            func place(_ row: String, _ part: CGFloat) -> NSPoint? {
                guard let frame = TreeDropState.shown?.laid()?.frames[row] else { return nil }
                return NSPoint(x: frame.midX, y: window.frame.height - (frame.minY + frame.height * part))
            }
            /// Drags rows to a point and lets go of them there.
            func drag(_ rows: [String], to point: NSPoint) async -> String {
                NSApp.updateWindows()
                let item = NSPasteboardItem()
                item.setData(Data(rows.joined(separator: "\n").utf8), forType: NSPasteboard.PasteboardType(UTType.treeRows.identifier))
                TreeDrag.current = (ObjectIdentifier(view.session), rows)
                let did = await letGo(FileDrag([item], to: point, in: window), at: point)
                try? await Task.sleep(for: .milliseconds(400))
                return did
            }
            func check(_ isRight: Bool, _ what: String, _ did: String) {
                if !isRight { wrong += 1 }
                say("\(isRight ? "ok" : "WRONG") \(what) (\(did))")
            }
            /// Holds rows over a point, pictures the window with the mark
            /// that shows where they would go, and takes them away again:
            /// `<DIMENSIONAL_PROBE_OUTPUT>-<name>.png`.
            func picture(_ rows: [String], over point: NSPoint, as name: String) async {
                guard let out = ProcessInfo.processInfo.environment["DIMENSIONAL_PROBE_OUTPUT"] else { return }
                NSApp.updateWindows()
                let item = NSPasteboardItem()
                item.setData(Data(rows.joined(separator: "\n").utf8), forType: NSPasteboard.PasteboardType(UTType.treeRows.identifier))
                TreeDrag.current = (ObjectIdentifier(view.session), rows)
                let held = FileDrag([item], to: point, in: window)
                guard let over = target(point, Set(held.pasteboard.types ?? []), in: frame) else { return }
                _ = over.draggingEntered(held)
                for _ in 0..<3 {
                    try? await Task.sleep(for: .milliseconds(60))
                    _ = over.draggingUpdated(held)
                }
                try? await Task.sleep(for: .milliseconds(300))
                if let drawn = frame.bitmapImageRepForCachingDisplay(in: frame.bounds) {
                    frame.cacheDisplayLessGlass(in: frame.bounds, to: drawn)
                    try? drawn.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(out)-\(name).png"))
                }
                over.draggingExited(held)
            }
            guard let holder, let mine = row(of: solid) else { exit(1) }
            if let point = place(holder.uuidString, 0.5) { await picture([mine], over: point, as: "drop-into") }
            // Into the part, on the middle of its row.
            if let point = place(holder.uuidString, 0.5) {
                let frame = TreeDropState.shown?.laid()?.frames[holder.uuidString]
                let did = await drag([mine], to: point)
                check(view.document.contents.partOf[solid] == holder, "a row let go of on a part's row goes into the part", did)
                // With a ring round the part's row while it was over it.
                check(frame != nil && TreeDropState.shown?.mark.last == frame.map { .ring($0) }, "and the part's row was ringed", "\(String(describing: TreeDropState.shown?.mark.last))")
            } else {
                check(false, "the part's row is in the list", "no frame")
            }
            // And out of it, under the last row.
            if let foot = inSidebar().last?.1 {
                let did = await drag([mine], to: foot)
                check(view.document.contents.partOf[solid] == nil, "a row let go of under the rows comes out of its part", did)
            }
            // Before and after another row: two solids of the probe's own,
            // in no part, each taken to the other side of the other.
            var made = Set<UUID>()
            view.edit("Paste") { made = (try? $0.paste("probea = sphere(radius = 3)\nprobeb = sphere(radius = 2)\n")) ?? [] }
            try? await Task.sleep(for: .milliseconds(800))
            let pair = view.document.contents.features.filter { made.contains($0.id) }.compactMap { row(of: $0.id) }
            var moved = 0
            if pair.count == 2 {
                if let point = place(pair[0], 0.1) { await picture([pair[1]], over: point, as: "drop-before") }
                for (carried, other, isAfter) in [(pair[0], pair[1], true), (pair[1], pair[0], false)] {
                    let before = view.document.contents
                    let can = before.placing([carried], at: isAfter ? .after(other) : .before(other)) != nil
                    guard let point = place(other, isAfter ? 0.9 : 0.1) else {
                        check(false, "the probe's rows are in the list", "no frame")
                        continue
                    }
                    let edge = TreeDropState.shown?.laid()?.frames[other].map { isAfter ? $0.maxY : $0.minY }
                    let did = await drag([carried], to: point)
                    // With a line at that edge of the row while it was over it.
                    if case let .line(y, from, to)? = TreeDropState.shown?.mark.last, let edge {
                        // Midway to the row beside it, where there is one.
                        check(abs(y - edge) < 9 && to - from > 40, "a line was drawn at the row's \(isAfter ? "lower" : "upper") edge", "y \(y), the edge \(edge), \(from) to \(to)")
                    } else {
                        check(false, "a line was drawn where the row would go", "\(String(describing: TreeDropState.shown?.mark.last))")
                    }
                    let order = view.document.contents.tree.map(\.id)
                    let isBeside = order.firstIndex(of: carried).flatMap { at in
                        order.firstIndex(of: other).map { isAfter ? at == $0 + 1 : at == $0 - 1 }
                    } ?? false
                    check(can && isBeside, "a row let go of \(isAfter ? "after" : "before") another is there", did)
                    if view.document.contents != before {
                        moved += 1
                        // As it was, for the next.
                        view.edit("Move Back") { $0 = before }
                        try? await Task.sleep(for: .milliseconds(400))
                    }
                }
                // And onto itself, which is nowhere to go.
                if let point = place(pair[0], 0.5) {
                    let before = view.document.contents
                    let did = await drag([pair[0]], to: point)
                    check(view.document.contents == before, "a row let go of on itself stays", did)
                }
            }
            check(moved == 2, "rows change places: \(moved) of 2 drops moved a row", "\(pair.count) rows made")
            // A material, on the row of the solid.
            if let material = PartMaterial.allCases.first(where: { $0.name != view.document.contents.feature(solid)?.material?.name }),
               let point = place(mine, 0.5) {
                let before = view.document.contents
                NSApp.updateWindows()
                let did = await letGo(FileDrag([MaterialDrag.token(material) as NSString], to: point, in: window), at: point)
                for _ in 0..<40 where view.document.contents == before { try? await Task.sleep(for: .milliseconds(50)) }
                check(view.document.contents != before, "a material let go of on a solid's row is given to the solid", did)
            }
            // A drag begun with the mouse on a row says which rows it
            // carries: the button down on the row and the pointer moved,
            // as the list waits for before it begins one.
            if let point = place(mine, 0.5) {
                TreeDrag.current = nil
                func mouse(_ type: NSEvent.EventType, _ at: NSPoint) -> NSEvent? {
                    NSEvent.mouseEvent(
                        with: type, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                        windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
                    )
                }
                for step in 1...6 {
                    if let moved = mouse(.leftMouseDragged, NSPoint(x: point.x + CGFloat(step * 4), y: point.y - CGFloat(step * 4))) {
                        NSApp.postEvent(moved, atStart: false)
                    }
                }
                if let up = mouse(.leftMouseUp, NSPoint(x: point.x + 24, y: point.y - 24)) { NSApp.postEvent(up, atStart: false) }
                if let down = mouse(.leftMouseDown, point) { NSApp.sendEvent(down) }
                try? await Task.sleep(for: .milliseconds(500))
                check(TreeDrag.current?.rows == [mine], "a drag begun on a row carries the row", "\(TreeDrag.current?.rows ?? [])")
            }
            say(wrong == 0 ? "drop: rows go where they are let go of" : "drop: \(wrong) WRONG")
            exit(wrong == 0 ? 0 : 1)
        }
        for (name, point) in places {
            await drop([file], at: point, name, isTaken: true)
            await drop([other], at: point, name, isTaken: false)
        }
        // What else is put up where the canvas is, several files at once,
        // and a picture on the face that is selected.
        guard let spot = places.first(where: { $0.0 == "the middle of the canvas" })?.1,
              let foot = places.first(where: { $0.0 == "the foot of the sidebar" })?.1 else { exit(1) }
        let session = view.session
        let single = view.document.contents.features.count
        if let opened = try? DocumentContents.open(file) {
            var both = view.document.contents
            both.merge(opened.contents)
            both.merge(opened.contents)
            let made = both.features.count - single
            await drop([file, file], at: spot, "two files on the canvas, as one step", makes: made, isTaken: true)
            await drop([file, other, file], at: foot, "two files and no model on the sidebar", makes: made, isTaken: true)
            if view.document.contents.features.count != single {
                wrong += 1
                say("WRONG one undo did not take both files back")
            }
        }
        let picture = FileManager.default.temporaryDirectory.appendingPathComponent("drop-probe.png")
        let dots = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 8, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
            isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        )
        try? dots?.representation(using: .png, properties: [:])?.write(to: picture)
        let flat = session.model.parts.lazy.compactMap { part -> DimensionalSubElement? in
            let faces = Set(part.mesh.vertices.map { Int($0.faceID) })
            return faces.sorted().first { (try? DecalFrame(of: part.mesh, faces: [$0])) != nil }
                .map { DimensionalSubElement(objectID: part.id, element: .face($0)) }
        }.first
        if let flat {
            for (place, point) in [("the canvas", spot), ("the sidebar", foot)] {
                session.subSelection = [flat]
                try? await Task.sleep(for: .milliseconds(200))
                await drop([picture], at: point, "a picture on \(place), a face selected", makes: 1, isTaken: true)
            }
        }
        session.subSelection = []
        view.modelCommands.newDrawing?()
        try? await Task.sleep(for: .seconds(2))
        await drop([file], at: spot, "a drawing's sheet (open: \(session.openDrawing != nil))", isTaken: true)
        session.openDrawing = nil
        view.newBOM()
        try? await Task.sleep(for: .seconds(1))
        await drop([file], at: spot, "a bill of materials (open: \(session.openBOM != nil))", isTaken: true)
        say(wrong == 0 ? "drop: every place took the file" : "drop: \(wrong) WRONG")
        exit(wrong == 0 ? 0 : 1)
    }
}
#endif

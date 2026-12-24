// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

@testable import DimensionalCore
import Foundation
import simd
import Testing

/// Holes called out on a drawing: found from their faces whatever made
/// them, read as a machinist is told them, grouped by view, and given once.
@Suite struct HoleCalloutTests {
    // MARK: Reading a section

    /// Every kind of Hole a section can say comes back from its section as
    /// the same hole.
    @Test func aHolesSectionReadsBackAsTheHole() throws {
        let sketch = UUID(), target = UUID()
        func hole(_ make: (inout Feature.Hole) -> Void) -> Feature.Hole {
            var hole = Feature.Hole(sketch: sketch, target: target)
            hole.diameter = 4
            hole.depth = 5
            hole.point = 118
            make(&hole)
            return hole
        }
        let cases: [Feature.Hole] = [
            hole { _ in },
            hole { $0.point = nil },
            hole { $0.depth = nil; $0.point = nil },
            hole { $0.mouth = .counterbore(diameter: 7, depth: 2) },
            hole { $0.mouth = .countersink(diameter: 7, angle: 90) },
            hole { $0.mouth = .counterdrill(diameter: 7, depth: 2, angle: 90) },
            hole { $0.taper = 10; $0.point = nil },
            hole { $0.mouth = .counterbore(diameter: 7, depth: 2); $0.taper = 5 },
        ]
        for made in cases {
            let section = try made.section(through: 12).map { SIMD2($0.x, $0.y) }
            let end = made.depth == nil ? "through" : made.point == nil ? "flat" : "point"
            let spec = try #require(HoleSpec(section: section, end: end), "\(made)")
            #expect(abs(spec.diameter - made.diameter) < 1e-9, "\(made) → \(spec)")
            #expect(spec.depth.map { abs($0 - (made.depth ?? 0)) < 1e-9 } ?? (made.depth == nil), "\(made) → \(spec)")
            #expect(abs(spec.taper - made.taper) < 1e-9, "\(made) → \(spec)")
            switch (spec.mouth, made.mouth) {
            case (.plain, .plain): break
            case let (.counterbore(a, b), .counterbore(c, d)): #expect(abs(a - c) < 1e-9 && abs(b - d) < 1e-9)
            case let (.countersink(a, b), .countersink(c, d)): #expect(abs(a - c) < 1e-9 && abs(b - d) < 1e-6)
            case let (.counterdrill(a, b, x), .counterdrill(c, d, y)):
                #expect(abs(a - c) < 1e-9 && abs(b - d) < 1e-9 && abs(x - y) < 1e-6)
            default: Issue.record("\(made.mouth) read as \(spec.mouth)")
            }
            if let point = made.point, made.depth != nil {
                guard case let .point(angle) = spec.end else { Issue.record("\(spec.end)"); continue }
                #expect(abs(angle - point) < 1e-6, "\(made) → \(spec)")
            }
        }
        // A groove inside a bore is no hole a callout says.
        #expect(HoleSpec(section: [SIMD2(0, 0), SIMD2(2, 0), SIMD2(2, 2), SIMD2(3, 2), SIMD2(3, 3), SIMD2(2, 3), SIMD2(2, 6), SIMD2(0, 6)], end: "flat") == nil)
    }

    @Test func aCalloutSaysEachSizeInOrder() {
        func spec(_ diameter: Double, _ depth: Double?, _ end: HoleSpec.End, _ mouth: Feature.Hole.Mouth = .plain) -> HoleSpec {
            var spec = HoleSpec(diameter: diameter, depth: depth, end: end)
            spec.mouth = mouth
            return spec
        }
        #expect(spec(6.6, nil, .through).callout(count: 4) == ["4× ⌀6.6 THRU"])
        #expect(spec(5, 15, .point(angle: 118)).callout(count: 1) == ["⌀5 ↧15"])
        #expect(spec(6.6, nil, .through, .counterbore(diameter: 11, depth: 6.8)).callout(count: 4) == ["4× ⌀6.6 THRU", "⌴ ⌀11 ↧6.8"])
        #expect(spec(6.6, nil, .through, .countersink(diameter: 12, angle: 90)).callout(count: 1) == ["⌀6.6 THRU", "⌵ ⌀12 × 90°"])
        #expect(spec(6.6, 10, .flat, .counterdrill(diameter: 11, depth: 4, angle: 90)).callout(count: 2)
            == ["2× ⌀6.6 ↧10", "⌀11 ↧4 × 90°"])
        var tapped = spec(5, 15, .point(angle: 118))
        tapped.thread = HoleThread(size: "M6x1", tolerance: "6H", depth: 12)
        #expect(tapped.callout(count: 2) == ["2× M6×1-6H ↧12", "⌀5 ↧15"])
        var through = spec(5, nil, .through)
        through.thread = HoleThread(size: "1/4-20 UNC", tolerance: "2B")
        #expect(through.callout(count: 1) == ["1/4-20 UNC-2B THRU"])
        var fitted = spec(8, nil, .through)
        fitted.taper = 0
        #expect(fitted.callout(count: 1, fit: "H7") == ["⌀8 H7 THRU"])
    }

    @Test func threadSizesAreFoundHoweverTheyAreWritten() {
        #expect(ThreadSize.named("M6")?.name == "M6x1")
        #expect(ThreadSize.named("M6x1.0")?.tapDrill == 5)
        #expect(ThreadSize.named("M10×1.25")?.isCoarse == false)
        #expect(ThreadSize.named("1/4-20 UNC")?.nutClass == "2B")
        #expect(ThreadSize.named("M7x3") == nil)
        #expect(HoleThread(size: "M6x1", tolerance: "6H", isLeftHanded: true).designation == "M6×1-6H LH")
    }

    // MARK: Found from the model

    /// A plate 120 by 80 by 22 with four counterbored holes right through,
    /// two tapped blind holes, a countersunk hole made by a Hole and one
    /// bored by a pocket of a circle.
    static let plate = """
    @settings(defaultLengthUnit = mm)

    Body = body() {
      outline = sketch(on = XY) {
        bottom = line(start = [0, 0], end = [120, 0])
        right = line(start = [120, 0], end = [120, 80])
        top = line(start = [120, 80], end = [0, 80])
        left = line(start = [0, 80], end = [0, 0])
        coincident([bottom.end, right.start])
        coincident([right.end, top.start])
        coincident([top.end, left.start])
        coincident([left.end, bottom.start])
      }
      plate = extrude(outline, length = 22)
      corners = sketch(on = offsetPlane(XY, offset = 22)) {
        a = point(at = [12, 12])
        b = point(at = [108, 12])
        c = point(at = [12, 68])
        d = point(at = [108, 68])
      }
      bolts = hole(corners, diameter = 6.6, extent = throughAll, counterbore = { diameter = 11, depth = 6.8 })
      middle = sketch(on = offsetPlane(XY, offset = 22)) {
        a = point(at = [45, 40])
        b = point(at = [75, 40])
      }
      tapped = hole(middle, diameter = 5, depth = 15, point = 118deg, thread = { size = "M6x1", class = "6H", depth = 12 })
      sink = sketch(on = offsetPlane(XY, offset = 22)) {
        a = point(at = [60, 64])
      }
      sunk = hole(sink, diameter = 6.6, extent = throughAll, countersink = { diameter = 12, angle = 90deg })
      bore = sketch(on = offsetPlane(XY, offset = 22)) {
        c = circle(center = [60, 16], radius = 4)
        diameter(c, 8)
      }
      pocket = extrudeCut(bore, length = 10)
    }
    """

    private func sources(_ text: String, last: String) async throws -> (DocumentContents, [DrawingSource]) {
        let contents = try DocumentContents(script: text)
        let evaluator = Evaluator()
        let evaluation = await evaluator.evaluate(contents)
        #expect(evaluation.failures == 0)
        let id = try #require(contents.features.first { $0.name == last }?.id)
        return (contents, await evaluator.drawingSources([id], in: contents))
    }

    @Test func holesAreFoundFromTheFacesWhateverMadeThem() async throws {
        let (_, sources) = try await sources(Self.plate, last: "pocket")
        let holes = try #require(sources.first?.holes)
        #expect(holes.count == 8, "\(holes)")
        let keys = Dictionary(grouping: holes, by: \.key).mapValues(\.count)
        #expect(keys.count == 4, "\(keys)")
        let bolts = holes.filter { if case .counterbore = $0.mouth { true } else { false } }
        #expect(bolts.count == 4)
        #expect(bolts.allSatisfy { $0.end == .through && $0.depth == nil && abs($0.diameter - 6.6) < 1e-9 })
        let tapped = holes.filter { $0.thread != nil }
        #expect(tapped.count == 2)
        #expect(tapped.first?.thread?.designation == "M6×1-6H")
        #expect(tapped.allSatisfy { abs(($0.depth ?? 0) - 15) < 1e-9 && abs($0.diameter - 5) < 1e-9 })
        // The pocket's circle is a flat-bottomed hole 10 deep, its mouth on
        // the plate's top and pointing down into it.
        let pocket = try #require(holes.first { abs($0.diameter - 8) < 1e-9 })
        #expect(pocket.end == .flat && abs((pocket.depth ?? 0) - 10) < 1e-9)
        #expect(simd_distance(pocket.origin, SIMD3(60, 16, 22)) < 1e-6)
        #expect(simd_distance(pocket.way, SIMD3(0, 0, -1)) < 1e-9)
        #expect(pocket.faces.contains { $0.hasPrefix("pocket.") })
    }

    /// A block drilled right through from its top, or from underneath,
    /// and tapped part of the way.
    private static func tappedThrough(from top: Bool) -> String {
        """
        Body = body() {
          outline = sketch(on = XY) {
            bottom = line(start = [0, 0], end = [40, 0])
            right = line(start = [40, 0], end = [40, 30])
            top = line(start = [40, 30], end = [0, 30])
            left = line(start = [0, 30], end = [0, 0])
            coincident([bottom.end, right.start])
            coincident([right.end, top.start])
            coincident([top.end, left.start])
            coincident([left.end, bottom.start])
          }
          block = extrude(outline, length = 60)
          mark = sketch(on = \(top ? "offsetPlane(XY, offset = 60)" : "XY")) {
            a = point(at = [20, 15])
          }
          tapped = hole(mark, diameter = 5, extent = throughAll\(top ? "" : ", reversed = true"), thread = { size = "M6x1", class = "6H", depth = 20 })
        }
        """
    }

    @Test func aThreadPartWayDownAThroughHoleStartsWhereItWasDrilledFrom() async throws {
        // A plain hole right through is the same from both ends, and the
        // kernel finds it from either: its thread is from the feature's.
        for top in [true, false] {
            let (_, sources) = try await sources(Self.tappedThrough(from: top), last: "tapped")
            let hole = try #require(sources.first?.holes.first)
            #expect(hole.end == .through && hole.thread?.depth == 20)
            #expect(abs(hole.origin.z - (top ? 60 : 0)) < 1e-6, "\(hole.origin)")
            #expect(simd_distance(hole.way, SIMD3(0, 0, top ? -1 : 1)) < 1e-9, "\(hole.way)")
            // From the side, the thread's two lines, at its major
            // diameter, run 20 from that end.
            var contents = try DocumentContents(script: Self.tappedThrough(from: top))
            var drawing = contents.addDrawing(of: sources.map(\.feature), projections: [.front], extents: SIMD3(40, 30, 60))
            drawing.keepLayout()
            let geometry = DrawingGeometry.build(drawing, sources: sources)
            let sheet = drawing.rendered(geometry)
            let view = try #require(drawing.views.first)
            let frame = geometry.frame(of: view)
            let scale = drawing.scale(of: view)
            func onSheet(_ point: SIMD3<Double>) -> SIMD2<Double> {
                let flat = frame.project(point, from: geometry.origin)
                return view.position + SIMD2(flat.x, flat.y) * scale
            }
            let mouth = onSheet(hole.origin), end = onSheet(hole.origin + hole.way * 20)
            let lines = sheet.strokes.filter { stroke in
                stroke.weight == .hidden && stroke.view == view.id && stroke.points.count == 2
                    && stroke.points.allSatisfy { abs(abs($0.x - mouth.x) - 3 * scale) < 1e-6 }
            }
            #expect(lines.count == 2, "\(lines)")
            for line in lines {
                let ends = line.points.map(\.y).sorted()
                #expect(abs(ends[0] - min(mouth.y, end.y)) < 1e-6 && abs(ends[1] - max(mouth.y, end.y)) < 1e-6, "\(ends)")
            }
        }
    }

    private func dimensioned(_ text: String, last: String, projections: [DrawingProjection]? = nil) async throws
        -> (Drawing, DrawingGeometry, [String: [[String]]]) {
        var (contents, sources) = try await sources(text, last: last)
        var drawing = projections.map { contents.addDrawing(of: sources.map(\.feature), projections: $0, extents: SIMD3(120, 80, 22)) }
            ?? contents.addDrawing(of: sources.map(\.feature), extents: SIMD3(120, 80, 22))
        // Where these sizes put the views, rather than where the solid's own would.
        drawing.keepLayout()
        let geometry = DrawingGeometry.build(drawing, sources: sources)
        drawing.dimensionAutomatically(in: geometry)
        var said = [String: [[String]]]()
        for dimension in drawing.dimensions where dimension.kind == .hole {
            guard let view = drawing.view(dimension.view), let measure = geometry.measure(dimension, on: view),
                  let lines = drawing.callout(of: dimension, measure, on: view, in: geometry)
            else { continue }
            said[view.name, default: []].append(lines)
        }
        return (drawing, geometry, said.mapValues { $0.sorted { $0.joined() < $1.joined() } })
    }

    @Test func anInchDrawingSaysItsSizesInInches() async throws {
        var (drawing, geometry, _) = try await dimensioned(Self.plate, last: "pocket")
        drawing.units = .inch
        var said = [[String]]()
        for dimension in drawing.dimensions where dimension.kind == .hole {
            guard let view = drawing.view(dimension.view), let measure = geometry.measure(dimension, on: view),
                  let lines = drawing.callout(of: dimension, measure, on: view, in: geometry)
            else { continue }
            said.append(lines)
        }
        // To the thousandth, the zeros kept and none before the point;
        // an angle in degrees still.
        #expect(said.sorted { $0.joined() < $1.joined() } == [
            ["2× M6×1-6H ↧.472", "⌀.197 ↧.591"],
            ["4× ⌀.260 THRU", "⌴ ⌀.433 ↧.268"],
            ["⌀.260 THRU", "⌵ ⌀.472 × 90°"],
            ["⌀.315 ↧.394"],
        ], "\(said)")
        let sheet = drawing.rendered(geometry)
        #expect(sheet.labels.contains { $0.text == "INCH" })
        // Its lengths too, and the places it is told.
        drawing.decimals = 2
        let lengths = drawing.dimensions.filter { $0.kind == .horizontal || $0.kind == .vertical }.compactMap { dimension in
            drawing.view(dimension.view).flatMap { geometry.measure(dimension, on: $0) }
                .map { Drawing.text(of: dimension, measuring: $0, figures: drawing.figures) }
        }
        #expect(!lengths.isEmpty && lengths.allSatisfy { $0.contains(".") && $0.split(separator: ".").last?.count == 2 }, "\(lengths)")
        #expect(Drawing.Figures(units: .millimeter, places: 0).length(6.6) == "7")
        #expect(Drawing.Figures().length(6.6) == "6.6" && Drawing.Figures(units: .inch).length(25.4 * 1.5) == "1.500")

        // A tapped inch hole's depths are said once, in inches.
        var spec = HoleSpec(diameter: 5.1054, depth: 19.05, end: .flat)
        spec.thread = HoleThread(size: "1/4-20 UNC", tolerance: "2B", depth: 12.7)
        #expect(spec.callout(count: 1, figures: Drawing.Figures(units: .inch)) == ["1/4-20 UNC-2B ↧.500", "⌀.201 ↧.750"])
    }

    @Test func aDrawingsUnitsAreSaidWhereTheyAreInches() throws {
        var contents = try DocumentContents(script: "Body = body() {\n  block = box(length = 30, width = 20, height = 10, position = [15, 10, 5])\n}\n")
        let body = try #require(contents.features.first { $0.name == "block" })
        var drawing = Drawing(name: "Sheet")
        drawing.sources = [body.id]
        contents.drawings = [drawing]
        #expect(!contents.script.contains("units ="))
        drawing.units = .inch
        drawing.decimals = 4
        contents.drawings = [drawing]
        let script = contents.script
        #expect(script.contains("units = in, decimals = 4"), "\(script)")
        let read = try DocumentContents(script: script)
        #expect(read.drawings.first?.units == .inch && read.drawings.first?.decimals == 4)
    }

    @Test func eachGroupOfHolesIsCalledOutOnceOnTheViewThatLooksIntoThem() async throws {
        let (drawing, geometry, said) = try await dimensioned(Self.plate, last: "pocket")
        #expect(said["top"] == [
            ["2× M6×1-6H ↧12", "⌀5 ↧15"],
            ["4× ⌀6.6 THRU", "⌴ ⌀11 ↧6.8"],
            ["⌀6.6 THRU", "⌵ ⌀12 × 90°"],
            ["⌀8 ↧10"],
        ], "\(said)")
        #expect(said.keys.sorted() == ["top"], "\(said)")
        // Nothing the callouts say is said again: no other diameter on any
        // view, and the pocket's depth is not a length of its own.
        for dimension in drawing.dimensions where dimension.kind != .hole {
            guard let view = drawing.view(dimension.view), let measure = geometry.measure(dimension, on: view) else { continue }
            let text = Drawing.text(of: dimension, measuring: measure)
            #expect(!text.contains("⌀"), "\(view.name): \(text)")
            #expect(!(dimension.driver ?? "").hasPrefix("pocket/"), "\(view.name): \(text) \(dimension.driver ?? "")")
            #expect(!(dimension.driver ?? "").hasPrefix("tapped/diameter"), "\(view.name): \(text)")
        }
        // Each is known from one build to the next by the hole it calls out.
        let resolved = drawing.resolved(in: geometry)
        #expect(resolved.dimensions.filter { $0.kind == .hole }.count == 4)
    }

    @Test func aCalloutIsDrawnAsLinesOnALeaderWithItsSymbolsAsStrokes() async throws {
        let (drawing, geometry, _) = try await dimensioned(Self.plate, last: "pocket")
        let sheet = drawing.rendered(geometry)
        let texts = sheet.labels.map(\.text)
        #expect(texts.contains("4× ⌀6.6 THRU") && texts.contains("⌴ ⌀11 ↧6.8"), "\(texts)")
        let svg = sheet.svg()
        // Said whole for whoever reads the file, and drawn with no face's
        // help: the words set apart, each symbol strokes.
        #expect(svg.contains("<title>⌴ ⌀11 ↧6.8</title>"))
        let set = svg.components(separatedBy: "<text").dropFirst().map { $0.components(separatedBy: "</text>")[0] }
        #expect(!set.contains { $0.contains("⌴") || $0.contains("⌀") || $0.contains("↧") }, "\(set)")
        #expect(svg.contains(" THRU</text>") && !svg.contains("⌀6.6 THRU</text>"))
        #expect(sheet.pdf() != nil)
        // A symbol takes one figure's room.
        #expect(abs(SheetDrawing.width(of: "⌀5", height: 3) - SheetDrawing.width(of: "05", height: 3)) < 1e-9)
    }

    @Test func aScrewSeatedInANarrowerHoleTapsIt() async throws {
        let text = """
        Body = body() {
          block = box(length = 30, width = 20, height = 10, position = [15, 10, 5])
          marks = sketch(on = block.end) {
            a = circle(center = [8, 10], radius = 1)
          }
          drill = hole(marks, diameter = 2.5, depth = 8)
        }
        screw = fastener("ISO4762", size = "M3", length = 6, on = Body.drill, seat = edge(Body.block.end, Body.drill.e1), position = [8, 10, 10])
        """
        let (_, found) = try await sources(text, last: "drill")
        let hole = try #require(found.first?.holes.first)
        #expect(hole.thread?.designation == "M3×0.5-6H")
        // A clearance hole it passes through is not tapped.
        let clear = text.replacingOccurrences(of: "diameter = 2.5", with: "diameter = 3.4")
        let (_, loose) = try await sources(clear, last: "drill")
        #expect(loose.first?.holes.first?.thread == nil)
    }

    @Test func aHolesThreadIsWrittenAndReadBack() throws {
        let contents = try DocumentContents(script: Self.plate)
        let saved = contents.script
        #expect(saved.contains("thread = { size = \"M6x1\", class = \"6H\", depth = 12 }"), "\(saved)")
        #expect(try DocumentContents(script: saved).script == saved)
    }

    /// How deep a thread goes is said only where it is not as deep as the
    /// hole: a length, or `tapped`, as deep as a tap reaches.
    @Test func aThreadDepthIsWrittenOnlyWhereItIsNotTheHoles() throws {
        let cases: [(String, Double?, Bool)] = [("", nil, false), (", depth = tapped", nil, true), (", depth = 12", 12, false)]
        for (said, depth, tapped) in cases {
            let text = Self.plate.replacingOccurrences(of: "class = \"6H\", depth = 12 }", with: "class = \"6H\"\(said) }")
            let contents = try DocumentContents(script: text)
            guard case let .hole(hole)? = contents.features.first(where: { $0.name == "tapped" })?.kind else {
                Issue.record("no hole")
                continue
            }
            #expect(hole.thread?.depth == depth && hole.thread?.isTapped == tapped, "\(String(describing: hole.thread))")
            let saved = contents.script
            #expect(saved.contains("thread = { size = \"M6x1\", class = \"6H\"\(said) }"), "\(saved)")
            #expect(try DocumentContents(script: saved).script == saved)
        }
        #expect(throws: ScriptError.self) {
            // A clearance hole is not threaded.
            try DocumentContents(script: Self.plate.replacingOccurrences(
                of: "thread = { size = \"M6x1\", class = \"6H\", depth = 12 }", with: "thread = { size = \"M6x1\" }, clearance = { size = \"M6x1\" }"
            ))
        }
    }

    /// Tapped, DIN 76's 5.1 for M6×1 short of the hole's 15, as its
    /// callout says.
    @Test func aTappedThreadIsCalledOutAsDeepAsATapReaches() async throws {
        let text = Self.plate.replacingOccurrences(of: "class = \"6H\", depth = 12 }", with: "class = \"6H\", depth = tapped }")
        let (_, sources) = try await sources(text, last: "pocket")
        let tapped = try #require(sources.first?.holes.first { $0.thread != nil })
        #expect(tapped.thread?.isTapped == false)
        #expect(abs((tapped.thread?.depth ?? 0) - 9.9) < 1e-9, "\(String(describing: tapped.thread))")
        #expect(tapped.callout(count: 2) == ["2× M6×1-6H ↧9.9", "⌀5 ↧15"])
    }

    /// A blind hole's depth said to its point's tip, as FreeCAD's "Take
    /// into account for depth" says it, is kept so: ⌀5 at 118°, 15 to the
    /// tip, is 15 less its point's 1.502 to where the point begins.
    @Test func aHolesDepthMaySayItsPointsTip() throws {
        let text = Self.plate.replacingOccurrences(of: "depth = 15, point = 118deg,", with: "depth = 15, point = 118deg, depthToTip = true,")
        let contents = try DocumentContents(script: text)
        guard case let .hole(hole)? = contents.features.first(where: { $0.name == "tapped" })?.kind else {
            Issue.record("no hole")
            return
        }
        #expect(hole.isDepthToTip)
        #expect(abs((hole.depth ?? 0) - (15 - 2.5 / tan(59 * Double.pi / 180))) < 1e-9, "\(String(describing: hole.depth))")
        #expect(abs((hole.saidDepth ?? 0) - 15) < 1e-9)
        let saved = contents.script
        #expect(saved.contains("depth = 15, point = 118deg, depthToTip = true,"), "\(saved)")
        #expect(try DocumentContents(script: saved).script == saved)
        // Right through, or flat, it has no tip to be said to.
        #expect(throws: ScriptError.self) {
            try DocumentContents(script: Self.plate.replacingOccurrences(of: "extent = throughAll, counterbore", with: "extent = throughAll, depthToTip = true, counterbore"))
        }
    }

    @Test func aHoleNoViewLooksIntoIsCalledOutOnASectionThroughIt() async throws {
        // Only the front, which sees the plate's holes from the side, and
        // a section through the counterbored holes' row at y = 12.
        var (contents, sources) = try await sources(Self.plate, last: "pocket")
        var drawing = contents.addDrawing(of: sources.map(\.feature), projections: [.front], extents: SIMD3(120, 80, 22))
        let front = try #require(drawing.view(showing: .front))
        var section = Drawing.View(name: "A", kind: .section(Drawing.View.Section(parent: front.id, axis: .y, position: 12)))
        section.position = front.position + SIMD2(0, -60)
        drawing.views.append(section)
        let geometry = DrawingGeometry.build(drawing, sources: sources)
        drawing.dimensionAutomatically(in: geometry)
        let callouts = drawing.dimensions.filter { $0.kind == .hole && $0.view == section.id }
        #expect(callouts.count == 2, "\(drawing.dimensions.map { ($0.kind, $0.view == section.id) })")
        for dimension in callouts {
            let measure = try #require(geometry.measure(dimension, on: section))
            #expect(drawing.callout(of: dimension, measure, on: section, in: geometry) == ["⌀6.6 THRU", "⌴ ⌀11 ↧6.8"])
        }
    }

    @Test func aTappedHolesThreadIsDrawnInThinLines() async throws {
        // The top looks into the two M6 holes; a section at y = 40 cuts
        // them through their axes.
        var (contents, sources) = try await sources(Self.plate, last: "pocket")
        var drawing = contents.addDrawing(of: sources.map(\.feature), projections: [.front, .top], extents: SIMD3(120, 80, 22))
        let front = try #require(drawing.view(showing: .front))
        let top = try #require(drawing.view(showing: .top))
        var section = Drawing.View(name: "B", kind: .section(Drawing.View.Section(parent: front.id, axis: .y, position: 40)))
        section.position = front.position + SIMD2(0, -60)
        drawing.views.append(section)
        let geometry = DrawingGeometry.build(drawing, sources: sources)
        let sheet = drawing.rendered(geometry)
        let scale = drawing.scale(of: top)
        // Three quarters of a circle at the major diameter, about each
        // drill's center.
        let arcs = sheet.strokes.filter { $0.view == top.id && $0.weight == .thin && $0.points.count > 20 }
        #expect(arcs.count == 2, "\(arcs.map(\.points.count))")
        for arc in arcs {
            // Its ends a quarter turn apart, the gap at the top right.
            let (first, last) = (arc.points.first!, arc.points.last!)
            #expect(abs(simd_distance(first, last) - 3 * scale * 2.0.squareRoot()) < 1e-6)
            #expect(last.x > first.x && first.y > last.y)
        }
        // On the section, thin lines 12 deep at the major diameter, two
        // to each hole.
        let lines = sheet.strokes.filter { stroke in
            stroke.view == section.id && stroke.weight == .thin && stroke.points.count == 2
                && abs(simd_distance(stroke.points[0], stroke.points[1]) - 12 * drawing.scale(of: section)) < 1e-6
        }
        #expect(lines.count == 4, "\(lines.map(\.points))")
    }

    @Test func aCounterboreIntoAFaceThatIsNotFlatIsASpotface() async throws {
        // Read from its section: a seat ⌀8 below a mouth that is not flat,
        // the bore ⌀4 on 9 below the seat's highest place.
        let section = [SIMD2(0.0, 0), SIMD2(4, 0), SIMD2(4, 1), SIMD2(2, 1), SIMD2(2, 10), SIMD2(0, 10)]
        let spec = try #require(HoleSpec(section: section, end: "flat", flatMouth: false))
        #expect(spec.isSpotface && spec.depth == 9)
        #expect(spec.callout(count: 2) == ["2× ⌀4 ↧9", "⌴SF ⌀8"])
        // The same on a flat face is a counterbore.
        let flat = try #require(HoleSpec(section: section, end: "flat"))
        #expect(!flat.isSpotface && flat.callout(count: 1) == ["⌀4 ↧10", "⌴ ⌀8 ↧1"])
        #expect(spec.key != flat.key)

        // Found so: a counterbored hole drilled down into a round bar
        // lying along X, its seat cut below the bar's top.
        let text = """
        Body = body() {
          bar = cylinder(radius = 10, height = 40, position = [0, 0, 20])
          mark = sketch(on = offsetPlane(XZ, offset = 15)) {
            a = point(at = [0, 20])
          }
          seat = hole(mark, diameter = 4, extent = throughAll, counterbore = { diameter = 8, depth = 6 })
        }
        """
        let (_, found) = try await sources(text, last: "seat")
        let holes = try #require(found.first?.holes)
        let seat = try #require(holes.first { $0.isSpotface }, "\(holes)")
        #expect(seat.callout(count: 1) == ["⌀4 THRU", "⌴SF ⌀8"])
        // The sign is drawn round its letters.
        let strokes = SheetDrawing.strokes(of: "⌴", width: 2, height: 3, enclosing: SheetDrawing.enclosed(at: 0, in: "⌴SF ⌀8"))
        #expect(strokes.count == 1 && (strokes[0].last?.x ?? 0) > 4)
    }

    @Test func aUnifiedThreadsDepthsAreSaidInInchesToo() {
        var spec = HoleSpec(diameter: 5.1054, depth: 19.05, end: .flat)
        spec.thread = HoleThread(size: "1/4-20 UNC", tolerance: "2B", depth: 12.7)
        #expect(spec.callout(count: 1, size: { Drawing.lengthText($0) }) == [
            "1/4-20 UNC-2B ↧12.7 [.50]", "⌀5.11 ↧19.05 [.75]",
        ])
        #expect(HoleThread.inchText(25.4 * 1.375) == "1.38")
    }

    @Test func aThreadRightThroughIsDrawnRightThrough() async throws {
        // An M6 tapped right through the 22 plate: on a section through
        // it, its thin lines go the whole way.
        let text = Self.plate.replacingOccurrences(
            of: "diameter = 5, depth = 15, point = 118deg, thread = { size = \"M6x1\", class = \"6H\", depth = 12 }",
            with: "diameter = 5, extent = throughAll, thread = { size = \"M6x1\", class = \"6H\" }"
        )
        var (contents, sources) = try await sources(text, last: "pocket")
        var drawing = contents.addDrawing(of: sources.map(\.feature), projections: [.front], extents: SIMD3(120, 80, 22))
        let front = try #require(drawing.view(showing: .front))
        var section = Drawing.View(name: "B", kind: .section(Drawing.View.Section(parent: front.id, axis: .y, position: 40)))
        section.position = front.position + SIMD2(0, -60)
        drawing.views.append(section)
        let geometry = DrawingGeometry.build(drawing, sources: sources)
        let sheet = drawing.rendered(geometry)
        let lines = sheet.strokes.filter { stroke in
            stroke.view == section.id && stroke.weight == .thin && stroke.points.count == 2
                && abs(simd_distance(stroke.points[0], stroke.points[1]) - 22 * drawing.scale(of: section)) < 1e-6
        }
        #expect(lines.count == 4, "\(lines.map(\.points))")
    }

    @Test func aModeledThreadIsCutAndStillCalledOut() async throws {
        let cosmetic = """
        Body = body() {
          block = box(length = 20, width = 20, height = 12, position = [10, 10, 6])
          mark = sketch(on = offsetPlane(XY, offset = 12)) {
            a = point(at = [10, 10])
          }
          tapped = hole(mark, diameter = 5, depth = 10, thread = { size = "M6x1", class = "6H", depth = 8 })
        }
        """
        let modeled = cosmetic.replacingOccurrences(of: "depth = 8 }", with: "depth = 8, modeled = true }")
        let read = try DocumentContents(script: modeled)
        #expect(read.script.contains("modeled = true"))
        func volume(_ text: String) async throws -> Double {
            let contents = try DocumentContents(script: text)
            let evaluation = await Evaluator().evaluate(contents)
            #expect(evaluation.failures == 0)
            let id = try #require(contents.features.last?.id)
            return try #require(evaluation.states[id]?.infoInBody?.volume)
        }
        let plain = try await volume(cosmetic), cut = try await volume(modeled)
        // The groove takes out of the bore's wall about what lies between
        // the drill's ⌀5 and the major ⌀6 over the 8 threaded, less the
        // teeth left: some, and less than that whole ring.
        let ring = Double.pi * (9 - 6.25) * 8
        #expect(plain - cut > ring * 0.2 && plain - cut < ring, "\(plain - cut)")
        // The drawing still knows the hole and its thread.
        let (_, found) = try await sources(modeled, last: "tapped")
        #expect(found.first?.holes.first?.thread?.designation == "M6×1-6H", "\(found.first?.holes ?? [])")
    }

    // MARK: Bolt circles

    @Test func aBoltCircleSaysHowItsHolesAreSharedOut() {
        func circle(_ degrees: [Double]) -> BoltCircle? {
            BoltCircle(id: "ring", center: SIMD3(5, 5, 0), axis: SIMD3(0, 0, 2), holes: degrees.map { turn in
                SIMD3(5 + 25 * cos(turn * .pi / 180), 5 + 25 * sin(turn * .pi / 180), 3)
            })
        }
        #expect(circle([0, 60, 120, 180, 240, 300])?.callout() == ["EQUALLY SPACED ON A", "⌀50 BC"])
        // In whatever order they were made.
        #expect(circle([90, 0, 270, 180])?.spacing == .equal)
        #expect(circle([0, 180])?.spacing == .equal)
        // Part of a turn says the angle between them, and uneven angles
        // only the circle.
        #expect(circle([70, 10, 40])?.callout() == ["30° APART ON A", "⌀50 BC"])
        #expect(circle([330, 0, 30])?.callout() == ["30° APART ON A", "⌀50 BC"])
        #expect(circle([0, 30, 100])?.callout() == ["ON A ⌀50 BC"])
        #expect(circle([0]) == nil)
        #expect(circle([0, 0]) == nil)
    }

    /// A disc ⌀80 by 10 with six ⌀6.6 holes right through it, the first 25
    /// out from its middle and the rest set round by a Circular Pattern in
    /// the sketch.
    static let flange = """
    @settings(defaultLengthUnit = mm)

    Flange = body() {
      outline = sketch(on = XY) {
        rim = circle(center = [0, 0], radius = 40)
        bolt = circle(center = [25, 0], radius = 3.3)
        coincident([rim.center, ORIGIN])
        diameter(rim, 80)
        diameter(bolt, 6.6)
        horizontalDistance([ORIGIN, bolt.center], 25)
        p0 = circularPattern([bolt], instances = 6)
      }
      disc = extrude(outline, length = 10)
    }
    """

    /// What the dimensions that are not hole callouts say, on every view.
    private func lengths(of drawing: Drawing, in geometry: DrawingGeometry) -> [String] {
        drawing.dimensions.filter { $0.kind != .hole }.compactMap { dimension in
            guard let view = drawing.view(dimension.view), let measure = geometry.measure(dimension, on: view) else { return nil }
            return Drawing.text(of: dimension, measuring: measure)
        }.sorted()
    }

    @Test func holesASketchsCircularPatternSetsRoundAreCalledOutAsABoltCircle() async throws {
        let (drawing, geometry, said) = try await dimensioned(Self.flange, last: "disc")
        #expect(geometry.allBoltCircles.map(\.id) == ["outline/p0"])
        #expect(geometry.allBoltCircles.first?.holes.count == 6)
        #expect(said["top"] == [["6× ⌀6.6 THRU", "EQUALLY SPACED ON A", "⌀50 BC"]], "\(said)")
        #expect(said.keys.sorted() == ["top"], "\(said)")
        // The 25 that puts the first hole out is the circle's radius, which
        // its diameter says: it is not a length of its own.
        let others = lengths(of: drawing, in: geometry)
        #expect(others == ["10", "⌀80"], "\(others)")
    }

    @Test func aBoltCircleIsDrawnWithItsHolesMarkedOutFromItsMiddle() async throws {
        let (drawing, geometry, _) = try await dimensioned(Self.flange, last: "disc")
        let top = try #require(drawing.view(showing: .top))
        let seen = geometry.boltCircles(seenOn: top)
        #expect(seen.count == 1 && seen.first?.holes.count == 6)
        // Not on a view that sees the holes from the side.
        #expect(geometry.boltCircles(seenOn: try #require(drawing.view(showing: .front))).isEmpty)
        let circle = try #require(seen.first)
        let scale = drawing.scale(of: top)
        let middle = top.position + circle.center * scale
        let thin = drawing.rendered(geometry).strokes.filter { $0.view == top.id && $0.weight == .thin }
        // The circle through the holes, in dashes: every piece of it on it.
        let round = thin.filter { stroke in
            stroke.points.allSatisfy { abs(simd_distance($0, middle) - 25 * scale) < 1e-6 }
        }
        #expect(round.count >= 12, "\(round.count)")
        // Each hole has a short dash across its center along the way out
        // from the middle, and none across or up the sheet.
        for hole in circle.holes {
            let at = top.position + hole.at * scale
            let ray = simd_normalize(at - middle)
            let dashes = thin.filter { stroke in
                stroke.points.count == 2 && simd_distance((stroke.points[0] + stroke.points[1]) / 2, at) < 1e-6
                    && abs(simd_distance(stroke.points[0], stroke.points[1]) - 2.4) < 1e-6
            }
            #expect(dashes.count == 1, "\(dashes.map(\.points))")
            for dash in dashes {
                let way = simd_normalize(dash.points[1] - dash.points[0])
                #expect(abs(abs(simd_dot(way, ray)) - 1) < 1e-6)
            }
        }
    }

    /// A disc ⌀80 by 10 with one blind ⌀5 hole drilled 30 out from its
    /// middle, its body's braces still open for a pattern of it.
    static let drilledDisc = """
    @settings(defaultLengthUnit = mm)

    Disc = body() {
      outline = sketch(on = XY) {
        rim = circle(center = [0, 0], radius = 40)
        coincident([rim.center, ORIGIN])
        diameter(rim, 80)
      }
      disc = extrude(outline, length = 10)
      mark = sketch(on = offsetPlane(XY, offset = 10)) {
        a = circle(center = [30, 0], radius = 1)
        horizontalDistance([ORIGIN, a.center], 30)
      }
      drill = hole(mark, diameter = 5, depth = 6, point = 118deg)

    """

    @Test func holesAPolarPatternSetsRoundAreCalledOutAsABoltCircle() async throws {
        let whole = Self.drilledDisc
            + "  ring = circularPattern([drill], instances = 4, axis = [0, 0, 1], center = [0, 0, 0])\n}\n"
        var (drawing, geometry, said) = try await dimensioned(whole, last: "ring")
        #expect(geometry.allBoltCircles.map(\.id) == ["ring"])
        #expect(said["top"] == [["4× ⌀5 ↧6", "EQUALLY SPACED ON A", "⌀60 BC"]], "\(said)")
        #expect(!lengths(of: drawing, in: geometry).contains("30"))
        // Part of the way round, the angle from each to the next.
        let part = Self.drilledDisc
            + "  arc = circularPattern([drill], instances = 3, angle = 60deg, axis = [0, 0, 1], center = [0, 0, 0])\n}\n"
        (drawing, geometry, said) = try await dimensioned(part, last: "arc")
        #expect(said["top"] == [["3× ⌀5 ↧6", "30° APART ON A", "⌀60 BC"]], "\(said)")
    }

    @Test func onlyAPatternOfHolesIsABoltCircle() async throws {
        // Holes that merely lie on a circle, drilled one by one, are
        // called out as any others are.
        let byHand = Self.drilledDisc.replacingOccurrences(
            of: "    a = circle(center = [30, 0], radius = 1)\n",
            with: "    a = circle(center = [30, 0], radius = 1)\n    b = point(at = [0, 30])\n"
                + "    c = point(at = [-30, 0])\n    d = point(at = [0, -30])\n"
        ) + "}\n"
        #expect(byHand.contains("d = point(at = [0, -30])"))
        var (_, geometry, said) = try await dimensioned(byHand, last: "drill")
        #expect(geometry.allBoltCircles.isEmpty)
        #expect(said["top"] == [["4× ⌀5 ↧6"]], "\(said)")
        // And a pattern of pins is a pattern of pins.
        let pins = Self.drilledDisc.replacingOccurrences(
            of: "drill = hole(mark, diameter = 5, depth = 6, point = 118deg)", with: "drill = extrude(mark, length = 4)"
        ) + "  ring = circularPattern([drill], instances = 4, axis = [0, 0, 1], center = [0, 0, 0])\n}\n"
        (_, geometry, said) = try await dimensioned(pins, last: "ring")
        #expect(geometry.allBoltCircles.isEmpty)
        #expect(said.isEmpty, "\(said)")
    }
}

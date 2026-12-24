// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import Testing
import simd
@testable import DimensionalCore

/// A block with a hole down through it, and a smaller block behind it.
private let fixture = """
Body = body() {
  block = box(length = 40, width = 20, height = 10, position = [20, 10, 5])
  drill = cylinder(radius = 3, height = 10, position = [20, 10, 5], union = false)
  plate = cut(drill)
}
behind = box(length = 10, width = 5, height = 6, position = [10, 32.5, 5])
"""

private func isClose(_ a: SIMD3<Double>, _ b: SIMD3<Double>, tolerance: Double = 1e-5) -> Bool {
    simd_length(a - b) <= tolerance
}

/// Drawings: views projected from solids the kernel built, with what is
/// hidden told from what is seen; sections; the text a drawing is saved as;
/// and the sheet as SVG and PDF.
@Suite struct DrawingTests {
    /// Builds `text` and gives the solids of the features named.
    private func sources(_ text: String, of names: [String]) async throws -> (DocumentContents, [DrawingSource], Evaluator) {
        let contents = try DocumentContents(script: text)
        let evaluator = Evaluator()
        _ = await evaluator.evaluate(contents)
        let ids = names.compactMap { name in contents.features.first { $0.name == name }?.id }
        #expect(ids.count == names.count)
        let sources = await evaluator.drawingSources(ids, in: contents)
        #expect(sources.count == names.count)
        return (contents, sources, evaluator)
    }

    /// The view of `sources` from a standard direction, about their middle.
    private func view(_ sources: [DrawingSource], _ projection: DrawingProjection, section: SectionPlane? = nil) -> ProjectedView {
        HiddenLine.project(sources, frame: projection.frame, origin: middle(of: sources), section: section)
    }

    private func middle(of sources: [DrawingSource]) -> SIMD3<Double> {
        var low = SIMD3<Float>(repeating: .greatestFiniteMagnitude), high = -low
        for source in sources {
            for vertex in source.mesh.vertices {
                low = simd_min(low, vertex.position)
                high = simd_max(high, vertex.position)
            }
        }
        return SIMD3<Double>(low + high) / 2
    }

    private func length(_ lines: [ProjectedLine]) -> Double { lines.reduce(0) { $0 + $1.length } }

    // MARK: Projection

    @Test func aBoxFromTheFrontIsItsFrontFace() async throws {
        let (_, sources, _) = try await sources("block = box(length = 30, width = 20, height = 10, position = [15, 10, 5])", of: ["block"])
        let front = view(sources, .front)
        // Four edges of the near face. The four of the far face lie behind
        // them and are not drawn twice; the four between are seen end on.
        #expect(front.visible.count == 4)
        #expect(abs(length(front.visible) - 80) < 1e-6)
        #expect(front.hidden.isEmpty)
        #expect(isClose(front.high - front.low, SIMD2(30, 10)))
        // About the middle of the box, as every view of it is.
        #expect(isClose(front.low + front.high, .zero))

        let top = view(sources, .top)
        #expect(isClose(top.high - top.low, SIMD2(30, 20)))
        let right = view(sources, .right)
        #expect(isClose(right.high - right.low, SIMD2(20, 10)))
    }

    @Test func aBoxSeenIsometricallyHidesItsFarCorner() async throws {
        let (_, sources, _) = try await sources("block = box(length = 30, width = 20, height = 10, position = [15, 10, 5])", of: ["block"])
        let iso = view(sources, .isometric)
        // Nine edges round the three faces seen, and the three that meet
        // at the corner behind them. Each is foreshortened alike.
        let shortening = (2.0 / 3).squareRoot()
        #expect(iso.visible.count == 9)
        #expect(iso.hidden.count == 3)
        #expect(abs(length(iso.visible) - 3 * 60 * shortening) < 1e-6)
        #expect(abs(length(iso.hidden) - 60 * shortening) < 1e-6)
    }

    @Test func aCylinderHasAnOutlineAndNoSeam() async throws {
        let (_, sources, _) = try await sources("post = cylinder(radius = 5, height = 10, position = [0, 0, 5])", of: ["post"])
        // From the side: the two ends on edge, and where the wall turns
        // away on either side. Nothing down the middle, where the wall's
        // face closes on itself.
        let front = view(sources, .front)
        #expect(abs(length(front.visible) - 40) < 0.2)
        #expect(front.hidden.isEmpty)
        let outlines = front.visible.filter { $0.kind == .outline }
        #expect(abs(length(outlines) - 20) < 1e-6)
        #expect(abs((front.high.x - front.low.x) - 10) < 0.05)

        // From above: the top's rim, once.
        let top = view(sources, .top)
        #expect(abs(length(top.visible) - 2 * .pi * 5) < 0.1)
        #expect(top.hidden.isEmpty)
    }

    @Test func aSphereIsACircleFromAnywhere() async throws {
        let (_, sources, _) = try await sources("ball = sphere(radius = 8)", of: ["ball"])
        for projection in [DrawingProjection.front, .top, .isometric] {
            let seen = view(sources, projection)
            #expect(abs((seen.high.x - seen.low.x) - 16) < 0.05)
            #expect(abs((seen.high.y - seen.low.y) - 16) < 0.05)
            // Facets make the outline a little longer than the circle,
            // never much, and nothing of it is hidden.
            #expect(abs(length(seen.visible.filter { $0.kind == .outline }) - 2 * .pi * 8) < 1.5)
            #expect(seen.hidden.filter { $0.length > 0.5 }.isEmpty)
        }
    }

    @Test func aHoleShowsDashedFromTheSideAndWholeFromAbove() async throws {
        let (_, sources, _) = try await sources(fixture, of: ["plate"])
        let front = view(sources, .front)
        // The block's face, and behind it the two sides of the hole.
        #expect(abs(length(front.visible) - 100) < 1e-6)
        let hidden = front.hidden
        #expect(hidden.count == 2)
        #expect(abs(length(hidden) - 20) < 1e-3)
        for line in hidden {
            // Three millimeters either side of the middle.
            #expect(abs(abs(line.points[0].x) - 3) < 0.02)
            #expect(line.kind == .outline)
        }
        let top = view(sources, .top)
        #expect(abs(length(top.visible) - (120 + 2 * .pi * 3)) < 0.1)
        #expect(top.hidden.isEmpty)
    }

    @Test func oneBodyHidesAnother() async throws {
        let (_, sources, _) = try await sources(fixture, of: ["plate", "behind"])
        let front = view(sources, .front)
        // The small block is wholly behind the plate, seen from the front.
        let far = front.lines.filter { $0.source == 1 }
        #expect(!far.isEmpty)
        #expect(far.allSatisfy { $0.isHidden })
        #expect(abs(length(far) - 32) < 1e-6)
        // And in front of it, seen from the rear.
        let rear = view(sources, .rear)
        #expect(rear.lines.filter { $0.source == 1 }.allSatisfy { !$0.isHidden })
        #expect(rear.lines.contains { $0.source == 0 && $0.isHidden })
    }

    /// Whether a line of a view is straight.
    private func isStraight(_ line: ProjectedLine) -> Bool {
        guard let first = line.points.first, let last = line.points.last, simd_distance(first, last) > 1e-9 else { return false }
        let along = simd_normalize(last - first)
        return line.points.allSatisfy { abs(($0.x - first.x) * along.y - ($0.y - first.y) * along.x) < 1e-6 }
    }

    @Test func aBossOnABlockHidesWhatIsBehindItAndNoMore() async throws {
        let text = """
        Body = body() {
          base = box(length = 30, width = 30, height = 10, position = [15, 15, 5])
          post = cylinder(radius = 5, height = 16, position = [15, 15, 18], union = false)
          part = union(post)
        }
        """
        let (_, sources, _) = try await sources(text, of: ["part"])
        let iso = view(sources, .isometric)
        let shortening = (2.0 / 3).squareRoot()
        let straight = iso.lines.filter { $0.kind == .edge && isStraight($0) }
        let round = iso.lines.filter { $0.kind == .edge && !isStraight($0) }

        // The block's edges in view are drawn once and whole: seven of them
        // from end to end, and the two at the back of the top up to where
        // they pass behind the boss, 5 across from the far corner.
        let behind = 5 * 2.0.squareRoot()
        let seen = straight.filter { !$0.isHidden }
        #expect(seen.count == 9)
        #expect(abs(length(seen) - (210 - 2 * behind) * shortening) < 0.3)
        #expect(seen.count { abs($0.length - 30 * shortening) < 1e-6 } == 4)
        #expect(seen.count { abs($0.length - 10 * shortening) < 1e-6 } == 3)
        // Hidden: the three edges that meet at the far corner, and the
        // stretch of each of those two that the boss is in front of.
        let unseen = straight.filter(\.isHidden)
        #expect(abs(length(unseen) - (70 + 2 * behind) * shortening) < 0.3)
        #expect(unseen.count { abs($0.length - behind * shortening) < 0.15 } == 2)

        // The boss has its two sides, in view from top to bottom.
        let sides = iso.lines.filter { $0.kind == .outline }
        #expect(sides.count == 2)
        #expect(sides.allSatisfy { !$0.isHidden && abs($0.length - 16 * shortening) < 1e-3 })
        if sides.count == 2 {
            #expect(abs(abs(sides[0].points[0].x - sides[1].points[0].x) - 10) < 0.05)
        }

        // Its top is seen all round. Where it stands on the block, the
        // near half of the circle is seen and the far half is behind it.
        let hiddenRound = length(round.filter(\.isHidden)), seenRound = length(round.filter { !$0.isHidden })
        #expect(hiddenRound > 5)
        #expect(abs(seenRound - 3 * hiddenRound) < 0.5)
        // Nothing is drawn both ways: no hidden line lies along a seen one.
        // Its middle, halfway between its ends, and not a point of it: a
        // straight line is two points, and the second is its end, which
        // may rightly be on a seen line, where it passes behind it.
        for hidden in iso.hidden {
            let middle = (hidden.points[0] + hidden.points[hidden.points.count - 1]) / 2
            for line in iso.visible where isStraight(line) && isStraight(hidden) {
                let a = line.points[0], b = line.points[line.points.count - 1]
                let along = simd_normalize(b - a)
                let t = simd_dot(middle - a, along)
                let off = abs((middle.x - a.x) * along.y - (middle.y - a.y) * along.x)
                #expect(!(off < 1e-4 && t > 1e-3 && t < simd_distance(a, b) - 1e-3))
            }
        }
    }

    // MARK: Outlines in the window

    @Test func aCylindersSidesAreFoundFromWhereverItIsSeen() async throws {
        let (_, sources, _) = try await sources("post = cylinder(radius = 5, height = 10, position = [0, 0, 5])", of: ["post"])
        let mesh = sources[0].mesh
        let center = SIMD3<Float>(middle(of: sources))
        let outline = MeshOutline(mesh)
        #expect(!outline.isEmpty)

        // Seen in parallel from the front: the two sides, a radius either
        // side of the axis and level with it, from bottom to top.
        let front = outline.lines(of: mesh, from: Sight(position: center + SIMD3(0, -100, 0), toward: SIMD3(0, -1, 0), isParallel: true))
        #expect(front.count == 2)
        for line in front {
            let low = line.map(\.z).min() ?? 0, high = line.map(\.z).max() ?? 0
            #expect(abs(high - low - 10) < 1e-4)
            // On the surface, where the edges drawn through the mesh's
            // corners are, and not stepped out of it: as far from the axis
            // as those corners, which the middle of the box round them is
            // off by a few ten-thousandths.
            #expect(line.allSatisfy { abs(abs($0.x - center.x) - 5) < 0.05 && abs($0.y - center.y) < 0.6 })
            #expect(line.allSatisfy { abs(simd_length(SIMD2($0.x - center.x, $0.y - center.y)) - 5) < 1e-3 })
        }
        #expect(Set(front.map { $0[0].x > center.x }).count == 2)

        // Each side knows the face it is the outline of, which is the
        // wall and no end, and at every point which way the wall faces
        // there: away from the axis, across the line of sight. What lights
        // a picked face's outline in a wireframe, and draws it wider to
        // the side nothing hides, goes by both.
        let faced = outline.facedLines(of: mesh, from: Sight(position: center + SIMD3(0, -100, 0), toward: SIMD3(0, -1, 0), isParallel: true))
        #expect(faced.map(\.points) == front)
        #expect(Set(faced.map(\.face)).count == 1)
        let wall = faced.first?.face ?? 0
        #expect(wall > 0)
        #expect(mesh.vertices.contains { $0.faceID == wall && abs($0.normal.z) < 1e-3 })
        for line in faced {
            #expect(line.normals.count == line.points.count)
            for (point, normal) in zip(line.points, line.normals) {
                #expect(abs(simd_length(normal) - 1) < 1e-4)
                #expect(abs(normal.y) < 0.1 && abs(normal.z) < 1e-3)
                #expect(normal.x * (point.x - center.x) > 0)
            }
        }

        // From an eye four radii off, the sides are where the lines from
        // it touch the wall: nearer the eye than the axis, and closer in.
        let eye = center + SIMD3(0, -20, 0)
        let near = outline.lines(of: mesh, from: Sight(position: eye, toward: SIMD3(0, -1, 0), isParallel: false))
        #expect(near.count == 2)
        for line in near {
            #expect(line.allSatisfy { abs(abs($0.x - center.x) - 5 * (15.0 as Float).squareRoot() / 4) < 0.15 })
            #expect(line.allSatisfy { abs($0.y - center.y + 1.25) < 0.6 })
        }
    }

    /// A turned piece: a base, a boss on it and a blind bore down into
    /// the boss.
    private let turned = """
    Body = body() {
      base = cylinder(radius = 20, height = 30, position = [0, 0, 15])
      boss = cylinder(radius = 10, height = 8, position = [0, 0, 34], union = false)
      joined = union([boss])
      bore = cylinder(radius = 5, height = 6, position = [0, 0, 35], union = false)
      turned = cut([bore])
    }
    """

    @Test func aBoresOutlineIsHiddenBelowItsMouth() async throws {
        let (_, sources, _) = try await sources(turned, of: ["turned"])
        let origin = middle(of: sources)
        let frame = DrawingProjection.isometric.frame
        let iso = HiddenLine.project(sources, frame: frame, origin: origin)
        let axis = frame.project(.zero, from: origin).x
        // Each outline by how far it is from the axis across the sheet.
        func outlines(at radius: Double) -> [ProjectedLine] {
            iso.lines.filter { line in
                line.kind == .outline && line.points.allSatisfy { abs(abs($0.x - axis) - radius) < 0.5 }
            }
        }
        // The line of sight that grazes the bore's wall comes out of the
        // top of the boss beside the mouth, wherever along the wall it is:
        // none of its outline is seen, though the mouth is open.
        let bore = outlines(at: 5)
        #expect(!bore.isEmpty)
        #expect(bore.allSatisfy { $0.isHidden })
        // The boss's and the base's sides are seen from top to bottom.
        for radius in [10.0, 20] {
            let sides = outlines(at: radius)
            #expect(sides.count == 2)
            #expect(sides.allSatisfy { !$0.isHidden })
        }
    }

    /// A shaft with a boss at each end, narrower than it, and a bore right
    /// through all three, close under the lower boss's side.
    private let bored = """
    Body = body() {
      base = cylinder(radius = 15.875, height = 55, position = [0, 0, 27.5])
      top = cylinder(radius = 9.5, height = 6, position = [0, 0, 58], union = false)
      foot = cylinder(radius = 6.35, height = 5, position = [0, 0, -2.5], union = false)
      joined = union([top, foot])
      bore = cylinder(radius = 5.358, height = 70, position = [0, 0, 28], union = false)
      bored = cut([bore])
    }
    """

    @Test func aBoresOutlineIsHiddenInsideABossNarrowerThanTheBody() async throws {
        let (_, sources, _) = try await sources(bored, of: ["bored"])
        let origin = middle(of: sources)
        // A bore's facets run from one of its ends to the other: its
        // outline is looked at from just inside its wall, and not as far
        // out as the facets are long, which is past the side of a boss.
        for frame in [DrawingProjection.front.frame, Drawing.Pictorial.dimetric.frame, Drawing.Pictorial.isometric.frame] {
            let view = HiddenLine.project(sources, frame: frame, origin: origin)
            let axis = frame.project(.zero, from: origin).x
            let bore = view.lines.filter { line in
                line.kind == .outline && line.points.allSatisfy { abs(abs($0.x - axis) - 5.358) < 0.3 }
            }
            #expect(!bore.isEmpty)
            let seen = bore.filter { !$0.isHidden }
            #expect(seen.isEmpty, "\(seen.map(\.points))")
            // Hidden from one end of the bore to the other, less only what
            // is looked into at its mouth from above.
            let tall = bore.flatMap(\.points).map(\.y)
            let whole = abs(simd_dot(frame.up, SIMD3(0, 0, 66)))
            #expect((tall.max() ?? 0) - (tall.min() ?? 0) > whole - 1)
            // The upper boss's and the shaft's own sides are seen, and
            // the lower boss's where it is not looked down on.
            for radius in frame.toward.z == 0 ? [9.5, 6.35, 15.875] : [9.5, 15.875] {
                let sides = view.lines.filter { line in
                    line.kind == .outline && !line.isHidden && line.points.allSatisfy { abs(abs($0.x - axis) - radius) < 0.3 }
                }
                #expect(!sides.isEmpty, "\(radius)")
            }
        }
    }

    @Test func anOutlineIsOnTheSurfaceInsideABoreAsOutside() async throws {
        let (_, sources, _) = try await sources(turned, of: ["turned"])
        let mesh = sources[0].mesh
        let outline = MeshOutline(mesh)
        let toward = simd_normalize(SIMD3<Float>(1, -1, 1))
        let lines = outline.lines(of: mesh, from: Sight(position: toward * 500, toward: toward, isParallel: true))
        // Each point as far from the axis as the surface it is the outline
        // of, and not stepped out of it either way: where the edges are,
        // which are the kernel's, on the surface.
        var found = Set<Int>()
        for point in lines.joined() {
            let across = Double(simd_length(SIMD2(point.x, point.y)))
            let nearest = [5.0, 10, 20].min { abs(across - $0) < abs(across - $1) } ?? 0
            found.insert(Int(nearest))
            #expect(abs(across - nearest) < 2e-3, "\(across) from the axis, for \(nearest)")
        }
        #expect(found == [5, 10, 20])
    }

    @Test func flatFacesHaveNoOutline() async throws {
        let (_, sources, _) = try await sources("block = box(length = 30, width = 20, height = 10, position = [15, 10, 5])", of: ["block"])
        let outline = MeshOutline(sources[0].mesh)
        #expect(outline.isEmpty)
        #expect(outline.lines(of: sources[0].mesh, from: Sight(position: SIMD3(100, -100, 100), toward: SIMD3(1, -1, 1), isParallel: true)).isEmpty)
    }

    // MARK: Sections

    @Test func aSectionCutsThroughTheHoleAndIsHatched() async throws {
        let (_, sources, _) = try await sources(fixture, of: ["plate"])
        // Through the middle of the hole, square to X, seen from +X.
        let plane = SectionPlane(axis: .x, position: 20)
        let section = view(sources, .right, section: plane)
        // The cut is the block's end, 20 by 10, less the hole's 6: two
        // rectangles 7 wide.
        let outline = section.cuts[0]
        let around = outline.reduce(0) { $0 + simd_distance($1.from, $1.to) }
        #expect(abs(around - 68) < 0.05)
        #expect(section.lines.contains { $0.kind == .cut })
        #expect(section.lines.filter { $0.kind == .cut }.allSatisfy { !$0.isHidden })
        // What is behind the plane is still there: the far end of the block.
        #expect(isClose(section.high - section.low, SIMD2(20, 10), tolerance: 1e-3))

        let hatching = Drawing.hatch(outline, angle: .pi / 4, spacing: 1)
        #expect(hatching.count > 20)
        for line in hatching {
            // Every line of it lies in the metal: not across the hole.
            let middle = (line.from + line.to) / 2
            #expect(abs(middle.x) >= 3 - 1e-6)
            #expect(abs(middle.x) <= 10 + 1e-6)
        }

        // A plane that misses the solid cuts nothing, and leaves it whole
        // or leaves nothing, by which side is looked at.
        let past = view(sources, .right, section: SectionPlane(axis: .x, position: 100))
        #expect(past.cuts[0].isEmpty)
        #expect(!past.lines.isEmpty)
        let before = view(sources, .right, section: SectionPlane(axis: .x, position: -100))
        #expect(before.lines.isEmpty)
    }

    @Test func aSectionIsMarkedOnTheViewItWasCutOn() async throws {
        let (contents, sources, _) = try await sources(fixture, of: ["plate"])
        var document = contents
        let geometry = DrawingGeometry.build(Drawing(name: "probe"), sources: sources)
        var drawing = document.addDrawing(of: sources.map(\.feature), projections: [.front, .top], extents: geometry.extents)
        let front = try #require(drawing.view(showing: .front))
        let made = drawing.addSection(of: front.id, axis: .x, position: 20, at: front.position + SIMD2(80, 0))
        let section = try #require(made)
        #expect(section.name == "A")
        // A plane the view looks square at leaves no line to mark it by.
        let refused = drawing.addSection(of: front.id, axis: .y, position: 0)
        #expect(refused == nil)

        let built = DrawingGeometry.build(drawing, sources: sources)
        // The views alone, without the dimensions a new drawing gives itself.
        drawing.isAutomatic = false
        let sheet = drawing.rendered(built)
        #expect(sheet.labels.contains { $0.text == "A–A" && $0.view == section.id })
        // The letter at each end of the cutting line, on the front view.
        #expect(sheet.labels.filter { $0.text == "A" && $0.view == front.id }.count == 2)
        let cutting = try #require(sheet.strokes.first { $0.weight == .cutting })
        // Upright, through the middle of the hole, which is the middle of
        // the block and so of the view.
        #expect(abs(cutting.points[0].x - front.position.x) < 1e-6)
        #expect(abs(cutting.points[1].x - front.position.x) < 1e-6)
        #expect(sheet.fills.count == 2)
        #expect(sheet.strokes.contains { $0.weight == .thin && $0.view == section.id })

        // Taking the view away takes its section with it.
        drawing.remove(view: front.id)
        #expect(drawing.views.map(\.name) == ["top"])
    }

    @Test func aViewWhoseNameIsTakenIsNumberedAfterIt() async throws {
        let (contents, sources, _) = try await sources(fixture, of: ["plate"])
        var document = contents
        var drawing = document.addDrawing(of: sources.map(\.feature), extents: SIMD3(40, 20, 10), date: "2026-12-19")
        // The top view, called what the front would be, and the front gone.
        drawing.remove(view: try #require(drawing.view(showing: .front)).id)
        let top = try #require(drawing.views.firstIndex { $0.kind == .projection(.top) })
        drawing.views[top].name = "front"
        let made = drawing.add(.front, extents: SIMD3(40, 20, 10))
        #expect(made?.name == "front 2")
        // And it reads back under that name.
        let index = try #require(document.drawings.firstIndex { $0.id == drawing.id })
        document.drawings[index] = drawing
        let read = try DocumentContents(script: document.script)
        #expect(read.drawings.first?.views.contains { $0.name == "front 2" && $0.kind == .projection(.front) } == true)
    }

    // MARK: The sheet

    @Test func aNewDrawingFitsItsSheet() async throws {
        let (contents, sources, _) = try await sources(fixture, of: ["plate"])
        var document = contents
        let extents = DrawingGeometry.build(Drawing(name: "probe"), sources: sources).extents
        #expect(isClose(extents, SIMD3(40, 20, 10), tolerance: 1e-4))
        let drawing = document.addDrawing(of: sources.map(\.feature), extents: extents, date: "2026-12-04")
        #expect(document.drawings.count == 1)
        #expect(drawing.name == "Drawing")
        #expect(drawing.title == "plate")
        #expect(drawing.views.map(\.name) == ["front", "top", "right", "dimetric"])
        // A new drawing's picture is a dimetric.
        #expect(drawing.view(showing: .isometric)?.pictorial == .dimetric)
        // An A3 sheet takes this, with room round it, at three to one: the
        // picture is in the corner the views leave, and not past them. (A
        // dimetric shows the plate's length nearly whole, so it is a
        // little wider than the isometric of it, which fit at four.)
        #expect(drawing.scale == 3)
        #expect(drawing.angle == .first)

        let sheet = drawing.rendered(DrawingGeometry.build(drawing, sources: sources))
        #expect(sheet.size == SIMD2(420, 297))
        #expect(sheet.extents.count == 4)
        for extent in sheet.extents.values {
            #expect(extent.low.x > 10 && extent.low.y > 10)
            #expect(extent.high.x < 410 && extent.high.y < 287)
        }
        // First angle: the view from above goes below, and the view from
        // the right on the left, each in line with the front.
        let front = try #require(drawing.view(showing: .front)), top = try #require(drawing.view(showing: .top))
        let right = try #require(drawing.view(showing: .right))
        #expect(top.position.x == front.position.x && top.position.y < front.position.y)
        #expect(right.position.y == front.position.y && right.position.x < front.position.x)
        #expect(sheet.labels.contains { $0.text == "3:1" })
        #expect(sheet.labels.contains { $0.text == "2026-12-04" })
        #expect(sheet.view(at: front.position) == front.id)

        // Moving the front carries the group; a view beside it only slides.
        var moved = drawing
        moved.move(view: front.id, to: front.position + SIMD2(10, 5))
        #expect(moved.view(showing: .top)?.position == top.position + SIMD2(10, 5))
        moved.move(view: top.id, to: top.position + SIMD2(30, -20))
        #expect(moved.view(showing: .top)?.position == top.position + SIMD2(10, -20))
    }

    @Test func aDrawingFollowsItsModel() async throws {
        var contents = try DocumentContents(script: fixture)
        let evaluator = Evaluator()
        _ = await evaluator.evaluate(contents)
        let plate = try #require(contents.features.first { $0.name == "plate" })
        var drawing = contents.addDrawing(of: [plate.id], projections: [.front, .top], extents: SIMD3(40, 20, 10))
        // Any feature of a body stands for the body as it ends up.
        #expect(contents.bodies(drawnBy: drawing) == [plate.id])
        drawing.sources = [try #require(contents.features.first { $0.name == "block" }).id]
        #expect(contents.bodies(drawnBy: drawing) == [plate.id])

        let before = DrawingGeometry.build(
            drawing, sources: await evaluator.drawingSources(contents.bodies(drawnBy: drawing), in: contents)
        )
        let front = try #require(drawing.view(showing: .front))
        #expect(abs((before.views[front.id]?.high.x ?? 0) - 20) < 1e-6)

        // The block made longer: the same drawing, asked again, is longer.
        let index = try #require(contents.features.firstIndex { $0.name == "block" })
        guard case var .box(box) = contents.features[index].kind else { return }
        box.length = 60
        contents.features[index].kind = .box(box)
        _ = await evaluator.evaluate(contents)
        let after = DrawingGeometry.build(
            drawing, sources: await evaluator.drawingSources(contents.bodies(drawnBy: drawing), in: contents),
            reusing: before
        )
        #expect(abs((after.views[front.id]?.high.x ?? 0) - 30) < 1e-6)

        // Deleting what it draws leaves the drawing, with nothing on it.
        contents.drawings = [drawing]
        contents.remove([contents.features[index].id])
        #expect(contents.drawings.count == 1)
        #expect(contents.drawings[0].sources.isEmpty)
    }

    // MARK: The text

    @Test func aDrawingIsSavedAsTextAndReadsBack() async throws {
        var contents = try DocumentContents(script: fixture)
        let plate = try #require(contents.features.first { $0.name == "plate" })
        let behind = try #require(contents.features.first { $0.name == "behind" })
        var drawing = contents.addDrawing(of: [plate.id, behind.id], extents: SIMD3(40, 35, 10), date: "2026-12-04")
        // A new drawing dimensions itself; this one is given its own.
        #expect(drawing.isAutomatic)
        drawing.isAutomatic = false
        let front = try #require(drawing.view(showing: .front))
        drawing.addSection(of: front.id, axis: .x, position: 20, isFlipped: true, at: SIMD2(300, 80))
        drawing.views[1].scale = 0.5
        drawing.notes.append(Drawing.Note(text: "Break all \"sharp\" edges", position: SIMD2(20, 30)))
        drawing.dimensions.append(Drawing.Dimension(
            name: "width", kind: .horizontal, view: front.id,
            anchors: [.edge(EdgeReference(a: "block.start", b: "block.e1", exact: true)), .side(.right), .point(SIMD3(1, 2.5, 3))],
            labelOffset: SIMD2(0, -12), count: 2
        ))
        drawing.fields["author"] = "T. K."
        drawing.title = "Plate & block"
        contents.drawings = [drawing]

        // As one file: the drawing after the features, in the same words.
        let text = contents.script
        // An A3 sheet read first angle says neither; a section put by hand
        // keeps the scale and the views where they are, and they are written.
        // `plate` is how its body ends up, and is named by the body's name.
        #expect(text.contains("Drawing = drawing(of = [Body, behind], scale = \"3:1\", title = \"Plate & block\""))
        #expect(text.contains("  front = view(front, at = ["))
        #expect(text.contains("  A = section(front, plane = YZ, offset = 20, flipped = true, at = [300, 80])"))
        #expect(text.contains("scale = \"1:2\""))
        // A picture by the picture it is, with no hidden lines unsaid.
        #expect(text.contains("  dimetric = view(dimetric, at = ["))
        #expect(!text.contains("picture =") && !text.contains("hidden ="))
        #expect(text.contains("  note(\"Break all \\\"sharp\\\" edges\", at = [20, 30])"))
        #expect(text.contains("  width = dimension(horizontal, on = front, between = [edge(Body.block.start, Body.block.e1), right, [1, 2.5, 3]], labelOffset = [0, -12], count = 2)"))
        let read = try DocumentContents(script: text)
        #expect(read.script == text)
        let again = try #require(read.drawings.first)
        #expect(again.sources.count == 2)
        #expect(again.views.count == 5)
        #expect(again.views.last?.section?.parent == again.views.first?.id)
        #expect(again.fields == ["author": "T. K.", "date": "2026-12-04"])
        #expect(again.title == "Plate & block")

        // As a package: a file of its own, and none of it in the history.
        let package = DocumentPackage(contents)
        let file = try #require(package.files["Drawings/Drawing.cadmium"].map { String(decoding: $0, as: UTF8.self) })
        #expect(file.hasPrefix("@cadmium(version = 1)\n\nDrawing = drawing(of = [Body, behind]"))
        let model = String(decoding: try #require(package.files[DocumentPackage.modelFile]), as: UTF8.self)
        #expect(!model.contains("drawing("))
        let opened = try package.contents()
        #expect(opened.script == text)
        #expect(DocumentPackage(opened).files == package.files)
    }

    @Test func aDrawingOfAPartOrOfEverythingDrawsWhatIsAddedLater() throws {
        func assembly(_ extra: String = "", loose: String = "") -> String {
            """
            Assembly = part() {
              A = body() {
                a = box(length = 10, width = 10, height = 10, position = [5, 5, 5])
              }
              B = body() {
                b = box(length = 5, width = 5, height = 5, position = [2.5, 2.5, 2.5])
              }
            \(extra)}
            \(loose)
            """
        }
        let added = "  C = body() {\n    c = box(length = 2, width = 2, height = 2, position = [1, 1, 1])\n  }\n"
        let spare = "Spare = body() {\n  s = box(length = 3, width = 3, height = 3, position = [1.5, 1.5, 1.5])\n}"
        func id(_ contents: DocumentContents, _ name: String) throws -> UUID {
            try #require(contents.features.first { $0.name == name }).id
        }

        // A drawing of the whole document, with every solid in one part,
        // is of the part; with a solid beside it, of everything.
        let one = try DocumentContents(script: assembly())
        let solids = try Set(["a", "b"].map { try id(one, $0) })
        #expect(one.wholeDrawingSources(solids: solids) == [try id(one, "Assembly")])
        let two = try DocumentContents(script: assembly(loose: spare))
        #expect(two.wholeDrawingSources(solids: try Set(["a", "b", "s"].map { try id(two, $0) })) == nil)

        // Of the part: a body added to it later is drawn, and one beside it
        // is not.
        let ofPart = "\nSheet = drawing(of = [Assembly]) {\n  front = view(front)\n}\n"
        let later = try DocumentContents(script: assembly(added, loose: spare) + ofPart)
        let drawn = try #require(later.drawings.first)
        #expect(!drawn.drawsEverything)
        #expect(Set(later.bodies(drawnBy: drawn)) == Set(try ["a", "b", "c"].map { try id(later, $0) }))
        #expect(later.script.contains("Sheet = drawing(of = [Assembly], title = \"Assembly\") {") == false)
        #expect(later.script.contains("Sheet = drawing(of = [Assembly]) {"))

        // Of everything, `of` left out: what is added anywhere is drawn.
        var contents = try DocumentContents(script: assembly(loose: spare))
        let made = contents.addDrawing(of: [], extents: SIMD3(10, 10, 10), title: "Widget", everything: true)
        #expect(made.drawsEverything && made.sources.isEmpty)
        #expect(contents.bodies(drawnBy: made).count == 3)
        let text = contents.script
        #expect(text.contains("Drawing = drawing(title = \"Widget\") {"))
        #expect(!text.contains("of = ["))
        let read = try DocumentContents(script: text)
        #expect(read.script == text)
        #expect(read.drawings.first?.drawsEverything == true)
        let grown = try DocumentContents(script: text.replacingOccurrences(of: "\nDrawing = drawing(", with: "\nMore = body() {\n  m = box(length = 1, width = 1, height = 1, position = [0.5, 0.5, 0.5])\n}\nDrawing = drawing("))
        let all = try #require(grown.drawings.first)
        #expect(grown.bodies(drawnBy: all).count == 4)
        #expect(Set(grown.bodies(drawnBy: all)).contains(try id(grown, "m")))

        // An empty `of` draws nothing, and says so: it is not everything.
        let none = try DocumentContents(script: assembly() + "\nSheet = drawing(of = []) {\n  front = view(front)\n}\n")
        let empty = try #require(none.drawings.first)
        #expect(!empty.drawsEverything && empty.sources.isEmpty && none.bodies(drawnBy: empty).isEmpty)
        #expect(none.script.contains("Sheet = drawing(of = []) {"))
        #expect(try DocumentContents(script: none.script).script == none.script)
    }

    @Test func aDrawingWrittenByHandIsReadAndItsMistakesSaid() throws {
        let read = try DocumentContents(script: fixture + """

        Sheet = drawing(of = [Body.plate], size = B, portrait = true, scale = "1:2", projection = third) {
          front = view(front, at = [10cm, 150])
          cut = section(front, plane = XY, offset = 0.5cm)
        }
        """)
        let drawing = try #require(read.drawings.first)
        #expect(drawing.sheet.extent == SIMD2(279.4, 431.8))
        #expect(drawing.scale == 0.5)
        #expect(drawing.views[0].position == SIMD2(100, 150))
        #expect(drawing.views[1].section?.position == 5)
        #expect(read.script.contains("scale = \"1:2\""))

        func failure(_ body: String) -> String {
            do {
                _ = try DocumentContents(script: fixture + "\n" + body)
                return ""
            } catch {
                return error.localizedDescription
            }
        }
        #expect(failure("S = drawing(of = [nothing]) {}").contains("no feature named 'nothing'"))
        #expect(failure("S = drawing(of = [Body.plate], size = A9) {}").contains("'size' is one of A4, A3, A2, A1, A0, A, B, C, D, E, written without quotes."))
        // A word the notation defines is bare: in quotes it is refused, by
        // the argument it is for.
        #expect(failure("S = drawing(of = [Body.plate], projection = \"third\") {}").contains("'projection' is first or third, written without quotes."))
        #expect(failure("S = drawing(of = [Body.plate]) {\n a = view(sideways)\n}").contains("'sideways' is not a view"))
        #expect(failure("S = drawing(of = [Body.plate]) {\n a = section(b, plane = YZ, offset = 1)\n}").contains("no view named 'b'"))
        // A section's plane is one of the model's, by the words that name it
        // everywhere, and nothing may be named one of those.
        #expect(failure("S = drawing(of = [Body.plate]) {\n front = view(front)\n a = section(front, plane = x, offset = 1)\n}")
            .contains("'plane' is one of YZ, XZ, XY, written without quotes."))
        #expect(failure("XY = drawing(of = [Body.plate]) {}").contains("'XY' is the model's own"))
        // A drawing is named beside what is in no body: `plate` is in one.
        #expect(failure("plate = drawing(of = [Body.plate]) {}").isEmpty)
        #expect(failure("behind = drawing(of = [Body.plate]) {}").contains("already something named 'behind'"))
        #expect(failure("S = drawing(of = [Body.plate]) {\n box(length = 1)\n}").contains("there is no 'box'"))
        // A drawing's own file says which file the line is in.
        #expect(throws: ScriptError.self) {
            try DocumentContents(script: fixture, files: ["Drawings/S.cadmium": Data("S = drawing(of = [gone]) {}".utf8)])
        }
    }

    // MARK: Export

    @Test func aSheetExportsAsSVGAndPDF() async throws {
        let (contents, sources, _) = try await sources(fixture, of: ["plate"])
        var document = contents
        var drawing = document.addDrawing(of: sources.map(\.feature), extents: SIMD3(40, 20, 10))
        let front = try #require(drawing.view(showing: .front))
        drawing.addSection(of: front.id, axis: .x, position: 20, at: SIMD2(330, 90))
        let sheet = drawing.rendered(DrawingGeometry.build(drawing, sources: sources))

        let svg = sheet.svg()
        #expect(svg.contains("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"420mm\" height=\"297mm\" viewBox=\"0 0 420 297\">"))
        #expect(svg.contains("<g id=\"visible\" fill=\"none\" stroke=\"black\" stroke-width=\"0.35\""))
        #expect(svg.contains("<g id=\"hidden\"") && svg.contains("stroke-dasharray=\"2 1\""))
        #expect(svg.contains(">A–A</text>"))
        #expect(svg.contains(">plate</text>"))
        #expect(svg.hasSuffix("</svg>\n"))
        // The same sheet is the same file.
        #expect(drawing.rendered(DrawingGeometry.build(drawing, sources: sources)).svg() == svg)

        let pdf = try #require(sheet.pdf())
        #expect(pdf.prefix(5) == Data("%PDF-".utf8))
        #expect(pdf.count > 2000)
    }

    @Test func aSectionAddedFromTheSheetGoesBesideItsParent() async throws {
        let (contents, sources, _) = try await sources(fixture, of: ["plate"])
        var document = contents
        let plate = try #require(contents.features.first { $0.name == "plate" })
        var drawing = document.addDrawing(of: [plate.id], extents: SIMD3(40, 20, 10))
        // Smaller than a new drawing of the plate is, which fills its
        // sheet: with room left beside its views for another.
        drawing.scale = 2
        drawing.rearrange(extents: SIMD3(40, 20, 10))
        drawing.center(extents: SIMD3(40, 20, 10))
        let geometry = DrawingGeometry.build(drawing, sources: sources)
        let front = try #require(drawing.view(showing: .front))
        // Front is looked at along Y, so a plane square to Y lies in its
        // sheet and cannot be marked on it.
        #expect(drawing.sectionAxes(of: front.id) == [.x, .z])
        let isometric = drawing.view(showing: .isometric)
        let none = drawing.sectionAxes(of: isometric?.id)
        #expect(none == [])

        let section = drawing.addSection(of: front.id, axis: .x, in: geometry)
        let added = try #require(section)
        // Through the middle of the plate, level with Front and clear of
        // every view in its row.
        #expect(added.section?.position == 20)
        #expect(abs(added.position.y - front.position.y) < 1e-9)
        for view in drawing.views where view.id != added.id && abs(view.position.y - front.position.y) < 1 {
            #expect(added.position.x > view.position.x + 10)
        }
        #expect(added.position.x < drawing.sheet.extent.x - DrawingSheet.margin)

        // Read the other way, the side view changes sides and stays level.
        let right = try #require(drawing.view(showing: .right))
        drawing.angle = drawing.angle == .first ? .third : .first
        drawing.rearrange(extents: geometry.extents)
        let moved = try #require(drawing.view(showing: .right))
        #expect((right.position.x - front.position.x) * (moved.position.x - front.position.x) < 0)
        #expect(abs(moved.position.y - front.position.y) < 1e-9)
    }

    // MARK: What a drawing need not say

    /// A drawing that says only what it is of and which views it has is
    /// laid out as a new one is, whenever it is drawn, and written back as
    /// short as it was read; moved by hand, its layout is its own.
    @Test func aDrawingThatSaysLittleIsLaidOutAsANewOneIs() async throws {
        let text = """
        Turned Base = body() {
          cap = box(length = 10, width = 10, height = 2, position = [5, 5, 1])
          mark = sketch(on = cap.end) {
            ring = circle(center = [5, 5], radius = 2)
          }
          boss = extrude(mark, length = 3)
        }
        Drawing001 = drawing(of = [Turned Base], date = "2026-12-11") {
          front = view(front)
          top = view(top)
          right = view(right)
          dimetric = view(dimetric)
        }
        """
        let (contents, sources, _) = try await sources(text, of: ["boss"])
        let drawing = try #require(contents.drawings.first)
        // The body as it ends up, titled for it, on an A3 sheet read first
        // angle, dimensioned and laid out automatically.
        #expect(drawing.sources == [sources[0].feature])
        #expect(drawing.title == "Turned Base")
        #expect(drawing.sheet.size == .A3 && drawing.angle == .first)
        #expect(drawing.isAutomatic && drawing.scalesToFit)
        #expect(drawing.views.allSatisfy { !$0.isPlaced })
        let picture = try #require(drawing.view(showing: .isometric))
        #expect(picture.pictorial == .dimetric && picture.showsHidden == false)
        #expect(drawing.fields["date"] == "2026-12-11")

        let file = DocumentPackage(contents).files["Drawings/Drawing001.cadmium"].map { String(decoding: $0, as: UTF8.self) } ?? ""
        #expect(file.contains("""
        Drawing001 = drawing(of = [Turned Base], date = "2026-12-11") {
          front = view(front)
          top = view(top)
          right = view(right)
          dimetric = view(dimetric)
        }
        """))

        // Drawn, it is where a new drawing of the same would be.
        let geometry = DrawingGeometry.build(drawing, sources: sources)
        let laid = drawing.resolved(in: geometry)
        var copy = contents
        let made = copy.addDrawing(of: drawing.sources, extents: geometry.extents, picture: geometry.picture(of: drawing))
        #expect(laid.scale == made.scale)
        for projection in [DrawingProjection.front, .top, .right, .isometric] {
            let at = try #require(laid.view(showing: projection)?.position)
            let new = try #require(made.view(showing: projection)?.position)
            #expect(simd_distance(at, new) < 1e-9, "\(projection)")
        }
        #expect(laid.views.allSatisfy { !$0.isPlaced } && laid.scalesToFit)

        // Moved by hand, every view and the scale are written where they are.
        var moved = drawing
        moved.keepLayout(as: laid)
        moved.move(view: try #require(moved.view(showing: .front)).id, to: SIMD2(150, 150))
        var kept = contents
        kept.drawings = [moved]
        let written = DocumentPackage(kept).files["Drawings/Drawing001.cadmium"].map { String(decoding: $0, as: UTF8.self) } ?? ""
        #expect(written.contains("scale = \"\(Drawing.scaleText(laid.scale))\""))
        #expect(written.contains("front = view(front, at = [150, 150])"))
        #expect(written.components(separatedBy: ", at = [").count == 5)
        let reread = try DocumentPackage(files: DocumentPackage(kept).files).contents()
        #expect(reread.drawings.first?.views.allSatisfy(\.isPlaced) == true)
        #expect(reread.drawings.first?.scalesToFit == false)
    }

    // MARK: Dimensions

    /// A drawing of the plate with its lines, and what each of its
    /// dimensions says, by the view it is on.
    private func dimensioned(_ text: String, of name: String) async throws -> (Drawing, DrawingGeometry, [String: [String]]) {
        let (contents, sources, _) = try await sources(text, of: [name])
        var copy = contents
        var drawing = copy.addDrawing(of: sources.map(\.feature), extents: SIMD3(40, 20, 10))
        let geometry = DrawingGeometry.build(drawing, sources: sources)
        drawing.dimensionAutomatically(in: geometry)
        return (drawing, geometry, said(by: drawing, in: geometry))
    }

    private func said(by drawing: Drawing, in geometry: DrawingGeometry) -> [String: [String]] {
        var said = [String: [String]]()
        for dimension in drawing.dimensions {
            guard let view = drawing.view(dimension.view), let measure = geometry.measure(dimension, on: view) else { continue }
            said[view.name, default: []].append(Drawing.text(of: dimension, measuring: measure))
        }
        return said.mapValues { $0.sorted() }
    }

    @Test func aViewsEdgesAreReadAsLinesAndCircles() async throws {
        let (_, geometry, _) = try await dimensioned(fixture, of: "plate")
        // The isometric view shows nothing square on and is not read.
        #expect(geometry.shapes.count == 3)
        // From above: the four sides, and the hole as a whole circle of its
        // true radius, about the middle, whatever the facets are.
        let round = geometry.shapes.values.first { shapes in shapes.contains { $0.isWholeCircle } }
        let top = try #require(round)
        #expect(top.count == 5)
        let found = top.first { $0.isWholeCircle }
        let circle = try #require(found)
        guard case let .circle(center, radius, _, _) = circle.form else { return }
        #expect(abs(radius - 3) < 1e-5)
        #expect(simd_length(center) < 1e-5)
        // Named by the faces it joins, so that a dimension can hold on to it.
        #expect(circle.reference != nil)
    }

    @Test func aPlateIsDimensionedWithEachSizeGivenOnce() async throws {
        let (drawing, geometry, said) = try await dimensioned(fixture, of: "plate")
        // Front gives the length and the height. The top view shows the
        // length again and does not repeat it: it gives the width, the
        // hole, and where the hole is from the left and from the bottom.
        // Nothing is left for the side view to say.
        #expect(said["front"] == ["10", "40"])
        #expect(said["top"] == ["10", "20", "20", "⌀6"])
        #expect(said["right"] == nil)
        #expect(said["isometric"] == nil)

        // Lengths stand outside their view, the overall one farthest out.
        let top = try #require(drawing.view(showing: .top))
        let across = drawing.dimensions.filter { $0.view == top.id && $0.kind == .vertical }
            .sorted { abs($0.labelOffset.x) < abs($1.labelOffset.x) }
        #expect(across.count == 2)
        let half = 20 * drawing.scale
        #expect(abs(abs(across[0].labelOffset.x) - (half + 10)) < 1e-6)
        #expect(abs(abs(across[1].labelOffset.x) - (half + 17)) < 1e-6)

        // Done again, it makes the same and not twice as many.
        var again = drawing
        #expect(again.dimensionAutomatically(in: geometry) == 6)
        #expect(again.dimensions.count == 6)
    }

    @Test func holesAlikeAreSizedTogether() async throws {
        let text = """
        Body = body() {
          block = box(length = 40, width = 20, height = 10, position = [20, 10, 5])
          a = cylinder(radius = 2, height = 10, position = [8, 5, 5], union = false)
          b = cylinder(radius = 2, height = 10, position = [32, 5, 5], union = false)
          c = cylinder(radius = 2, height = 10, position = [8, 15, 5], union = false)
          d = cylinder(radius = 2, height = 10, position = [32, 15, 5], union = false)
          plate = cut([a, b, c, d])
        }
        """
        let (drawing, geometry, said) = try await dimensioned(text, of: "plate")
        // One diameter for the four, and each row and column of centers
        // placed once from the left and from the bottom.
        #expect(said["top"] == ["15", "20", "32", "4× ⌀4", "5", "8"])
        let sheet = drawing.rendered(geometry)
        #expect(sheet.labels.contains { $0.text == "4× ⌀4 THRU" })
        // Figures on an upright dimension are turned to read from the right.
        #expect(sheet.labels.contains { $0.text == "15" && abs($0.angle - .pi / 2) < 1e-9 })
        #expect(sheet.dimensions.count == drawing.dimensions.count)
        #expect(sheet.svg().contains("transform=\"rotate(-90 "))
    }

    @Test func aDimensionFollowsTheModel() async throws {
        var contents = try DocumentContents(script: fixture)
        let evaluator = Evaluator()
        _ = await evaluator.evaluate(contents)
        let plate = try #require(contents.features.first { $0.name == "plate" })
        var drawing = contents.addDrawing(of: [plate.id], extents: SIMD3(40, 20, 10))
        let before = DrawingGeometry.build(
            drawing, sources: await evaluator.drawingSources(contents.bodies(drawnBy: drawing), in: contents)
        )
        drawing.dimensionAutomatically(in: before)
        #expect(said(by: drawing, in: before)["top"] == ["10", "20", "20", "⌀6"])

        // A longer block and a wider hole: the same dimensions, which
        // name what they measure and hold no numbers, say the new sizes.
        for index in contents.features.indices {
            if case var .box(box) = contents.features[index].kind, contents.features[index].name == "block" {
                // Longer from the corner it starts at.
                let corner = box.corner
                box.length = 60
                box.corner = corner
                contents.features[index].kind = .box(box)
            }
            if case var .cylinder(cylinder) = contents.features[index].kind {
                cylinder.radius = 4
                contents.features[index].kind = .cylinder(cylinder)
            }
        }
        _ = await evaluator.evaluate(contents)
        let after = DrawingGeometry.build(
            drawing, sources: await evaluator.drawingSources(contents.bodies(drawnBy: drawing), in: contents),
            reusing: before
        )
        let now = said(by: drawing, in: after)
        #expect(now["front"] == ["10", "60"])
        #expect(now["top"] == ["10", "20", "20", "⌀8"])
    }

    @Test func dimensionsOfEveryKindAreDrawn() async throws {
        let (_, sources, _) = try await sources(fixture, of: ["plate"])
        var drawing = Drawing(name: "Sheet")
        drawing.views = [Drawing.View(name: "top", kind: .projection(.top), position: SIMD2(150, 120))]
        let top = drawing.views[0].id
        let geometry = DrawingGeometry.build(drawing, sources: sources)
        func edge(_ a: String, _ b: String) -> Drawing.Dimension.Anchor { .edge(EdgeReference(a: a, b: b)) }
        let hole = edge("block.end", "drill.side"), right = edge("block.end", "block.u_max"), back = edge("block.end", "block.v_max")
        drawing.dimensions = [
            Drawing.Dimension(name: "a", kind: .radius, view: top, anchors: [hole], labelOffset: SIMD2(1, 1)),
            Drawing.Dimension(name: "b", kind: .distance, view: top, anchors: [hole, right], labelOffset: SIMD2(10, 4)),
            Drawing.Dimension(name: "c", kind: .angle, view: top, anchors: [right, back], labelOffset: SIMD2(14, 6)),
            Drawing.Dimension(name: "d", kind: .horizontal, view: top, anchors: [right], labelOffset: SIMD2(0, 20)),
            // A place in the model, where there is no name to go by.
            Drawing.Dimension(name: "e", kind: .vertical, view: top, anchors: [.side(.bottom), .point(SIMD3(20, 14, 0))]),
            // An edge that is not there is left off the sheet, not guessed at.
            Drawing.Dimension(name: "f", kind: .diameter, view: top, anchors: [edge("block.end", "nothing.side")]),
        ]
        let view = drawing.views[0]
        #expect(geometry.measure(drawing.dimensions[5], on: view) == nil)
        let texts = drawing.dimensions.prefix(5).compactMap { dimension in
            geometry.measure(dimension, on: view).map { Drawing.text(of: dimension, measuring: $0) }
        }
        #expect(texts == ["R3", "20", "90°", "0", "14"])
        let sheet = drawing.rendered(geometry)
        // The five that measure, and the lost one's mark.
        #expect(sheet.dimensions.count == 6)
        #expect(sheet.labels.contains { $0.text == Drawing.lostText && $0.view == drawing.dimensions[5].id })
        #expect(sheet.labels.contains { $0.text == "90°" })
        #expect(sheet.pdf() != nil)
    }

    @Test func aShaftIsSizedByItsRimsWhereNoViewShowsThemRound() async throws {
        let text = """
        Body = body() {
          a = cylinder(radius = 10, height = 20, position = [0, 0, 10])
          b = cylinder(radius = 6, height = 15, position = [0, 0, 27.5], union = false)
          shaft = union(b)
        }
        """
        let (contents, sources, _) = try await sources(text, of: ["shaft"])
        var copy = contents
        // From the side alone, each step is a rim seen edge on.
        var drawing = copy.addDrawing(of: sources.map(\.feature), projections: [.front], extents: SIMD3(20, 20, 35))
        var geometry = DrawingGeometry.build(drawing, sources: sources)
        drawing.dimensionAutomatically(in: geometry)
        // Both diameters, the step's height and the whole height; and the
        // width across is the wide diameter, which is not said twice.
        #expect(said(by: drawing, in: geometry)["front"] == ["20", "35", "⌀12", "⌀20"])

        // With a view from above the circles are sized there, as circles.
        drawing.add(.top, extents: SIMD3(20, 20, 35))
        geometry = DrawingGeometry.build(drawing, sources: sources)
        drawing.dimensionAutomatically(in: geometry)
        let both = said(by: drawing, in: geometry)
        #expect(both["top"]?.contains("⌀12") == true)
        #expect(both["front"]?.contains { $0.hasPrefix("⌀") } == false)
    }

    @Test func lengthsCanBeSetOutAsAChainOrAsOrdinates() async throws {
        let text = """
        Body = body() {
          block = box(length = 40, width = 20, height = 10, position = [20, 10, 5])
          a = cylinder(radius = 2, height = 10, position = [8, 10, 5], union = false)
          b = cylinder(radius = 2, height = 10, position = [20, 10, 5], union = false)
          c = cylinder(radius = 2, height = 10, position = [32, 10, 5], union = false)
          plate = cut([a, b, c])
        }
        """
        let (contents, sources, _) = try await sources(text, of: ["plate"])
        var copy = contents
        var drawing = copy.addDrawing(of: sources.map(\.feature), projections: [.top], extents: SIMD3(40, 20, 10))
        let geometry = DrawingGeometry.build(drawing, sources: sources)
        let top = try #require(drawing.view(showing: .top))
        func across() -> [Drawing.Dimension] { drawing.dimensions.filter { $0.kind == .horizontal } }

        drawing.dimensionAutomatically(in: geometry)
        #expect(said(by: drawing, in: geometry)["top"] == ["10", "20", "20", "32", "3× ⌀4", "40", "8"])
        // From the one side they overlap, so each is a row farther out.
        #expect(Set(across().map(\.labelOffset.y)).count == 4)

        drawing.scheme = .chain
        drawing.dimensionAutomatically(in: geometry)
        // Each from the one before; the last link, 8, is what 40 leaves over.
        #expect(said(by: drawing, in: geometry)["top"] == ["10", "12", "12", "20", "3× ⌀4", "40", "8"])
        // The links share a row, and the overall size has the next.
        #expect(Set(across().map(\.labelOffset.y)).count == 2)

        drawing.scheme = .ordinate
        drawing.dimensionAutomatically(in: geometry)
        #expect(said(by: drawing, in: geometry)["top"] == ["0", "0", "10", "20", "20", "32", "3× ⌀4", "40", "8"])
        let ordinates = across().filter { $0.isOrdinate }
        #expect(ordinates.count == across().count)
        // An ordinate has no arrows: only the holes' leader has one.
        let sheet = drawing.rendered(geometry)
        #expect(sheet.fills.count == 1)
        #expect(sheet.dimensions.count == drawing.dimensions.count)
        _ = top

        // The scheme and what it made are saved and read back.
        copy.drawings = [drawing]
        let script = copy.script
        #expect(script.contains("lengths = ordinate"))
        #expect(script.contains("ordinate = true"))
        let read = try DocumentContents(script: script)
        #expect(read.script == script)
    }

    /// The model as `fixture` has it, with what the block's length and
    /// height may be out by written after them.
    private static let toleranced = fixture.replacingOccurrences(
        of: "block = box(length = 40, width = 20, height = 10,",
        with: "block = box(length = 40 ± 0.1, width = 20, height = 10 ±[+0.2, -0.05],"
    )

    @Test func aFitIsWrittenAfterTheSizeAndATolerancesIsTheModels() async throws {
        var (drawing, geometry, _) = try await dimensioned(Self.toleranced, of: "plate")
        let hole = try #require(drawing.dimensions.firstIndex { $0.kind == .hole })
        drawing.dimensions[hole].fit = "H7"
        let texts = said(by: drawing, in: geometry)
        #expect(texts["top"]?.contains("⌀6 H7") == true)
        #expect(texts["front"] == ["10 +0.2/−0.05", "40 ±0.1"])

        // The fit is the drawing's and is saved with it. What a size may
        // be out by is the model's: the drawing's text says nothing of it.
        var contents = try DocumentContents(script: Self.toleranced)
        drawing.sources = [try #require(contents.features.first { $0.name == "plate" }).id]
        contents.drawings = [drawing]
        let script = contents.script
        #expect(script.contains("class = \"H7\")"))
        #expect(script.contains("length = 40 ± 0.1") && script.contains("height = 10 ±[+0.2, -0.05]"))
        let sheet = try #require(script.range(of: "drawing(")).lowerBound
        #expect(!script[sheet...].contains("tolerance"))
        let read = try DocumentContents(script: script)
        #expect(read.script == script)

        // Read again, its dimensions are the drawing's own, each matched
        // to the size it measures, and say what the model says of it.
        let (_, sources, _) = try await sources(script, of: ["plate"])
        let kept = try #require(read.drawings.first)
        #expect(!kept.isAutomatic && kept.dimensions.allSatisfy { $0.tolerance == nil && $0.driver == nil })
        let again = DrawingGeometry.build(kept, sources: sources)
        let shown = said(by: kept.toleranced(in: again), in: again)
        #expect(shown["top"]?.contains("⌀6 H7") == true)
        #expect(shown["front"] == ["10 +0.2/−0.05", "40 ±0.1"])
        #expect(kept.rendered(again).labels.contains { $0.text == "40 ±0.1" })
    }

    @Test func aDimensionOnADrawingTakesNoToleranceOfItsOwn() throws {
        let text = fixture + """

        Sheet = drawing(of = [Body]) {
          front = view(front, at = [70, 150])
          long = dimension(horizontal, on = front, between = [left, right], tolerance = 0.1)
        }
        """
        #expect {
            _ = try DocumentContents(script: text)
        } throws: { error in
            "\(error)".contains("takes no tolerance") && "\(error)".contains("60 ± 0.1")
        }
    }

    @Test func aDimensionIsMadeByHandFromWhatIsPicked() async throws {
        var (drawing, geometry, _) = try await dimensioned(fixture, of: "plate")
        drawing.dimensions = []
        let top = try #require(drawing.view(showing: .top))
        let scale = drawing.scale
        /// The edge under a place on the top view, in the model's millimeters.
        func pick(_ x: Double, _ y: Double) throws -> ViewShape {
            try #require(geometry.shape(near: SIMD2(x, y), on: top.id, within: 0.5))
        }
        func sheet(_ x: Double, _ y: Double) -> SIMD2<Double> { top.position + SIMD2(x, y) * scale }
        func text(_ dimension: Drawing.Dimension?) -> String? {
            guard let dimension, let measure = geometry.measure(dimension, on: top) else { return nil }
            return Drawing.text(of: dimension, measuring: measure)
        }
        let hole = try pick(3, 0), left = try pick(-20, 2), front = try pick(5, -10), right = try pick(20, -3)
        #expect(hole.isWholeCircle)
        // Nothing is picked where there is nothing.
        #expect(geometry.shape(near: SIMD2(10, 5), on: top.id, within: 0.5) == nil)

        // A circle alone is its diameter, and an edge alone its length.
        #expect(text(drawing.addDimension(of: [hole], on: top.id, at: sheet(8, 8), in: geometry)) == "⌀6")
        #expect(text(drawing.addDimension(of: [left], on: top.id, at: sheet(-25, 0), in: geometry)) == "20")
        // An edge and a circle: how far the center is from the edge.
        #expect(text(drawing.addDimension(of: [left, hole], on: top.id, at: sheet(-10, -14), in: geometry)) == "20")
        #expect(drawing.dimensions.last?.kind == .horizontal)
        #expect(text(drawing.addDimension(of: [front, hole], on: top.id, at: sheet(25, -5), in: geometry)) == "10")
        // Two edges side by side: how far apart; two that meet: the angle.
        #expect(text(drawing.addDimension(of: [left, right], on: top.id, at: sheet(0, 14), in: geometry)) == "40")
        #expect(text(drawing.addDimension(of: [front, right], on: top.id, at: sheet(14, -5), in: geometry)) == "90°")
        // Each holds on to its edges by name, and its figures are where they were put.
        #expect(drawing.dimensions.count == 6)
        #expect(drawing.dimensions.allSatisfy { dimension in
            dimension.anchors.allSatisfy { if case .edge = $0 { true } else { false } }
        })
        #expect(simd_distance(drawing.dimensions[0].labelOffset, SIMD2(8, 8) * scale) < 1e-9)
        #expect(drawing.rendered(geometry).dimensions.count == 6)

        // Before the press that sets one down, it is shown where the
        // pointer is: that dimension alone, the kind the press would make,
        // and the drawing is left as it was.
        func figures(_ preview: SheetDrawing?) -> [String] { (preview?.labels ?? []).map(\.text) }
        let beside = drawing.dimensionPreview(of: [left], on: top.id, at: sheet(-25, 0), in: geometry)
        #expect(figures(beside) == ["20"])
        #expect(beside?.dimensions.count == 1)
        #expect(beside?.strokes.isEmpty == false)
        #expect(figures(drawing.dimensionPreview(of: [hole], on: top.id, at: sheet(8, 8), in: geometry)) == ["⌀6"])
        // Above two edges it is how far apart they are; between two that
        // meet, the angle, wherever the pointer is.
        #expect(figures(drawing.dimensionPreview(of: [left, right], on: top.id, at: sheet(0, 14), in: geometry)) == ["40"])
        #expect(figures(drawing.dimensionPreview(of: [front, right], on: top.id, at: sheet(14, -5), in: geometry)) == ["90°"])
        // Its figures are where the pointer is.
        let extent = try #require(beside?.dimensions.values.first)
        #expect(extent.contains(sheet(-25, 0)))
        #expect(drawing.dimensions.count == 6)
        // Nothing picked, or a view that is not there: nothing to show.
        #expect(drawing.dimensionPreview(of: [], on: top.id, at: sheet(0, 14), in: geometry) == nil)
        #expect(drawing.dimensionPreview(of: [left], on: UUID(), at: sheet(0, 14), in: geometry) == nil)
    }

    @Test func aChamferIsGivenByHowFarItRunsEachWay() async throws {
        let text = """
        Body = body() {
          block = box(length = 40, width = 20, height = 10, position = [20, 10, 5])
          eased = chamfer(length = 3, edges = [edge(block.end, block.u_max)])
        }
        """
        let (contents, sources, _) = try await sources(text, of: ["eased"])
        var copy = contents
        var drawing = copy.addDrawing(of: sources.map(\.feature), projections: [.front], extents: SIMD3(40, 20, 10))
        let geometry = DrawingGeometry.build(drawing, sources: sources)
        drawing.dimensionAutomatically(in: geometry)
        // The corner cut off, 3 across and 3 up, and the overall sizes.
        #expect(said(by: drawing, in: geometry)["front"] == ["10", "3", "3", "40"])
    }

    // MARK: Watching, and lines in the same place

    /// Collects what a watch is told.
    private final class Told: @unchecked Sendable {
        private let lock = NSLock()
        private var values = [Double]()
        func add(_ value: Double) { lock.withLock { values.append(value) } }
        var all: [Double] { lock.withLock { values } }
    }

    @Test func aWatchIsToldHowFarAlongTheViewsAre() async throws {
        let (made, sources, _) = try await sources(fixture, of: ["plate", "behind"])
        var contents = made
        let drawing = contents.addDrawing(of: sources.map(\.feature), extents: SIMD3(40, 35, 10))
        let told = Told()
        let watched = DrawingGeometry.build(drawing, sources: sources, watch: DrawingWatch { told.add($0) })
        let plain = DrawingGeometry.build(drawing, sources: sources)
        // Watching changes nothing of what is drawn.
        #expect(watched.views.count == drawing.views.count)
        for view in drawing.views { #expect(watched.views[view.id]?.lines == plain.views[view.id]?.lines) }
        let values = told.all
        #expect(values.last == 1)
        #expect(values.allSatisfy { $0 >= 0 && $0 <= 1 })
    }

    @Test func viewsCalledOffAreLeftOutAndTheRestAreKept() async throws {
        let (made, sources, _) = try await sources(fixture, of: ["plate", "behind"])
        var contents = made
        let drawing = contents.addDrawing(
            of: sources.map(\.feature), projections: [.front, .top], extents: SIMD3(40, 35, 10)
        )
        // Called off before it begins, nothing is drawn.
        let off = DrawingWatch()
        off.cancel()
        #expect(off.isCancelled)
        #expect(DrawingGeometry.build(drawing, sources: sources, watch: off).views.isEmpty)

        // A view that is still wanted as it is goes on; one that is not is
        // called off.
        let keys = DrawingGeometry.keys(of: drawing, sources: sources)
        let front = try #require(drawing.view(showing: .front))
        let top = try #require(drawing.view(showing: .top))
        let watch = DrawingWatch()
        watch.begin(drawing.views.map { ($0.id, keys[$0.id] ?? "") })
        watch.cancel(unless: [front.id: keys[front.id] ?? "", top.id: "something else"])
        let frontPlace = try #require(drawing.views.firstIndex { $0.id == front.id })
        let topPlace = try #require(drawing.views.firstIndex { $0.id == top.id })
        #expect(!watch.isCancelled(frontPlace))
        #expect(watch.isCancelled(topPlace))

        // What was finished before is kept when the rest is called off.
        let whole = DrawingGeometry.build(drawing, sources: sources)
        var more = drawing
        more.views.append(Drawing.View(name: "right", kind: .projection(.right)))
        let kept = DrawingGeometry.build(more, sources: sources, reusing: whole, watch: off)
        #expect(Set(kept.views.keys) == Set(drawing.views.map(\.id)))
    }

    @Test func linesInTheSamePlaceAreDrawnOnce() async throws {
        // Four plates in a row behind one another, alike: from the front
        // the edges of each lie exactly behind the first one's.
        let text = (0..<4).map { "p\($0) = box(length = 30, width = 2, height = 20, position = [15, \($0 * 5 + 1), 10])" }
            .joined(separator: "\n")
        let (_, sources, _) = try await sources(text, of: ["p0", "p1", "p2", "p3"])
        let front = view(sources, .front)
        // The near plate's four edges, seen, and nothing behind them.
        #expect(front.hidden.isEmpty)
        #expect(abs(length(front.visible) - 100) < 1e-6)
        #expect(front.lines.allSatisfy { $0.source == 0 })
        // The same from behind, where the far plate is the near one.
        let rear = view(sources, .rear)
        #expect(rear.hidden.isEmpty)
        #expect(abs(length(rear.visible) - 100) < 1e-6)
        #expect(rear.lines.allSatisfy { $0.source == 3 })
    }

    @Test func aBallAndARingAreSizedByOutlinesNoEdgeDraws() async throws {
        let (contents, sources, _) = try await sources("ball = sphere(radius = 10)", of: ["ball"])
        var copy = contents
        var drawing = copy.addDrawing(of: sources.map(\.feature), projections: [.front, .top], extents: SIMD3(20, 20, 20))
        var geometry = DrawingGeometry.build(drawing, sources: sources)
        drawing.dimensionAutomatically(in: geometry)
        // One size says all of a ball, and it is said once, exactly:
        // the facets' own outline is a little inside the true one.
        #expect(said(by: drawing, in: geometry) == ["front": ["S⌀20"]])
        let front = try #require(drawing.view(showing: .front))
        let box = try #require(geometry.bounds(of: front.id))
        #expect(isClose(SIMD3(box.high.x - box.low.x, box.high.y - box.low.y, 0), SIMD3(20, 20, 0), tolerance: 1e-3))
        // It holds on to the face, which has no edge to hold on to.
        copy.drawings = [drawing]
        #expect(copy.script.contains("between = [outline("))
        let read = try DocumentContents(script: copy.script)
        #expect(read.script == copy.script)

        let (ringed, ring, _) = try await self.sources("ring = torus(majorRadius = 15, minorRadius = 4)", of: ["ring"])
        copy = ringed
        drawing = copy.addDrawing(of: ring.map(\.feature), projections: [.front, .top], extents: SIMD3(38, 38, 8))
        geometry = DrawingGeometry.build(drawing, sources: ring)
        drawing.dimensionAutomatically(in: geometry)
        // From the side, its tube as the circle it is, said once though it
        // shows at both ends; from along its axis, how wide.
        #expect(said(by: drawing, in: geometry) == ["front": ["⌀8"], "top": ["⌀38"]])
        // The hole through it follows from those two and is not given, but
        // is there to be measured by whoever wants it.
        let top = try #require(drawing.view(showing: .top))
        let inner = try #require(geometry.shapes[top.id]?.first { $0.isEcho })
        let made = drawing.addDimension(of: [inner], on: top.id, at: top.position + SIMD2(30, 30), in: geometry)
        let added = try #require(made)
        let measure = try #require(geometry.measure(added, on: top))
        #expect(Drawing.text(of: added, measuring: measure) == "⌀22")
        copy.drawings = [drawing]
        #expect(copy.script.contains(", 2)], "))
        let again = try DocumentContents(script: copy.script)
        #expect(again.script == copy.script)
    }

    @Test func whatIsRoundReachesPastTheOutermostCornerOfItsFacets() throws {
        // A cylinder of radius 10 cut into facets of 15°, turned half a
        // facet so that no corner is at its widest.
        var vertices = [DimensionalVertex]()
        var indices = [UInt32]()
        for step in 0..<24 {
            let turn = (Double(step) + 0.5) * .pi / 12
            let out = SIMD3<Float>(Float(cos(turn)), Float(sin(turn)), 0)
            vertices.append(DimensionalVertex(position: out * 10, normal: out, faceID: 1))
            vertices.append(DimensionalVertex(position: out * 10 + SIMD3(0, 0, 5), normal: out, faceID: 1))
            let a = UInt32(step * 2), b = UInt32((step + 1) % 24 * 2)
            indices += [a, b, a + 1, b, b + 1, a + 1]
        }
        let mesh = DimensionalMesh(vertices: vertices, indices: indices)
        let frame = DrawingFrame(toward: SIMD3(0, -1, 0), up: SIMD3(0, 0, 1))
        let crest = try #require(ViewShape.crest(of: mesh, frame: frame, origin: .zero))
        // The corners stop at 9.914; the cylinder does not.
        #expect(abs(crest.high.x - 10) < 1e-4 && abs(crest.low.x + 10) < 1e-4)
        // Its flat ends are where their corners are.
        #expect(abs(crest.low.y) < 1e-6 && abs(crest.high.y - 5) < 1e-6)
    }

    @Test func partOfABallAndAFilletRoundARimAreSizedByTheArcTheyShow() async throws {
        let dome = """
        Body = body() {
          ball = sphere(radius = 10)
          under = box(length = 30, width = 30, height = 15, position = [0, 0, -7.5], union = false)
          dome = cut(under)
        }
        """
        let (contents, sources, _) = try await sources(dome, of: ["dome"])
        var copy = contents
        var drawing = copy.addDrawing(of: sources.map(\.feature), projections: [.front, .top], extents: SIMD3(20, 20, 10))
        var geometry = DrawingGeometry.build(drawing, sources: sources)
        drawing.dimensionAutomatically(in: geometry)
        // The dome from the side is half a circle, with no edge along it.
        #expect(said(by: drawing, in: geometry) == ["front": ["10", "SR10"]])

        let rod = """
        Body = body() {
          rod = cylinder(radius = 10, height = 20, position = [0, 0, 10])
          eased = fillet(radius = 2, edges = [edge(rod.side, rod.end), edge(rod.side, rod.start)])
        }
        """
        let (filleted, eased, _) = try await self.sources(rod, of: ["eased"])
        copy = filleted
        drawing = copy.addDrawing(of: eased.map(\.feature), projections: [.front, .top], extents: SIMD3(20, 20, 20))
        geometry = DrawingGeometry.build(drawing, sources: eased)
        drawing.dimensionAutomatically(in: geometry)
        // Each rim's fillet shows as an arc either side, and is said
        // once; the rod is as wide as the circle the top view has it.
        #expect(said(by: drawing, in: geometry) == ["front": ["20", "2× R2"], "top": ["⌀20"]])
        let front = try #require(drawing.view(showing: .front))
        let box = try #require(geometry.bounds(of: front.id))
        #expect(abs(box.high.x - box.low.x - 20) < 1e-3)
        copy.drawings = [drawing]
        let read = try DocumentContents(script: copy.script)
        #expect(read.script == copy.script)
    }

    @Test func edgesNumberedAnewAreFoundWhereTheyWere() async throws {
        var (contents, sources, _) = try await sources(fixture, of: ["plate"])
        sources[0].topology.faces = sources[0].topology.faces.map { _ in SolidTopology.Face(names: []) }
        var drawing = contents.addDrawing(of: sources.map(\.feature), extents: SIMD3(40, 20, 10))
        var geometry = DrawingGeometry.build(drawing, sources: sources)
        drawing.dimensionAutomatically(in: geometry)
        let before = said(by: drawing, in: geometry)
        #expect(before["top"] == ["10", "20", "20", "⌀6"])
        // Saved and read back, with where each edge was.
        contents.drawings = [drawing]
        #expect(contents.script.contains(", near = ["))
        let read = try DocumentContents(script: contents.script)
        #expect(read.script == contents.script)
        // The body is brought in afresh and numbers its edges another way
        // round: every dimension still measures what it did.
        for id in Array(geometry.shapes.keys) {
            let most = geometry.shapes[id]?.map(\.edge).max() ?? 0
            geometry.shapes[id] = geometry.shapes[id]?.map { shape in
                var shape = shape
                shape.edge = most + 1 - shape.edge
                return shape
            }
        }
        #expect(said(by: drawing, in: geometry) == before)
    }

    @Test func aDrawingThatDimensionsItselfSavesNoneUntilOneIsChanged() async throws {
        var (contents, sources, _) = try await sources(fixture, of: ["plate"])
        var drawing = contents.addDrawing(of: sources.map(\.feature), extents: SIMD3(40, 20, 10))
        let geometry = DrawingGeometry.build(drawing, sources: sources)
        drawing.setAutomatic(true, in: geometry)
        // It has none of its own, and shows what its views call for.
        #expect(drawing.isAutomatic && drawing.dimensions.isEmpty)
        let shown = drawing.resolved(in: geometry)
        #expect(said(by: shown, in: geometry)["top"] == ["10", "20", "20", "⌀6"])
        let sheet = drawing.rendered(geometry)
        #expect(sheet.dimensions.count == shown.dimensions.count)
        // Each is the same one the next time it is worked out.
        #expect(drawing.resolved(in: geometry).dimensions.map(\.id) == shown.dimensions.map(\.id))
        // The file says nothing of them: a drawing does, unless it says.
        contents.drawings = [drawing]
        #expect(!contents.script.contains("dimensions ="))
        #expect(!contents.script.contains("dimension("))
        let read = try DocumentContents(script: contents.script)
        #expect(read.script == contents.script)
        #expect(read.drawings[0].isAutomatic)
        // How lengths are set out is followed without being asked again.
        drawing.scheme = .ordinate
        #expect(drawing.resolved(in: geometry).dimensions.contains { $0.isOrdinate })
        drawing.scheme = .baseline

        // Changing one makes them all the drawing's own, where they were.
        let first = try #require(shown.dimensions.first)
        drawing.ownDimensions(in: geometry)
        #expect(!drawing.isAutomatic)
        #expect(drawing.dimensions == shown.dimensions)
        let index = try #require(drawing.dimensions.firstIndex { $0.id == first.id })
        drawing.dimensions[index].labelOffset += SIMD2(5, 0)
        contents.drawings = [drawing]
        #expect(!contents.script.contains("dimensions = automatic"))
        #expect(contents.script.contains("dimension("))

        // Asked for again, what was changed is wiped out.
        drawing.setAutomatic(true, in: geometry)
        #expect(drawing.dimensions.isEmpty)
        #expect(drawing.resolved(in: geometry).dimensions.map(\.labelOffset) == shown.dimensions.map(\.labelOffset))
        // One written with dimensions of its own as well is refused.
        let both = contents.script.replacingOccurrences(of: "= drawing(", with: "= drawing(dimensions = automatic, ")
        #expect(throws: ScriptError.self) { _ = try DocumentContents(script: both) }
    }

    @Test func aSheetWithNoRoomIsDrawnToASmallerScale() async throws {
        let (contents, sources, _) = try await sources(fixture, of: ["plate"])
        var copy = contents
        var drawing = copy.addDrawing(of: sources.map(\.feature), extents: SIMD3(40, 20, 10))
        let geometry = DrawingGeometry.build(drawing, sources: sources)
        // Far too large for the sheet it is on.
        let fitted = drawing.scale
        drawing.scale = Drawing.standardScales.last { $0 > fitted * 2.5 } ?? fitted
        drawing.rearrange(extents: geometry.extents)
        let asked = drawing.scale
        drawing.dimensionAutomatically(in: geometry)
        #expect(drawing.scale < asked)
        #expect(drawing.dimensionsFit(in: geometry))
    }

    @Test func edgesWithNoNamesAreHeldByNumber() async throws {
        var (contents, sources, _) = try await sources(fixture, of: ["plate"])
        // As an import is: the same solid, and no names for its faces.
        sources[0].topology.faces = sources[0].topology.faces.map { _ in SolidTopology.Face(names: []) }
        var drawing = contents.addDrawing(of: sources.map(\.feature), extents: SIMD3(40, 20, 10))
        let geometry = DrawingGeometry.build(drawing, sources: sources)
        drawing.dimensionAutomatically(in: geometry)
        #expect(said(by: drawing, in: geometry)["top"] == ["10", "20", "20", "⌀6"])
        // By the edge's number on its body, and not by where it happened to be.
        let anchors = drawing.dimensions.flatMap(\.anchors)
        #expect(anchors.contains { if case .numbered = $0 { true } else { false } })
        #expect(!anchors.contains { if case .point = $0 { true } else { false } })
        contents.drawings = [drawing]
        #expect(contents.script.contains("between = [edge(Body, "))
        let read = try DocumentContents(script: contents.script)
        #expect(read.script == contents.script)
    }

    @Test func viewsMoveApartForTheirDimensions() async throws {
        let text = """
        Body = body() {
          block = box(length = 40, width = 20, height = 10, position = [20, 10, 5])
          a = cylinder(radius = 2, height = 10, position = [8, 5, 5], union = false)
          b = cylinder(radius = 2, height = 10, position = [16, 10, 5], union = false)
          c = cylinder(radius = 3, height = 10, position = [24, 15, 5], union = false)
          d = cylinder(radius = 2, height = 10, position = [32, 6, 5], union = false)
          plate = cut([a, b, c, d])
        }
        """
        let (contents, sources, _) = try await sources(text, of: ["plate"])
        var copy = contents
        var drawing = copy.addDrawing(of: sources.map(\.feature), extents: SIMD3(40, 20, 10))
        // The view from above put hard against Front: rows of lengths go
        // to whichever side of a view has the room, so views laid out a
        // gap apart seldom need moving, and these do.
        // Put there by hand, as a view dragged is.
        drawing.keepLayout()
        let above = try #require(drawing.view(showing: .front)), index = try #require(drawing.views.firstIndex { $0.projection == .top })
        let apart = (drawing.size(of: .front, extents: SIMD3(40, 20, 10)).y + drawing.size(of: .top, extents: SIMD3(40, 20, 10)).y) / 2
        drawing.views[index].position.y = above.position.y - apart * drawing.scale - 2
        let geometry = DrawingGeometry.build(drawing, sources: sources)
        let before = drawing.views.map(\.position)
        drawing.dimensionAutomatically(in: geometry)
        // Their dimensions want more room than that between them, and it
        // is made.
        #expect(drawing.views.map(\.position) != before)
        let sheet = drawing.rendered(geometry)
        for dimension in drawing.dimensions {
            let box = try #require(sheet.dimensions[dimension.id])
            for view in drawing.views where view.id != dimension.view {
                let other = try #require(sheet.extents[view.id])
                let apart = box.low.x >= other.high.x || box.high.x <= other.low.x
                    || box.low.y >= other.high.y || box.high.y <= other.low.y
                #expect(apart, "\(dimension.name) lies on \(view.name)")
            }
            // And nothing was pushed off the sheet.
            #expect(box.low.x > DrawingSheet.margin && box.high.x < drawing.sheet.extent.x - DrawingSheet.margin)
            #expect(box.low.y > DrawingSheet.margin && box.high.y < drawing.sheet.extent.y - DrawingSheet.margin)
        }
        // The views about Front are still in line with it.
        let front = try #require(drawing.view(showing: .front)), top = try #require(drawing.view(showing: .top))
        #expect(abs(front.position.x - top.position.x) < 1e-9)
    }

    @Test func limitsThatDifferAreStackedAndAGeneralToleranceIsInTheTitleBlock() async throws {
        var (drawing, geometry, _) = try await dimensioned(Self.toleranced, of: "plate")
        let height = try #require(drawing.dimensions.firstIndex { $0.name == "height" })
        drawing.fields["tolerance"] = "±0.1"
        let sheet = drawing.rendered(geometry)
        let over = try #require(sheet.labels.first { $0.text == "+0.2" })
        let under = try #require(sheet.labels.first { $0.text == "−0.05" })
        let size = try #require(sheet.labels.first { $0.text == "10" && $0.view == drawing.dimensions[height].id })
        // Small, and one over the other beside the size.
        #expect(over.height < size.height && under.height == over.height)
        #expect(simd_distance(over.position, under.position) > over.height)
        #expect(sheet.labels.contains { $0.text == "TOLERANCE UNLESS STATED" })
        #expect(sheet.labels.contains { $0.text == "±0.1" })

        var contents = try DocumentContents(script: fixture)
        drawing.sources = [try #require(contents.features.first { $0.name == "plate" }).id]
        contents.drawings = [drawing]
        #expect(contents.script.contains("tolerance = \"±0.1\""))
        let read = try DocumentContents(script: contents.script)
        #expect(read.drawings.first?.fields["tolerance"] == "±0.1")
    }

    // MARK: What a dimension holds on to

    @Test func dimensionsFollowFeaturesRenamedAsTheyAreMergedIn() async throws {
        let (plain, sources, _) = try await sources(fixture, of: ["plate"])
        let plate = sources[0].feature
        var incoming = plain
        var drawing = incoming.addDrawing(of: [plate], extents: SIMD3(40, 20, 10))
        let geometry = DrawingGeometry.build(drawing, sources: sources)
        drawing.dimensionAutomatically(in: geometry)
        let top = try #require(drawing.view(showing: .top))
        // And two by number on the body, which is by the feature's id.
        drawing.dimensions.append(Drawing.Dimension(
            name: "numbered", kind: .horizontal, view: top.id, anchors: [.numbered(feature: plate, edge: 1)]
        ))
        drawing.dimensions.append(Drawing.Dimension(
            name: "round", kind: .diameter, view: top.id, anchors: [.numberedOutline(feature: plate, face: 1, part: 1)]
        ))
        let named = drawing.dimensions.flatMap(\.anchors).contains { anchor in
            switch anchor {
            case .edge, .outline: true
            default: false
            }
        }
        #expect(named)
        incoming.drawings = [drawing]
        let before = said(by: drawing, in: geometry)

        // Into a document that has the same features already: every name
        // and every id of what comes in is taken, and changes.
        var contents = plain
        contents.merge(incoming)
        let merged = try #require(contents.drawings.last)
        let now = try #require(contents.features.last { $0.name.hasPrefix("plate") })
        #expect(now.name != "plate" && now.id != plate)
        #expect(merged.sources == [now.id])
        for anchor in merged.dimensions.flatMap(\.anchors) {
            switch anchor {
            case let .edge(reference):
                for name in reference.a.names + reference.b.names {
                    let feature = String(name.prefix { $0 != "." })
                    #expect(contents.features.suffix(4).contains { $0.name == feature }, "\(name) is not of what came in")
                }
            case let .outline(face, _):
                for name in face.names {
                    let feature = String(name.prefix { $0 != "." })
                    #expect(contents.features.suffix(4).contains { $0.name == feature }, "\(name) is not of what came in")
                }
            case let .vertex(corner):
                for name in corner.faces.flatMap(\.names) {
                    let feature = String(name.prefix { $0 != "." })
                    #expect(contents.features.suffix(4).contains { $0.name == feature }, "\(name) is not of what came in")
                }
            case let .numbered(feature, _, _), let .numberedOutline(feature, _, _, _):
                #expect(feature == now.id)
            case .side, .point, .origin, .bend:
                break
            }
        }

        // And built again, each says what it said.
        let evaluator = Evaluator()
        _ = await evaluator.evaluate(contents)
        let again = await evaluator.drawingSources(merged.sources, in: contents)
        let after = said(by: merged, in: DrawingGeometry.build(merged, sources: again))
        #expect(after == before)
        #expect(after.values.map(\.count).reduce(0, +) >= drawing.dimensions.count - 2)
    }

    /// The plate with its hole at `x`, and no names for its faces, as an
    /// import is.
    private func unnamed(holeAt x: Double) async throws -> (DocumentContents, [DrawingSource]) {
        let text = fixture.replacingOccurrences(
            of: "height = 10, position = [20, 10, 5], union", with: "height = 10, position = [\(Int(x)), 10, 5], union"
        )
        var (contents, sources, _) = try await sources(text, of: ["plate"])
        sources[0].topology.faces = sources[0].topology.faces.map { _ in SolidTopology.Face(names: []) }
        return (contents, sources)
    }

    @Test func anEdgeByNumberIsFoundWhereItWasWhateverItsNumberIs() async throws {
        var (contents, sources) = try await unnamed(holeAt: 20)
        var drawing = contents.addDrawing(of: sources.map(\.feature), extents: SIMD3(40, 20, 10))
        let geometry = DrawingGeometry.build(drawing, sources: sources)
        drawing.dimensionAutomatically(in: geometry)
        let before = said(by: drawing, in: geometry)
        // As after the body is brought in afresh and numbers its edges
        // anew: no number is what it was, and every place is.
        var renumbered = drawing
        for index in renumbered.dimensions.indices {
            renumbered.dimensions[index].anchors = renumbered.dimensions[index].anchors.map { anchor in
                switch anchor {
                case let .numbered(feature, edge, at): .numbered(feature: feature, edge: edge + 1000, at: at)
                case let .numberedOutline(feature, face, part, at):
                    .numberedOutline(feature: feature, face: face + 1000, part: part, at: at)
                default: anchor
                }
            }
        }
        #expect(renumbered != drawing)
        #expect(said(by: renumbered, in: geometry) == before)
    }

    @Test func anEdgeByNumberThatIsNoLongerInItsPlaceIsLost() async throws {
        var (contents, sources) = try await unnamed(holeAt: 20)
        var drawing = contents.addDrawing(of: sources.map(\.feature), extents: SIMD3(40, 20, 10))
        let geometry = DrawingGeometry.build(drawing, sources: sources)
        drawing.dimensionAutomatically(in: geometry)
        drawing.isAutomatic = false
        let top = try #require(drawing.view(showing: .top))
        let hole = try #require(drawing.dimensions.first { dimension in
            dimension.view == top.id && geometry.measure(dimension, on: top).map { Drawing.text(of: dimension, measuring: $0) } == "⌀6"
        })
        guard case .numbered = hole.anchors[0] else {
            Issue.record("The hole is not held by number.")
            return
        }

        // The hole moved along: the edge with its number is elsewhere, and
        // nothing of the body's is where it was.
        let (_, moved) = try await unnamed(holeAt: 12)
        var movedSources = moved
        movedSources[0].feature = sources[0].feature
        let after = DrawingGeometry.build(drawing, sources: movedSources)
        #expect(after.measure(hole, on: top) == nil)
        // Not all of them: the sides are where they were.
        let lost = drawing.dimensions.filter { dimension in
            drawing.view(dimension.view).flatMap { after.measure(dimension, on: $0) } == nil
        }
        #expect(lost.count < drawing.dimensions.count)

        // One with no place to check goes by its number, as before.
        var bare = hole
        if case let .numbered(feature, edge, _) = hole.anchors[0] { bare.anchors = [.numbered(feature: feature, edge: edge)] }
        #expect(after.measure(bare, on: top).map { Drawing.text(of: bare, measuring: $0) } == "⌀6")

        // And the sheet says so where the figures were, in the window's
        // drawing, the SVG and the PDF alike: all are made from this.
        let sheet = drawing.rendered(after)
        for dimension in lost {
            let mark = try #require(sheet.labels.first { $0.view == dimension.id })
            #expect(mark.text == Drawing.lostText)
            let view = try #require(drawing.view(dimension.view))
            let box = try #require(sheet.dimensions[dimension.id])
            #expect(box.contains(view.position + dimension.labelOffset))
            #expect(sheet.strokes.contains { $0.view == dimension.id && $0.weight == .hidden })
            #expect(!sheet.fills.contains { $0.view == dimension.id })
        }
        #expect(sheet.svg().components(separatedBy: ">\(Drawing.lostText)<").count - 1 == lost.count)
        #expect(sheet.pdf() != nil)
        // Before the hole moved there was no such mark.
        #expect(!drawing.rendered(geometry).labels.contains { $0.text == Drawing.lostText })
    }
    // MARK: Where things go by default

    @Test func figuresStandOffThePartAndInsideTheFrame() async throws {
        // A plate with a hole through its middle and a boss on it: seen
        // from above, two circles well inside the outline.
        let text = """
        Body = body() {
          block = box(length = 80, width = 60, height = 10, position = [40, 30, 5])
          boss = cylinder(radius = 12, height = 6, position = [40, 30, 13], union = false)
          both = union(boss)
          drill = cylinder(radius = 4, height = 16, position = [40, 30, 8], union = false)
          part = cut(drill)
        }
        """
        let (contents, sources, _) = try await sources(text, of: ["part"])
        var copy = contents
        var drawing = copy.addDrawing(of: sources.map(\.feature), extents: SIMD3(80, 60, 16))
        let geometry = DrawingGeometry.build(drawing, sources: sources)
        drawing.dimensionAutomatically(in: geometry)
        let round = drawing.dimensions.filter { [.diameter, .radius, .hole].contains($0.kind) }
        #expect(!round.isEmpty)
        let sheet = drawing.rendered(geometry)
        for dimension in round {
            let view = try #require(drawing.view(dimension.view))
            let bounds = try #require(geometry.bounds(of: view.id))
            let scale = drawing.scale(of: view), at = dimension.labelOffset
            // Where its leader turns to its figures is outside the view,
            #expect(at.x < bounds.low.x * scale || at.x > bounds.high.x * scale
                || at.y < bounds.low.y * scale || at.y > bounds.high.y * scale)
            // and its figures are on no line of the part, and on the sheet.
            let figures = try #require(sheet.dimensions[dimension.id])
            let outline = try #require(sheet.extents[view.id])
            #expect(figures.high.x < outline.low.x || figures.low.x > outline.high.x
                || figures.high.y < outline.low.y || figures.low.y > outline.high.y)
            #expect(figures.low.x > DrawingSheet.margin && figures.low.y > DrawingSheet.margin)
            #expect(figures.high.x < drawing.sheet.extent.x - DrawingSheet.margin)
            #expect(figures.high.y < drawing.sheet.extent.y - DrawingSheet.margin)
        }
        // No two sets of figures on one another.
        let boxes = drawing.dimensions.compactMap { sheet.dimensions[$0.id] }
        for (index, a) in boxes.enumerated() {
            for b in boxes.dropFirst(index + 1) {
                #expect(a.high.x <= b.low.x || b.high.x <= a.low.x || a.high.y <= b.low.y || b.high.y <= a.low.y)
            }
        }
    }

    @Test(arguments: [LengthUnit.inch, .millimeter]) func theRadiiOfOneCornerAreNotSaidOnOneAnother(units: LengthUnit) async throws {
        // A plate bent up at one end and down at the other, seen along its
        // bends: each corner is two arcs about one center, which their
        // leaders come to from the same few ways. The lengths beside the
        // lower corner and the width of its radii leave the second of them
        // no place clear at first.
        let text = """
        Body = body() {
          Outline = sketch(on = XY) {
            rect = rectangle(center = [0, 0], width = 60, height = 30)
          }
          Base = sheet(Outline, thickness = 2)
          Up = bend(edge = edge(Base.end, Base.rect_side1), angle = 90deg, radius = 2, length = 20)
          Down = bend(edge = edge(Base.end, Base.rect_side3), angle = -90deg, radius = 1.25, length = 15)
        }
        Sheet = drawing(of = [Body], size = A4, scale = "1:1", units = \(units.symbol)) {
          front = view(front)
        }
        """
        let contents = try DocumentContents(script: text)
        let evaluator = Evaluator()
        #expect(await evaluator.evaluate(contents).failures == 0)
        let made = try #require(contents.drawings.first)
        let geometry = DrawingGeometry.build(made, sources: await evaluator.drawingSources(contents.bodies(drawnBy: made), in: contents))
        let drawing = made.resolved(in: geometry)
        let sheet = drawing.rendered(geometry)
        let radii = drawing.dimensions.filter { $0.kind == .radius }
        #expect(radii.count == 4)
        let boxes = try drawing.dimensions.map { try #require(sheet.dimensions[$0.id]) }
        for (index, a) in boxes.enumerated() {
            #expect(a.low.x > DrawingSheet.margin && a.high.x < drawing.sheet.extent.x - DrawingSheet.margin)
            for b in boxes.dropFirst(index + 1) {
                #expect(a.high.x <= b.low.x || b.high.x <= a.low.x || a.high.y <= b.low.y || b.high.y <= a.low.y)
            }
        }
    }

    @Test func thePictureGoesInTheCornerTheViewsLeave() throws {
        let extents = SIMD3(100.0, 100, 75)
        func made(_ sheet: DrawingSheet, _ projections: [DrawingProjection]) throws -> (Drawing, front: Drawing.View, picture: Drawing.View) {
            var contents = DocumentContents()
            let drawing = contents.addDrawing(of: [], projections: projections, sheet: sheet, extents: extents)
            return (drawing, try #require(drawing.view(showing: .front)), try #require(drawing.view(showing: .isometric)))
        }
        func room(_ drawing: Drawing, _ view: Drawing.View) -> SheetDrawing.Extent { drawing.room(of: view, extents: extents) }

        // First angle, as an ISO sheet is read: Top is below Front and
        // Right on its left, and the corner they leave is below and left.
        let (first, front, picture) = try made(DrawingSheet(), [.front, .top, .right, .isometric])
        #expect(first.angle == .first)
        #expect(picture.position.x < front.position.x && picture.position.y < front.position.y)
        let top = try #require(first.view(showing: .top)), right = try #require(first.view(showing: .right))
        // Clear of the view beside it and of the one above it, by a gap.
        #expect(abs(room(first, top).low.x - room(first, picture).high.x - Drawing.gap) < 1e-9)
        #expect(abs(room(first, right).low.y - room(first, picture).high.y - Drawing.gap) < 1e-9)
        // And all of it inside the frame, at one to one: the sheet is used.
        #expect(first.scale == 1)
        for view in first.views {
            #expect(room(first, view).low.x > DrawingSheet.margin && room(first, view).low.y > DrawingSheet.margin)
            #expect(room(first, view).high.x < 420 - DrawingSheet.margin && room(first, view).high.y < 297 - DrawingSheet.margin)
        }

        // Third angle, as an ANSI sheet is: above and to the right.
        var ansi = DrawingSheet()
        ansi.size = .B
        let (third, thirdFront, thirdPicture) = try made(ansi, [.front, .top, .right, .isometric])
        #expect(third.angle == .third)
        #expect(thirdPicture.position.x > thirdFront.position.x && thirdPicture.position.y > thirdFront.position.y)

        // With the view from the left in place of the one from the right,
        // which first angle puts on Front's right: below and to the right.
        let (_, otherFront, otherPicture) = try made(DrawingSheet(), [.front, .top, .left, .isometric])
        #expect(otherPicture.position.x > otherFront.position.x && otherPicture.position.y < otherFront.position.y)
    }

    @Test func aViewIsDrawnAsItsParentWhereItDoesNotSay() throws {
        var contents = DocumentContents()
        var drawing = contents.addDrawing(of: [], extents: SIMD3(40, 20, 10))
        let front = try #require(drawing.views.firstIndex { $0.projection == .front })
        let top = try #require(drawing.views.firstIndex { $0.projection == .top })
        let picture = try #require(drawing.views.firstIndex { $0.isIsometric })
        #expect(drawing.parent(of: drawing.views[front]) == nil)
        #expect(drawing.parent(of: drawing.views[top])?.id == drawing.views[front].id)
        // Front says nothing, and all of them are drawn as the sheet says.
        #expect(drawing.views.allSatisfy { drawing.scale(of: $0) == drawing.scale })
        // Front given a scale of its own, the views projected from it follow.
        drawing.views[front].scale = 2
        #expect(drawing.views.allSatisfy { drawing.scale(of: $0) == 2 })
        // One that says its own keeps it,
        drawing.views[picture].scale = 0.5
        #expect(drawing.scale(of: drawing.views[picture]) == 0.5 && drawing.scale(of: drawing.views[top]) == 2)
        // and a section follows the view it was cut on.
        let cut = drawing.addSection(of: drawing.views[top].id, axis: .x, position: 20, isFlipped: false, at: SIMD2(300, 80))
        drawing.views[top].scale = 5
        #expect(drawing.scale(of: try #require(cut)) == 5)
        // Hidden lines the same way: the picture says its own, the rest follow Front.
        #expect(drawing.showsHidden(in: drawing.views[top]) && !drawing.showsHidden(in: drawing.views[picture]))
        drawing.views[front].showsHidden = false
        #expect(!drawing.showsHidden(in: drawing.views[top]))
        drawing.views[top].showsHidden = true
        #expect(drawing.showsHidden(in: drawing.views[top]))
    }

    @Test func aPictureCanBeADimetricOrATrimetric() throws {
        func lengths(_ frame: DrawingFrame) -> SIMD3<Double> {
            func seen(_ axis: SIMD3<Double>) -> Double {
                let flat = frame.project(axis, from: .zero)
                return (flat.x * flat.x + flat.y * flat.y).squareRoot()
            }
            return SIMD3(seen(SIMD3(1, 0, 0)), seen(SIMD3(0, 1, 0)), seen(SIMD3(0, 0, 1)))
        }
        // An isometric shortens all three alike, and is the view there was.
        let isometric = lengths(Drawing.Pictorial.isometric.frame)
        #expect(abs(isometric.x - isometric.y) < 1e-9 && abs(isometric.y - isometric.z) < 1e-9)
        #expect(simd_distance(Drawing.Pictorial.isometric.frame.toward, DrawingProjection.isometric.frame.toward) < 1e-9)
        // A dimetric shows across and up alike, and what runs back half as long.
        let dimetric = lengths(Drawing.Pictorial.dimetric.frame)
        #expect(abs(dimetric.x - dimetric.z) < 1e-9 && abs(dimetric.y - dimetric.x / 2) < 1e-9)
        // A trimetric shows all three differently.
        let trimetric = lengths(Drawing.Pictorial.trimetric.frame)
        #expect(abs(trimetric.x - trimetric.y) > 0.05 && abs(trimetric.y - trimetric.z) > 0.05 && abs(trimetric.x - trimetric.z) > 0.05)

        // It is the view's own, kept in the drawing's text, which then
        // needs a Dimensional that knows it.
        var contents = try DocumentContents(script: fixture)
        let plate = try #require(contents.features.first { $0.name == "plate" })
        var drawing = contents.addDrawing(of: [plate.id], extents: SIMD3(40, 20, 10))
        let picture = try #require(drawing.views.firstIndex { $0.isIsometric })
        // A new drawing's is a dimetric, and is named so. Said to be
        // nothing, it is the isometric every picture once was, which an
        // older Dimensional reads.
        #expect(drawing.views[picture].pictorial == .dimetric && drawing.views[picture].name == "dimetric")
        #expect(Drawing.standardPicture == .dimetric && drawing.title(of: .isometric) == "Dimetric")
        drawing.views[picture].pictorial = nil
        #expect(drawing.title(of: .isometric) == "Isometric")
        let wide = drawing.room(of: drawing.views[picture], extents: SIMD3(40, 20, 10))
        drawing.views[picture].pictorial = .dimetric
        // Narrower than the isometric of the same plate: its depth is half.
        let narrow = drawing.room(of: drawing.views[picture], extents: SIMD3(40, 20, 10))
        #expect(narrow.size.x != wide.size.x)
        #expect(simd_distance(drawing.frame(of: drawing.views[picture]).toward, Drawing.Pictorial.dimetric.frame.toward) < 1e-9)
        contents.drawings = [drawing]
        let text = contents.script
        #expect(text.contains("dimetric = view(dimetric)"))
        let read = try DocumentContents(script: text)
        #expect(read.script == text)
        #expect(read.drawings.first?.views.first { $0.isIsometric }?.pictorial == .dimetric)
        // Its lines are worked out again when the picture changes.
        var other = drawing
        other.views[picture].pictorial = nil
        #expect(DrawingGeometry.keys(of: drawing, sources: [])[drawing.views[picture].id]
            != DrawingGeometry.keys(of: other, sources: [])[drawing.views[picture].id])
    }
    @Test func aNewSheetIsLaidOutByWhatThePictureCovers() async throws {
        // A post on a plate: seen cornerwise it covers a good deal less
        // than the box round it does.
        let text = """
        Body = body() {
          base = box(length = 100, width = 100, height = 20, position = [50, 50, 10])
          post = cylinder(radius = 10, height = 76, position = [50, 50, 58], union = false)
          part = union(post)
        }
        """
        let (contents, sources, _) = try await sources(text, of: ["part"])
        let extents = SIMD3(100.0, 100, 96)
        var measured = PictureExtent()
        for source in sources { measured.add(PictureExtent(of: source.mesh)) }
        let covered = try #require(measured.outline)
        let box = Drawing.size(of: .isometric, extents: extents)
        #expect(abs(covered.size.x - box.x) < 0.5)
        #expect(covered.size.y < box.y - 15)
        // And lower on the sheet than the box's middle, which is the view's place.
        #expect(covered.middle.y < -5)
        #expect(PictureExtent().outline == nil)

        // By the box an A3 sheet takes it at half size; by what it covers, whole.
        #expect(Drawing.fittingScale(extents: extents, on: DrawingSheet()) == 0.5)
        #expect(Drawing.fittingScale(extents: extents, on: DrawingSheet(), picture: covered) == 1)
        var copy = contents
        let drawing = copy.addDrawing(of: sources.map(\.feature), extents: extents, picture: covered)
        #expect(drawing.scale == 1)
        let geometry = DrawingGeometry.build(drawing, sources: sources)
        // What was measured from the meshes is what the picture's lines cover.
        let drawn = try #require(geometry.picture(of: drawing))
        #expect(simd_distance(drawn.low, covered.low) < 0.5 && simd_distance(drawn.high, covered.high) < 0.5)

        let sheet = drawing.rendered(geometry)
        let front = try #require(drawing.view(showing: .front)), top = try #require(drawing.view(showing: .top))
        let right = try #require(drawing.view(showing: .right)), picture = try #require(drawing.view(showing: .isometric))
        let rooms = try (front: #require(sheet.extents[front.id]), top: #require(sheet.extents[top.id]),
                         right: #require(sheet.extents[right.id]), picture: #require(sheet.extents[picture.id]))
        // The picture is in the corner the views leave, a gap from each,
        #expect(abs(rooms.top.low.x - rooms.picture.high.x - Drawing.gap) < 1)
        #expect(abs(rooms.right.low.y - rooms.picture.high.y - Drawing.gap) < 1)
        // every view is inside the frame,
        for room in [rooms.front, rooms.top, rooms.right, rooms.picture] {
            #expect(room.low.x > DrawingSheet.margin && room.low.y > DrawingSheet.margin)
            #expect(room.high.x < 420 - DrawingSheet.margin && room.high.y < 297 - DrawingSheet.margin)
        }
        // and the view over the title block's side of the sheet is left
        // of it, with the room under it down to the frame for its lengths.
        #expect(rooms.top.high.x < 420 - DrawingSheet.margin - Drawing.titleBlockWidth)

        // Put back after a change of scale, it is by what its lines cover.
        var again = drawing
        again.rearrange(extents: geometry.extents, picture: geometry.picture(of: again))
        #expect(simd_distance(try #require(again.view(showing: .isometric)).position, picture.position) < 1)
    }

    @Test func rowsOfLengthsTakeTheOtherSideWhereOneIsFull() async throws {
        // A stepped block: four lengths along it, one out from another.
        let text = """
        Body = body() {
          a = box(length = 80, width = 30, height = 10, position = [40, 15, 5])
          b = box(length = 60, width = 30, height = 10, position = [30, 15, 15], union = false)
          c = box(length = 40, width = 30, height = 10, position = [20, 15, 25], union = false)
          d = box(length = 20, width = 30, height = 10, position = [10, 15, 35], union = false)
          part = union([b, c, d])
        }
        """
        let (contents, sources, _) = try await sources(text, of: ["part"])
        var copy = contents
        var drawing = copy.addDrawing(of: sources.map(\.feature), projections: [.front, .top], extents: SIMD3(80, 30, 40))
        drawing.isAutomatic = false
        drawing.scale = 1
        // Front near the top of the sheet, and the view from above not
        // far under it: neither side of Front has the room for four rows,
        // and the two between them have.
        let front = try #require(drawing.views.firstIndex { $0.projection == .front })
        let top = try #require(drawing.views.firstIndex { $0.projection == .top })
        drawing.views[front].position = SIMD2(150, 297 - DrawingSheet.margin - 20 - 22)
        drawing.views[top].position = drawing.views[front].position - SIMD2(0, 20 + 28 + 15)
        let geometry = DrawingGeometry.build(drawing, sources: sources)
        drawing.dimensionAutomatically(in: geometry, makingRoom: false)
        let id = drawing.views[front].id
        let along = drawing.dimensions.filter { $0.view == id && $0.kind == .horizontal }
        #expect(along.count >= 4)
        // Some over it and some under: none past the frame, none on the
        // view from above.
        #expect(along.contains { $0.labelOffset.y > 0 } && along.contains { $0.labelOffset.y < 0 })
        let sheet = drawing.rendered(geometry)
        let other = try #require(sheet.extents[drawing.views[top].id])
        for dimension in along {
            let figures = try #require(sheet.dimensions[dimension.id])
            #expect(figures.high.y < 297 - DrawingSheet.margin)
            #expect(figures.low.y > other.high.y || figures.high.y < other.low.y)
        }
    }

    @Test func leadersToCirclesDoNotCross() async throws {
        // Three sizes of circle about one middle, and holes round them.
        let text = """
        Body = body() {
          block = box(length = 100, width = 100, height = 10, position = [50, 50, 5])
          boss = cylinder(radius = 30, height = 6, position = [50, 50, 13], union = false)
          post = cylinder(radius = 18, height = 20, position = [50, 50, 26], union = false)
          both = union([boss, post])
          bore = cylinder(radius = 8, height = 36, position = [50, 50, 18], union = false)
          a = cylinder(radius = 2, height = 10, position = [12, 12, 5], union = false)
          b = cylinder(radius = 2, height = 10, position = [88, 12, 5], union = false)
          c = cylinder(radius = 2, height = 10, position = [12, 88, 5], union = false)
          d = cylinder(radius = 2, height = 10, position = [88, 88, 5], union = false)
          part = cut([bore, a, b, c, d])
        }
        """
        let (contents, sources, _) = try await sources(text, of: ["part"])
        var copy = contents
        var drawing = copy.addDrawing(of: sources.map(\.feature), extents: SIMD3(100, 100, 36))
        let geometry = DrawingGeometry.build(drawing, sources: sources)
        drawing.dimensionAutomatically(in: geometry)
        let top = try #require(drawing.view(showing: .top))
        let scale = drawing.scale(of: top)
        // Each leader, from its figures to the rim of its circle.
        var leaders = [(SIMD2<Double>, SIMD2<Double>)]()
        for dimension in drawing.dimensions where dimension.view == top.id {
            guard case let .radial(center, radius, _, _, _, _)? = geometry.measure(dimension, on: top) else { continue }
            let from = dimension.labelOffset, middle = center * scale
            leaders.append((from, middle + simd_normalize(from - middle) * radius * scale))
        }
        #expect(leaders.count >= 3)
        func side(_ p: SIMD2<Double>, _ q: SIMD2<Double>, _ r: SIMD2<Double>) -> Double {
            (q.x - p.x) * (r.y - p.y) - (q.y - p.y) * (r.x - p.x)
        }
        for (index, a) in leaders.enumerated() {
            for b in leaders.dropFirst(index + 1) {
                let cross = side(a.0, a.1, b.0) * side(a.0, a.1, b.1) < 0 && side(b.0, b.1, a.0) * side(b.0, b.1, a.1) < 0
                #expect(!cross)
            }
        }
    }
}

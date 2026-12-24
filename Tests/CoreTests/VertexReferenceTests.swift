// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd
import Testing
@testable import DimensionalCore

/// A corner said by the faces that meet at it, and what a drawing measures
/// to by one.
@Suite struct VertexReferenceTests {
    /// A wedge of a ball: two flat sides that meet the round one at its two
    /// poles, and a floor cut in two pieces that carry one name.
    private var wedge: SolidTopology {
        SolidTopology(
            faces: [
                .init(names: ["ball.side"], id: 1),
                .init(names: ["cut.a"], id: 2),
                .init(names: ["cut.b"], id: 3),
                .init(names: ["floor.end"], id: 4, at: SIMD3(-1, 0, 0)),
                .init(names: ["floor.end"], id: 5, at: SIMD3(1, 0, 0)),
                .init(names: ["slot.e0"], id: 6),
            ],
            edges: [],
            vertices: [
                .init(at: SIMD3(0, 0, 10), faces: [1, 2, 3]),
                .init(at: SIMD3(0, 0, -10), faces: [1, 2, 3]),
                .init(at: SIMD3(-5, 0, 0), faces: [2, 4, 6]),
                .init(at: SIMD3(5, 0, 0), faces: [2, 5, 6]),
                .init(at: SIMD3(0, 3, 0), faces: [1, 2]),
            ]
        )
    }

    @Test func aCornerIsWhereItsFacesMeet() {
        let poles = VertexReference(faces: ["ball.side", "cut.a", "cut.b"])
        // The same three faces meet twice, and where it was says which.
        #expect(wedge.resolve(poles) == .many([1, 2]))
        #expect(wedge.resolve(VertexReference(faces: poles.faces, near: SIMD3(0, 0, -9))) == .one(2))
        // A name on two pieces of a face is at a corner of each.
        #expect(wedge.resolve(VertexReference(faces: ["cut.a", "floor.end", "slot.e0"])) == .many([3, 4]))
        let piece = FaceReference(names: ["floor.end"], disambiguator: .init(near: SIMD3(1, 0, 0)))
        #expect(wedge.resolve(VertexReference(faces: ["cut.a", piece, "slot.e0"])) == .one(4))
        // Faces that are there and meet nowhere, a face that is gone, and
        // two faces, which are an edge and no corner.
        #expect(wedge.resolve(VertexReference(faces: ["ball.side", "cut.b", "slot.e0"])) == .lost)
        #expect(wedge.resolve(VertexReference(faces: ["ball.side", "cut.a", "gone.e1"])) == .lost)
        #expect(wedge.resolve(VertexReference(faces: ["ball.side", "cut.a"])) == .lost)
    }

    @Test func aCornerIsSaidSoThatItIsFoundAgain() {
        for number in 1...4 {
            let reference = wedge.reference(toVertex: number)
            #expect(reference.map(wedge.resolve) == .one(number))
        }
        // Only where it has to does it say where the corner was.
        #expect(wedge.reference(toVertex: 1)?.near == SIMD3(0, 0, 10))
        #expect(wedge.reference(toVertex: 3)?.near == nil)
        // Two faces meet there: nothing says which point of their edge it is.
        #expect(wedge.reference(toVertex: 5) == nil)
        #expect(wedge.vertex(at: SIMD3(5, 0.0005, 0), within: 1e-3) == 4)
        #expect(wedge.vertex(at: SIMD3(5, 1, 0), within: 1e-3) == nil)
    }

    @Test func aSolidSaysItsCorners() async throws {
        let contents = try DocumentContents(script: "block = box(length = 40, width = 20, height = 10, position = [20, 10, 5])")
        let evaluator = Evaluator()
        _ = await evaluator.evaluate(contents)
        let source = try #require(await evaluator.drawingSources([contents.features[0].id], in: contents).first)
        let solid = try #require(await evaluator.solid(of: contents.features[0].id))
        // Drawn or not, the same eight, three faces at each.
        for topology in [source.topology, try Kernel.topology(solid)] {
            #expect(topology.vertices.count == 8)
            #expect(topology.vertices.allSatisfy { Set($0.faces).count == 3 })
            for number in 1...8 {
                let reference = try #require(topology.reference(toVertex: number))
                #expect(reference.faces.count == 3 && reference.near == nil)
                #expect(topology.resolve(reference) == .one(number))
            }
        }
    }

    /// The drawing's sources and geometry for `text`, of `block`.
    private func drawn(_ text: String, _ drawing: Drawing? = nil) async throws -> (DocumentContents, Drawing, DrawingGeometry) {
        var contents = try DocumentContents(script: text)
        let evaluator = Evaluator()
        _ = await evaluator.evaluate(contents)
        let body = try #require(contents.features.last)
        let sources = await evaluator.drawingSources([body.id], in: contents)
        #expect(sources.count == 1)
        var made = drawing ?? contents.addDrawing(of: [body.id], projections: [.front, .top], extents: SIMD3(40, 20, 10))
        made.sources = [body.id]
        made.isAutomatic = false
        return (contents, made, DrawingGeometry.build(made, sources: sources))
    }

    private func length(_ dimension: Drawing.Dimension, of drawing: Drawing, in geometry: DrawingGeometry) -> Double? {
        guard let view = drawing.view(dimension.view),
              case let .aligned(from, to) = geometry.measure(dimension, on: view) else { return nil }
        return simd_distance(from, to)
    }

    @Test func aDimensionBetweenCornersFollowsTheModel() async throws {
        let box = "block = box(length = 40, width = 20, height = 10, position = [20, 10, 5])"
        var (contents, drawing, geometry) = try await drawn(box)
        let top = try #require(drawing.view(showing: .top))
        // The two ends of the long edge at the top, picked where they are
        // on the view.
        let topology = try #require(geometry.topologies.first)
        let corners = topology.vertices.filter { $0.at.z > 9 }.sorted { ($0.at.y, $0.at.x) < ($1.at.y, $1.at.x) }
        #expect(corners.count == 4)
        let flat = corners.prefix(2).map { geometry.frame(of: top).project($0.at, from: geometry.origin) }
        let anchors = try flat.map { try #require(geometry.vertexAnchor(at: SIMD2($0.x, $0.y), on: top)) }
        guard case let .vertex(first) = anchors[0], case let .vertex(second) = anchors[1] else {
            Issue.record("a corner is anchored as a corner")
            return
        }
        #expect(first.faces.count == 3 && second.faces.count == 3 && first != second)
        // Nothing is a corner in the middle of the face.
        #expect(geometry.vertexAnchor(at: SIMD2((flat[0].x + flat[1].x) / 2, flat[0].y + 3), on: top) == nil)

        let byCorner = Drawing.Dimension(name: "long", kind: .distance, view: top.id, anchors: anchors)
        let byPlace = Drawing.Dimension(
            name: "fixed", kind: .distance, view: top.id, anchors: corners.prefix(2).map { .point($0.at) }
        )
        #expect(abs(try #require(length(byCorner, of: drawing, in: geometry)) - 40) < 1e-6)
        #expect(abs(try #require(length(byPlace, of: drawing, in: geometry)) - 40) < 1e-6)

        // Written as the faces, and read back the same.
        drawing.dimensions = [byCorner, byPlace]
        contents.drawings = [drawing]
        let text = contents.script
        let said = "between = [vertex(" + first.faces.map(\.name).joined(separator: ", ") + "), vertex("
            + second.faces.map(\.name).joined(separator: ", ") + ")]"
        #expect(text.contains(said), "\(text)")
        let read = try DocumentContents(script: text)
        #expect(read.drawings.first?.dimensions.map(\.anchors) == drawing.dimensions.map(\.anchors))
        #expect(read.script == text)
        // The block's name is kept while a corner is said by its faces.
        #expect(read.referredNames.contains("block"))

        // The block made longer: the corners are where its faces now meet,
        // and the places are where they were.
        let longer = try await drawn(box.replacingOccurrences(of: "length = 40", with: "length = 65"), drawing)
        #expect(abs(try #require(length(byCorner, of: drawing, in: longer.2)) - 65) < 1e-6)
        #expect(abs(try #require(length(byPlace, of: drawing, in: longer.2)) - 40) < 1e-6)

        // A corner cut off is gone, and the dimension says nothing rather
        // than measure to somewhere else.
        var cut = second
        let upright = cut.faces.filter { $0.name != "block.end" }
        #expect(upright.count == 2)
        let beveled = "Body = body() {\n" + box + "\nbevel = chamfer(length = 2, edges = [edge("
            + upright.map(\.name).joined(separator: ", ") + ")])\n}"
        let after = try await drawn(beveled, drawing)
        #expect(after.0.features.count == 2)
        #expect(length(byCorner, of: drawing, in: after.2) == nil)
        #expect(length(byPlace, of: drawing, in: after.2) != nil)
        cut.faces[0] = "block.gone"
        #expect(after.2.place(of: cut) == nil)
    }

    @Test func aPressNearACornerPicksItAndMeasuresToIt() async throws {
        var (_, drawing, geometry) = try await drawn("block = box(length = 40, width = 20, height = 10, position = [20, 10, 5])")
        let top = try #require(drawing.view(showing: .top))
        let low = try #require(geometry.views[top.id]?.low), high = try #require(geometry.views[top.id]?.high)
        #expect(abs(high.x - low.x - 40) < 1e-6 && abs(high.y - low.y - 20) < 1e-6)
        // A press a little off a corner picks the corner, at its place;
        // one along the edge, away from its ends, picks none.
        let left = try #require(geometry.corner(near: low + SIMD2(0.4, 0.3), on: top, within: 1))
        let right = try #require(geometry.corner(near: SIMD2(high.x, low.y) + SIMD2(-0.2, 0.5), on: top, within: 1))
        #expect(simd_distance(left.low, low) < 1e-6 && simd_distance(right.low, SIMD2(high.x, low.y)) < 1e-6)
        #expect(left.corner != nil && right.corner != nil && left.corner != right.corner)
        #expect(geometry.corner(near: SIMD2((low.x + high.x) / 2, low.y), on: top, within: 1) == nil)
        // Of the corners one behind another, the one seen: on top.
        let said = try #require(left.corner?.faces.map(\.name))
        #expect(said.contains("block.end") && !said.contains("block.start"))

        // Corner to corner, the figures below: across the sheet.
        let below = top.position + SIMD2((low.x + high.x) / 2, low.y - 8) * drawing.scale(of: top)
        let acrossMade = drawing.addDimension(of: [left, right], on: top.id, at: below, in: geometry)
        let across = try #require(acrossMade)
        #expect(across.kind == .horizontal)
        #expect(across.anchors == [.vertex(try #require(left.corner)), .vertex(try #require(right.corner))])
        guard case let .linear(axis, from, to) = geometry.measure(across, on: top) else {
            Issue.record("it measures along the sheet")
            return
        }
        #expect(axis == 0 && abs(to.at - from.at - 40) < 1e-6)

        // A corner and the edge across from it: how far the corner is
        // from the edge, whichever was picked first.
        let far = try #require(geometry.shape(near: SIMD2(high.x, (low.y + high.y) / 2), on: top.id, within: 0.5))
        for picked in [[left, far], [far, left]] {
            let reachMade = drawing.addDimension(of: picked, on: top.id, at: below, in: geometry)
            let reach = try #require(reachMade)
            #expect(reach.kind == .horizontal)
            guard case let .linear(_, from, to) = geometry.measure(reach, on: top) else {
                Issue.record("it measures along the sheet")
                continue
            }
            #expect(abs(to.at - from.at - 40) < 1e-6)
        }
        // A corner alone measures nothing.
        let alone = drawing.addDimension(of: [left], on: top.id, at: below, in: geometry)
        #expect(alone == nil)
    }

    @Test func aCornerNeedsThreeFacesInAScript() throws {
        let text = """
        block = box(length = 40, width = 20, height = 10, position = [20, 10, 5])
        Drawing = drawing(of = [block]) {
          front = view(front, at = [100, 100])
          d = dimension(distance, on = front, between = [vertex(block.end, block.u_min), [0, 0, 0]])
        }
        """
        #expect(throws: ScriptError.self) { try DocumentContents(script: text) }
    }
}

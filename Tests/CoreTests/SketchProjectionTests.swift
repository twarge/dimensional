// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd
import Testing
@testable import DimensionalCore

/// Edges and corners of the model taken into a sketch: put where the model
/// has them each time the history is built, so that what is drawn against
/// them follows it.
private func fixture(_ name: String) throws -> Data {
    let url = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures").appendingPathComponent(name)
    return try Data(contentsOf: url)
}

@Suite struct SketchProjectionTests {
    private func build(_ text: String) async throws -> (DocumentContents, Evaluation) {
        let contents = try DocumentContents(script: text)
        let saved = contents.script
        #expect(try DocumentContents(script: saved).script == saved)
        return (contents, await Evaluator().evaluate(contents))
    }

    private func state(_ name: String, in built: (DocumentContents, Evaluation)) throws -> Evaluation.State {
        let feature = try #require(built.0.features.first { $0.name == name })
        return try #require(built.1.states[feature.id])
    }

    private func close(_ a: SIMD2<Double>, _ b: SIMD2<Double>) -> Bool { simd_distance(a, b) < 1e-6 }

    /// A block `length` long, and on its top a square 4 across whose right
    /// side is held on the block's right edge, projected.
    private func block(length: Double) -> String {
        """
        Body = body() {
          block = box(length = \(length), width = 20, height = 10, position = [\(length / 2), 10, 5])
          top = sketch(on = block.end) {
            e0 = line(start = [var 20, var 0], end = [var 20, var 20], construction = true, projects = edge(block.end, block.u_max))
            e1 = line(start = [var 16, var 2], end = [var 20, var 2])
            e2 = line(start = [var 20, var 2], end = [var 20, var 6])
            e3 = line(start = [var 20, var 6], end = [var 16, var 6])
            e4 = line(start = [var 16, var 6], end = [var 16, var 2])
            coincident([e1.end, e2.start])
            coincident([e2.end, e3.start])
            coincident([e3.end, e4.start])
            coincident([e4.end, e1.start])
            horizontal(e1)
            horizontal(e3)
            vertical(e4)
            coincident([e2.start, e0])
            coincident([e2.end, e0])
            horizontalDistance([e1.start, e1.end], 4)
            verticalDistance([e4.end, e4.start], 4)
            verticalDistance([ORIGIN, e1.start], 2)
          }
          boss = extrude(top, length = 3)
        }
        """
    }

    @Test func aProjectedEdgeFollowsTheModel() async throws {
        let built = try await build(block(length: 20))
        let sketch = try #require(try state("top", in: built).sketch)
        #expect(try state("top", in: built).references["block.end × block.u_max"] == .found)
        #expect(try state("top", in: built).warning == nil)
        // Where the block has it already.
        let edge = sketch.geometry[0]
        #expect(Set([edge.start.x, edge.end.x]) == [20])
        #expect(close(sketch.geometry[2].start, SIMD2(20, 2)))
        #expect(built.0.script.contains("projects = edge(block.end, block.u_max)"))

        // A longer block takes its right edge, and the square held on it, along.
        let longer = try await build(block(length: 30))
        let moved = try #require(try state("top", in: longer).sketch)
        #expect(abs(moved.geometry[0].start.x - 30) < 1e-9 && abs(moved.geometry[0].end.x - 30) < 1e-9)
        // Still running the way it was drawn, whichever way the edge runs.
        #expect(abs(moved.geometry[0].start.y) < 1e-9 && abs(moved.geometry[0].end.y - 20) < 1e-9)
        #expect(close(moved.geometry[2].start, SIMD2(30, 2)))
        #expect(close(moved.geometry[4].start, SIMD2(26, 6)))
        // And the boss swept from it is built where the square now is.
        let boss = try #require(try state("boss", in: longer).info)
        #expect(abs(boss.volume - (30 * 20 * 10 + 48)) < 1e-6)
        #expect(abs(boss.max.x - 30) < 1e-6)
    }

    @Test func aProjectionIsHeldWhereTheModelPutsIt() throws {
        // The solver may not move it, though nothing in the sketch fixes it.
        guard case var .sketch(sketch) = try DocumentContents(script: block(length: 20)).features[1].kind else {
            Issue.record("the second feature is the sketch")
            return
        }
        let state = try sketch.solve(moving: [SketchMove(.curve(0), to: SIMD2(25, 10))])
        #expect(!state.hasConflicts)
        #expect(Set([sketch.geometry[0].start.x, sketch.geometry[0].end.x]) == [20])
        // A projection takes no freedom of its own: the square is held.
        #expect(state.degreesOfFreedom == 0)
    }

    @Test func theProjectToolIsToldWhereAnEdgeLies() async throws {
        // What the Project tool asks of the last build: where the edge
        // picked lies on the sketch, before the sketch has it.
        let contents = try DocumentContents(script: block(length: 30))
        let evaluator = Evaluator()
        let evaluation = await evaluator.evaluate(contents)
        let top = try #require(contents.features.first { $0.name == "top" })
        let plane = try #require(evaluation.states[top.id]?.plane ?? {
            if case let .sketch(sketch) = top.kind { return sketch.plane }
            return nil
        }())
        // Picked on what is drawn: the boss, which the block went into.
        let boss = try #require(contents.features.first { $0.name == "boss" })
        let topology = try #require(evaluation.states[boss.id]?.topology)
        let faces = topology.faces.indices.map { topology.reference(toFace: $0 + 1) }
        let end = try #require(faces.compactMap { $0 }.first { $0.title == "block.end" })
        let side = try #require(faces.compactMap { $0 }.first { $0.title == "block.v_max" })
        let piece = try #require(
            await evaluator.placing(.edge(EdgeReference(a: end, b: side, exact: true)), inSketch: top.id, on: plane, of: contents)
        )
        #expect(piece.kind == .line)
        #expect(Set([piece.start.y, piece.end.y]) == [20])
        #expect(Set([piece.start.x, piece.end.x]) == [0, 30])
        // The boss is built from the sketch, after it: its faces are not
        // there to be found.
        let bossFace = try #require(faces.compactMap { $0 }.first { $0.source == "boss" })
        #expect(await evaluator.placing(.edge(EdgeReference(a: bossFace, b: end, exact: true)), inSketch: top.id, on: plane, of: contents) == nil)
    }

    @Test func aCornerIsProjectedAsAPoint() async throws {
        let built = try await build("""
        block = box(length = 20, width = 20, height = 10, position = [10, 10, 5])
        top = sketch(on = block.end) {
          e0 = point(at = [var 0, var 0], construction = true, projects = vertex(block.end, block.u_max, block.v_max))
        }
        """)
        let sketch = try #require(try state("top", in: built).sketch)
        #expect(close(sketch.geometry[0].start, SIMD2(20, 20)))
        #expect(built.0.script.contains("projects = vertex(block.end, block.u_max, block.v_max)"))
    }

    @Test func aRoundEdgeIsACircleOrAnEllipse() throws {
        let level = Placement.identity
        let circle = Kernel.EdgeCurve.circle(
            center: SIMD3(1, 2, 5), axis: SIMD3(0, 0, -1), radius: 3, start: SIMD3(4, 2, 5), end: SIMD3(4, 2, 5)
        )
        let flat = try #require(SketchGeometry.projecting(circle, onto: level))
        #expect(flat.kind == .circle && close(flat.center, SIMD2(1, 2)) && flat.radius == 3)

        // A quarter about -Z runs clockwise as the sketch sees it: from its
        // end round to its start, counter-clockwise.
        let quarter = Kernel.EdgeCurve.circle(
            center: .zero, axis: SIMD3(0, 0, -1), radius: 1, start: SIMD3(1, 0, 0), end: SIMD3(0, -1, 0)
        )
        let arc = try #require(SketchGeometry.projecting(quarter, onto: level))
        #expect(arc.kind == .arc && close(arc.start, SIMD2(0, -1)) && close(arc.end, SIMD2(1, 0)))
        #expect(abs(arc.sweep - .pi / 2) < 1e-9)

        // Tilted 60° about X: half as tall, its long axis along X.
        let tilted = Kernel.EdgeCurve.circle(
            center: .zero, axis: SIMD3(0, sin(.pi / 3), cos(.pi / 3)), radius: 2,
            start: SIMD3(2, 0, 0), end: SIMD3(2, 0, 0)
        )
        let ellipse = try #require(SketchGeometry.projecting(tilted, onto: level))
        #expect(ellipse.kind == .ellipse && abs(ellipse.radius - 2) < 1e-9 && abs(ellipse.minorRadius - 1) < 1e-9)
        #expect(abs(sin(ellipse.startAngle)) < 1e-9)

        // A line seen end on is a point.
        let upright = Kernel.EdgeCurve.line(start: SIMD3(3, 4, 0), end: SIMD3(3, 4, 7))
        #expect(SketchGeometry.projecting(upright, onto: level)?.kind == .point)
    }

    @Test func aRimIsProjectedAsACircle() async throws {
        // The top rim of a post standing at (3, 4), on a sketch at its foot.
        var contents = try DocumentContents(script: "post = cylinder(radius = 5, height = 10, position = [3, 4, 5])")
        let evaluator = Evaluator()
        _ = await evaluator.evaluate(contents)
        let solid = try #require(await evaluator.solid(of: contents.features[0].id))
        let topology = try Kernel.topology(solid)
        let curves = try Kernel.edgeCurves(Array(1...topology.edges.count), of: solid)
        let rim = try #require(curves.indices.first { index in
            if case let .circle(center, _, _, _, _)? = curves[index] { abs(center.z - 10) < 1e-9 } else { false }
        })
        let reference = try #require(topology.edgeReference(rim + 1))
        var sketch = Feature.Sketch()
        sketch.add(projection: .edge(reference), at: .circle(center: .zero, radius: 1))
        _ = contents.add(.sketch(sketch), named: "foot")
        let built = await Evaluator().evaluate(contents)
        let projected = try #require(built.states[contents.features[1].id]?.sketch).geometry[0]
        #expect(projected.kind == .circle && close(projected.center, SIMD2(3, 4)) && abs(projected.radius - 5) < 1e-9)
        #expect(try DocumentContents(script: contents.script).script == contents.script)
    }

    @Test func aLostEdgeStaysWhereItWas() async throws {
        let built = try await build("""
        block = box(length = 20, width = 20, height = 10, position = [10, 10, 5])
        top = sketch(on = block.end) {
          e0 = line(start = [var 1, var 1], end = [var 5, var 1], construction = true, projects = edge(block.start, block.end))
        }
        """)
        let state = try state("top", in: built)
        #expect(state.error == nil)
        #expect(state.references["block.start × block.end"] == .lost)
        #expect(state.warning?.contains("not found") == true)
        let sketch = try #require(state.sketch)
        #expect(close(sketch.geometry[0].start, SIMD2(1, 1)))
    }

    @Test func aRenameIsFollowed() throws {
        var contents = try DocumentContents(script: block(length: 20))
        contents.features[1].renameFaces(["block": "slab"])
        #expect(contents.script.contains("projects = edge(slab.end, slab.u_max)"))
    }

    /// `Projections.FCStd` (see `Tests/Fixtures/projections.py`): a sketch
    /// on a block's top whose square is held on two of the block's edges,
    /// with a line to one of its corners, all three FreeCAD's external
    /// geometry.
    @Test func anImportKeepsWhatItsSketchesProject() async throws {
        let imported = try FCStdImport(data: try fixture("Projections.FCStd"))
        var contents = imported.contents
        let script = contents.script
        #expect(script.components(separatedBy: "projects = edge(").count - 1 == 2)
        #expect(script.components(separatedBy: "projects = vertex").count - 1 == 1)
        // Nothing is said to be held where it was any more.
        #expect(!imported.report.contains { entry in
            if case let .approximated(why) = entry.outcome { why.contains("no longer follow") } else { false }
        })
        // And it is held without a constraint of its own.
        #expect(!script.contains("fixed("))

        let top = try #require(contents.features.first { $0.name == "Top" })
        let boss = try #require(contents.features.first { $0.name == "Boss" })
        let built = await Evaluator().evaluate(contents)
        let topState = try #require(built.states[top.id])
        #expect(topState.warning == nil)
        // Its face, and the two edges and the corner it projects.
        #expect(topState.references.count == 4 && topState.references.values.allSatisfy { $0 == .found })
        let info = try #require(built.states[boss.id]?.infoInBody)
        #expect(abs(info.volume - 6048) < 1e-6 && abs(info.max.x - 30) < 1e-6)

        // The block made 40 long: the square goes with the block's right edge.
        let base = try #require(contents.features.firstIndex { $0.name == "Base" })
        guard case var .sketch(sketch) = contents.features[base].kind,
              let length = sketch.constraints.firstIndex(where: { $0.type == "DistanceX" && abs($0.value - 30) < 1e-9 })
        else {
            Issue.record("the base sketch is 30 long")
            return
        }
        sketch.setValue(40, constraint: length)
        try sketch.solve()
        contents.features[base].kind = .sketch(sketch)
        let longer = await Evaluator().evaluate(contents)
        let grown = try #require(longer.states[boss.id]?.infoInBody)
        #expect(abs(grown.volume - (8000 + 48)) < 1e-6)
        #expect(abs(grown.max.x - 40) < 1e-6 && abs(grown.min.x) < 1e-6)
        #expect(longer.states[top.id]?.warning == nil)
    }

    /// A projected edge FreeCAD has as defining (bit 0 of its flags) is of
    /// the outline: here it is the fourth side of a square whose other
    /// three are the sketch's own, and the pad of it is built. One that is
    /// not defining stays construction, and the square is left open.
    @Test(arguments: [1, 0]) func aDefiningProjectedEdgeClosesTheOutline(flags: Int) async throws {
        func line(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double, id: Int, external: Bool = false) -> String {
            let mode = external ? "10" : "00"
            let extensions = "<GeoExtension type=\"Sketcher::SketchGeometryExtension\" id=\"\(id)\" geometryModeFlags=\"\(mode)\"/>"
                + (external ? "<GeoExtension type=\"Sketcher::ExternalGeometryExtension\" Ref=\"\" Flags=\"\(flags)\"/>" : "")
            return "<Geometry type=\"Part::GeomLineSegment\" id=\"\(id)\"><GeoExtensions count=\"\(external ? 2 : 1)\">\(extensions)</GeoExtensions>"
                + "<LineSegment StartX=\"\(x0)\" StartY=\"\(y0)\" StartZ=\"0\" EndX=\"\(x1)\" EndY=\"\(y1)\" EndZ=\"0\"/>"
                + "<Construction value=\"\(external ? 1 : 0)\"/></Geometry>"
        }
        let axes = line(-1, 0, 1, 0, id: -1, external: true) + line(0, -1, 0, 1, id: -2, external: true)
        let xml = """
        <Document SchemaVersion="4" ProgramVersion="1.0.0"><Objects Count="3">
        <Object type="PartDesign::Body" name="Body"/><Object type="Sketcher::SketchObject" name="Sketch"/>
        <Object type="PartDesign::Pad" name="Pad"/></Objects><ObjectData Count="3">
        <Object name="Body"><Properties>
        <Property name="Group"><LinkList count="2"><Link value="Sketch"/><Link value="Pad"/></LinkList></Property>
        <Property name="Tip"><Link value="Pad"/></Property></Properties></Object>
        <Object name="Sketch"><Properties>
        <Property name="Geometry"><GeometryList count="3">\(line(0, 0, 10, 0, id: 1))\(line(10, 0, 10, 10, id: 2))\(line(10, 10, 0, 10, id: 3))</GeometryList></Property>
        <Property name="ExternalGeo"><GeometryList count="3">\(axes)\(line(0, 10, 0, 0, id: 4, external: true))</GeometryList></Property>
        </Properties></Object>
        <Object name="Pad"><Properties><Property name="Profile"><LinkSub value="Sketch" count="0"/></Property>
        <Property name="Length"><Float value="2"/></Property></Properties></Object>
        </ObjectData></Document>
        """
        let contents = try FCStdImport(documentXML: Data(xml.utf8)).contents
        let feature = try #require(contents.features.first { $0.name == "Sketch" })
        guard case let .sketch(sketch) = feature.kind else {
            Issue.record("the sketch is a sketch")
            return
        }
        #expect(sketch.geometry.filter { !$0.isConstruction }.count == (flags == 1 ? 4 : 3))
        let pad = try #require(contents.features.first { $0.name == "Pad" })
        let built = await Evaluator().evaluate(contents)
        let volume = built.states[pad.id]?.infoInBody?.volume
        if flags == 1 {
            #expect(volume.map { abs($0 - 200) < 1e-6 } == true)
        } else {
            #expect(volume == nil)
        }
    }

    @Test func anArcProjectedFromBehindIsReadTheRightWayRound() throws {
        // FreeCAD writes an arc it projected from the far side of the
        // sketch facing -Z: here the quarter from north round to west, as
        // the sketch sees it.
        let xml = """
        <Document SchemaVersion="4" ProgramVersion="1.0.0"><Objects Count="1">
        <Object type="Sketcher::SketchObject" name="Sketch"/></Objects><ObjectData Count="1">
        <Object name="Sketch"><Properties Count="1"><Property name="ExternalGeo" type="Part::PropertyGeometryList">
        <GeometryList count="1"><Geometry type="Part::GeomArcOfCircle" id="-3">
        <ArcOfCircle CenterX="-4.25" CenterY="4.25" CenterZ="0" NormalX="0" NormalY="0" NormalZ="-1"
          AngleXU="-3.1415926535897931" Radius="1.5" StartAngle="3.1415926535897931" EndAngle="4.7123889803846897"/>
        </Geometry></GeometryList></Property></Properties></Object></ObjectData></Document>
        """
        let objects = try FCStdObjects(xml: Data(xml.utf8))
        let sketch = try #require(objects.object("Sketch"))
        let pieces = FCStdObjects.geometry(of: sketch, property: "ExternalGeo")
        guard case let .arc(center, radius, start, end)? = pieces.first?.shape else {
            Issue.record("it is read as an arc")
            return
        }
        #expect(close(center, SIMD2(-4.25, 4.25)) && radius == 1.5)
        let from = center + radius * SIMD2(cos(start), sin(start))
        let to = center + radius * SIMD2(cos(end), sin(end))
        #expect(close(from, SIMD2(-4.25, 5.75)) && close(to, SIMD2(-5.75, 4.25)))
    }
}

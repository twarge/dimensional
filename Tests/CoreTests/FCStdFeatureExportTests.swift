// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd
import Testing
@testable import DimensionalCore

/// A plate 80 by 40 and 5 thick about the origin, which each test builds on.
private let plate = """
  outline = sketch(on = XY) {
    e0 = line(start = [-40, -20], end = [40, -20])
    e1 = line(start = [40, -20], end = [40, 20])
    e2 = line(start = [40, 20], end = [-40, 20])
    e3 = line(start = [-40, 20], end = [-40, -20])
  }
  plate = extrude(outline, length = 5)
"""

/// A round boss on the plate's top, off to one corner.
private let boss = """
  mark = sketch(on = offsetPlane(XY, offset = 5)) {
    c = circle(center = [25, 10], radius = 3)
  }
  boss = extrude(mark, length = 4)
"""

/// The FreeCAD document of features: what is said as FreeCAD's own
/// features, what stands as its shape, and what each points at.
@Suite struct FCStdFeatureExportTests {
    private func featured(_ features: String) async throws -> (made: FCStdExport.Featured, contents: DocumentContents) {
        let contents = try DocumentContents(script: "Body = body() {\n\(features)\n}\n")
        let evaluation = await Evaluator().evaluate(contents)
        #expect(evaluation.failures == 0)
        return (FCStdExport.featured(contents, built: evaluation, label: "Test"), contents)
    }

    /// Every object but the origins' planes and axes, as its type and name.
    private func objects(_ made: FCStdExport.Featured) -> [String] {
        made.document.objects.filter { !$0.type.hasPrefix("App::") }.map { "\($0.type) \($0.name)" }
    }

    private func property(_ made: FCStdExport.Featured, _ object: String, _ name: String) throws -> String {
        let found = try #require(made.document.objects.first { $0.name == object }, "no object \(object)")
        return try #require(found.properties.first { $0.name == name }, "\(object) has no \(name)").body
    }

    @Test func aPadAndAPocketAreFeaturesOfABody() async throws {
        let (made, contents) = try await featured(plate + """

          hole = sketch(on = XY) {
            c = circle(center = [10, 5], radius = 3)
            diameter(c, 6)
          }
          bore = extrudeCut(hole)
        """)
        #expect(objects(made) == [
            "Sketcher::SketchObject outline", "PartDesign::Pad plate", "Sketcher::SketchObject hole",
            "PartDesign::Pocket bore", "PartDesign::Body Body",
        ])
        #expect(made.notes.isEmpty)
        #expect(try property(made, "plate", "Profile").contains(#"value="outline""#))
        #expect(try property(made, "plate", "Length") == #"<Float value="5"/>"#)
        #expect(try property(made, "plate", "Type") == #"<Integer value="0"/>"#)
        // A pocket through all, built on the pad.
        #expect(try property(made, "bore", "Type") == #"<Integer value="1"/>"#)
        #expect(try property(made, "bore", "BaseFeature") == #"<Link value="plate"/>"#)
        // The sketch as drawn, and what holds it.
        let geometry = try property(made, "outline", "Geometry")
        #expect(geometry.components(separatedBy: "Part::GeomLineSegment").count == 5)
        #expect(try property(made, "hole", "Constraints").contains(#"Type="18" Value="6""#))
        // The body holds them in order and ends at the pocket.
        let group = try property(made, "Body", "Group")
        let order = ["outline", "plate", "hole", "bore"].compactMap { group.range(of: "\"\($0)\"")?.lowerBound }
        #expect(order.count == 4 && order == order.sorted())
        #expect(try property(made, "Body", "Tip") == #"<Link value="bore"/>"#)
        // Only what is seen is kept as a shape: the body's last feature.
        let bore = try #require(contents.features.first { $0.name == "bore" })
        #expect(made.shapes.map(\.file) == ["bore.Shape.brp"])
        #expect(made.shapes.first?.feature == bore.id)
        // FreeCAD works out an object it is told has changed.
        #expect(made.document.xml().contains(#"<Object type="PartDesign::Pad" name="plate" id="#))
        #expect(made.document.objects.first { $0.name == "plate" }?.isTouched == true)
    }

    @Test func aFilletStandsAsItsShapeAndWhatFollowsBuildsOnIt() async throws {
        let (made, contents) = try await featured(plate + """

          rounded = fillet(radius = 2, edges = [edge(plate.e0, plate.e1)])
          hole = sketch(on = XY) {
            c = circle(center = [10, 5], radius = 3)
          }
          bore = extrudeCut(hole)
        """)
        #expect(objects(made) == [
            "Sketcher::SketchObject outline", "PartDesign::Pad plate", "Part::Feature rounded_Shape",
            "PartDesign::FeatureBase rounded", "Sketcher::SketchObject hole", "PartDesign::Pocket bore",
            "PartDesign::Body Body",
        ])
        #expect(try property(made, "rounded", "BaseFeature") == #"<Link value="rounded_Shape"/>"#)
        #expect(try property(made, "rounded", "Label2").contains("by number"))
        #expect(try property(made, "bore", "BaseFeature") == #"<Link value="rounded"/>"#)
        #expect(try property(made, "rounded_Shape", "Visibility") == #"<Bool value="false"/>"#)
        // The pad before it is still a pad.
        #expect(try property(made, "plate", "Length") == #"<Float value="5"/>"#)
        #expect(made.notes.count == 1 && made.notes[0].hasPrefix("rounded stands as its shape"))
        // The fillet's solid, and the body's last.
        let rounded = try #require(contents.features.first { $0.name == "rounded" })
        #expect(made.shapes.map(\.file) == ["rounded_Shape.Shape.brp", "bore.Shape.brp"])
        #expect(made.shapes.first?.feature == rounded.id)
    }

    @Test func aBodyNoneOfWhichFreeCADHasIsItsShape() async throws {
        let (made, _) = try await featured("""
          outline = sketch(on = XY) {
            e0 = line(start = [0, 0], end = [40, 0])
            e1 = line(start = [40, 0], end = [40, 20])
            e2 = line(start = [40, 20], end = [0, 20])
            e3 = line(start = [0, 20], end = [0, 0])
          }
          base = sheet(outline, thickness = 1)
        """)
        #expect(objects(made) == ["Part::Feature base"])
        #expect(made.shapes.map(\.file) == ["base.Shape.brp"])
    }

    @Test func mirrorsAndPatternsPointAtTheBodysPlanesAndAxes() async throws {
        let (made, _) = try await featured(plate + "\n" + boss + """

          twin = mirrorFeatures([boss], origin = [0, 0, 0], normal = [1, 0, 0])
          off = mirrorFeatures([boss], origin = [0, 2, 0], normal = [0, 1, 0])
          row = linearPattern([boss], instances = 3, spacing = 8, axis = [-1, 0, 0])
          slant = linearPattern([boss], instances = 2, spacing = 8, axis = [-1, -1, 0])
          ring = circularPattern([boss], instances = 6, axis = [0, 0, 1], center = [0, 0, 0])
        """)
        #expect(made.notes.isEmpty)
        #expect(objects(made).suffix(8) == [
            "PartDesign::Mirrored twin", "PartDesign::Plane off_Plane", "PartDesign::Mirrored off",
            "PartDesign::LinearPattern row", "PartDesign::Line slant_Axis", "PartDesign::LinearPattern slant",
            "PartDesign::PolarPattern ring", "PartDesign::Body Body",
        ])
        // In the body's own plane where it is one, and else in a datum.
        #expect(try property(made, "twin", "MirrorPlane").contains(#"value="YZ_Plane""#))
        #expect(try property(made, "twin", "Originals").contains(#"value="boss""#))
        #expect(try property(made, "off", "MirrorPlane").contains(#"value="off_Plane""#))
        #expect(try property(made, "off_Plane", "AttachmentOffset").contains(#"Py="2""#))
        // Against the body's X.
        #expect(try property(made, "row", "Direction").contains(#"value="X_Axis""#))
        #expect(try property(made, "row", "Reversed") == #"<Bool value="true"/>"#)
        #expect(try property(made, "row", "Offset") == #"<Float value="8"/>"#)
        #expect(try property(made, "row", "Occurrences") == #"<Integer value="3"/>"#)
        #expect(try property(made, "slant", "Direction").contains(#"value="slant_Axis""#))
        #expect(try property(made, "slant", "Reversed") == #"<Bool value="false"/>"#)
        #expect(try property(made, "ring", "Axis").contains(#"value="Z_Axis""#))
        #expect(try property(made, "ring", "Offset") == #"<Float value="60"/>"#)
        #expect(try property(made, "ring", "Occurrences") == #"<Integer value="6"/>"#)
        // Each builds on the one before.
        #expect(try property(made, "ring", "BaseFeature") == #"<Link value="slant"/>"#)
    }

    @Test func aPadSaysTheWayItLeansAndThePlaneItGoesUpTo() async throws {
        let (made, _) = try await featured(plate + """

          spot = sketch(on = offsetPlane(XY, offset = 5)) {
            c = circle(center = [0, 0], radius = 2)
          }
          lean = extrude(spot, length = 12, direction = [0, 3, 4])
          peg = sketch(on = offsetPlane(XY, offset = 5)) {
            c = circle(center = [-10, 0], radius = 1.5)
          }
          reach = extrude(peg, to = { origin = [0, 0, 11], normal = [0, 0, 1] })
        """)
        #expect(made.notes.isEmpty)
        #expect(try property(made, "lean", "UseCustomVector") == #"<Bool value="true"/>"#)
        let way = try property(made, "lean", "Direction")
        #expect(way.contains(#"valueX="0""#) && way.contains(#"valueY="0.6"#) && way.contains(#"valueZ="0.8"#))
        // Up to a face, which is a datum plane where the plane stands.
        #expect(try property(made, "reach", "Type") == #"<Integer value="3"/>"#)
        #expect(try property(made, "reach", "UpToFace").contains(#"value="reach_Plane""#))
        #expect(try property(made, "reach_Plane", "AttachmentOffset").contains(#"Pz="11""#))
        // A sketch off the body's plane is attached to it and set off from it.
        #expect(try property(made, "spot", "AttachmentSupport").contains(#"XY_Plane"#))
        #expect(try property(made, "spot", "AttachmentOffset").contains(#"Pz="5""#))
    }

    @Test func aHoleIsDrilledAtItsSketchsPointsToo() async throws {
        let (made, _) = try await featured(plate + """

          marks = sketch(on = offsetPlane(XY, offset = 5)) {
            c = circle(center = [-30, -12], radius = 1)
            p = point(at = [-30, 12])
          }
          drilled = hole(marks, diameter = 4, depth = 3, point = 118deg, counterbore = { diameter = 7, depth = 1 })
        """)
        #expect(made.notes.isEmpty)
        #expect(objects(made).suffix(3) == ["Sketcher::SketchObject marks", "PartDesign::Hole drilled", "PartDesign::Body Body"])
        #expect(try property(made, "marks", "Geometry").contains("Part::GeomPoint"))
        #expect(try property(made, "drilled", "BaseProfileType") == #"<Integer value="7"/>"#)
        #expect(try property(made, "drilled", "Diameter") == #"<Float value="4"/>"#)
        #expect(try property(made, "drilled", "Depth") == #"<Float value="3"/>"#)
        #expect(try property(made, "drilled", "DrillPointAngle") == #"<Float value="118"/>"#)
        #expect(try property(made, "drilled", "HoleCutType") == #"<Integer value="1"/>"#)
        #expect(try property(made, "drilled", "HoleCutDiameter") == #"<Float value="7"/>"#)
    }

    @Test func theFileHoldsTheDocumentAndEachShape() async throws {
        let (made, _) = try await featured(plate)
        let shape = "CASCADE Topology V1, (c) Matra-Datavision\nplaceholder\n"
        let archive = try ZipArchive(data: made.data(shapes: ["plate.Shape.brp": shape]))
        #expect(archive.entryNames == ["Document.xml", "plate.Shape.brp"])
        #expect(try archive.contents(ofEntryNamed: "plate.Shape.brp") == Data(shape.utf8))
        let document = try #require(try archive.contents(ofEntryNamed: "Document.xml"))
        let xml = try #require(String(data: document, encoding: .utf8))
        #expect(xml.contains(#"<Part file="plate.Shape.brp"/>"#))
        // A shape nobody made is one of nothing, not a missing file.
        let bare = try ZipArchive(data: made.data(shapes: [:]))
        #expect(try bare.contents(ofEntryNamed: "plate.Shape.brp") == Data(FCStdExport.emptyShape.utf8))
    }

    @Test func objectsAreNamedAsFreeCADNamesThem() {
        var document = FCStdDocument(label: "Bracket & lid")
        let names = [("Box", "Box & lid"), ("Box", "Second"), ("2 Box", "Third")].map { name, label in
            document.add("Part::Feature", named: name, label: label)
        }
        // A name is taken once, and is letters, digits and `_`, a letter first.
        #expect(names == ["Box", "Box001", "_2_Box"])
        let xml = document.xml()
        #expect(xml.contains(#"<Object type="Part::Feature" name="Box001" id="2" />"#))
        #expect(xml.contains(#"<String value="Box &amp; lid"/>"#))
        #expect(xml.contains(#"<String value="Bracket &amp; lid"/>"#))
    }

    @Test func whatIsWrittenIsReadBackAsTheSameFeatures() async throws {
        let (made, _) = try await featured(plate + "\n" + boss)
        let read = try FCStdImport(data: made.data(shapes: [:])).contents
        let pads = read.features.compactMap { feature -> Double? in
            guard case let .extrude(extrude) = feature.kind, case let .length(length) = extrude.extent else { return nil }
            return length
        }
        #expect(pads == [5, 4])
        var pieces = [Int](), heights = [Double]()
        for feature in read.features {
            guard case let .sketch(sketch) = feature.kind else { continue }
            pieces.append(sketch.geometry.count)
            heights.append(sketch.plane.position.z)
        }
        // The boss's sketch lies on the plate's top.
        #expect(pieces == [4, 1] && heights == [0, 5])
    }

    @Test func aShapeSaysWhereItsObjectStands() {
        let corners = (0..<8).map { i in SIMD3(Double(i & 1), Double((i >> 1) & 1), Double((i >> 2) & 1)) * 10 }
        let quads: [[Int]] = [[0, 2, 3, 1], [4, 5, 7, 6], [0, 1, 5, 4], [2, 6, 7, 3], [0, 4, 6, 2], [1, 3, 7, 5]]
        var positions = [SIMD3<Double>](), triangles = [UInt32](), faces = [UInt32]()
        for (f, quad) in quads.enumerated() {
            let base = UInt32(positions.count)
            positions += quad.map { corners[$0] }
            triangles += [base, base + 1, base + 2, base, base + 2, base + 3]
            faces += [UInt32(f + 1), UInt32(f + 1)]
        }
        let solid = FCStdExport.Solid(name: "Box", label: "Box", positions: positions, triangles: triangles, faces: faces)
        let still = FCStdExport.brep(solid)
        #expect(still.contains("\nLocations 0\n") && still.hasSuffix(" 0\n"))
        let moved = FCStdExport.brep(solid, at: Placement(position: SIMD3(1, 2, 3)))
        #expect(moved.contains("\nLocations 1\n1\n"))
        // The same solid within, and the whole of it put at the location.
        #expect(moved.contains("\nTShapes 34\n") && moved.hasSuffix(" 1\n"))
    }
}

/// The shapes a FreeCAD document stores, written as the surfaces and curves
/// the solids have and not as facets (`Kernel.brep`).
@Suite struct FCStdExactShapeTests {
    /// The solid `name` builds, as OpenCascade's BREP text.
    private func shape(
        _ features: String, of name: String, placed placement: Placement = .identity, at location: Placement = .identity
    ) async throws -> String {
        try await Kernel.brep([(solid(features, of: name), placement)], at: location)
    }

    private func solid(_ features: String, of name: String) async throws -> KernelSolid {
        let contents = try DocumentContents(script: "Body = body() {\n\(features)\n}\n")
        let evaluator = Evaluator()
        let evaluation = await evaluator.evaluate(contents)
        #expect(evaluation.failures == 0)
        let feature = try #require(contents.features.first { $0.name == name })
        return try #require(await evaluator.builtSolid(of: feature.id))
    }

    /// The lines of one of the file's lists, each as its numbers: a curve
    /// or a surface starts with which kind it is.
    private func list(_ name: String, of text: String) throws -> [[Double]] {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let head = try #require(lines.firstIndex { $0.hasPrefix(name + " ") })
        let count = try #require(Int(lines[head].dropFirst(name.count + 1)))
        return lines[(head + 1)...].prefix(count).map { $0.split(separator: " ").compactMap { Double($0) } }
    }

    private let disc = """
      round = sketch(on = XY) {
        c = circle(center = [0, 0], radius = 2)
      }
      disc = extrude(round, length = 5)
    """

    @Test func aBoxIsSixPlanesAndTwelveLines() async throws {
        let text = try await shape(plate, of: "plate")
        #expect(try list("Surfaces", of: text).map { $0[0] } == Array(repeating: 1, count: 6))
        #expect(try list("Curves", of: text).map { $0[0] } == Array(repeating: 1, count: 12))
        // A flat face's edges need no course on it.
        #expect(try list("Curve2ds", of: text).isEmpty)
        // Eight corners, twelve edges, six loops, six faces, a shell, a solid.
        #expect(text.contains("\nTShapes 34\n"))
        // The corners are the plate's own, to the last digit.
        #expect(text.contains("\nVe\n1e-7\n40 20 5\n"))
    }

    @Test func aCylinderIsOneRoundFaceMetAlongASeam() async throws {
        let text = try await shape(disc, of: "disc")
        let surfaces = try list("Surfaces", of: text)
        #expect(surfaces.map { $0[0] }.sorted() == [1, 1, 2])
        // The side: a cylinder about Z, of the circle's radius.
        let side = try #require(surfaces.first { $0[0] == 2 })
        #expect(Array(side[1...6]) == [0, 0, 0, 0, 0, 1] && side.last == 2)
        // Two rims and the line the side meets itself along.
        #expect(try list("Curves", of: text).map { $0[0] }.sorted() == [1, 2, 2])
        // The seam is one edge the side uses twice, a turn apart.
        #expect(text.components(separatedBy: "\n3  ").count == 2 && text.contains("CN "))
        // Two corners, three edges, three loops, three faces, a shell, a solid.
        #expect(text.contains("\nTShapes 13\n"))
    }

    @Test func aFilletedBlockKeepsItsRoundEdge() async throws {
        let text = try await shape(plate + """

          rounded = fillet(radius = 2, edges = [edge(plate.e0, plate.e1)])
        """, of: "rounded")
        let surfaces = try list("Surfaces", of: text)
        #expect(surfaces.filter { $0[0] == 1 }.count == 6)
        // The fillet: a quarter of a cylinder of its radius, along Z.
        let round = surfaces.filter { $0[0] == 2 }
        #expect(round.count == 1 && round.first?.last == 2)
        let axis = try #require(round.first.map { SIMD3($0[4], $0[5], $0[6]) })
        #expect(abs(abs(axis.z) - 1) < 1e-12)
        // Its two arcs are circles, each with its course round the cylinder.
        #expect(try list("Curves", of: text).filter { $0[0] == 2 }.count == 2)
        #expect(try list("Curve2ds", of: text).count == 4)
        // Ten corners, fifteen edges, seven loops, seven faces, a shell, a solid.
        #expect(text.contains("\nTShapes 41\n"))
    }

    /// OpenCascade keeps a face within one turn of its surface. The land
    /// between a thread's turns winds round its cylinder as often as the
    /// thread does, so it is written as a face for each turn.
    @Test func aThreadsLandIsAFaceForEachTurn() async throws {
        let text = try await shape("""
          rod = cylinder(radius = 5, height = 30, position = [0, 0, 15])
          cut = sketch(on = XZ) {
            a = line(start = [5.5, 6], end = [4, 6.6])
            b = line(start = [4, 6.6], end = [5.5, 7.2])
            c = line(start = [5.5, 7.2], end = [5.5, 6])
          }
          thread = helixCut(cut, axis = Y, pitch = 3, turns = 3)
        """, of: "thread")
        let surfaces = try list("Surfaces", of: text)
        // The rod's own side, once for each strip of it.
        let lands = surfaces.filter { $0[0] == 2 && $0.last == 5 }
        #expect(lands.count > 1 && Set(lands).count == 1)
        // Every face has a surface of its own.
        #expect(text.components(separatedBy: "\nFa\n").count - 1 == surfaces.count)
        // The cut between two strips is an edge of both: where the one's
        // turn ends and where the other's starts.
        let upright = try list("Curve2ds", of: text).filter { $0[0] == 1 && $0[3] == 0 }
        #expect(upright.contains { abs($0[1] - 2 * .pi) < 1e-9 })
        #expect(upright.contains { $0[1] == 0 })
    }

    @Test func aShapeIsMovedByItsPlacementAndSaysItsLocation() async throws {
        let moved = try await shape(plate, of: "plate", placed: Placement(position: SIMD3(100, 0, 0)))
        #expect(moved.contains("\nLocations 0\n") && moved.contains("\nVe\n1e-7\n140 20 5\n"))
        let placed = try await shape(plate, of: "plate", at: Placement(position: SIMD3(1, 2, 3)))
        #expect(placed.contains("\nLocations 1\n1\n1 0 0 1 \n0 1 0 2 \n0 0 1 3 \n"))
        // The solid itself is where it was built: the location moves it.
        #expect(placed.contains("\nVe\n1e-7\n40 20 5\n") && placed.hasSuffix(" 1\n"))
    }

    @Test func severalSolidsAreOneShape() async throws {
        let one = try await solid(disc, of: "disc")
        let text = try Kernel.brep([(one, .identity), (one, Placement(position: SIMD3(10, 0, 0)))])
        // Each solid whole, and the two together.
        #expect(text.contains("\nTShapes 27\n") && text.contains("\nCo\n"))
        #expect(try list("Surfaces", of: text).count == 6)
    }
}

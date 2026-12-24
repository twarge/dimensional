// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

// The model as a FreeCAD document of features: a PartDesign body for each
// body here, holding the sketches it is made from, constraints and all,
// and FreeCAD's own feature for each feature it has the like of: a pad or
// a pocket, a revolution or a groove, a helix, a hole, a mirror, a row or
// a ring of copies, a primitive, a boolean. FreeCAD works the shapes out
// again from those, so what it opens is the history and not a picture of
// where the history led.
//
// A line or a plane a feature goes by is one of the body's own axes and
// planes where it is one, and else a datum line or plane written for it,
// where the line or the plane stood: a pad's own direction and the plane
// it goes up to, the plane of a mirror, the way of a row, the axis of a
// ring, a revolution or a helix, whether given by numbers or by a datum.
//
// What FreeCAD cannot be told stands as its shape. FreeCAD names the edges
// a fillet rounds, the faces a shell opens and the face a sketch lies on
// by number (`Edge7`), counting them in the shape OpenCascade makes, and
// nothing but OpenCascade knows that count: so a fillet, and anything else
// with no counterpart there, is written as the solid it left, its surfaces
// and curves as they are (`Kernel.brep`), in the body where the feature
// was (a base feature, whose description says why), and the features after
// it are built on that. A sketch on a face is written where the face put it. A
// body none of whose features can be said is its shape alone.
//
// Each body's last feature keeps the solid as it was built here, so the
// document shows the model the moment it is opened; every feature is
// marked as changed, so FreeCAD works it out again when it recomputes.

extension FCStdExport {
    /// A shape the document keeps in a file of its own, wanted from
    /// whoever has the solids: the solid `feature` built, where it stands
    /// in the document, moved by `placement`.
    public struct ShapeRequest: Sendable {
        public var file: String
        public var feature: UUID
        public var placement: Placement
        /// Where FreeCAD's object places the shape, which the shape's file
        /// says too: FreeCAD takes an object's placement from its shape.
        public var location = Placement.identity
    }

    /// A document of features, wanting only its shapes.
    public struct Featured: Sendable {
        var document: FCStdDocument
        public var shapes: [ShapeRequest]
        /// What stands as its shape and why, a line for each.
        public var notes: [String]

        /// The `.FCStd` file, with each shape's BREP text by its file's
        /// name. One that could not be made is an empty shape.
        public func data(shapes made: [String: String]) -> Data {
            var document = document
            for request in shapes {
                document.files.append((request.file, Data((made[request.file] ?? FCStdExport.emptyShape).utf8)))
            }
            return document.data()
        }
    }

    /// A shape of nothing: a compound with no parts.
    static let emptyShape = """
    CASCADE Topology V1, (c) Matra-Datavision
    Locations 0
    Curve2ds 0
    Curves 0
    Polygon3D 0
    PolygonOnTriangulations 0
    Surfaces 0
    Triangulations 0

    TShapes 1
    Co

    1100000
    *

    +1 0

    """

    /// The document as FreeCAD features, as far as FreeCAD has them.
    public static func featured(_ contents: DocumentContents, built evaluation: Evaluation, label: String) -> Featured {
        var writer = FCStdFeatureWriter(contents, built: evaluation, label: label)
        writer.run()
        return Featured(document: writer.document, shapes: writer.shapes, notes: writer.notes)
    }
}

struct FCStdFeatureWriter {
    typealias Property = FCStdDocument.Property

    /// Why a feature is not written as one of FreeCAD's.
    struct Unsaid: Error {
        var why: String
        init(_ why: String) { self.why = why }
    }

    /// The origin FreeCAD gives a body or a part: its planes and axes.
    struct Origin {
        var name: String
        var xAxis: String
        var yAxis: String
        var zAxis: String
        var xy: String
        var xz: String
        var yz: String
    }

    /// A body as it is being written.
    struct Body {
        var base: UUID
        var origin: Origin
        /// The part it is in, by its object, or nil in the document.
        var container: String?
        /// Where it stands in that.
        var placement: Placement
        /// What it holds, in order.
        var group: [String] = []
        /// The last feature in it that makes its solid.
        var previous: String?
        /// Where that feature's own shape is placed in the body: a
        /// primitive's, which FreeCAD places as it does an object.
        var local = Placement.identity
        /// A base feature it starts from, where it starts from a shape.
        var baseFeature: String?
        var sketches: [UUID: String] = [:]
    }

    let contents: DocumentContents
    let states: [UUID: Evaluation.State]
    let byID: [UUID: Feature]
    let frames: [UUID: Placement]
    let partFrames: [UUID: Placement]
    let partOf: [UUID: UUID]
    /// The body whose solid each feature left, by its tip.
    let bodyOfTip: [UUID: FeatureBody]

    var document: FCStdDocument
    var shapes = [FCStdExport.ShapeRequest]()
    var notes = [String]()
    /// The object of each part.
    var parts = [UUID: String]()
    /// What each part holds.
    var groups = [String: [String]]()
    /// The object of each body written, by the feature it starts from.
    var written = [UUID: String]()
    /// The object of each feature written as one.
    var objects = [UUID: String]()

    init(_ contents: DocumentContents, built evaluation: Evaluation, label: String) {
        self.contents = contents
        states = evaluation.states
        byID = Dictionary(contents.features.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        frames = contents.frames
        partFrames = contents.partFrames
        partOf = contents.partOf
        bodyOfTip = Dictionary(contents.bodies.map { ($0.tip, $0) }, uniquingKeysWith: { first, _ in first })
        document = FCStdDocument(label: label)
    }

    mutating func run() {
        for feature in contents.features {
            if case let .part(part) = feature.kind { self.part(feature, part) }
        }
        for body in contents.bodies {
            guard let tip = byID[body.tip], let state = states[tip.id], state.error == nil, !state.isConsumed,
                  !tip.isSketch, !tip.isEmptyBody, !tip.isPart, !tip.isOptical, !tip.isStudy, !tip.isDecal,
                  state.info != nil
            else { continue }
            write(body, isShown: !tip.isHidden)
        }
        for (part, held) in groups { document.set(.links("Group", held), of: part) }
    }

    // MARK: Parts and origins

    /// The planes and axes FreeCAD keeps for a body or a part, which a
    /// sketch lies on and a revolution turns about.
    private mutating func origin() -> Origin {
        func line(_ role: String, _ label: String, _ rotation: simd_quatd) -> String {
            document.add("App::Line", named: role, label: label, [
                .string("Role", role), .placement("Placement", Placement(position: .zero, rotation: rotation)),
            ])
        }
        func plane(_ role: String, _ label: String, _ rotation: simd_quatd) -> String {
            document.add("App::Plane", named: role, label: label, [
                .string("Role", role), .placement("Placement", Placement(position: .zero, rotation: rotation)),
            ])
        }
        let name = document.add("App::Origin", named: "Origin")
        let xAxis = line("X_Axis", "X-axis", Self.none)
        let yAxis = line("Y_Axis", "Y-axis", Self.third)
        let zAxis = line("Z_Axis", "Z-axis", simd_quatd(ix: 0.5, iy: -0.5, iz: 0.5, r: 0.5))
        let xy = plane("XY_Plane", "XY-plane", Self.none)
        let xz = plane("XZ_Plane", "XZ-plane", Self.quarterAboutX)
        let yz = plane("YZ_Plane", "YZ-plane", Self.third)
        document.set(.links("OriginFeatures", [xAxis, yAxis, zAxis, xy, xz, yz]), of: name)
        return Origin(name: name, xAxis: xAxis, yAxis: yAxis, zAxis: zAxis, xy: xy, xz: xz, yz: yz)
    }

    private static let none = simd_quatd(ix: 0, iy: 0, iz: 0, r: 1)
    /// A quarter turn about X: the XZ plane's, whose normal is -Y.
    private static let quarterAboutX = simd_quatd(ix: 0.5.squareRoot(), iy: 0, iz: 0, r: 0.5.squareRoot())
    /// A third of a turn about (1, 1, 1): the YZ plane's, and the Y axis's.
    private static let third = simd_quatd(ix: 0.5, iy: 0.5, iz: 0.5, r: 0.5)

    private mutating func part(_ feature: Feature, _ part: Feature.Part) {
        let origin = origin()
        let name = document.add("App::Part", named: feature.shortName, label: feature.label, [
            .placement("Placement", part.placement), .link("Origin", origin.name), .bool("Visibility", !feature.isHidden),
        ])
        parts[feature.id] = name
        groups[name] = []
        if let outer = feature.container.flatMap({ parts[$0] }) { groups[outer, default: []].append(name) }
    }

    private mutating func hold(_ name: String, in container: String?) {
        if let container { groups[container, default: []].append(name) }
    }

    // MARK: Bodies

    /// Writes a body: as a PartDesign body where any of its features can
    /// be said as FreeCAD's, and as its shape alone where none can.
    @discardableResult
    ///
    /// `within` is what brings the document's coordinates into those the
    /// body is written in: its part's, or for a tool of another body's
    /// boolean, that body's part's from where that body was built.
    private mutating func write(_ body: FeatureBody, isShown: Bool, isHeld: Bool = true, within: Placement? = nil) -> String? {
        if let made = written[body.base] { return made }
        guard let base = byID[body.base], let tip = byID[body.tip] else { return nil }
        let container = partOf[base.id].flatMap { parts[$0] }
        let within = within ?? (partOf[base.id].flatMap { partFrames[$0] } ?? .identity).inverse
        // Where the body's own coordinates stand in its part.
        var placement = within.then(frames[base.id] ?? .identity)
        var chain = body.features.compactMap { byID[$0] }.filter { !$0.isSuppressed }
        guard !chain.isEmpty else { return nil }
        // A move the body ends with is where the body stands.
        var moved = Placement.identity
        while chain.count > 1, case let .move(move) = chain[chain.count - 1].kind {
            moved = moved.then(move.placement)
            chain.removeLast()
        }
        placement = placement.then(moved)

        var trial = self
        var made = Body(base: base.id, origin: trial.origin(), container: container, placement: placement)
        var said = 0
        var unsaid = [(feature: Feature, why: String)]()
        for feature in chain {
            var attempt = trial
            var next = made
            do {
                if !unsaid.isEmpty { attempt.standIn(unsaid, in: &next) }
                try attempt.say(feature, in: &next)
                trial = attempt
                made = next
                unsaid = []
                said += 1
            } catch {
                unsaid.append((feature, (error as? Unsaid)?.why ?? error.localizedDescription))
            }
        }
        guard said > 0 else {
            // Nothing of it is FreeCAD's: its shape, where it stands.
            let name = document.add("Part::Feature", named: tip.shortName, label: body.label, [.bool("Visibility", isShown)])
            let file = "\(name).Shape.brp"
            document.set(.shape("Shape", file: file), of: name)
            shapes.append(FCStdExport.ShapeRequest(file: file, feature: tip.id, placement: within))
            if isHeld { hold(name, in: container) }
            written[body.base] = name
            if chain.contains(where: { !Self.isShapeOnly($0) }) {
                notes.append("\(body.label) stands as its shape: \(unsaid.first?.why ?? "")")
            }
            return name
        }
        if !unsaid.isEmpty { trial.standIn(unsaid, in: &made) }
        self = trial
        guard let last = made.previous else { return nil }
        let name = document.add("PartDesign::Body", named: base.bodyName ?? body.label, label: body.label, [
            .placement("Placement", made.placement), .link("Origin", made.origin.name), .links("Group", made.group),
            .link("Tip", last), .link("BaseFeature", made.baseFeature), .bool("Visibility", isShown),
        ])
        document.touch(name)
        // The tip is what is seen, and is seen at once: as the solid here
        // made it, faceted, until FreeCAD works it out for itself.
        document.set(.bool("Visibility", true), of: last)
        if document[last].properties.first(where: { $0.name == "Shape" }) == nil, let end = chain.last {
            let file = "\(last).Shape.brp"
            document.set(.shape("Shape", file: file), of: last)
            shapes.append(FCStdExport.ShapeRequest(
                file: file, feature: end.id, placement: made.local.inverse.then((frames[end.id] ?? .identity).inverse)
            ))
        }
        if isHeld { hold(name, in: container) }
        written[body.base] = name
        return name
    }

    /// Whether a feature is a shape from elsewhere, which nobody would
    /// look to FreeCAD to have as a feature.
    private static func isShapeOnly(_ feature: Feature) -> Bool {
        switch feature.kind {
        case .step, .mesh, .instance, .fastener: true
        default: false
        }
    }

    /// The solid some features left, as a shape the body goes on from:
    /// FreeCAD's base feature, which takes a shape from outside the body.
    private mutating func standIn(_ unsaid: [(feature: Feature, why: String)], in body: inout Body) {
        guard let last = unsaid.last?.feature else { return }
        let labels = unsaid.map(\.feature.label)
        let label = labels.count > 3 ? "\(labels[0]) to \(labels[labels.count - 1])" : labels.joined(separator: ", ")
        // FreeCAD's base feature takes the shape as it is in the object's
        // own coordinates, whatever places the object: so it is given in
        // the body's, and the object placed as the body is.
        let shape = document.add("Part::Feature", named: last.shortName + "_Shape", label: "\(label) Shape", [
            .placement("Placement", body.placement), .bool("Visibility", false),
        ])
        let file = "\(shape).Shape.brp"
        document.set(.shape("Shape", file: file), of: shape)
        shapes.append(FCStdExport.ShapeRequest(
            file: file, feature: last.id, placement: (frames[last.id] ?? .identity).inverse, location: body.placement
        ))
        hold(shape, in: body.container)
        let why = unsaid.count == 1 ? unsaid[0].why : unsaid.map { "\($0.feature.label): \($0.why)" }.joined(separator: " ")
        let name = document.add("PartDesign::FeatureBase", named: last.shortName, label: label, [
            .link("BaseFeature", shape), .string("Label2", "Its shape, from Dimensional. \(why)"), .bool("Visibility", false),
            .bool("UseLegacyBaseFeaturePlacement", false),
        ])
        document.touch(name)
        if body.group.isEmpty { body.baseFeature = shape }
        body.group.append(name)
        body.previous = name
        body.local = .identity
        notes.append("\(label) stands as its shape: \(why)")
    }

    // MARK: Features

    private mutating func say(_ feature: Feature, in body: inout Body) throws {
        // What it takes from datums, as they were found: FreeCAD is given
        // where each stood, in a datum of the body's own where it needs one.
        var feature = feature
        let inputs = feature.datumInputs
        if !inputs.isEmpty, !feature.isSketch {
            var seen = [UUID: DatumGeometry]()
            for id in inputs {
                guard let found = states[id]?.datum else { continue }
                let across = (frames[feature.id] ?? .identity).inverse.then(frames[id] ?? .identity)
                seen[id] = across.isIdentity ? found : found.placed(by: across)
            }
            do {
                feature = try feature.takingDatums(seen) { byID[$0]?.label ?? "A datum" }
            } catch {
                throw Unsaid(error.localizedDescription)
            }
        }
        switch feature.kind {
        case let .extrude(extrude): try extrusion(feature, extrude, in: &body)
        case let .revolve(revolve): try revolution(feature, revolve, in: &body)
        case let .helix(helix): try self.helix(feature, helix, in: &body)
        case let .mirrored(mirrored): try self.mirrored(feature, mirrored, in: &body)
        case let .linearPattern(pattern): try linearPattern(feature, pattern, in: &body)
        case let .polarPattern(pattern): try polarPattern(feature, pattern, in: &body)
        case let .hole(hole): try self.hole(feature, hole, in: &body)
        case let .box(box):
            try primitive(feature, "Box", at: box.corner, in: &body, [
                .length("Length", box.length), .length("Width", box.width), .length("Height", box.height),
            ])
        case let .cylinder(cylinder):
            try primitive(feature, "Cylinder", at: cylinder.base, in: &body, [
                .length("Radius", cylinder.radius), .length("Height", cylinder.height),
            ])
        case let .sphere(sphere):
            try primitive(feature, "Sphere", at: sphere.placement, in: &body, [.length("Radius", sphere.radius)])
        case let .cone(cone):
            try primitive(feature, "Cone", at: cone.base, in: &body, [
                .length("Radius1", cone.bottomRadius), .length("Radius2", cone.topRadius), .length("Height", cone.height),
            ])
        case let .torus(torus):
            try primitive(feature, "Torus", at: torus.placement, in: &body, [
                .length("Radius1", torus.majorRadius), .length("Radius2", torus.minorRadius),
            ])
        case let .boolean(boolean): try self.boolean(feature, boolean, in: &body)
        case .fillet, .chamfer:
            throw Unsaid("FreeCAD names the edges it rounds or bevels by number, counted in the shape it makes itself.")
        case .shell, .draft, .offset, .thicken, .moveFaces, .fullRound, .defeature:
            throw Unsaid("FreeCAD names the faces it works on by number, counted in the shape it makes itself.")
        case .step: throw Unsaid("It is a STEP file's shape.")
        case .mesh: throw Unsaid("It is a file of triangles' shape.")
        case .fastener: throw Unsaid("It is a fastener's shape.")
        case .instance: throw Unsaid("It is another part shown again.")
        default:
            throw Unsaid("\(feature.kindTitle) is not written as a FreeCAD feature.")
        }
    }

    /// Adds a feature that makes the body's solid, built on the one before.
    private mutating func add(
        _ type: String, for feature: Feature, in body: inout Body, _ properties: [Property]
    ) -> String {
        let name = document.add(type, named: feature.shortName, label: feature.label, properties + [
            .link("BaseFeature", body.previous), .bool("Visibility", false),
        ])
        document.touch(name)
        body.group.append(name)
        body.previous = name
        body.local = .identity
        objects[feature.id] = name
        return name
    }

    // MARK: Sketches

    /// FreeCAD's number for each kind of constraint written. The kinds
    /// here are FreeCAD's own, by name; those it has no number for, or
    /// that hold a B-spline to its poles, are left out, and the sketch is
    /// then as it was solved, less held.
    private static let constraintTypes: [String: Int] = [
        "Coincident": 1, "Horizontal": 2, "Vertical": 3, "Parallel": 4, "Tangent": 5, "Distance": 6, "DistanceX": 7,
        "DistanceY": 8, "Angle": 9, "Perpendicular": 10, "Radius": 11, "Equal": 12, "PointOnObject": 13,
        "Symmetric": 14, "Block": 17, "Diameter": 18,
    ]

    /// The object of a sketch in a body, written the first time a feature
    /// of the body is made from it.
    private mutating func sketch(_ id: UUID, in body: inout Body) throws -> String {
        if let made = body.sketches[id] { return made }
        guard let feature = byID[id], case let .sketch(drawn) = feature.kind else {
            throw Unsaid("Its profile is not a sketch of its own.")
        }
        if let error = states[id]?.error { throw Unsaid("Its sketch did not build: \(error)") }
        let sketch = states[id]?.sketch ?? drawn
        // Where it lies, in the body's coordinates: on the face it is
        // attached to as that face stood, since FreeCAD would want the
        // face's number.
        var plane = states[id]?.plane ?? sketch.plane
        let across = (frames[body.base] ?? .identity).inverse.then(frames[id] ?? .identity)
        if !across.isIdentity { plane = across.then(plane) }

        var geometry = "<GeometryList count=\"\(sketch.geometry.count)\">\n"
        func n(_ value: Double) -> String { Property.number(value) }
        for (index, piece) in sketch.geometry.enumerated() {
            let shape: String
            let type: String
            switch piece.kind {
            case .line:
                type = "LineSegment"
                shape = "<LineSegment StartX=\"\(n(piece.start.x))\" StartY=\"\(n(piece.start.y))\" StartZ=\"0\""
                    + " EndX=\"\(n(piece.end.x))\" EndY=\"\(n(piece.end.y))\" EndZ=\"0\"/>"
            case .circle:
                type = "Circle"
                shape = "<Circle CenterX=\"\(n(piece.center.x))\" CenterY=\"\(n(piece.center.y))\" CenterZ=\"0\""
                    + " NormalX=\"0\" NormalY=\"0\" NormalZ=\"1\" AngleXU=\"0\" Radius=\"\(n(piece.radius))\"/>"
            case .arc:
                // Counter-clockwise from its start to its end.
                let sweep = piece.sweep
                let from = sweep < 0 ? piece.startAngle + sweep : piece.startAngle
                type = "ArcOfCircle"
                shape = "<ArcOfCircle CenterX=\"\(n(piece.center.x))\" CenterY=\"\(n(piece.center.y))\" CenterZ=\"0\""
                    + " NormalX=\"0\" NormalY=\"0\" NormalZ=\"1\" AngleXU=\"0\" Radius=\"\(n(piece.radius))\""
                    + " StartAngle=\"\(n(from))\" EndAngle=\"\(n(from + abs(sweep)))\"/>"
            case .ellipse:
                type = "Ellipse"
                shape = "<Ellipse CenterX=\"\(n(piece.center.x))\" CenterY=\"\(n(piece.center.y))\" CenterZ=\"0\""
                    + " NormalX=\"0\" NormalY=\"0\" NormalZ=\"1\" MajorRadius=\"\(n(piece.radius))\""
                    + " MinorRadius=\"\(n(piece.minorRadius))\" AngleXU=\"\(n(piece.startAngle))\"/>"
            case .point:
                type = "Point"
                shape = "<GeomPoint X=\"\(n(piece.start.x))\" Y=\"\(n(piece.start.y))\" Z=\"0\"/>"
            case .bspline, .spline:
                // A curve held to an equation is the B-spline the
                // equation comes to; one through points has no poles to
                // give FreeCAD, which has no such curve.
                guard let curve = piece.kind == .bspline ? piece.bspline : piece.equationCurve, curve.problem == nil else {
                    if piece.isConstruction {
                        type = "Point"
                        shape = "<GeomPoint X=\"\(n(piece.start.x))\" Y=\"\(n(piece.start.y))\" Z=\"0\"/>"
                        break
                    }
                    throw Unsaid("Its sketch has a curve through points, which FreeCAD's sketches do not.")
                }
                type = "BSplineCurve"
                var text = "<BSplineCurve PolesCount=\"\(curve.poles.count)\" KnotsCount=\"\(curve.knots.count)\""
                    + " Degree=\"\(curve.degree)\" IsPeriodic=\"\(curve.isPeriodic ? 1 : 0)\">\n"
                for (pole, weight) in zip(curve.poles, curve.weights) {
                    text += "    <Pole X=\"\(n(pole.x))\" Y=\"\(n(pole.y))\" Z=\"0\" Weight=\"\(n(weight))\"/>\n"
                }
                for (knot, count) in zip(curve.knots, curve.multiplicities) {
                    text += "    <Knot Value=\"\(n(knot))\" Mult=\"\(count)\"/>\n"
                }
                shape = text + "</BSplineCurve>"
            case .other:
                guard piece.isConstruction else { throw Unsaid("Its sketch has a curve that is not drawn here.") }
                type = "Point"
                shape = "<GeomPoint X=\"\(n(piece.start.x))\" Y=\"\(n(piece.start.y))\" Z=\"0\"/>"
            }
            // What follows the model, or a mirror or a pattern of the
            // sketch's own, is held by that here and by nothing there.
            let flags = String(repeating: "0", count: 30) + (piece.isConstruction ? "1" : "0") + "0"
            geometry += "    <Geometry type=\"Part::Geom\(type)\" id=\"\(index + 1)\" migrated=\"1\">\n"
            geometry += "        <GeoExtensions count=\"1\">\n"
            geometry += "            <GeoExtension type=\"Sketcher::SketchGeometryExtension\" id=\"\(index + 1)\""
                + " internalGeometryType=\"0\" geometryModeFlags=\"\(flags)\" geometryLayer=\"0\"/>\n"
            geometry += "        </GeoExtensions>\n"
            for line in shape.split(separator: "\n") { geometry += "        \(line)\n" }
            geometry += "        <Construction value=\"\(piece.isConstruction ? 1 : 0)\"/>\n"
            geometry += "    </Geometry>\n"
        }
        geometry += "</GeometryList>"

        var constraints = [String]()
        let count = sketch.geometry.count
        for constraint in sketch.constraints {
            guard let type = Self.constraintTypes[constraint.type], !constraint.isAcrossCenterline, constraint.equation == nil,
                  !constraint.elements.isEmpty, constraint.elements.count <= 3,
                  constraint.elements.allSatisfy({ $0.geometry >= -2 && $0.geometry < count && $0.point.rawValue <= 3 }),
                  // A curve through points is written as a point, or not at all.
                  constraint.elements.allSatisfy({ element in
                      guard element.geometry >= 0 else { return true }
                      let piece = sketch.geometry[element.geometry]
                      return piece.kind != .other && (piece.kind != .spline || piece.equationCurve != nil)
                  })
            else { continue }
            var ids = constraint.elements.map(\.geometry)
            var positions = constraint.elements.map { Int($0.point.rawValue) }
            while ids.count < 3 {
                ids.append(-2000)
                positions.append(0)
            }
            let isIdentifier = constraint.name.range(of: "^[A-Za-z_][A-Za-z0-9_]*$", options: .regularExpression) != nil
            constraints.append(
                "    <Constrain Name=\"\(isIdentifier ? constraint.name : "")\" Type=\"\(type)\" Value=\"\(n(constraint.value))\""
                    + " First=\"\(ids[0])\" FirstPos=\"\(positions[0])\" Second=\"\(ids[1])\" SecondPos=\"\(positions[1])\""
                    + " Third=\"\(ids[2])\" ThirdPos=\"\(positions[2])\""
                    + " ElementIds=\"\(ids.map(String.init).joined(separator: " "))\""
                    + " ElementPositions=\"\(positions.map(String.init).joined(separator: " "))\""
                    + " LabelDistance=\"10\" LabelPosition=\"0\" IsDriving=\"\(constraint.isDriving ? 1 : 0)\""
                    + " IsInVirtualSpace=\"0\" IsActive=\"1\" />\n"
            )
        }
        let constraintList = "<ConstraintList count=\"\(constraints.count)\">\n" + constraints.joined() + "</ConstraintList>"

        // On the origin's plane it is square to, or else the XY plane,
        // and from there by where its own plane is.
        var support = body.origin.xy
        var offset = plane
        for (name, rotation) in [(body.origin.xz, Self.quarterAboutX), (body.origin.yz, Self.third)] {
            let within = Placement(position: .zero, rotation: rotation).inverse.then(plane)
            if simd_length(within.rotation.imag) < 1e-9 {
                support = name
                offset = within
            }
        }
        let name = document.add("Sketcher::SketchObject", named: feature.shortName, label: feature.label, [
            .linkSubs("AttachmentSupport", [(support, "")]), .choice("MapMode", 5), .placement("AttachmentOffset", offset),
            .placement("Placement", plane),
            Property(name: "Geometry", type: "Part::PropertyGeometryList", body: geometry),
            Property(name: "Constraints", type: "Sketcher::PropertyConstraintList", body: constraintList),
            .bool("Visibility", feature.isShown),
        ])
        document.touch(name)
        body.group.append(name)
        body.sketches[id] = name
        objects[id] = name
        return name
    }

    // MARK: Pads and pockets

    private mutating func extrusion(_ feature: Feature, _ extrude: Feature.Extrude, in body: inout Body) throws {
        let isPocket = extrude.operation == .cut
        guard (extrude.operation == .new) == (body.previous == nil) else {
            throw Unsaid("It does not build on the solid before it in its body.")
        }
        guard extrude.regions.isEmpty else { throw Unsaid("It sweeps some regions of its sketch, and FreeCAD sweeps a sketch whole.") }
        guard extrude.startFace == nil, extrude.startDatum == nil, extrude.startPlane == nil else {
            throw Unsaid("It starts at a face or a plane, which FreeCAD would name by number.")
        }
        // FreeCAD's kinds of extent, by their place in its list for each.
        func kind(_ extent: Feature.Extrude.Extent) throws -> (type: Int, length: Double) {
            switch extent {
            case let .length(length):
                guard length > 0 else { throw Unsaid("Its length is not more than zero.") }
                return (0, length)
            case .throughAll where isPocket: return (1, 0)
            case .toLast where !isPocket: return (1, 0)
            case .toFirst: return (2, 0)
            case .toShape: return (5, 0)
            case .throughAll: throw Unsaid("It is added through all, which a FreeCAD pad is not.")
            case .toLast: throw Unsaid("It is cut up to the last face, which a FreeCAD pocket is not.")
            case .toPlane: return (3, 0)
            case .toFace: throw Unsaid("It goes up to a face, which FreeCAD would name by number.")
            }
        }
        let across = across(feature.id, in: body)
        /// The plane a side goes up to, for FreeCAD to point at.
        func end(_ plane: Feature.Extrude.StartPlane?, _ name: String, in body: inout Body) throws -> Property {
            guard let plane, simd_length(plane.normal) > 1e-12 else { throw Unsaid("The plane it goes up to was not found.") }
            let found = self.plane(
                through: across.place(plane.origin), normal: across.rotation.act(plane.normal), for: feature, in: &body
            )
            return .linkSub(name, found, [""])
        }
        let first = try kind(extrude.extent)
        if extrude.operation == .new, first.type != 0 { throw Unsaid("It goes up to a solid it has none of.") }
        var properties: [Property] = [.choice("Type", first.type), .bool("Refine", true)]
        if let direction = extrude.direction, simd_length(direction) > 1e-12 {
            // A way of its own is the way it goes, pad or pocket.
            let way = across.rotation.act(simd_normalize(direction)) * (extrude.isReversed ? -1 : 1)
            properties += [
                .bool("UseCustomVector", true), .vector("Direction", way), .bool("Reversed", false),
                .bool("AlongSketchNormal", !extrude.isLengthAlongDirection),
            ]
        } else {
            properties.append(.bool("Reversed", extrude.isReversed != isPocket))
        }
        if first.type == 3 { properties.append(try end(extrude.endPlane, "UpToFace", in: &body)) }
        if first.type == 0 {
            properties.append(.length("Length", first.length))
            if extrude.taper != 0 { properties.append(.angle("TaperAngle", extrude.taper)) }
        } else if extrude.offset != 0 {
            guard extrude.extent.takesOffset else { throw Unsaid("It ends off the solid it goes up to.") }
            properties.append(.length("Offset", extrude.offset))
        }
        if extrude.isSymmetric {
            properties += [.choice("SideType", 2), .bool("Midplane", true)]
        } else if extrude.isTwoSided {
            let second = try kind(extrude.secondExtent)
            guard second.type != 5 else { throw Unsaid("Its second side goes up to the solid itself.") }
            properties += [.choice("SideType", 1), .choice("Type2", second.type)]
            if second.type == 3 { properties.append(try end(extrude.behindPlane, "UpToFace2", in: &body)) }
            if second.type == 0 {
                properties.append(.length("Length2", second.length))
                if extrude.taperBehind != 0 { properties.append(.angle("TaperAngle2", extrude.taperBehind)) }
            } else if extrude.offsetBehind != 0 {
                properties.append(.length("Offset2", extrude.offsetBehind))
            }
        }
        if extrude.startOffset != 0 {
            properties += [.choice("StartType", 1), .length("StartOffset", extrude.startOffset)]
        }
        let profile = try sketch(extrude.sketch, in: &body)
        properties.append(.linkSub("Profile", profile))
        _ = add(isPocket ? "PartDesign::Pocket" : "PartDesign::Pad", for: feature, in: &body, properties)
    }

    // MARK: Revolutions and grooves

    private mutating func revolution(_ feature: Feature, _ revolve: Feature.Revolve, in body: inout Body) throws {
        let isGroove = revolve.operation == .cut
        guard (revolve.operation == .new) == (body.previous == nil) else {
            throw Unsaid("It does not build on the solid before it in its body.")
        }
        guard revolve.regions.isEmpty else { throw Unsaid("It turns some regions of its sketch, and FreeCAD turns a sketch whole.") }
        guard revolve.upTo == nil else { throw Unsaid("It turns up to a face, which FreeCAD would name by number.") }
        guard revolve.angle > 0, revolve.angle <= 360 else { throw Unsaid("Its angle is not between 0° and 360°.") }
        let profile = try sketch(revolve.sketch, in: &body)
        let axis = try self.axis(revolve.axis, of: feature, profile: profile, in: &body)
        var properties: [Property] = [
            axis, .linkSub("Profile", profile), .angle("Angle", revolve.angle), .bool("Reversed", revolve.isReversed),
            .bool("Refine", true),
        ]
        if revolve.isSymmetric {
            properties += [.choice("SideType", 2), .bool("Midplane", true)]
        } else if revolve.angleBehind != 0 {
            properties += [.choice("SideType", 1), .choice("Type2", 0), .angle("Angle2", revolve.angleBehind)]
        }
        _ = add(isGroove ? "PartDesign::Groove" : "PartDesign::Revolution", for: feature, in: &body, properties)
    }

    /// The line a revolution or a helix turns about, for FreeCAD to point
    /// at: its sketch's axis, or a line of the body.
    private mutating func axis(
        _ axis: Feature.Revolve.Axis, of feature: Feature, profile: String, in body: inout Body
    ) throws -> Property {
        switch axis {
        case .sketchY: return .linkSub("ReferenceAxis", profile, ["V_Axis"])
        case .sketchX: return .linkSub("ReferenceAxis", profile, ["H_Axis"])
        case let .line(origin, direction):
            guard simd_length(direction) > 1e-12 else { throw Unsaid("The line it turns about has no direction.") }
            let across = across(feature.id, in: body)
            let found = line(
                through: across.place(origin), along: across.rotation.act(direction), isPlaced: true, mayReverse: false,
                for: feature, in: &body
            )
            return .linkSub("ReferenceAxis", found.name, [""])
        case .datum:
            throw Unsaid("The datum axis it turns about was not found.")
        }
    }

    // MARK: Helices

    private mutating func helix(_ feature: Feature, _ helix: Feature.Helix, in body: inout Body) throws {
        guard (helix.operation == .new) == (body.previous == nil) else {
            throw Unsaid("It does not build on the solid before it in its body.")
        }
        guard helix.regions.isEmpty else { throw Unsaid("It screws some regions of its sketch, and FreeCAD screws a sketch whole.") }
        guard helix.growth == 0 else { throw Unsaid("It moves out from its axis as it turns.") }
        guard helix.pitch > 0, helix.turns > 0 else { throw Unsaid("Its pitch or its turns are not more than zero.") }
        let profile = try sketch(helix.sketch, in: &body)
        let axis = try self.axis(helix.axis, of: feature, profile: profile, in: &body)
        // By pitch and turns, the second of FreeCAD's ways of saying one.
        _ = add(helix.operation == .cut ? "PartDesign::SubtractiveHelix" : "PartDesign::AdditiveHelix", for: feature, in: &body, [
            axis, .linkSub("Profile", profile), .choice("Mode", 1), .length("Pitch", helix.pitch),
            .float("Turns", helix.turns, "App::PropertyFloatConstraint"), .length("Height", helix.height),
            .bool("LeftHanded", helix.isLeftHanded), .bool("Reversed", helix.isReversed), .bool("Refine", true),
        ])
    }

    // MARK: Mirrors and patterns

    /// The kinds of FreeCAD feature a mirror or a pattern can repeat:
    /// those that add or take away a shape of their own.
    private static let repeated: Set<String> = [
        "PartDesign::Pad", "PartDesign::Pocket", "PartDesign::Revolution", "PartDesign::Groove", "PartDesign::Hole",
        "PartDesign::AdditiveHelix", "PartDesign::SubtractiveHelix",
    ]

    /// What a mirror or a pattern repeats, as FreeCAD's Originals: none
    /// for the whole solid.
    private func originals(_ sources: [UUID], isWhole: Bool, in body: Body) throws -> [String] {
        guard body.previous != nil else { throw Unsaid("It has no solid before it in its body.") }
        if isWhole { return [] }
        guard !sources.isEmpty else { throw Unsaid("It repeats nothing.") }
        return try sources.map { id in
            guard let name = objects[id], body.group.contains(name), Self.repeated.contains(document[name].type) else {
                throw Unsaid("It repeats \(byID[id]?.label ?? "a feature"), which is not written as a FreeCAD feature it could repeat.")
            }
            return name
        }
    }

    private mutating func mirrored(_ feature: Feature, _ mirrored: Feature.Mirrored, in body: inout Body) throws {
        let originals = try originals(mirrored.sources, isWhole: mirrored.isWholeSolid, in: body)
        guard simd_length(mirrored.normal) > 1e-12 else { throw Unsaid("The plane it mirrors in has no normal.") }
        let across = across(feature.id, in: body)
        let plane = plane(
            through: across.place(mirrored.origin), normal: across.rotation.act(mirrored.normal), for: feature, in: &body
        )
        _ = add("PartDesign::Mirrored", for: feature, in: &body, [
            .links("Originals", originals), .linkSub("MirrorPlane", plane, [""]),
            .choice("TransformMode", mirrored.isWholeSolid ? 1 : 0), .bool("Refine", true),
        ])
    }

    private mutating func linearPattern(_ feature: Feature, _ pattern: Feature.LinearPattern, in body: inout Body) throws {
        guard !pattern.isApart else { throw Unsaid("Its copies stand beside its body, as a body of their own.") }
        let originals = try originals(pattern.sources, isWhole: pattern.isWholeSolid, in: body)
        let across = across(feature.id, in: body)
        var properties: [Property] = [
            .links("Originals", originals), .choice("TransformMode", pattern.isWholeSolid ? 1 : 0), .bool("Refine", true),
        ]
        // Each row by the gap between its copies, FreeCAD's Spacing.
        for (run, suffix) in [(pattern.first, ""), (pattern.second, "2")] {
            guard let run else { continue }
            guard run.spacings == nil else { throw Unsaid("Its copies are not evenly spaced.") }
            guard run.count >= 1, run.spacing != 0, simd_length(run.direction) > 1e-12 else {
                throw Unsaid("A row of it has no direction or no gap.")
            }
            let way = across.rotation.act(run.direction) * (run.spacing < 0 ? -1 : 1)
            let found = line(through: .zero, along: way, isPlaced: false, mayReverse: true, for: feature, in: &body)
            properties += [
                .linkSub("Direction" + suffix, found.name, [""]), .bool("Reversed" + suffix, found.isReversed),
                .choice("Mode" + suffix, 1), .length("Offset" + suffix, abs(run.spacing)),
                .integer("Occurrences" + suffix, run.count, "App::PropertyIntegerConstraint"),
            ]
        }
        _ = add("PartDesign::LinearPattern", for: feature, in: &body, properties)
    }

    private mutating func polarPattern(_ feature: Feature, _ pattern: Feature.PolarPattern, in body: inout Body) throws {
        guard !pattern.isApart else { throw Unsaid("Its copies stand beside its body, as a body of their own.") }
        let originals = try originals(pattern.sources, isWhole: pattern.isWholeSolid, in: body)
        guard pattern.angles == nil else { throw Unsaid("Its copies are not evenly spaced.") }
        guard pattern.count >= 1, pattern.step != 0, simd_length(pattern.axis) > 1e-12 else {
            throw Unsaid("It has no axis or no angle.")
        }
        let across = across(feature.id, in: body)
        let found = line(
            through: across.place(pattern.origin), along: across.rotation.act(pattern.axis) * (pattern.angle < 0 ? -1 : 1),
            isPlaced: true, mayReverse: true, for: feature, in: &body
        )
        // By the angle between its copies, FreeCAD's Spacing.
        _ = add("PartDesign::PolarPattern", for: feature, in: &body, [
            .links("Originals", originals), .linkSub("Axis", found.name, [""]), .bool("Reversed", found.isReversed),
            .choice("Mode", 1), .angle("Offset", abs(pattern.step)),
            .integer("Occurrences", pattern.count, "App::PropertyIntegerConstraint"),
            .choice("TransformMode", pattern.isWholeSolid ? 1 : 0), .bool("Refine", true),
        ])
    }

    // MARK: Lines and planes of the body

    /// What brings a feature's own coordinates into those its body is
    /// written in.
    private func across(_ id: UUID, in body: Body) -> Placement {
        (frames[body.base] ?? .identity).inverse.then(frames[id] ?? .identity)
    }

    /// The turn that brings Z onto `direction`.
    private static func turn(zTo direction: SIMD3<Double>) -> simd_quatd {
        let along = simd_normalize(direction)
        if along.z < -1 + 1e-12 { return simd_quatd(angle: .pi, axis: SIMD3(1, 0, 0)) }
        if along.z > 1 - 1e-12 { return none }
        return simd_quatd(from: SIMD3(0, 0, 1), to: along)
    }

    /// A line of the body for FreeCAD to point at, in the body's
    /// coordinates: one of the body's own axes where it lies along one,
    /// and else a datum line written for `feature`. Where it is only a
    /// direction (`isPlaced` false) any axis that runs its way will do.
    /// `isReversed` is that it runs against the axis found, which is only
    /// allowed where what points at it can say so (`mayReverse`).
    private mutating func line(
        through origin: SIMD3<Double>, along direction: SIMD3<Double>, isPlaced: Bool, mayReverse: Bool,
        for feature: Feature, in body: inout Body
    ) -> (name: String, isReversed: Bool) {
        let along = simd_normalize(direction)
        for (name, own) in [
            (body.origin.xAxis, SIMD3<Double>(1, 0, 0)), (body.origin.yAxis, SIMD3(0, 1, 0)), (body.origin.zAxis, SIMD3(0, 0, 1)),
        ] {
            let dot = simd_dot(along, own)
            guard abs(dot) > 1 - 1e-12, dot > 0 || mayReverse else { continue }
            if isPlaced, simd_length(simd_cross(origin, own)) > 1e-9 { continue }
            return (name, dot < 0)
        }
        // Attached to the XY plane as it lies, and from there by its own
        // placement, its Z along the line.
        let at = Placement(position: isPlaced ? origin : .zero, rotation: Self.turn(zTo: along))
        let name = document.add("PartDesign::Line", named: feature.shortName + "_Axis", label: "\(feature.label) Axis", [
            .linkSubs("AttachmentSupport", [(body.origin.xy, "")]), .choice("MapMode", 18),
            .placement("AttachmentOffset", at), .placement("Placement", at), .bool("Visibility", false),
        ])
        document.touch(name)
        body.group.append(name)
        return (name, false)
    }

    /// A plane of the body for FreeCAD to point at, in the body's
    /// coordinates: one of the body's own where it is one, and else a
    /// datum plane written for `feature`.
    private mutating func plane(
        through origin: SIMD3<Double>, normal: SIMD3<Double>, for feature: Feature, in body: inout Body
    ) -> String {
        let normal = simd_normalize(normal)
        for (name, own) in [
            (body.origin.xy, SIMD3<Double>(0, 0, 1)), (body.origin.xz, SIMD3(0, 1, 0)), (body.origin.yz, SIMD3(1, 0, 0)),
        ] where simd_length(simd_cross(normal, own)) < 1e-9 && abs(simd_dot(origin, own)) < 1e-9 {
            return name
        }
        let at = Placement(position: origin, rotation: Self.turn(zTo: normal))
        let name = document.add("PartDesign::Plane", named: feature.shortName + "_Plane", label: "\(feature.label) Plane", [
            .linkSubs("AttachmentSupport", [(body.origin.xy, "")]), .choice("MapMode", 5),
            .placement("AttachmentOffset", at), .placement("Placement", at), .bool("Visibility", false),
        ])
        document.touch(name)
        body.group.append(name)
        return name
    }

    // MARK: Holes

    private mutating func hole(_ feature: Feature, _ hole: Feature.Hole, in body: inout Body) throws {
        guard body.previous != nil else { throw Unsaid("It has no solid before it in its body to drill.") }
        if hole.startsAtEntry, hole.depth != nil || hole.mouth != .plain || hole.taper != 0 {
            throw Unsaid("It is measured from where it goes into the body, which a FreeCAD hole, measured from its sketch, does not say.")
        }
        if hole.thread?.isModeled == true { throw Unsaid("Its thread is cut, to a size FreeCAD looks up for itself.") }
        let profile = try sketch(hole.sketch, in: &body)
        var properties: [Property] = [
            .linkSub("Profile", profile), .length("Diameter", hole.diameter), .bool("Reversed", hole.isReversed),
            .bool("Refine", true), .bool("Threaded", false), .choice("ThreadType", 0),
            // At the sketch's points as at its circles and arcs, as here: a
            // hole that does not say is read as one older than points.
            .integer("BaseProfileType", 7),
        ]
        if let depth = hole.depth {
            properties += [.choice("DepthType", 0), .length("Depth", hole.isDepthToTip ? depth + hole.pointLength : depth)]
            if let point = hole.point {
                properties += [.choice("DrillPoint", 1), .angle("DrillPointAngle", point), .bool("DrillForDepth", hole.isDepthToTip)]
            } else {
                properties.append(.choice("DrillPoint", 0))
            }
        } else {
            properties += [.choice("DepthType", 1), .choice("DrillPoint", 0)]
        }
        if hole.taper != 0 { properties += [.bool("Tapered", true), .angle("TaperedAngle", 90 - hole.taper)] }
        switch hole.mouth {
        case .plain:
            properties.append(.choice("HoleCutType", 0))
        case let .counterbore(diameter, depth):
            properties += [.choice("HoleCutType", 1), .length("HoleCutDiameter", diameter), .length("HoleCutDepth", depth)]
        case let .countersink(diameter, angle):
            properties += [.choice("HoleCutType", 2), .length("HoleCutDiameter", diameter), .angle("HoleCutCountersinkAngle", angle)]
        case let .counterdrill(diameter, depth, angle):
            properties += [
                .choice("HoleCutType", 3), .length("HoleCutDiameter", diameter), .length("HoleCutDepth", depth),
                .angle("HoleCutCountersinkAngle", angle),
            ]
        }
        if hole.mouth != .plain { properties.append(.bool("HoleCutCustomValues", true)) }
        _ = add("PartDesign::Hole", for: feature, in: &body, properties)
    }

    // MARK: Primitives and booleans

    /// A primitive a body starts from: FreeCAD's additive one, placed
    /// from the XY plane by where FreeCAD places one of its kind.
    private mutating func primitive(
        _ feature: Feature, _ kind: String, at placement: Placement, in body: inout Body, _ sizes: [Property]
    ) throws {
        guard body.previous == nil else { throw Unsaid("It does not start its body.") }
        _ = add("PartDesign::Additive\(kind)", for: feature, in: &body, sizes + [
            .linkSubs("AttachmentSupport", [(body.origin.xy, "")]), .choice("MapMode", 5),
            .placement("AttachmentOffset", placement), .placement("Placement", placement), .bool("Refine", true),
        ])
        body.local = placement
    }

    /// A boolean of bodies: each tool written as a body of its own, which
    /// FreeCAD's Boolean then holds.
    private mutating func boolean(_ feature: Feature, _ boolean: Feature.Boolean, in body: inout Body) throws {
        guard body.previous != nil else { throw Unsaid("It has no solid before it in its body.") }
        guard !boolean.tools.isEmpty else { throw Unsaid("It has no tools.") }
        var tools = [String]()
        for tool in boolean.tools {
            // Where this body was built, and from there where it stands.
            let within = body.placement.then((frames[body.base] ?? .identity).inverse)
            guard let made = bodyOfTip[tool], written[made.base] == nil,
                  let name = write(made, isShown: false, isHeld: false, within: within)
            else {
                throw Unsaid("One of its tools is not a body of its own.")
            }
            tools.append(name)
        }
        let type: Int
        switch boolean.operation {
        case .union: type = 0
        case .cut: type = 1
        case .intersect: type = 2
        }
        _ = add("PartDesign::Boolean", for: feature, in: &body, [
            .choice("Type", type), .links("Group", tools), .bool("Refine", true), .bool("UseLegacyBodyPlacement", false),
        ])
    }
}

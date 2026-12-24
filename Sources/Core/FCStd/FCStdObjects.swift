// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

/// A FreeCAD document's objects and their properties, read from
/// `Document.xml` and nothing else.
///
/// This is the parametric half of an `.FCStd`: what each object is and the
/// numbers and links that define it. The other half — the OpenCascade BREP
/// each object last computed to — is in files beside it, which `shapeFile`
/// names and the importer reads only for what the properties cannot rebuild.
struct FCStdObjects {
    struct Element {
        var tag: String
        var attributes: [String: String]
    }

    /// One property: its declared type, and every element inside it, in
    /// document order. Flat on purpose — FreeCAD's property XML is shallow,
    /// and each kind is read by looking for the one or two tags it uses.
    struct Property {
        var type: String
        var elements: [Element] = []

        func first(_ tag: String) -> Element? { elements.first { $0.tag == tag } }
        func all(_ tag: String) -> [Element] { elements.filter { $0.tag == tag } }
    }

    /// The numbers in a list FreeCAD wrote to a file of its own: how many,
    /// as four bytes, then each, as eight (or, from a file written at
    /// single precision, four), all least significant byte first.
    static func numbers(in data: Data) -> [Double]? {
        let bytes = [UInt8](data)
        guard bytes.count >= 4 else { return nil }
        let count = (0..<4).reduce(0) { $0 | Int(bytes[$1]) << (8 * $1) }
        guard count > 0 else { return [] }
        let width = (bytes.count - 4) / count
        guard (width == 8 || width == 4), bytes.count == 4 + width * count else { return nil }
        return (0..<count).map { index in
            let start = 4 + index * width
            let bits = (0..<width).reduce(UInt64(0)) { $0 | UInt64(bytes[start + $1]) << (8 * UInt64($1)) }
            return width == 8 ? Double(bitPattern: bits) : Double(Float(bitPattern: UInt32(bits)))
        }
    }

    struct Object {
        var name: String
        var type: String
        var properties: [String: Property] = [:]

        func double(_ property: String) -> Double? {
            properties[property]?.first("Float")?.attributes["value"].flatMap(Double.init)
        }

        /// A list of numbers, when the file holds it inline. FreeCAD usually
        /// writes one to a binary file beside Document.xml, which is not
        /// read; that gives an empty list here.
        func doubles(_ property: String) -> [Double] {
            properties[property]?.all("F").compactMap { $0.attributes["v"].flatMap(Double.init) } ?? []
        }

        /// The binary file beside Document.xml that holds a list of numbers
        /// a property keeps, where FreeCAD wrote it to one (see
        /// `FCStdObjects.numbers(in:)`).
        func listFile(_ property: String) -> String? {
            properties[property]?.first("FloatList")?.attributes["file"].flatMap { $0.isEmpty ? nil : $0 }
        }

        func integer(_ property: String) -> Int? {
            properties[property]?.first("Integer")?.attributes["value"].flatMap(Int.init)
        }

        func bool(_ property: String) -> Bool? {
            properties[property]?.first("Bool")?.attributes["value"].map { $0 == "true" }
        }

        func string(_ property: String) -> String? {
            properties[property]?.first("String")?.attributes["value"]
        }

        /// The choice an enumeration is set to, by its name, where the file
        /// lists the names: an add-on's own enumerations do.
        func choice(_ property: String) -> String? {
            guard let property = properties[property],
                  let index = property.first("Integer")?.attributes["value"].flatMap(Int.init)
            else { return nil }
            let names = property.all("Enum").compactMap { $0.attributes["value"] }
            return names.indices.contains(index) ? names[index] : nil
        }

        var label: String {
            let label = string("Label") ?? ""
            return label.isEmpty ? name : label
        }

        func vector(_ property: String) -> SIMD3<Double>? {
            guard let a = properties[property]?.first("PropertyVector")?.attributes,
                  let x = a["valueX"].flatMap(Double.init),
                  let y = a["valueY"].flatMap(Double.init),
                  let z = a["valueZ"].flatMap(Double.init)
            else { return nil }
            return SIMD3(x, y, z)
        }

        func placement(_ property: String = "Placement") -> Placement? {
            guard let a = properties[property]?.first("PropertyPlacement")?.attributes else { return nil }
            func number(_ key: String) -> Double { a[key].flatMap(Double.init) ?? 0 }
            let rotation = simd_quatd(ix: number("Q0"), iy: number("Q1"), iz: number("Q2"), r: a["Q3"].flatMap(Double.init) ?? 1)
            return Placement(position: SIMD3(number("Px"), number("Py"), number("Pz")), rotation: rotation)
        }

        /// A single link's target, from `Link` or `LinkSub`, or from an
        /// `XLink` into this document, which is how an `App::Link` says
        /// what it shows.
        func link(_ property: String) -> String? {
            guard let property = properties[property] else { return nil }
            var value = property.first("Link")?.attributes["value"] ?? property.first("LinkSub")?.attributes["value"]
            if value == nil, externalFile(property) == nil { value = property.first("XLink")?.attributes["name"] }
            return value.flatMap { $0.isEmpty ? nil : $0 }
        }

        /// The path an `XLink` names below its target, as a link dragged
        /// from inside a part says what it shows: the objects it goes
        /// through, outermost first, each written with a dot after it
        /// (`Inner.Box.`), and what of the last it names, where it names
        /// one (`Face1`), or empty. Empty throughout for the target whole.
        func linkPath(_ property: String) -> (objects: [String], element: String) {
            guard let sub = properties[property]?.first("XLink")?.attributes["sub"], !sub.isEmpty else { return ([], "") }
            var parts = sub.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
            let element = parts.removeLast()
            return (parts.filter { !$0.isEmpty }, element)
        }

        /// The other document an `XLink` points into, where it points out
        /// of this one.
        func externalFile(_ property: String) -> String? {
            properties[property].flatMap { externalFile($0) }
        }

        private func externalFile(_ property: Property) -> String? {
            property.first("XLink")?.attributes["file"].flatMap { $0.isEmpty ? nil : $0 }
        }

        /// The sub-elements a `LinkSub` names on its target ("Face5", "V_Axis").
        func linkSubs(_ property: String) -> [String] {
            guard let property = properties[property] else { return [] }
            let subs = property.all("Sub").compactMap { $0.attributes["value"] }.filter { !$0.isEmpty }
            // A LinkSubList writes each as an attribute of its Link instead.
            return subs + property.all("Link").compactMap { $0.attributes["sub"] }.filter { !$0.isEmpty }
        }

        /// Each target of a `LinkSubList`: the object, and the sub-element
        /// of it that is named, empty for the object whole.
        func linkList(_ property: String) -> [(object: String, sub: String)] {
            guard let property = properties[property] else { return [] }
            return property.all("Link").compactMap { link in
                guard let object = link.attributes["obj"], !object.isEmpty else { return nil }
                return (object, link.attributes["sub"] ?? "")
            }
        }

        /// Every target of an `XLinkSubList`, as a SubShapeBinder says
        /// what it binds: the object, the file it is in where that is
        /// another, and each path below it (`Pad.Face6`, `Sketch.`), or
        /// one empty path for the object itself.
        func xlinkSubs(_ property: String) -> [(object: String, file: String?, subs: [String])] {
            // The elements are flat: a link's own paths, where it has more
            // than one, are the Subs after it.
            var found = [(object: String, file: String?, subs: [String])]()
            for element in properties[property]?.elements ?? [] {
                switch element.tag {
                case "XLink":
                    guard let name = element.attributes["name"], !name.isEmpty else { continue }
                    let file = element.attributes["file"].flatMap { $0.isEmpty ? nil : $0 }
                    found.append((name, file, element.attributes["sub"].map { [$0] } ?? []))
                case "Sub" where !found.isEmpty:
                    if let value = element.attributes["value"] { found[found.count - 1].subs.append(value) }
                default:
                    break
                }
            }
            return found.map { ($0.object, $0.file, $0.subs.isEmpty ? [""] : $0.subs) }
        }

        /// Every target of a `LinkList` or `LinkSubList`.
        /// Each link of a `LinkSubList`, in order: the object, the part of
        /// it (`Edge22`) and, from FreeCAD 1.0, what it calls that part for
        /// good (the shadow, `;#7772:5e;…,E.Edge22`), or empty.
        func linkTargets(_ property: String) -> [(object: String, sub: String, shadow: String)] {
            (properties[property]?.all("Link") ?? []).compactMap { link in
                guard let object = link.attributes["obj"], !object.isEmpty else { return nil }
                return (object, link.attributes["sub"] ?? "", link.attributes["shadow"] ?? "")
            }
        }

        func links(_ property: String) -> [String] {
            (properties[property]?.all("Link") ?? [])
                .compactMap { $0.attributes["value"] ?? $0.attributes["obj"] }
                .filter { !$0.isEmpty }
        }

        var hasShape: Bool {
            properties["Shape"]?.first("Part") != nil
        }

        /// The file beside Document.xml that holds the shape OpenCascade
        /// last computed for it, where it has one.
        var shapeFile: String? { shapeFile("Shape") }

        /// The file that holds the shape a property of it keeps: `Shape`, or
        /// a PartDesign feature's `AddSubShape`, what it added or took away
        /// by itself.
        func shapeFile(_ property: String) -> String? {
            properties[property]?.first("Part")?.attributes["file"].flatMap { $0.isEmpty ? nil : $0 }
        }
    }

    /// One piece of a sketch as FreeCAD stores it: already solved, so its
    /// coordinates are where the constraints put it.
    struct Geometry {
        enum Shape {
            case line(SIMD2<Double>, SIMD2<Double>)
            case circle(center: SIMD2<Double>, radius: Double)
            case arc(center: SIMD2<Double>, radius: Double, start: Double, end: Double)
            /// A whole ellipse, its long axis turned `rotation` from the
            /// sketch's X.
            case ellipse(center: SIMD2<Double>, major: Double, minor: Double, rotation: Double)
            case point(SIMD2<Double>)
            /// A B-spline by its poles: `Part::GeomBSplineCurve`.
            case bspline(SketchBSpline)
            /// A kind this build does not turn into a profile.
            case other(String)
        }

        /// Its position in the sketch's list, which is how FreeCAD refers to it.
        var index: Int
        var shape: Shape
        var isConstruction: Bool
        /// For a piece of `ExternalGeo`: what it is the projection of, as
        /// FreeCAD 1.0 names it (`Pad012.;#418:5e;…,E`), which is the
        /// object and the shadow of the link it came from; empty for none.
        var ref = ""
        /// And how it stands: bit 0 (1) set means it is part of the
        /// sketch's outline, as its own edges are, and not construction
        /// (FreeCAD 1.0's "defining" external geometry); bit 3 (8) that
        /// FreeCAD could no longer find what it projects.
        var externalFlags = 0

        /// It is of the outline, not construction.
        var isDefining: Bool { externalFlags & 1 != 0 }
        /// FreeCAD had lost what it projects already.
        var isMissing: Bool { externalFlags & 8 != 0 }
    }

    var objects: [Object] = []
    /// FreeCAD's version, as the file states it.
    var programVersion = ""

    func object(_ name: String?) -> Object? {
        guard let name else { return nil }
        return index[name].map { objects[$0] }
    }

    private var index: [String: Int] = [:]

    init(xml: Data) throws {
        let delegate = Delegate()
        let parser = XMLParser(data: xml)
        parser.delegate = delegate
        guard parser.parse() else {
            let reason = parser.parserError?.localizedDescription ?? "it is not well-formed"
            throw KernelError("Document.xml could not be read: \(reason).")
        }
        programVersion = delegate.programVersion
        objects = delegate.order.compactMap { name in
            delegate.objects[name]
        }
        for (position, object) in objects.enumerated() { index[object.name] = position }
    }

    /// FreeCAD's constraint kinds, in the order its file numbers them.
    private static let constraintTypes = [
        "None", "Coincident", "Horizontal", "Vertical", "Parallel", "Tangent", "Distance", "DistanceX",
        "DistanceY", "Angle", "Perpendicular", "Radius", "Equal", "PointOnObject", "Symmetric",
        "InternalAlignment", "SnellsLaw", "Block", "Diameter", "Weight",
    ]

    /// FreeCAD's internal alignments of a B-spline, by its number for each:
    /// a circle on a pole and a point on a knot. Each is kept as a kind of
    /// its own, its value the pole or the knot, counted from zero.
    private static let alignments = [9: "BSplineControlPoint", 10: "BSplineKnotPoint"]

    /// A sketch's Constraints property, as written: positions are FreeCAD's,
    /// which count construction geometry and points along with the rest.
    static func constraints(of object: Object) -> [SketchConstraint] {
        guard let property = object.properties["Constraints"] else { return [] }
        return property.elements.filter { $0.tag == "Constrain" }.map { element in
            let a = element.attributes
            func integer(_ key: String) -> Int? { a[key].flatMap(Int.init) }
            let type = integer("Type").flatMap { constraintTypes.indices.contains($0) ? constraintTypes[$0] : nil }
            var elements = [SketchElement]()
            for (geometry, position) in [("First", "FirstPos"), ("Second", "SecondPos"), ("Third", "ThirdPos")] {
                guard let index = integer(geometry), index != Int(SketchElement.noGeometry) else { break }
                let point = SketchElement.Point(rawValue: Int32(integer(position) ?? 0)) ?? .curve
                elements.append(SketchElement(geometry: index, point: point))
            }
            if type == "InternalAlignment", let alignment = integer("InternalAlignmentType").flatMap({ alignments[$0] }) {
                return SketchConstraint(
                    type: alignment, name: a["Name"] ?? "", value: Double(integer("InternalAlignmentIndex") ?? 0),
                    elements: elements
                )
            }
            return SketchConstraint(
                type: type ?? "Unknown", name: a["Name"] ?? "",
                value: a["Value"].flatMap(Double.init) ?? 0,
                isDriving: a["IsDriving"] != "0", elements: elements
            )
        }
    }

    /// The x direction OpenCascade's `gp_Ax2` takes for the normal `n`,
    /// which FreeCAD measures an ellipse's AngleXU from and rebuilds it by:
    /// worked out the way OpenCascade does, from the smallest of the
    /// normal's parts, down to the rounding in them that FreeCAD writes.
    static func ellipseX(_ n: SIMD3<Double>) -> SIMD3<Double> {
        let (a, b, c) = (abs(n.x), abs(n.y), abs(n.z))
        if b <= a, b <= c { return a > c ? SIMD3(-n.z, 0, n.x) : SIMD3(n.z, 0, -n.x) }
        if a <= b, a <= c { return b > c ? SIMD3(0, -n.z, n.y) : SIMD3(0, n.z, -n.y) }
        return a > b ? SIMD3(-n.y, n.x, 0) : SIMD3(n.y, -n.x, 0)
    }

    /// The pieces of a sketch's Geometry property.
    ///
    /// `ExternalGeo` is the other list a sketch keeps, from FreeCAD 1.0: its
    /// two axes, then the edges of other objects as they project onto its
    /// plane. A constraint names the piece at position k there as -(k + 1).
    static func geometry(of object: Object, property name: String = "Geometry") -> [Geometry] {
        guard let property = object.properties[name] else { return [] }
        var out = [Geometry]()
        var current: (shape: Geometry.Shape?, type: String, construction: Bool, ref: String, flags: Int)?
        // A B-spline's parts as they are read, one element at a time.
        var spline: (degree: Int, periodic: Bool, poles: [SIMD2<Double>], weights: [Double], knots: [Double], counts: [Int])?

        func close() {
            if let s = spline {
                current?.shape = .bspline(SketchBSpline(
                    degree: s.degree, poles: s.poles, weights: s.weights, knots: s.knots, multiplicities: s.counts,
                    periodic: s.periodic
                ))
                spline = nil
            }
            guard let item = current else { return }
            out.append(Geometry(
                index: out.count,
                shape: item.shape ?? .other(item.type.replacingOccurrences(of: "Part::Geom", with: "")),
                isConstruction: item.construction, ref: item.ref, externalFlags: item.flags
            ))
            current = nil
        }
        func number(_ attributes: [String: String], _ key: String) -> Double {
            attributes[key].flatMap(Double.init) ?? 0
        }

        for element in property.elements {
            let a = element.attributes
            switch element.tag {
            case "Geometry":
                close()
                current = (nil, a["type"] ?? "", false, a["ref"] ?? "", 0)
            case "Construction":
                if a["value"] == "1" { current?.construction = true }
            case "GeoExtension" where a["type"] == "Sketcher::ExternalGeometryExtension":
                if let ref = a["Ref"], !ref.isEmpty { current?.ref = ref }
                current?.flags = a["Flags"].flatMap(Int.init) ?? 0
            case "GeoExtension":
                // From 0.19 the flag is a bit in geometryModeFlags, written
                // most significant first: construction is bit 1.
                if let flags = a["geometryModeFlags"], flags.count >= 2,
                   flags[flags.index(flags.endIndex, offsetBy: -2)] == "1" {
                    current?.construction = true
                }
            case "LineSegment":
                current?.shape = .line(
                    SIMD2(number(a, "StartX"), number(a, "StartY")),
                    SIMD2(number(a, "EndX"), number(a, "EndY"))
                )
            case "Circle" where current?.type == "Part::GeomCircle":
                // A sketch's circles lie in its plane, normal along +Z.
                current?.shape = .circle(
                    center: SIMD2(number(a, "CenterX"), number(a, "CenterY")), radius: number(a, "Radius")
                )
            case "ArcOfCircle":
                // Angles are measured from the circle's own x, which AngleXU
                // turns about its normal from the x OpenCascade gives that
                // normal; it runs counter-clockwise about the normal from
                // StartAngle to EndAngle. A sketch's own arcs face +Z, where
                // that x is the sketch's; one FreeCAD projected from the far
                // side faces -Z, and runs the other way round as the sketch
                // sees it.
                let center = SIMD2(number(a, "CenterX"), number(a, "CenterY"))
                let radius = number(a, "Radius"), turn = number(a, "AngleXU")
                let (from, to) = (number(a, "StartAngle"), number(a, "EndAngle"))
                let normal = a["NormalZ"] == nil ? SIMD3<Double>(0, 0, 1)
                    : SIMD3(number(a, "NormalX"), number(a, "NormalY"), number(a, "NormalZ"))
                guard simd_length(normal) > 1e-12, normal.z < 0 else {
                    current?.shape = .arc(center: center, radius: radius, start: from + turn, end: to + turn)
                    break
                }
                let n = simd_normalize(normal), x0 = simd_normalize(ellipseX(n))
                let x = x0 * cos(turn) + simd_cross(n, x0) * sin(turn), y = simd_cross(n, x)
                func angle(_ t: Double) -> Double {
                    let along = x * cos(t) + y * sin(t)
                    return atan2(along.y, along.x)
                }
                current?.shape = .arc(center: center, radius: radius, start: angle(to), end: angle(from))
            case "Ellipse" where current?.type == "Part::GeomEllipse":
                // AngleXU turns the long axis about the ellipse's normal from
                // the x OpenCascade gives that normal, which is the sketch's X
                // for +Z but not for -Z (see `ellipseX`).
                let normal = SIMD3(number(a, "NormalX"), number(a, "NormalY"), number(a, "NormalZ"))
                let from = ellipseX(normal), turn = number(a, "AngleXU")
                guard simd_length(normal) > 1e-12, simd_length(from) > 1e-12 else { break }
                let (n, x) = (simd_normalize(normal), simd_normalize(from))
                let major = x * cos(turn) + simd_cross(n, x) * sin(turn)
                current?.shape = .ellipse(
                    center: SIMD2(number(a, "CenterX"), number(a, "CenterY")), major: number(a, "MajorRadius"),
                    minor: number(a, "MinorRadius"), rotation: atan2(major.y, major.x)
                )
            case "GeomPoint":
                current?.shape = .point(SIMD2(number(a, "X"), number(a, "Y")))
            case "BSplineCurve" where current?.type == "Part::GeomBSplineCurve":
                spline = (Int(number(a, "Degree")), a["IsPeriodic"] == "1", [], [], [], [])
            case "Pole":
                spline?.poles.append(SIMD2(number(a, "X"), number(a, "Y")))
                spline?.weights.append(a["Weight"].flatMap(Double.init) ?? 1)
            case "Knot":
                spline?.knots.append(number(a, "Value"))
                spline?.counts.append(Int(number(a, "Mult")))
            default:
                break
            }
        }
        close()
        return out
    }

    private final class Delegate: NSObject, XMLParserDelegate {
        var programVersion = ""
        var order = [String]()
        var objects = [String: Object]()

        private var inObjectData = false
        private var current: String?
        private var property: String?

        func parser(
            _ parser: XMLParser, didStartElement tag: String, namespaceURI: String?,
            qualifiedName: String?, attributes: [String: String]
        ) {
            switch tag {
            case "Document":
                programVersion = attributes["ProgramVersion"] ?? ""
            case "ObjectData":
                inObjectData = true
            case "Object":
                guard let name = attributes["name"] else { return }
                if inObjectData {
                    current = name
                } else if let type = attributes["type"] {
                    // The index before the data: every object, with its type.
                    order.append(name)
                    objects[name] = Object(name: name, type: type)
                }
            case "Property", "_Property":
                guard inObjectData, let current, let name = attributes["name"] else { return }
                property = name
                objects[current]?.properties[name] = Property(type: attributes["type"] ?? "")
            default:
                guard inObjectData, let current, let property else { return }
                objects[current]?.properties[property]?.elements.append(Element(tag: tag, attributes: attributes))
            }
        }

        func parser(
            _ parser: XMLParser, didEndElement tag: String, namespaceURI: String?, qualifiedName: String?
        ) {
            switch tag {
            case "ObjectData": inObjectData = false
            case "Object": if inObjectData { current = nil }
            case "Property", "_Property": property = nil
            default: break
            }
        }
    }
}

// MARK: Spreadsheets and expressions

extension FCStdObjects {
    /// One cell of a spreadsheet that has something in it.
    struct Cell {
        /// Where it is: `B2`.
        var address: String
        /// What was typed: a number, a calculation after `=`, or text
        /// after `'`.
        var content: String
        /// The name FreeCAD's expressions know it by, when it was given one.
        var alias: String?
    }

    /// The cells of a `Spreadsheet::Sheet`, in the file's order.
    static func cells(of object: Object) -> [Cell] {
        (object.properties["cells"]?.all("Cell") ?? []).compactMap { element in
            guard let address = element.attributes["address"] else { return nil }
            let alias = element.attributes["alias"].flatMap { $0.isEmpty ? nil : $0 }
            return Cell(address: address, content: element.attributes["content"] ?? "", alias: alias)
        }
    }

    /// What an object's properties follow: each path (`Length`,
    /// `Constraints.width`, `Placement.Base.x`) and FreeCAD's expression for it.
    static func expressions(of object: Object) -> [(path: String, text: String)] {
        (object.properties["ExpressionEngine"]?.all("Expression") ?? []).compactMap { element in
            guard let path = element.attributes["path"], let text = element.attributes["expression"],
                  !text.trimmingCharacters(in: .whitespaces).isEmpty
            else { return nil }
            return (path, text)
        }
    }
}

/// One of FreeCAD's expressions, said in Calcium where it can be.
///
/// The two are close: numbers, units, the four operations, powers and
/// brackets are written alike. What differs is how a value is named (FreeCAD's
/// `Spreadsheet.width` or `<<Label>>.width`), a few functions' names, and
/// that FreeCAD's sines take a bare number as degrees. What has no
/// counterpart (a condition, a range of cells, another object's property)
/// is refused with the reason, and the importer keeps the number instead.
struct FCStdExpression {
    struct Failure: Error {
        var why: String
    }

    private enum Kind: Equatable {
        case number, word
        /// A label between `<<` and `>>`.
        case label
        case symbol
    }

    private struct Token {
        var kind: Kind
        var text: String
        /// Whether a space came before it, so that what is written reads
        /// as it did.
        var spaced: Bool
    }

    /// What a reference is here: the words either side of its dots, and
    /// whether the first was a label. Throws when it names nothing that
    /// came across.
    var reference: (_ words: [String], _ firstIsLabel: Bool) throws -> String
    /// Whether a calculation, already in Calcium, comes to a bare number
    /// (true) or to an angle (false); nil when it is neither.
    var isBare: (String) -> Bool? = { _ in nil }

    /// FreeCAD's units that Calcium knows, by what Calcium calls them.
    private static let units: [String: String] = [
        "mm": "mm", "cm": "cm", "m": "m", "km": "km", "in": "inch", "ft": "ft",
        "deg": "deg", "rad": "rad", "°": "deg",
    ]
    /// Functions that are the same in both, and those with another name.
    private static let functions: [String: String] = [
        "sin": "sin", "cos": "cos", "tan": "tan", "asin": "asin", "acos": "acos", "atan": "atan",
        "atan2": "atan2", "sqrt": "sqrt", "exp": "exp", "abs": "abs", "min": "min", "max": "max",
        "round": "round", "floor": "floor", "ceil": "ceil", "log": "ln", "log10": "log10", "trunc": "truncate",
    ]

    func calcium(_ text: String) throws -> String {
        let tokens = try Self.tokens(text)
        guard !tokens.isEmpty else { throw Failure(why: "it is empty") }
        var at = 0
        let said = try run(tokens, &at, closing: false)
        return said.trimmingCharacters(in: .whitespaces)
    }

    private static func tokens(_ text: String) throws -> [Token] {
        var tokens = [Token]()
        let characters = Array(text)
        var at = 0
        var spaced = false
        while at < characters.count {
            let c = characters[at]
            if c.isWhitespace {
                spaced = true
                at += 1
                continue
            }
            let start = at
            var kind = Kind.symbol
            if c.isNumber || (c == "." && at + 1 < characters.count && characters[at + 1].isNumber) {
                kind = .number
                while at < characters.count, characters[at].isNumber || characters[at] == "." { at += 1 }
                // An exponent, when a digit follows it.
                if at < characters.count, characters[at] == "e" || characters[at] == "E" {
                    var after = at + 1
                    if after < characters.count, characters[after] == "+" || characters[after] == "-" { after += 1 }
                    if after < characters.count, characters[after].isNumber {
                        at = after
                        while at < characters.count, characters[at].isNumber { at += 1 }
                    }
                }
            } else if c.isLetter || c == "_" {
                kind = .word
                while at < characters.count, characters[at].isLetter || characters[at].isNumber || characters[at] == "_" {
                    at += 1
                }
            } else if c == "°" {
                kind = .word
                at += 1
            } else if c == "<", at + 1 < characters.count, characters[at + 1] == "<" {
                kind = .label
                at += 2
                while at + 1 < characters.count, !(characters[at] == ">" && characters[at + 1] == ">") { at += 1 }
                guard at + 1 < characters.count else { throw Failure(why: "a label in it is not closed") }
                tokens.append(Token(kind: .label, text: String(characters[(start + 2)..<at]), spaced: spaced))
                at += 2
                spaced = false
                continue
            } else if "+-*/^(),.".contains(c) {
                at += 1
            } else {
                let what: String = switch c {
                case "?", ":", "<", ">", "=", "!": "a condition"
                case "%": "a remainder"
                case "\"", "'": "text"
                case "#": "another document"
                case "[", "]": "a list"
                default: "\(c)"
                }
                throw Failure(why: "it has \(what) in it, which is not translated")
            }
            tokens.append(Token(kind: kind, text: String(characters[start..<at]), spaced: spaced))
            spaced = false
        }
        return tokens
    }

    /// Says the tokens from `at` on, up to a closing bracket or a comma
    /// when inside brackets, and leaves `at` on that.
    private func run(_ tokens: [Token], _ at: inout Int, closing: Bool) throws -> String {
        var said = ""
        func put(_ text: String, _ token: Token) {
            said += (token.spaced && !said.isEmpty ? " " : "") + text
        }
        while at < tokens.count {
            let token = tokens[at]
            switch token.kind {
            case .number:
                put(token.text, token)
                at += 1
            case .symbol:
                switch token.text {
                case ")", ",":
                    guard closing else { throw Failure(why: "its brackets do not match") }
                    return said
                case "(":
                    at += 1
                    let inner = try run(tokens, &at, closing: true)
                    guard at < tokens.count, tokens[at].text == ")" else {
                        throw Failure(why: "its brackets do not match")
                    }
                    at += 1
                    put("(" + inner + ")", token)
                case ".":
                    throw Failure(why: "it is not read")
                default:
                    put(token.text, token)
                    at += 1
                }
            case .word, .label:
                // A name and whatever follows it by dots.
                var words = [token.text]
                at += 1
                while at + 1 < tokens.count, tokens[at].kind == .symbol, tokens[at].text == ".",
                      tokens[at + 1].kind == .word {
                    words.append(tokens[at + 1].text)
                    at += 2
                }
                let isCall = at < tokens.count && tokens[at].kind == .symbol && tokens[at].text == "("
                if token.kind == .word, words.count == 1, isCall {
                    at += 1
                    var arguments = [String]()
                    var plain = [Bool]()
                    while true {
                        let from = at
                        arguments.append(try run(tokens, &at, closing: true))
                        // Whether it is numbers alone, or has an angle's unit written in it.
                        let inside = tokens[from..<at]
                        plain.append(!inside.contains { $0.kind == .word || $0.kind == .label })
                        guard at < tokens.count else { throw Failure(why: "its brackets do not match") }
                        if tokens[at].text == ")" { break }
                        at += 1
                    }
                    at += 1
                    put(try call(token.text, arguments, plain: plain), token)
                } else if token.kind == .word, words.count == 1, let unit = Self.units[token.text] {
                    put(unit, token)
                } else if token.kind == .word, words.count == 1, token.text == "pi" || token.text == "e" {
                    put(token.text, token)
                } else {
                    put(try reference(words, token.kind == .label), token)
                }
            }
        }
        guard !closing else { throw Failure(why: "its brackets do not match") }
        return said
    }

    private func call(_ name: String, _ arguments: [String], plain: [Bool]) throws -> String {
        let arguments = arguments.map { $0.trimmingCharacters(in: .whitespaces) }
        guard !arguments.contains(where: \.isEmpty) else { throw Failure(why: "\(name) is given nothing") }
        if name == "pow", arguments.count == 2 { return "((\(arguments[0]))^(\(arguments[1])))" }
        guard let known = Self.functions[name] else {
            throw Failure(why: "FreeCAD's \(name) has no counterpart here")
        }
        if ["sin", "cos", "tan"].contains(name), arguments.count == 1 {
            // FreeCAD takes a bare number as degrees; Calcium, as radians.
            let argument = arguments[0]
            let bare: Bool
            if plain[0] {
                bare = true
            } else if let known = isBare(argument) {
                bare = known
            } else {
                throw Failure(why: "what \(name) is taken of does not come to an angle or a number")
            }
            if bare {
                let simple = argument.allSatisfy { $0.isNumber || $0 == "." }
                return "\(known)(\(simple ? argument : "(\(argument))") deg)"
            }
        }
        return "\(known)(\(arguments.joined(separator: ", ")))"
    }
}

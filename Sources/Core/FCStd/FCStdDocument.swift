// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

/// A FreeCAD document as it is written: its objects, each with the
/// properties it says, and the files that go beside `Document.xml`.
///
/// An object says only what it has to. FreeCAD makes each object as it
/// makes a new one and then reads the properties the file has for it, so
/// one left out stands as FreeCAD's own default, in whichever version
/// reads it. A property is read only if its type is the one FreeCAD has
/// for that name, so each is written with the type FreeCAD 26.3 writes.
struct FCStdDocument: Sendable {
    struct Property: Sendable {
        var name: String
        var type: String
        /// What stands between its tags.
        var body: String
    }

    struct Object: Sendable {
        var name: String
        var type: String
        var properties: [Property] = []
        /// To be worked out when FreeCAD next recomputes: said of an
        /// object whose shape the file does not hold, or holds only
        /// faceted.
        var isTouched = false

        /// Says a property, in place of what it said of that name before.
        mutating func set(_ property: Property) {
            if let index = properties.firstIndex(where: { $0.name == property.name }) {
                properties[index] = property
            } else {
                properties.append(property)
            }
        }
    }

    var label: String
    private(set) var objects: [Object] = []
    private var places: [String: Int] = [:]
    /// The files beside `Document.xml`, by name.
    var files: [(name: String, data: Data)] = []

    init(label: String) { self.label = label }

    /// A name FreeCAD takes for an object, that no other object here has:
    /// `wanted` made of letters, digits and `_`, not starting with a
    /// digit, and numbered as FreeCAD numbers a second of a name,
    /// `Pad001`.
    func freeName(_ wanted: String) -> String {
        let base = FCStdExport.objectName(wanted)
        var name = base
        var number = 1
        while places[name] != nil {
            name = "\(base)\(String(format: "%03d", number))"
            number += 1
        }
        return name
    }

    /// Adds an object, called `wanted` or as near it as is free, and
    /// gives the name it has.
    @discardableResult
    mutating func add(_ type: String, named wanted: String, label: String? = nil, _ properties: [Property] = []) -> String {
        let name = freeName(wanted)
        var object = Object(name: name, type: type)
        object.set(.string("Label", label ?? wanted))
        for property in properties { object.set(property) }
        places[name] = objects.count
        objects.append(object)
        return name
    }

    func has(_ name: String) -> Bool { places[name] != nil }

    subscript(name: String) -> Object {
        get { objects[places[name]!] }
        set { objects[places[name]!] = newValue }
    }

    mutating func set(_ property: Property, of name: String) {
        guard let index = places[name] else { return }
        objects[index].set(property)
    }

    mutating func touch(_ name: String) {
        guard let index = places[name] else { return }
        objects[index].isTouched = true
    }

    // MARK: Written

    /// `Document.xml`.
    ///
    /// It says it was written by FreeCAD 26.3, whose properties these are:
    /// FreeCAD reads a document from an earlier version as that version
    /// meant it, and changes what it reads to suit.
    func xml() -> String {
        var xml = """
        <?xml version='1.0' encoding='utf-8'?>
        <!--
         FreeCAD Document, see https://www.freecad.org for more information...
         Written by Dimensional.
        -->
        <Document SchemaVersion="4" ProgramVersion="26.3R0 (Dimensional)" FileVersion="1">
            <Properties Count="1" TransientCount="0">
                <Property name="Label" type="App::PropertyString">
                    <String value="\(label.xmlEscaped)"/>
                </Property>
            </Properties>
            <Objects Count="\(objects.count)">

        """
        for (index, object) in objects.enumerated() {
            xml += "        <Object type=\"\(object.type)\" name=\"\(object.name)\" id=\"\(index + 1)\"\(object.isTouched ? " Touched=\"1\"" : "") />\n"
        }
        xml += """
            </Objects>
            <ObjectData Count="\(objects.count)">

        """
        for object in objects {
            xml += "        <Object name=\"\(object.name)\">\n"
            xml += "            <Properties Count=\"\(object.properties.count)\" TransientCount=\"0\">\n"
            for property in object.properties {
                xml += "                <Property name=\"\(property.name)\" type=\"\(property.type)\">\n"
                for line in property.body.split(separator: "\n") {
                    xml += "                    \(line)\n"
                }
                xml += "                </Property>\n"
            }
            xml += "            </Properties>\n"
            xml += "        </Object>\n"
        }
        xml += """
            </ObjectData>
        </Document>

        """
        return xml
    }

    /// The `.FCStd` file: a zip of `Document.xml` and the files beside it.
    func data() -> Data {
        ZipArchive.stored([(name: "Document.xml", data: Data(xml().utf8))] + files)
    }
}

extension FCStdDocument.Property {
    typealias Property = FCStdDocument.Property

    /// A number as FreeCAD reads one back exactly.
    static func number(_ value: Double) -> String {
        String(format: "%.17g", value == 0 || !value.isFinite ? 0 : value)
    }

    static func string(_ name: String, _ value: String) -> Property {
        Property(name: name, type: "App::PropertyString", body: "<String value=\"\(value.xmlEscaped)\"/>")
    }

    static func bool(_ name: String, _ value: Bool) -> Property {
        Property(name: name, type: "App::PropertyBool", body: "<Bool value=\"\(value)\"/>")
    }

    /// A number, of FreeCAD's `type` for that property: a length, an
    /// angle, a plain float.
    static func float(_ name: String, _ value: Double, _ type: String = "App::PropertyFloat") -> Property {
        Property(name: name, type: type, body: "<Float value=\"\(number(value))\"/>")
    }

    static func length(_ name: String, _ value: Double) -> Property { float(name, value, "App::PropertyLength") }
    static func angle(_ name: String, _ value: Double) -> Property { float(name, value, "App::PropertyAngle") }

    static func integer(_ name: String, _ value: Int, _ type: String = "App::PropertyInteger") -> Property {
        Property(name: name, type: type, body: "<Integer value=\"\(value)\"/>")
    }

    /// One of a list FreeCAD keeps, by its place in the list.
    static func choice(_ name: String, _ index: Int) -> Property {
        integer(name, index, "App::PropertyEnumeration")
    }

    static func link(_ name: String, _ target: String?) -> Property {
        Property(name: name, type: "App::PropertyLink", body: "<Link value=\"\(target ?? "")\"/>")
    }

    static func links(_ name: String, _ targets: [String]) -> Property {
        var body = "<LinkList count=\"\(targets.count)\">\n"
        for target in targets { body += "    <Link value=\"\(target)\"/>\n" }
        return Property(name: name, type: "App::PropertyLinkList", body: body + "</LinkList>")
    }

    /// An object and parts of it by name: the whole of it with none.
    static func linkSub(_ name: String, _ target: String?, _ subs: [String] = []) -> Property {
        var body = "<LinkSub value=\"\(target ?? "")\" count=\"\(subs.count)\">\n"
        for sub in subs { body += "    <Sub value=\"\(sub)\"/>\n" }
        return Property(name: name, type: "App::PropertyLinkSub", body: body + "</LinkSub>")
    }

    static func linkSubs(_ name: String, _ targets: [(object: String, sub: String)]) -> Property {
        var body = "<LinkSubList count=\"\(targets.count)\">\n"
        for target in targets { body += "    <Link obj=\"\(target.object)\" sub=\"\(target.sub)\"/>\n" }
        return Property(name: name, type: "App::PropertyLinkSubList", body: body + "</LinkSubList>")
    }

    static func vector(_ name: String, _ value: SIMD3<Double>) -> Property {
        Property(
            name: name, type: "App::PropertyVector",
            body: "<PropertyVector valueX=\"\(number(value.x))\" valueY=\"\(number(value.y))\" valueZ=\"\(number(value.z))\"/>"
        )
    }

    /// A placement, as its quaternion and as the axis and angle FreeCAD
    /// reads in preference to it.
    static func placement(_ name: String, _ value: Placement) -> Property {
        let q = simd_normalize(value.rotation)
        let turned = simd_length(q.imag) > 1e-12
        let axis = turned ? simd_normalize(q.imag) : SIMD3<Double>(0, 0, 1)
        let angle = turned ? 2 * atan2(simd_length(q.imag), q.real) : 0
        let p = value.position
        return Property(
            name: name, type: "App::PropertyPlacement",
            body: "<PropertyPlacement Px=\"\(number(p.x))\" Py=\"\(number(p.y))\" Pz=\"\(number(p.z))\""
                + " Q0=\"\(number(q.imag.x))\" Q1=\"\(number(q.imag.y))\" Q2=\"\(number(q.imag.z))\" Q3=\"\(number(q.real))\""
                + " A=\"\(number(angle))\" Ox=\"\(number(axis.x))\" Oy=\"\(number(axis.y))\" Oz=\"\(number(axis.z))\"/>"
        )
    }

    /// A shape kept in a file beside `Document.xml`. It says nothing of
    /// FreeCAD's names for the shape's faces and edges, which FreeCAD
    /// takes to mean it was made before there were any, and offers to
    /// work the document out again when it opens it.
    static func shape(_ name: String, file: String) -> Property {
        Property(name: name, type: "Part::PropertyPartShape", body: "<Part file=\"\(file)\"/>")
    }
}

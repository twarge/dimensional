// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

/// Per-object display color and transparency, which live in `GuiDocument.xml`
/// rather than `Document.xml` — they are view data, not model data, so the
/// FreeCAD *core* does not carry them either. Both of Dimensional' loaders read
/// them from here.
///
/// FreeCAD has stored them two ways. Up to 0.21 a shape's view provider has a
/// `ShapeColor`, a packed color written inline, and a `Transparency`, a
/// percent. From 1.0 it has a `ShapeAppearance` instead — an
/// `App::PropertyMaterialList` whose materials are a binary file beside the
/// XML, each with a transparency of its own — and no `ShapeColor` at all, so a
/// reader of the old property alone finds no color in any document a current
/// FreeCAD saved. (It still writes `Transparency` too, kept in step.) Both are
/// read; where a file has both, the newer wins.
public enum FCStdAppearance {
    /// How FreeCAD shows its objects, by object name.
    public struct Shown: Sendable {
        /// RGB shape colors.
        public var colors: [String: SIMD3<Float>] = [:]
        /// How much of what is behind it each see-through object hides, from
        /// 0 to 1: one minus FreeCAD's transparency. An opaque object is not
        /// listed.
        public var opacities: [String: Double] = [:]
    }

    /// The color and transparency the archive's `GuiDocument.xml` gives each
    /// object, if it has one: a document saved without FreeCAD's window has
    /// none.
    public static func shown(in archive: ZipArchive) -> Shown {
        guard let xml = (try? archive.contents(ofEntryNamed: "GuiDocument.xml")) ?? nil else {
            return Shown()
        }
        return shown(guiDocument: xml) { name in (try? archive.contents(ofEntryNamed: name)) ?? nil }
    }

    /// From a `GuiDocument.xml` and `files`, which gives the archive's other
    /// files by name.
    static func shown(guiDocument xml: Data, files: (String) -> Data?) -> Shown {
        let delegate = ColorDelegate()
        let parser = XMLParser(data: xml)
        parser.delegate = delegate
        parser.parse()

        var shown = Shown(colors: delegate.colors, opacities: delegate.opacities)
        for (object, list) in delegate.materialLists {
            // A shape with a color for each face has a material for each;
            // the first is the shape's own, the one it is drawn in when no
            // face says otherwise.
            guard let payload = files(list.file),
                  let first = materials(inMaterialList: payload, version: list.version).first else {
                continue
            }
            shown.colors[object] = first.diffuse
            shown.opacities[object] = opacity(transparency: first.transparency)
        }
        // Opaque is said by saying nothing.
        shown.opacities = shown.opacities.filter { $0.value < 1 }
        return shown
    }

    /// One minus a transparency from 0 to 1, held to the six places a
    /// single-precision float in FreeCAD's file can say, so that 80% is 0.2
    /// and not 0.19999999.
    static func opacity(transparency: Float) -> Double {
        guard transparency.isFinite else { return 1 }
        let opacity = 1 - Double(min(max(transparency, 0), 1))
        return (opacity * 1e6).rounded() / 1e6
    }

    /// FreeCAD packs color as 0xRRGGBBAA. The alpha byte is left zero on shapes
    /// — transparency is a separate property — so only RGB is meaningful here.
    static func unpack(_ packed: UInt32) -> SIMD3<Float> {
        SIMD3(
            Float((packed >> 24) & 0xFF) / 255,
            Float((packed >> 16) & 0xFF) / 255,
            Float((packed >> 8) & 0xFF) / 255
        )
    }

    /// The diffuse color and transparency of each material in an
    /// `App::PropertyMaterialList` payload, as
    /// `PropertyMaterialList::RestoreDocFile` reads it: version 2 and 3 open
    /// with a count, earlier files with a signed word that is the count unless
    /// negative, when the count follows. Each material is then four packed
    /// colors — ambient, diffuse, specular, emissive — and two floats,
    /// shininess and transparency (0 opaque, 1 clear), little-endian. The
    /// diffuse color's alpha byte is not its transparency: FreeCAD 26.3 leaves
    /// it 0xFF on a part it shows half clear. Empty when the payload is short
    /// or implausible.
    static func materials(
        inMaterialList data: Data, version: Int?
    ) -> [(diffuse: SIMD3<Float>, transparency: Float)] {
        let bytes = [UInt8](data)
        func word(_ offset: Int) -> UInt32? {
            guard offset >= 0, offset + 4 <= bytes.count else { return nil }
            return UInt32(bytes[offset]) | UInt32(bytes[offset + 1]) << 8
                | UInt32(bytes[offset + 2]) << 16 | UInt32(bytes[offset + 3]) << 24
        }
        guard let first = word(0) else { return [] }
        var offset = 4
        var count = Int(first)
        if version == nil || (version ?? 0) < 2, Int32(bitPattern: first) < 0 {
            guard let next = word(4) else { return [] }
            count = Int(next)
            offset = 8
        }
        let stride = 24
        guard count > 0, offset + count * stride <= bytes.count else { return [] }
        return (0..<count).compactMap { index in
            let start = offset + index * stride
            guard let diffuse = word(start + 4), let transparency = word(start + 20) else { return nil }
            return (unpack(diffuse), Float(bitPattern: transparency))
        }
    }

    private final class ColorDelegate: NSObject, XMLParserDelegate {
        var colors = [String: SIMD3<Float>]()
        var opacities = [String: Double]()
        var materialLists = [String: (file: String, version: Int?)]()
        private var currentObject: String?
        private var currentProperty: String?

        func parser(
            _ parser: XMLParser,
            didStartElement elementName: String,
            namespaceURI: String?,
            qualifiedName: String?,
            attributes: [String: String]
        ) {
            switch elementName {
            case "ViewProvider":
                currentObject = attributes["name"]
            case "Property":
                currentProperty = attributes["name"]
            case "PropertyColor":
                if currentProperty == "ShapeColor",
                   let object = currentObject,
                   let raw = attributes["value"],
                   let packed = UInt32(raw) {
                    colors[object] = FCStdAppearance.unpack(packed)
                }
            case "MaterialList":
                if currentProperty == "ShapeAppearance",
                   let object = currentObject,
                   let file = attributes["file"], !file.isEmpty {
                    materialLists[object] = (file, attributes["version"].flatMap { Int($0) })
                }
            case "Integer":
                // A percent, 0 opaque and 100 clear.
                if currentProperty == "Transparency",
                   let object = currentObject,
                   let raw = attributes["value"],
                   let percent = Int(raw) {
                    opacities[object] = FCStdAppearance.opacity(transparency: Float(percent) / 100)
                }
            default:
                break
            }
        }

        func parser(
            _ parser: XMLParser,
            didEndElement elementName: String,
            namespaceURI: String?,
            qualifiedName: String?
        ) {
            if elementName == "ViewProvider" {
                currentObject = nil
            } else if elementName == "Property" {
                currentProperty = nil
            }
        }
    }
}

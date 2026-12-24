// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

/// The symbol something is drawn with: one of the system's SF Symbols, or
/// one of Dimensional's own, drawn in the same manner where the system has
/// nothing that fits, and kept in the application's asset catalog
/// (Resources/Assets.xcassets/Symbols, made by Scripts/make-symbols.swift).
///
/// A literal names one of the system's: `"cube"`. The application draws
/// either kind with `Image(symbol:)`.
public struct Symbol: Hashable, Sendable, ExpressibleByStringLiteral, CustomStringConvertible {
    public enum Source: Hashable, Sendable {
        case system
        /// Dimensional's own, from the asset catalog.
        case catalog
    }

    public let name: String
    public let source: Source

    public init(system name: String) {
        self.name = name
        source = .system
    }

    public init(catalog name: String) {
        self.name = name
        source = .catalog
    }

    public init(stringLiteral name: String) {
        self.init(system: name)
    }

    public var description: String { source == .system ? name : "\(name) (own)" }
}

extension Symbol {
    // Dimensional's own, a name each in the catalog.
    public static let sketch = Symbol(catalog: "sketch")
    public static let pad = Symbol(catalog: "pad")
    public static let pocket = Symbol(catalog: "pocket")
    public static let revolution = Symbol(catalog: "revolution")
    public static let groove = Symbol(catalog: "groove")
    public static let hole = Symbol(catalog: "hole")
    public static let fillet = Symbol(catalog: "fillet")
    public static let chamfer = Symbol(catalog: "chamfer")
    public static let shell = Symbol(catalog: "shell")
    public static let draft = Symbol(catalog: "draft")
    public static let union = Symbol(catalog: "union")
    public static let subtract = Symbol(catalog: "subtract")
    public static let intersect = Symbol(catalog: "intersect")
    public static let mirror = Symbol(catalog: "mirror")
    public static let mirrored = Symbol(catalog: "mirrored")
    public static let linearPattern = Symbol(catalog: "pattern.linear")
    public static let polarPattern = Symbol(catalog: "pattern.polar")
    public static let loft = Symbol(catalog: "loft")
    public static let sweep = Symbol(catalog: "sweep")
    public static let helix = Symbol(catalog: "helix")
    public static let part = Symbol(catalog: "part")
    public static let body = Symbol(catalog: "body")
    public static let instance = Symbol(catalog: "instance")
    public static let stepImport = Symbol(catalog: "step")
    public static let sheet = Symbol(catalog: "sheet")
    public static let bend = Symbol(catalog: "bend")
    public static let unfold = Symbol(catalog: "unfold")
    public static let decal = Symbol(catalog: "decal")
    public static let section = Symbol(catalog: "section")
    public static let surfaceFinish = Symbol(catalog: "finish")
    public static let sphere = Symbol(catalog: "sphere")
    public static let ellipsoid = Symbol(catalog: "ellipsoid")
    public static let wedge = Symbol(catalog: "wedge")
    public static let tetrahedron = Symbol(catalog: "tetrahedron")
    public static let octahedron = Symbol(catalog: "octahedron")
    public static let dodecahedron = Symbol(catalog: "dodecahedron")
    public static let icosahedron = Symbol(catalog: "icosahedron")
    /// One face flat and the other round, from the side and standing on end.
    public static let lens = Symbol(catalog: "lens")
    public static let cylinderLens = Symbol(catalog: "lens.cylinder")
    /// The sketch's Perpendicular: the system's `angle` is an acute one.
    public static let perpendicular = Symbol(catalog: "perpendicular")
    /// The sketch's Tangent and the tangent mate: a circle standing on a
    /// line. The system's `circle.and.line.horizontal` has the line through
    /// the circle's middle, which is not tangent to it.
    public static let tangent = Symbol(catalog: "tangent")

    /// Every one of Dimensional's own: what the catalog must hold.
    public static let catalog: [Symbol] = [
        .sketch, .pad, .pocket, .revolution, .groove, .hole, .fillet, .chamfer, .shell, .draft,
        .union, .subtract, .intersect, .mirror, .mirrored, .linearPattern, .polarPattern, .loft, .sweep, .helix,
        .part, .body, .instance, .stepImport, .sheet, .bend, .unfold, .decal, .section, .surfaceFinish,
        .sphere, .ellipsoid, .wedge, .tetrahedron, .octahedron, .dodecahedron, .icosahedron, .perpendicular,
        .tangent, .lens, .cylinderLens,
    ]
}

extension BooleanOperation {
    public var symbol: Symbol {
        switch self {
        case .union: .union
        case .cut: .subtract
        case .intersect: .intersect
        }
    }
}

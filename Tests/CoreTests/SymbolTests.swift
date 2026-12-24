// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import AppKit
import Foundation
import Testing

@testable import DimensionalCore

/// Every feature is drawn with a symbol there is: one of the system's that
/// this system has, or one of Dimensional's own that the asset catalog holds.
@Suite struct SymbolTests {
    /// A feature of every kind. A kind added to `Feature.Kind` belongs here
    /// too; `symbolName` will not compile without a symbol for it.
    static let kinds: [Feature.Kind] = {
        let id = UUID()
        let face = FaceReference("Box.f1")
        let edge = EdgeReference(a: "Box.f1", b: "Box.f2")
        let picture: DecalImage = {
            let context = CGContext(
                data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )!
            let data = NSMutableData()
            let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil)!
            CGImageDestinationAddImage(destination, context.makeImage()!, nil)
            CGImageDestinationFinalize(destination)
            return DecalImage(data: data as Data)!
        }()
        var pocket = Feature.Extrude(sketch: id)
        pocket.operation = .cut
        var groove = Feature.Revolve(sketch: id)
        groove.operation = .cut
        return [
            .box(Feature.Box()), .cylinder(Feature.Cylinder()), .sphere(Feature.Sphere()), .cone(Feature.Cone()),
            .torus(Feature.Torus()), .wedge(Feature.Wedge()), .ellipsoid(Feature.Ellipsoid()),
            .polyhedron(Feature.Polyhedron(.tetrahedron)), .polyhedron(Feature.Polyhedron(.octahedron)),
            .polyhedron(Feature.Polyhedron(.dodecahedron)), .polyhedron(Feature.Polyhedron(.icosahedron)),
            .sketch(Feature.Sketch()),
            .extrude(Feature.Extrude(sketch: id)), .extrude(pocket),
            .revolve(Feature.Revolve(sketch: id)), .revolve(groove), .helix(Feature.Helix(sketch: id)),
            .hole(Feature.Hole(sketch: id, target: id)),
            .boolean(Feature.Boolean(operation: .union, target: id, tools: [id])),
            .boolean(Feature.Boolean(operation: .cut, target: id, tools: [id])),
            .boolean(Feature.Boolean(operation: .intersect, target: id, tools: [id])),
            .fillet(Feature.Blend(target: id, edges: [edge])), .chamfer(Feature.Blend(target: id, edges: [edge])),
            .shell(Feature.Shell(target: id, faces: [face])), .defeature(Feature.Defeature(target: id, faces: [face])),
            .draft(Feature.Draft(target: id, faces: [face])),
            .surface(Feature.Surface(target: id)),
            .sweep(Feature.Sweep(profile: id, path: id)), .loft(Feature.Loft(sections: [id, id])),
            .move(Feature.Move(target: id, placement: .identity)), .binder(Feature.Binder(source: id)),
            .mirror(Feature.Mirror(target: id)),
            .mirrored(Feature.Mirrored(target: id, sources: [id])),
            .linearPattern(Feature.LinearPattern(target: id, sources: [id])),
            .polarPattern(Feature.PolarPattern(target: id, sources: [id])),
            .scaledPattern(Feature.ScaledPattern(target: id, sources: [id])),
            .step(Feature.StepImport(text: "")),
            .sheet(Feature.Sheet(sketch: id)), .bend(Feature.Bend(target: id, edge: edge)), .unfold(Feature.Unfold(face: face)),
            .source(Feature.LightSource()), .detector(Feature.Detector()),
            .lens(Feature.Lens()), .cylinderLens(Feature.CylinderLens()),
            .thermal(Feature.ThermalStudy()), .heat(Feature.Heat(part: id)),
            .decal(Feature.Decal(on: id, face: face, image: picture)),
            .part(Feature.Part()), .instance(Feature.Instance(of: id)),
        ]
    }()

    /// The asset catalog, in the source.
    static let catalog = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Resources/Assets.xcassets/Symbols")

    /// The application, built beside these tests, when it has been.
    static let application: Bundle? = {
        let products = Bundle(for: Marker.self).bundleURL.deletingLastPathComponent()
        return Bundle(url: products.appendingPathComponent("Dimensional.app"))
    }()

    private final class Marker {}

    /// Whether the symbol is one there is: the system's by name, and one
    /// of Dimensional's own as a template in the catalog's source.
    static func problem(with symbol: Symbol) -> String? {
        switch symbol.source {
        case .system:
            return NSImage(systemSymbolName: symbol.name, accessibilityDescription: nil) == nil
                ? "no system symbol \(symbol.name)" : nil
        case .catalog:
            let svg = catalog.appendingPathComponent("\(symbol.name).symbolset/\(symbol.name).svg")
            guard let text = try? String(contentsOf: svg, encoding: .utf8) else { return "\(svg.path) is missing" }
            // The sources Xcode makes every weight and scale from.
            for source in ["Ultralight-S", "Regular-S", "Black-S"] where !text.contains("<g id=\"\(source)\"") {
                return "\(symbol.name) has no \(source)"
            }
            return nil
        }
    }

    @Test func everyFeatureHasASymbol() {
        for kind in Self.kinds {
            let feature = Feature(name: "F", kind: kind)
            #expect(Self.problem(with: feature.symbolName) == nil, "\(feature.kindTitle): \(feature.symbolName)")
        }
        for shape in SweptShape.allCases {
            #expect(Self.problem(with: shape.symbolName) == nil, "\(shape.title): \(shape.symbolName)")
        }
    }

    /// The custom symbols are the ones the catalog holds, no more and no fewer.
    @Test func theCatalogHoldsDimensionalsOwn() throws {
        for symbol in Symbol.catalog {
            #expect(symbol.source == .catalog)
            #expect(Self.problem(with: symbol) == nil, "\(symbol.name)")
        }
        let sets = try FileManager.default.contentsOfDirectory(atPath: Self.catalog.path)
            .filter { $0.hasSuffix(".symbolset") }.map { String($0.dropLast(".symbolset".count)) }
        #expect(Set(sets) == Set(Symbol.catalog.map(\.name)))
    }

    /// And the application, as built, can draw each: Xcode took the templates.
    @Test(.enabled(if: application != nil, "The application has not been built beside the tests"))
    func theApplicationDrawsDimensionalsOwn() throws {
        let application = try #require(Self.application)
        for symbol in Symbol.catalog {
            #expect(NSImage(symbolName: symbol.name, bundle: application, variableValue: 0) != nil, "\(symbol.name)")
        }
    }
}

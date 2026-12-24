// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

/// Suppliers' stock lenses, and putting one in the place of a lens in a
/// document. Their figures are in LensTables.swift.
public enum LensCatalog {
    public enum Vendor: String, CaseIterable, Sendable, Identifiable {
        case thorlabs = "Thorlabs", edmund = "Edmund Optics"
        public var id: String { rawValue }
    }

    public enum Shape: Hashable, Sendable {
        case round(diameter: Double)
        case cylinder(height: Double, length: Double)

        public var isCylinder: Bool { if case .cylinder = self { true } else { false } }
    }

    /// One lens of a catalog, in whatever coatings it is sold.
    public struct Item: Identifiable, Hashable, Sendable {
        public var vendor: Vendor
        /// Its part number, without a coating's letters.
        public var part: String
        /// The parts it is sold as, the uncoated one first: `LA1509`, `LA1509-B`.
        public var numbers: [String]
        public var glass: StockMaterial
        public var shape: Shape
        public var thickness: Double
        public var front: Feature.LensFace
        public var back: Feature.LensFace

        /// By what it is sold as: one part is listed at two sizes, and a few
        /// have other radii in other coatings.
        public var id: String { "\(vendor.rawValue) \(numbers.first ?? part) \(shape)" }

        public var isAspheric: Bool { !front.isSpherical || !back.isSpherical }

        /// Its section along the light, as a round lens: for first-order optics.
        public var section: Feature.Lens {
            var lens = Feature.Lens()
            (lens.front, lens.back, lens.thickness) = (front, back, thickness)
            switch shape {
            case let .round(diameter): lens.diameter = diameter
            case let .cylinder(height, _): lens.diameter = height
            }
            return lens
        }

        /// Its focal length at `wavelength`, in nanometers. Nil where its
        /// glass does not pass that.
        public func focalLength(at wavelength: Double) -> Double? {
            PartMaterial(glass).refractiveIndex(at: wavelength).flatMap { section.focalLength(index: $0) }
        }
    }

    public static let items: [Item] = read(thorlabs, vendor: .thorlabs) + read(edmund, vendor: .edmund)

    /// Reads a table: LensTables.swift says what a row is.
    static func read(_ table: String, vendor: Vendor) -> [Item] {
        table.split(separator: "\n").compactMap { row in
            let cells = row.split(separator: "|", omittingEmptySubsequences: false)
            guard cells.count == 7, let glass = PartMaterial(scriptName: String(cells[2])).flatMap({ StockMaterial($0) }),
                  let thickness = Double(cells[4]), let front = face(cells[5]), let back = face(cells[6]) else { return nil }
            let size = cells[3].components(separatedBy: " x ").compactMap(Double.init)
            guard size.count == 1 || size.count == 2 else { return nil }
            let part = String(cells[0])
            let numbers = cells[1].split(separator: " ").map { coating in
                coating == "-" ? part : vendor == .edmund ? String(coating) : "\(part)-\(coating)"
            }
            return Item(
                vendor: vendor, part: part, numbers: numbers, glass: glass,
                shape: size.count == 1 ? .round(diameter: size[0]) : .cylinder(height: size[0], length: size[1]),
                thickness: thickness, front: front, back: back
            )
        }
    }

    private static func face(_ text: Substring) -> Feature.LensFace? {
        let said = text.split(separator: " ")
        let numbers = said.compactMap { Double($0) }
        guard let radius = numbers.first, numbers.count == said.count else { return nil }
        return Feature.LensFace(radius: radius, conic: numbers.count > 1 ? numbers[1] : 0, aspheric: Array(numbers.dropFirst(2)))
    }

    /// The one a lens of a document is, whichever way round it stands, by
    /// its figures and its glass: nothing is kept of where they came from.
    public static func item(of feature: Feature) -> Item? {
        guard let (section, shape) = section(of: feature) else { return nil }
        let glass = StockMaterial(feature.material ?? .glass)
        return items.first { item in
            guard item.glass == glass, item.shape == shape, item.thickness == section.thickness else { return false }
            return (item.front, item.back) == (section.front, section.back)
                || (item.back.turned, item.front.turned) == (section.front, section.back)
        }
    }

    static func section(of feature: Feature) -> (Feature.Lens, Shape)? {
        switch feature.kind {
        case let .lens(lens): (lens, .round(diameter: lens.diameter))
        case let .cylinderLens(lens): (lens.section, .cylinder(height: lens.height, length: lens.length))
        default: nil
        }
    }

    /// What stays where it is as one lens takes another's place.
    public enum Held: String, CaseIterable, Sendable, Identifiable {
        case frontFace, frontFocus, backFocus

        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .frontFace: "Front Face"
            case .frontFocus: "Front Focus"
            case .backFocus: "Back Focus"
            }
        }
    }
}

extension StockMaterial {
    /// The one of the app's own `material` is; nil for a document's.
    init?(_ material: PartMaterial) {
        guard material.isBuiltIn, let stock = StockMaterial.allCases.first(where: { $0.rawValue == material.name }) else { return nil }
        self = stock
    }
}

extension Feature.Lens {
    /// The same lens the other way round, in the same place.
    var turned: Self {
        var lens = self
        (lens.front, lens.back) = (back.turned, front.turned)
        return lens
    }

    /// Whether its front is the more sharply curved: nil where neither is.
    var isCurvedInFront: Bool? {
        let (a, b) = (abs(front.curvature), abs(back.curvature))
        return abs(a - b) <= 1e-9 * max(a, b) ? nil : a > b
    }

    /// Where along its axis from its front vertex a focus is, for light
    /// from far away the one way or the other.
    func focus(_ held: LensCatalog.Held, index: Double, outside: Double) -> Double? {
        switch held {
        case .frontFace: 0
        case .backFocus: backFocalDistance(index: index, outside: outside).map { thickness + $0 }
        case .frontFocus: turned.backFocalDistance(index: index, outside: outside).map { -$0 }
        }
    }
}

extension DocumentContents {
    /// The light a lens is looked at in: the first source's, else a middle
    /// one its glass passes.
    public func lensLight(for material: PartMaterial) -> (wavelength: Double, outside: Double) {
        for feature in features {
            if case let .source(source) = feature.kind, material.refractiveIndex(at: source.wavelength) != nil {
                return (source.wavelength, source.surroundingIndex)
            }
        }
        return (material.designWavelength, 1)
    }

    /// A lens's focal length in the light it is looked at in.
    public func lensFocalLength(of id: UUID) -> Double? {
        guard let feature = feature(id), let (section, _) = LensCatalog.section(of: feature) else { return nil }
        let material = feature.material ?? .glass
        let (wavelength, outside) = lensLight(for: material)
        return material.refractiveIndex(at: wavelength).flatMap { section.focalLength(index: $0, outside: outside) }
    }

    /// What is best held as a lens is swapped: the focus a source's light
    /// starts from, where one is within a fifth of the focal length of one
    /// of the lens's; else its front face.
    public func heldFocus(of id: UUID) -> LensCatalog.Held {
        guard let feature = feature(id), let (section, _) = LensCatalog.section(of: feature),
              let placement = feature.movablePlacement else { return .frontFace }
        let material = feature.material ?? .glass
        let (wavelength, outside) = lensLight(for: material)
        guard let index = material.refractiveIndex(at: wavelength),
              let focal = section.focalLength(index: index, outside: outside), focal > 0 else { return .frontFace }
        var best = (held: LensCatalog.Held.frontFace, away: focal / 5)
        for case let .source(source) in features.map(\.kind) where source.shape != .beam {
            let z = simd_dot(source.placement.position - placement.position, placement.zAxis)
            for held in [LensCatalog.Held.frontFocus, .backFocus] {
                guard let focus = section.focus(held, index: index, outside: outside), abs(focus - z) < best.away else { continue }
                best = (held, abs(focus - z))
            }
        }
        return best.held
    }

    /// Puts a catalog's lens in the place of one of the document's: its
    /// faces, sizes and glass, on the same axis and the same way round, its
    /// sharper face where the old one's was. Formulas for what it replaces
    /// are dropped, and for where it stands only if it is moved.
    public mutating func swapLens(_ id: UUID, for item: LensCatalog.Item, holding held: LensCatalog.Held = .frontFace) throws {
        guard let at = features.firstIndex(where: { $0.id == id }), let (old, _) = LensCatalog.section(of: features[at]),
              let placement = features[at].movablePlacement else { throw KernelError("There is no lens to swap.") }
        var new = item.section
        if let was = old.isCurvedInFront, let now = new.isCurvedInFront, was != now { new = new.turned }

        switch (features[at].kind, item.shape) {
        case (.lens(var lens), .round):
            (lens.front, lens.back, lens.thickness, lens.diameter) = (new.front, new.back, new.thickness, new.diameter)
            features[at].kind = .lens(lens)
        case (.cylinderLens(var lens), let .cylinder(height, length)):
            (lens.front, lens.back, lens.thickness) = (new.front, new.back, new.thickness)
            (lens.height, lens.length) = (height, length)
            features[at].kind = .cylinderLens(lens)
        default: throw KernelError("\(item.part) is not a lens of the same kind.")
        }
        let replaced = ["front", "back", "thickness", "diameter", "height", "length"]
        func isReplaced(_ key: String) -> Bool { replaced.contains { key.hasPrefix($0) } }
        features[at].formulas = features[at].formulas.filter { !isReplaced($0.key) }
        features[at].tolerances = features[at].tolerances.filter { !isReplaced($0.key) }

        if held != .frontFace {
            let material = features[at].material ?? .glass
            let (wavelength, outside) = lensLight(for: material)
            guard let before = material.refractiveIndex(at: wavelength).flatMap({ old.focus(held, index: $0, outside: outside) }),
                  let after = PartMaterial(item.glass).refractiveIndex(at: wavelength).flatMap({ new.focus(held, index: $0, outside: outside) })
            else { throw KernelError("One of the two lenses has no focus to keep in place.") }
            if abs(before - after) > 1e-9 {
                var moved = placement
                moved.position += placement.zAxis * (before - after)
                features[at].setMovablePlacement(moved)
            }
        }
        setMaterial(PartMaterial(item.glass), ofBodyContaining: id)
    }
}

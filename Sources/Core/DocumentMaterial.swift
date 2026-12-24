// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

/// A material of the document's own: one the app has not got, made in the
/// Materials sidebar and kept in the document's package, a file each in its
/// `Materials` folder:
///
///     material("Ti-6Al-4V", group = "Metals", grade = "Grade 5, annealed", metal = true, density = 4430, …)
///     material("Black Anodized", base = "aluminum", color = "#1c1c1e", emissivity = 0.85)
///
/// It is complete in itself, saying every figure a material has, or it is
/// derived from another, its `base`, and says only what it changes:
/// everything else is read through from the base as the base now is, so a
/// change to the base shows in what is derived from it. A base is one of
/// the app's own or another of the document's, and no material is derived
/// from itself, however many others are in between.
///
/// It is in a group, as every material is (`MaterialGroup`): one of the
/// app's or one of any name it gives. A complete one says which, and a
/// derived one is in its base's until it says another.
///
/// What it says is what is written, and nothing it need not say is kept: a
/// figure the same as the base's, or as what a complete material has
/// unless it says otherwise, is dropped (`pruned`).
///
/// A solid is made of one by its name, as of one of the app's own:
/// `material = "Black Anodized"`. So no two are told apart only by case, a
/// space or a hyphen (`PartMaterial.folded`), and none is called what one
/// of the app's is, or goes by: `material = "aluminum"` is the app's
/// aluminum in every document.
public struct DocumentMaterial: Codable, Hashable, Sendable, Identifiable {
    /// A figure of a material that is one number.
    public enum Figure: String, CaseIterable, Codable, Sendable, Identifiable {
        case roughness, opacity
        case density, youngsModulus, poissonsRatio, yieldStrength, lossFactor
        case thermalConductivity, thermalExpansion, specificHeat, emissivity
        case electricalResistivity, relativePermeability, relativePermittivity, refractiveIndex

        public var id: String { rawValue }

        public var title: String {
            switch self {
            case .roughness: "Roughness"
            case .opacity: "Opacity"
            case .density: "Density"
            case .youngsModulus: "Young's Modulus"
            case .poissonsRatio: "Poisson's Ratio"
            case .yieldStrength: "Yield Strength"
            case .lossFactor: "Loss Factor"
            case .thermalConductivity: "Thermal Conductivity"
            case .thermalExpansion: "Thermal Expansion"
            case .specificHeat: "Specific Heat"
            case .emissivity: "Emissivity"
            case .electricalResistivity: "Electrical Resistivity"
            case .relativePermeability: "Relative Permeability"
            case .relativePermittivity: "Relative Permittivity"
            case .refractiveIndex: "Refractive Index"
            }
        }

        /// What it is counted in; nothing for a plain number.
        public var unit: String {
            switch self {
            case .density: "kg/m³"
            case .youngsModulus: "GPa"
            case .yieldStrength: "MPa"
            case .thermalConductivity: "W/(m·K)"
            case .thermalExpansion: "µm/(m·K)"
            case .specificHeat: "J/(kg·K)"
            case .electricalResistivity: "Ω·m"
            default: ""
            }
        }

        /// Whether a material that is complete in itself must say it:
        /// there is nothing a density or a stiffness is unless said.
        public var isRequired: Bool {
            switch self {
            case .density, .youngsModulus, .poissonsRatio, .yieldStrength, .thermalConductivity,
                 .thermalExpansion, .specificHeat, .electricalResistivity: true
            default: false
            }
        }

        /// Whether a material may be without one: light does not pass
        /// everything, and a conductor has no dielectric constant. Said as
        /// 0, it is none, which is how a derived material leaves out what
        /// its base has.
        public var mayBeNone: Bool { self == .relativePermittivity || self == .refractiveIndex }

        /// What is wrong with `value` for it, if anything.
        func problem(with value: Double) -> String? {
            guard value.isFinite else { return "\(title) is a number." }
            switch self {
            case .roughness, .opacity, .emissivity:
                return (0...1).contains(value) ? nil : "\(title) is from 0 to 1."
            case .poissonsRatio:
                return (0...0.5).contains(value) ? nil : "\(title) is from 0 to 0.5."
            case .lossFactor, .relativePermittivity, .refractiveIndex:
                return value >= 0 ? nil : "\(title) is 0 or more."
            default:
                return value > 0 ? nil : "\(title) is more than 0."
            }
        }

        /// What `material` has for it.
        public func value(in material: PartMaterial) -> Double? {
            /// A figure kept in single precision as the number it was
            /// given as: 0.42, not 0.41999998688697815.
            func plain(_ value: Float) -> Double { Double("\(value)") ?? Double(value) }
            return switch self {
            case .roughness: plain(material.roughness)
            case .opacity: plain(material.opacity)
            case .density: material.properties.density
            case .youngsModulus: material.properties.youngsModulus
            case .poissonsRatio: material.poissonsRatio
            case .yieldStrength: material.yieldStrength
            case .lossFactor: material.lossFactor
            case .thermalConductivity: material.properties.thermalConductivity
            case .thermalExpansion: material.properties.thermalExpansion
            case .specificHeat: material.properties.specificHeat
            case .emissivity: material.emissivity
            case .electricalResistivity: material.properties.electricalResistivity
            case .relativePermeability: material.properties.relativePermeability
            case .relativePermittivity: material.properties.relativePermittivity
            case .refractiveIndex: material.properties.refractiveIndex
            }
        }

        func set(_ value: Double, in material: inout PartMaterial) {
            switch self {
            case .roughness: material.roughness = Float(value)
            case .opacity: material.opacity = Float(value)
            case .density: material.properties.density = value
            case .youngsModulus: material.properties.youngsModulus = value
            case .poissonsRatio: material.poissonsRatio = value
            case .yieldStrength: material.yieldStrength = value
            case .lossFactor:
                // Said outright, it is the loss at every rate and warmth.
                material.lossFactor = value
                material.relaxation = nil
            case .thermalConductivity: material.properties.thermalConductivity = value
            case .thermalExpansion: material.properties.thermalExpansion = value
            case .specificHeat: material.properties.specificHeat = value
            case .emissivity: material.emissivity = value
            case .electricalResistivity: material.properties.electricalResistivity = value
            case .relativePermeability: material.properties.relativePermeability = value
            case .relativePermittivity: material.properties.relativePermittivity = value > 0 ? value : nil
            case .refractiveIndex:
                // Said outright, it is the index at every wavelength.
                material.properties.refractiveIndex = value > 0 ? value : nil
                material.properties.sellmeier = nil
            }
        }
    }

    /// Its own for as long as the document is open: what tells it from
    /// another while it is renamed.
    public var id = UUID()
    public var name: String
    /// The material it is derived from, by its name; nil for one complete
    /// in itself.
    public var base: String?
    /// What it says itself, each nil or absent where it says nothing: for
    /// a derived material, what its base has.
    public var group: String?
    public var grade: String?
    public var color: SIMD3<Float>?
    public var isMetal: Bool?
    public var isBrittle: Bool?
    public var figures: [Figure: Double] = [:]
    /// How its index changes with color, and the wavelengths it passes:
    /// see `MaterialProperties`.
    public var sellmeier: [SIMD2<Double>]?
    public var transmits: ClosedRange<Double>?
    public var note: String?

    public init(name: String, base: String? = nil) {
        self.name = name
        self.base = base
    }

    /// A material complete in itself, with every figure `material` has.
    /// What only the app's own have is not among them: how a plastic's
    /// stiffness changes with rate and warmth.
    public init(name: String, copying material: PartMaterial) {
        self.name = name
        group = material.group
        grade = material.grade
        color = material.color
        isMetal = material.isMetal
        isBrittle = material.isBrittle
        for figure in Figure.allCases { figures[figure] = figure.value(in: material) }
        sellmeier = material.properties.sellmeier
        transmits = material.properties.transmits
        note = material.properties.note
    }

    public var isDerived: Bool { base != nil }

    /// Where it is written unless it was read from somewhere else.
    public var standardPath: String {
        DocumentPackage.standardPath(in: DocumentPackage.materialsFolder, named: name, extension: Cadmium.fileExtension)
    }

    /// Whether it says nothing of its own but its name and its base.
    public var saysNothing: Bool {
        group == nil && grade == nil && color == nil && isMetal == nil && isBrittle == nil && figures.isEmpty
            && sellmeier == nil && transmits == nil && note == nil
    }
}

extension DocumentMaterial {
    /// What a complete material has until it says otherwise: a plain gray
    /// solid that is no metal, hides what is behind it and is not magnetic.
    /// The figures it must say are nothing here.
    static let blank: PartMaterial = {
        var blank = PartMaterial(.aluminum)
        blank.name = ""
        blank.title = ""
        blank.grade = ""
        blank.color = SIMD3(repeating: 0.72)
        blank.roughness = 0.5
        blank.group = ""
        blank.isMetal = false
        blank.opacity = 1
        blank.properties = MaterialProperties(
            density: 0, youngsModulus: 0, thermalConductivity: 0, thermalExpansion: 0, specificHeat: 0,
            electricalResistivity: 0, relativePermeability: 1
        )
        blank.poissonsRatio = 0
        blank.yieldStrength = 0
        blank.isBrittle = false
        blank.lossFactor = 1e-3
        blank.emissivity = 0.9
        blank.relaxation = nil
        blank.isBuiltIn = false
        return blank
    }()

    /// How well a bare surface radiates where a complete material does not
    /// say: a machined metal poorly, anything else well.
    static func emissivity(isMetal: Bool) -> Double { isMetal ? 0.1 : 0.9 }

    /// The material as it is, on what it starts from: its base as that now
    /// is, or for a complete one `blank`.
    func resolved(on start: PartMaterial) throws -> PartMaterial {
        var made = start
        made.name = name
        made.title = name
        made.isBuiltIn = false
        if let group {
            made.group = MaterialGroup.spelled(group)
            if made.group.isEmpty || made.group.contains(where: \.isNewline) {
                throw KernelError("In '\(name)': a group is named in one line, as group = \"Metals\".")
            }
        }
        if let grade { made.grade = grade }
        if let color { made.color = color }
        if let isMetal { made.isMetal = isMetal }
        if let isBrittle { made.isBrittle = isBrittle }
        if let note { made.properties.note = note.isEmpty ? nil : note }
        if !isDerived {
            let missing = Figure.allCases.filter { $0.isRequired && figures[$0] == nil }.map(\.rawValue)
                + (group == nil ? ["group"] : [])
            guard missing.isEmpty else {
                throw KernelError(
                    "'\(name)' is derived from nothing, and does not say its "
                        + missing.joined(separator: ", ")
                        + ": a material says its group and every figure, or names a base to have the rest from."
                )
            }
            made.emissivity = Self.emissivity(isMetal: made.isMetal)
        }
        for figure in Figure.allCases {
            guard let value = figures[figure] else { continue }
            if let problem = figure.problem(with: value) { throw KernelError("In '\(name)': \(problem)") }
            figure.set(value, in: &made)
        }
        if let transmits { made.properties.transmits = transmits }
        if let sellmeier {
            guard let index = PartMaterial.refractiveIndex(sellmeier, at: made.designWavelength) else {
                throw KernelError("In '\(name)': its Sellmeier terms give no index at \(ScriptNumber.text(made.designWavelength)) nm.")
            }
            made.properties.sellmeier = sellmeier
            if figures[.refractiveIndex] == nil { made.properties.refractiveIndex = (index * 1e5).rounded() / 1e5 }
        }
        return made
    }

    /// Every one of `materials` as it is, by its id, and what is wrong
    /// with each that cannot be worked out, in their order: a name that
    /// is none, taken twice or one of the app's; a base there is none of;
    /// one derived from itself; a figure out of range or not said.
    public static func resolved(
        _ materials: [DocumentMaterial]
    ) -> (found: [UUID: PartMaterial], problems: [(id: UUID, message: String)]) {
        var named = [String: DocumentMaterial]()
        var problems = [UUID: String]()
        for material in materials {
            let key = PartMaterial.folded(material.name)
            if key.isEmpty {
                problems[material.id] = "A material needs a name."
            } else if material.name.contains(where: \.isNewline) {
                problems[material.id] = "A material's name is one line."
            } else if let stock = PartMaterial(scriptName: material.name) {
                problems[material.id] = "'\(material.name)' is the app's own \(stock.title): a material of the document's is called something else."
            } else if let other = named[key] {
                problems[material.id] = other.name == material.name
                    ? "There are two materials called '\(material.name)'."
                    : "'\(material.name)' and '\(other.name)' are told apart only by case, spaces or hyphens: one of them is called something else."
            } else {
                named[key] = material
            }
        }
        var found = [UUID: PartMaterial]()
        func work(_ material: DocumentMaterial, under: [DocumentMaterial]) throws -> PartMaterial {
            if let done = found[material.id] { return done }
            if let problem = problems[material.id] { throw KernelError(problem) }
            let start: PartMaterial
            if let base = material.base {
                if let stock = PartMaterial(rawValue: base) {
                    start = stock
                } else if let other = named[PartMaterial.folded(base)] {
                    let chain = under + [material]
                    if other.id == material.id {
                        throw KernelError("'\(material.name)' is derived from itself.")
                    }
                    if let first = chain.firstIndex(where: { $0.id == other.id }) {
                        let round = (chain[first...].map(\.name) + [other.name]).map { "'\($0)'" }
                        throw KernelError(
                            round.joined(separator: " is derived from ") + ": a material cannot be derived from itself."
                        )
                    }
                    start = try work(other, under: chain)
                } else {
                    throw KernelError(
                        "'\(material.name)' is derived from '\(base)', and there is no material '\(base)': "
                            + "it is none of the app's, and the document has none of that name in its \(DocumentPackage.materialsFolder) folder."
                    )
                }
            } else {
                start = blank
            }
            let made = try material.resolved(on: start)
            found[material.id] = made
            return made
        }
        var said = [(UUID, String)]()
        for material in materials {
            do {
                _ = try work(material, under: [])
            } catch {
                let message = (error as? KernelError)?.message ?? error.localizedDescription
                problems[material.id] = message
                said.append((material.id, message))
            }
        }
        return (found, said)
    }

    /// `materials` with nothing said that need not be: each without what
    /// it says that leaves it just as it is without it, a figure the same
    /// as its base's or as a complete material has anyway.
    public static func pruned(_ materials: [DocumentMaterial]) -> [DocumentMaterial] {
        var all = materials
        let (found, _) = resolved(all)
        for index in all.indices {
            guard let whole = found[all[index].id] else { continue }
            /// Keeps a change that leaves the material as it was.
            func attempt(_ change: (inout DocumentMaterial) -> Void) {
                var lighter = all
                change(&lighter[index])
                guard lighter[index] != all[index] else { return }
                if resolved(lighter).found[all[index].id] == whole { all = lighter }
            }
            attempt { $0.group = nil }
            attempt { $0.grade = nil }
            attempt { $0.color = nil }
            attempt { $0.isMetal = nil }
            attempt { $0.isBrittle = nil }
            attempt { $0.note = nil }
            attempt { $0.sellmeier = nil }
            attempt { $0.transmits = nil }
            for figure in Figure.allCases { attempt { $0.figures[figure] = nil } }
        }
        return all
    }
}

extension DocumentContents {
    /// The document's own materials as they are, in their order.
    public var ownMaterials: [PartMaterial] {
        let found = DocumentMaterial.resolved(materials).found
        return materials.compactMap { found[$0.id] }
    }

    /// Every material a solid of the document can be made of: the app's
    /// own, then the document's.
    public var materialLibrary: [PartMaterial] { PartMaterial.allCases + ownMaterials }

    /// The same by group, as a menu or a list of them shows them.
    public var materialGroups: [MaterialGroup] { MaterialGroup.sorted(materialLibrary) }

    /// The material of a name, as a person might type it: one of the
    /// app's own, or one of the document's.
    public func material(named name: String) -> PartMaterial? {
        if let stock = PartMaterial(scriptName: name) { return stock }
        let key = PartMaterial.folded(name)
        guard let own = materials.first(where: { PartMaterial.folded($0.name) == key }) else { return nil }
        return DocumentMaterial.resolved(materials).found[own.id]
    }

    /// The one of the document's own that `material` is.
    public func ownMaterial(_ material: PartMaterial) -> DocumentMaterial? {
        guard !material.isBuiltIn else { return nil }
        let key = PartMaterial.folded(material.name)
        return materials.first { PartMaterial.folded($0.name) == key }
    }

    /// A name for a new material that none has: `wanted`, or else
    /// `wanted 2`, `wanted 3`, and so on.
    public func freeMaterialName(_ wanted: String) -> String {
        func isTaken(_ name: String) -> Bool { material(named: name) != nil }
        var name = wanted
        var number = 2
        while isTaken(name) {
            name = "\(wanted) \(number)"
            number += 1
        }
        return name
    }

    /// The solids made of one of the document's own materials, by what
    /// they are called, and the materials derived from it.
    public func uses(ofMaterial id: UUID) -> (solids: [String], derived: [String]) {
        guard let material = materials.first(where: { $0.id == id }) else { return ([], []) }
        let key = PartMaterial.folded(material.name)
        var solids = [String]()
        for feature in features {
            guard let made = feature.material, !made.isBuiltIn, PartMaterial.folded(made.name) == key else { continue }
            solids.append(body(containing: feature.id).map { $0.isShown ? $0.label : feature.label } ?? feature.label)
        }
        let derived = materials.filter { $0.id != id && $0.base.map(PartMaterial.folded) == key }.map(\.name)
        return (solids, derived)
    }

    /// Makes the document's own materials `new`: some added, changed,
    /// renamed, put in another order or taken away, as one change.
    ///
    /// It is refused, and nothing is changed, where a material cannot be
    /// worked out (`DocumentMaterial.resolved`), and where one taken away
    /// is what a solid is made of or another is derived from: a material
    /// in use is not deleted. One renamed is followed, by the solids made
    /// of it and by what is derived from it; and every solid made of one
    /// that changed is given it as it now is.
    public mutating func setMaterials(_ new: [DocumentMaterial]) throws {
        var new = new
        for index in new.indices {
            new[index].name = new[index].name.oneLine.trimmingCharacters(in: .whitespaces)
            new[index].base = new[index].base?.oneLine.trimmingCharacters(in: .whitespaces)
            new[index].group = new[index].group.map(MaterialGroup.spelled)
        }
        // What each was called, for those called something else now.
        var renamed = [String: UUID]()
        for old in materials {
            guard let now = new.first(where: { $0.id == old.id }) else { continue }
            let (before, after) = (PartMaterial.folded(old.name), PartMaterial.folded(now.name))
            if before != after { renamed[before] = now.id }
        }
        let taken = Set(new.map { PartMaterial.folded($0.name) })
        for index in new.indices {
            guard let base = new[index].base.map(PartMaterial.folded), !taken.contains(base),
                  let id = renamed[base], let now = new.first(where: { $0.id == id }) else { continue }
            new[index].base = now.name
        }
        for old in materials where !new.contains(where: { $0.id == old.id }) {
            let (solids, derived) = uses(ofMaterial: old.id)
            let kept = derived.filter { name in new.contains { $0.name == name } }
            if let first = kept.first {
                throw KernelError(
                    "'\(old.name)' is what '\(first)' is derived from"
                        + (kept.count > 1 ? ", and \(kept.count - 1) more" : "")
                        + ": derive \(kept.count > 1 ? "them" : "it") from something else, or delete \(kept.count > 1 ? "them" : "it"), first."
                )
            }
            if let first = solids.first {
                throw KernelError(
                    "\(first)" + (solids.count > 1 ? " and \(solids.count - 1) more" : "")
                        + " \(solids.count > 1 ? "are" : "is") made of '\(old.name)': make \(solids.count > 1 ? "them" : "it") of something else first."
                )
            }
        }
        let (_, problems) = DocumentMaterial.resolved(new)
        if let problem = problems.first { throw KernelError(problem.message) }
        new = DocumentMaterial.pruned(new)
        let found = DocumentMaterial.resolved(new).found
        var named = [String: PartMaterial]()
        for material in new { named[PartMaterial.folded(material.name)] = found[material.id] }
        for (before, id) in renamed { named[before] = named[before] ?? found[id] }
        materials = new
        for index in features.indices {
            guard let made = features[index].material, !made.isBuiltIn,
                  let now = named[PartMaterial.folded(made.name)], now != made else { continue }
            features[index].material = now
        }
    }

    /// The document's own materials as they are written: those it has,
    /// and one complete in itself for any material a solid is made of
    /// that is neither the app's nor among them, as a solid brought in
    /// from another document may be, so that what is saved can be read.
    var writtenMaterials: [DocumentMaterial] {
        var written = materials
        var known = Set(written.map { PartMaterial.folded($0.name) })
        for feature in features {
            guard let made = feature.material, !made.isBuiltIn, PartMaterial(scriptName: made.name) == nil,
                  known.insert(PartMaterial.folded(made.name)).inserted else { continue }
            written.append(DocumentMaterial(name: made.name, copying: made))
        }
        return written.count == materials.count ? written : DocumentMaterial.pruned(written)
    }
}

extension DocumentMaterial {
    /// A figure as the text has it: whole where it is whole, and
    /// otherwise the shortest that reads back as exactly it, in powers of
    /// ten where it is very large or very small, as a resistivity is.
    static func text(_ value: Double) -> String {
        if value == value.rounded(), abs(value) < 1e15 { return String(format: "%.0f", value) }
        return ScriptNumber.exact(value)
    }

    /// What it says, as the arguments of its statement: its name, and
    /// then only what it says itself.
    var scriptArguments: [String] {
        var arguments = [ScriptName.string(name)]
        if let base { arguments.append("base = \(ScriptName.string(base))") }
        if let group { arguments.append("group = \(ScriptName.string(group))") }
        if let grade { arguments.append("grade = \(ScriptName.string(grade))") }
        if let color {
            let bytes = [color.x, color.y, color.z].map { Double($0) * 255 }
            if bytes.allSatisfy({ abs($0 - $0.rounded()) < 1e-3 && (0...255).contains($0) }) {
                arguments.append("color = \"#" + bytes.map { String(format: "%02x", Int($0.rounded())) }.joined() + "\"")
            } else {
                arguments.append("color = \(ScriptNumber.list([color.x, color.y, color.z].map(Double.init)))")
            }
        }
        if let isMetal { arguments.append("metal = \(isMetal)") }
        if let isBrittle { arguments.append("brittle = \(isBrittle)") }
        for figure in Figure.allCases {
            if let value = figures[figure] { arguments.append("\(figure.rawValue) = \(Self.text(value))") }
        }
        if let sellmeier {
            arguments.append("sellmeier = [" + sellmeier.map { ScriptNumber.exactList([$0.x, $0.y]) }.joined(separator: ", ") + "]")
        }
        if let transmits { arguments.append("transmits = \(ScriptNumber.exactList([transmits.lowerBound, transmits.upperBound]))") }
        if let note { arguments.append("note = \(ScriptName.string(note))") }
        return arguments
    }

    /// Its statement: `material("Black Anodized", base = "aluminum", emissivity = 0.85)`.
    var script: String { "material(" + scriptArguments.joined(separator: ", ") + ")" }
}

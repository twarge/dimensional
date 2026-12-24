// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

/// The materials the app has of its own: a short list of the stock the parts
/// drawn here are cut from, each with the color and finish of a machined
/// piece of it and its handbook figures. What a body is made of is a
/// `PartMaterial`, which is one of these or one of the document's own
/// (`DocumentMaterial`), and has the same figures either way.
public enum StockMaterial: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case delrin
    case blackDelrin = "black delrin"
    case peek = "PEEK"
    case aluminum
    case polyimide
    case alumina
    case glass
    case fusedSilica = "fused silica"
    /// A dense flint: high index, strong dispersion.
    case nSF11 = "N-SF11"
    /// Acrylic, as molded lenses are.
    case pmma = "PMMA"
    /// What the lenses in suppliers' catalogs are made of besides: see
    /// OpticalGlass.swift.
    case borosilicate
    case b270 = "B270"
    case nBaK4 = "N-BaK4", nBaF10 = "N-BaF10", nLaK22 = "N-LaK22"
    case nF2 = "N-F2", nSF5 = "N-SF5", nSF6 = "N-SF6", nSF10 = "N-SF10", nSF57 = "N-SF57"
    case sLAH64 = "S-LAH64", sTIH53 = "S-TIH53"
    case dZK3 = "D-ZK3", dZLaF52LA = "D-ZLaF52LA"
    case calciumFluoride = "calcium fluoride", magnesiumFluoride = "magnesium fluoride", bariumFluoride = "barium fluoride"
    case zincSelenide = "zinc selenide"
    case germanium
    case sapphire
    case quartz
    case silicon
    case copper
    case brass
    case nylon
    case abs = "ABS"
    case ptfe = "PTFE"
    case steel
    case stainlessSteel = "stainless steel"
    /// Gray cast iron, as a machine's base or a bracket is cast.
    case castIron = "cast iron"
    /// A hardwood, as a fixture or a case is made of.
    case wood

    public var id: String { rawValue }

    public var title: String {
        if let optical { return optical.title }
        return switch self {
        case .delrin: "Delrin"
        case .blackDelrin: "Black Delrin"
        case .peek: "PEEK"
        case .aluminum: "Aluminum"
        case .polyimide: "Polyimide"
        case .alumina: "Alumina"
        case .glass: "Glass"
        case .fusedSilica: "Fused Silica"
        case .nSF11: "N-SF11"
        case .pmma: "PMMA"
        case .quartz: "Quartz"
        case .silicon: "Silicon"
        case .copper: "Copper"
        case .brass: "Brass"
        case .nylon: "Nylon"
        case .abs: "ABS"
        case .ptfe: "PTFE"
        case .steel: "Steel"
        case .stainlessSteel: "Stainless Steel"
        case .castIron: "Cast Iron"
        case .wood: "Wood"
        default: preconditionFailure("\(self) is in opticalGlasses")
        }
    }

    /// Reads what a person might type: any case, with or without the space.
    public init?(scriptName: String) {
        let wanted = scriptName.lowercased().filter { !$0.isWhitespace && $0 != "-" && $0 != "_" }
        let aliases = ["acetal": StockMaterial.delrin, "pom": .delrin, "blackacetal": .blackDelrin,
                       "aluminium": .aluminum, "vespel": .polyimide, "kapton": .polyimide,
                       "bk7": .glass, "nbk7": .glass, "sf11": .nSF11, "acrylic": .pmma, "perspex": .pmma, "borofloat": .borosilicate, "borofloat33": .borosilicate, "pyrex": .borosilicate, "crownglass": .b270,
                       "sf5": .nSF5, "sf6": .nSF6, "nsf6ht": .nSF6, "sf10": .nSF10, "sf57": .nSF57, "bak4": .nBaK4, "baf10": .nBaF10, "lak22": .nLaK22,
                       "lah64": .sLAH64, "tih53": .sTIH53, "caf2": .calciumFluoride, "mgf2": .magnesiumFluoride, "baf2": .bariumFluoride,
                       "znse": .zincSelenide, "ge": .germanium, "al2o3": .sapphire,
                       "silica": .fusedSilica, "fusedquartz": .fusedSilica,
                       "crystalquartz": .quartz, "si": .silicon, "cu": .copper, "ofhc": .copper,
                       "nylon66": .nylon, "polyamide": .nylon, "pa66": .nylon, "teflon": .ptfe,
                       "mildsteel": .steel, "carbonsteel": .steel, "stainless": .stainlessSteel,
                       "304": .stainlessSteel, "ss304": .stainlessSteel,
                       "c360": .brass, "c36000": .brass, "iron": .castIron, "grayiron": .castIron,
                       "greyiron": .castIron, "maple": .wood, "hardwood": .wood]
        if let match = Self.allCases.first(where: {
            $0.rawValue.lowercased().filter { !$0.isWhitespace && $0 != "-" && $0 != "_" } == wanted
        }) {
            self = match
        } else if let match = aliases[wanted] {
            self = match
        } else {
            return nil
        }
    }

    /// The color of a machined surface, in sRGB.
    public var color: SIMD3<Float> {
        if let optical { return optical.color }
        return switch self {
        case .delrin: SIMD3(0.93, 0.92, 0.88)
        case .blackDelrin: SIMD3(0.035, 0.035, 0.04)
        case .peek: SIMD3(0.76, 0.66, 0.50)
        case .aluminum: SIMD3(0.91, 0.92, 0.93)
        case .polyimide: SIMD3(0.50, 0.26, 0.09)
        case .alumina: SIMD3(0.96, 0.95, 0.92)
        // The faint green of a pane seen through its thickness.
        case .glass: SIMD3(0.86, 0.94, 0.92)
        // Clearer than glass, with none of its green.
        case .fusedSilica: SIMD3(0.95, 0.97, 0.99)
        // The faint yellow of a dense flint.
        case .nSF11: SIMD3(0.96, 0.95, 0.86)
        case .pmma: SIMD3(0.96, 0.97, 0.98)
        case .quartz: SIMD3(0.97, 0.96, 0.95)
        // A polished wafer: a dark, slightly blue mirror.
        case .silicon: SIMD3(0.40, 0.42, 0.47)
        case .copper: SIMD3(0.95, 0.62, 0.50)
        // Natural nylon: a milky off-white.
        case .nylon: SIMD3(0.92, 0.90, 0.84)
        case .abs: SIMD3(0.90, 0.89, 0.86)
        case .ptfe: SIMD3(0.97, 0.97, 0.96)
        case .steel: SIMD3(0.62, 0.63, 0.64)
        case .stainlessSteel: SIMD3(0.76, 0.77, 0.78)
        // Machined brass: a yellow gold, paler than copper.
        case .brass: SIMD3(0.89, 0.76, 0.45)
        // Darker than steel, for the graphite in it.
        case .castIron: SIMD3(0.46, 0.46, 0.47)
        // Maple, sanded and unfinished.
        case .wood: SIMD3(0.84, 0.69, 0.50)
        default: preconditionFailure("\(self) is in opticalGlasses")
        }
    }

    /// How far a reflection is spread: 0 is a mirror, 1 is chalk.
    public var roughness: Float {
        if optical != nil { return isMetal ? 0.07 : 0.04 }
        return switch self {
        case .delrin: 0.42
        case .blackDelrin: 0.36
        case .peek: 0.48
        case .aluminum: 0.32
        case .polyimide: 0.38
        case .alumina: 0.85
        // Polished: a reflection in it is nearly a mirror's.
        case .glass, .fusedSilica, .quartz, .nSF11, .pmma: 0.04
        case .silicon: 0.07
        case .copper: 0.28
        case .nylon: 0.46
        case .abs: 0.40
        case .ptfe: 0.55
        case .steel: 0.36
        case .stainlessSteel: 0.30
        case .brass: 0.28
        case .castIron: 0.50
        case .wood: 0.72
        default: preconditionFailure("\(self) is in opticalGlasses")
        }
    }

    /// The groups the app's own are in, in the order they are listed: see
    /// `MaterialGroup`.
    public enum Group: String, CaseIterable, Sendable {
        case metals = "Metals"
        case plastics = "Plastics"
        case glass = "Glass"
        case ceramicsAndCrystals = "Ceramics & Crystals"
        case other = "Other"
    }

    /// The group it is in.
    public var group: Group {
        switch self {
        case .aluminum, .steel, .stainlessSteel, .castIron, .copper, .brass: .metals
        case .delrin, .blackDelrin, .peek, .nylon, .abs, .ptfe, .pmma, .polyimide: .plastics
        case .glass, .fusedSilica, .nSF11, .borosilicate, .b270, .nBaK4, .nBaF10, .nLaK22, .nF2, .nSF5, .nSF6, .nSF10, .nSF57,
             .sLAH64, .sTIH53, .dZK3, .dZLaF52LA: .glass
        case .alumina, .quartz, .sapphire, .silicon, .germanium, .calciumFluoride, .magnesiumFluoride, .bariumFluoride,
             .zincSelenide: .ceramicsAndCrystals
        case .wood: .other
        }
    }

    /// Whether it reflects as a metal does, in its own color. Silicon is
    /// not one, but a polished wafer looks it.
    public var isMetal: Bool {
        if let optical { return optical.isMetal }
        return switch self {
        case .aluminum, .copper, .brass, .silicon, .steel, .stainlessSteel, .castIron: true
        default: false
        }
    }

    /// How much of what is behind it a surface hides: 1 hides it all. What
    /// shows through is seen past two surfaces, the near and the far.
    public var opacity: Float {
        if let optical { return optical.opacity }
        return switch self {
        case .glass: 0.22
        case .quartz: 0.18
        case .fusedSilica: 0.14
        case .nSF11: 0.24
        case .pmma: 0.14
        default: 1
        }
    }

}

/// What a material is like to the things that are not light: how heavy,
/// how stiff, how well it carries heat and current.
///
/// Typical handbook figures at room temperature for the grade named in
/// `StockMaterial.grade`: good for a mass or a first estimate, and no
/// substitute for the data sheet of the stock actually bought. Several of
/// these vary a good deal with grade, direction or doping, as the notes say.
public struct MaterialProperties: Hashable, Sendable, Codable {
    /// kg/m³.
    public var density: Double
    /// Young's modulus, GPa.
    public var youngsModulus: Double
    /// W/(m·K).
    public var thermalConductivity: Double
    /// Linear, in µm/(m·K), which is parts per million per kelvin.
    public var thermalExpansion: Double
    /// J/(kg·K).
    public var specificHeat: Double
    /// Volume resistivity, Ω·m. Its inverse is the conductivity.
    public var electricalResistivity: Double
    /// Magnetic, relative to free space: 1 for everything here, to within
    /// a few parts in a thousand, but plain steel and cast iron.
    public var relativePermeability: Double
    /// Dielectric constant at low frequency; nil for a conductor.
    public var relativePermittivity: Double?
    /// In the visible, near 589 nm; for silicon, in the infrared where it
    /// is transparent. Nil for what light does not pass.
    public var refractiveIndex: Double?
    /// How the index changes with color: the terms of its Sellmeier
    /// equation, n² = 1 + Σ B λ² / (λ² − C) with λ in micrometers, B and C
    /// a pair. Nil for one index at every wavelength.
    public var sellmeier: [SIMD2<Double>]?
    /// The wavelengths it passes, in nanometers, where some it is used
    /// near it does not; nil for all.
    public var transmits: ClosedRange<Double>?
    /// What about these figures is rougher than the rest.
    public var note: String?

    /// S/m.
    public var electricalConductivity: Double { 1 / electricalResistivity }

    /// The mass of a volume given in cubic millimeters, in grams.
    public func mass(ofVolume cubicMillimeters: Double) -> Double {
        density * cubicMillimeters * 1e-6
    }
}

extension StockMaterial {
    /// The particular stock the figures are for.
    public var grade: String {
        if let optical { return optical.grade }
        return switch self {
        case .delrin: "Acetal homopolymer (Delrin 150)"
        case .blackDelrin: "Acetal homopolymer, black"
        case .peek: "Unfilled PEEK (450G)"
        case .aluminum: "6061-T6"
        case .polyimide: "Unfilled polyimide (Vespel SP-1)"
        case .alumina: "99.5 % alumina"
        case .glass: "Borosilicate crown (N-BK7)"
        case .fusedSilica: "Synthetic fused silica"
        case .nSF11: "Dense flint (Schott N-SF11)"
        case .pmma: "Optical-grade acrylic (PMMA)"
        case .quartz: "Crystalline quartz"
        case .silicon: "Single-crystal silicon, undoped"
        case .copper: "Oxygen-free copper (C10100)"
        case .nylon: "Nylon 6/6, unfilled"
        case .abs: "ABS, general purpose"
        case .ptfe: "Virgin PTFE"
        case .steel: "Low-carbon steel (1018)"
        case .stainlessSteel: "Austenitic stainless steel (304)"
        case .brass: "Free-machining brass (C36000, half hard)"
        case .castIron: "Gray cast iron (ASTM A48 class 30)"
        case .wood: "Hard maple, kiln dried to about 12 % moisture"
        default: preconditionFailure("\(self) is in opticalGlasses")
        }
    }

    public var properties: MaterialProperties {
        if let optical { return MaterialProperties(
            density: optical.density, youngsModulus: optical.stiffness, thermalConductivity: optical.conductivity,
            thermalExpansion: optical.expansion, specificHeat: optical.heat, electricalResistivity: optical.resistivity,
            relativePermeability: 1, relativePermittivity: optical.permittivity, refractiveIndex: optical.index,
            sellmeier: optical.sellmeier, transmits: optical.transmits, note: optical.note
        ) }
        return switch self {
        case .delrin, .blackDelrin:
            MaterialProperties(
                density: 1420, youngsModulus: 3.1, thermalConductivity: 0.36, thermalExpansion: 110,
                specificHeat: 1470, electricalResistivity: 1e13, relativePermeability: 1,
                relativePermittivity: 3.7
            )
        case .peek:
            MaterialProperties(
                density: 1300, youngsModulus: 3.7, thermalConductivity: 0.25, thermalExpansion: 47,
                specificHeat: 1340, electricalResistivity: 1e14, relativePermeability: 1,
                relativePermittivity: 3.2
            )
        case .aluminum:
            MaterialProperties(
                density: 2700, youngsModulus: 68.9, thermalConductivity: 167, thermalExpansion: 23.6,
                specificHeat: 896, electricalResistivity: 4.0e-8, relativePermeability: 1.00002
            )
        case .polyimide:
            MaterialProperties(
                density: 1430, youngsModulus: 3.1, thermalConductivity: 0.35, thermalExpansion: 54,
                specificHeat: 1130, electricalResistivity: 1e14, relativePermeability: 1,
                relativePermittivity: 3.6
            )
        case .alumina:
            MaterialProperties(
                density: 3890, youngsModulus: 370, thermalConductivity: 30, thermalExpansion: 8.1,
                specificHeat: 880, electricalResistivity: 1e12, relativePermeability: 1,
                relativePermittivity: 9.8
            )
        case .glass:
            MaterialProperties(
                density: 2510, youngsModulus: 82, thermalConductivity: 1.11, thermalExpansion: 7.1,
                specificHeat: 858, electricalResistivity: 1e12, relativePermeability: 1,
                relativePermittivity: 7, refractiveIndex: 1.517,
                // Schott's N-BK7.
                sellmeier: [SIMD2(1.03961212, 0.00600069867), SIMD2(0.231792344, 0.0200179144), SIMD2(1.01046945, 103.560653)],
                note: "Resistivity and permittivity vary between glasses."
            )
        case .fusedSilica:
            MaterialProperties(
                density: 2200, youngsModulus: 73, thermalConductivity: 1.38, thermalExpansion: 0.55,
                specificHeat: 740, electricalResistivity: 1e16, relativePermeability: 1,
                relativePermittivity: 3.8, refractiveIndex: 1.458,
                // Malitson, 1965.
                sellmeier: [
                    SIMD2(0.6961663, 0.0684043 * 0.0684043), SIMD2(0.4079426, 0.1162414 * 0.1162414), SIMD2(0.8974794, 9.896161 * 9.896161),
                ]
            )
        case .nSF11:
            MaterialProperties(
                density: 3220, youngsModulus: 92, thermalConductivity: 0.95, thermalExpansion: 8.5,
                specificHeat: 710, electricalResistivity: 1e12, relativePermeability: 1,
                relativePermittivity: 7, refractiveIndex: 1.785,
                // Schott's N-SF11.
                sellmeier: [SIMD2(1.73759695, 0.013188707), SIMD2(0.313747346, 0.0623068142), SIMD2(1.89878101, 155.23629)],
                note: "Resistivity and permittivity vary between glasses."
            )
        case .pmma:
            MaterialProperties(
                density: 1180, youngsModulus: 3.2, thermalConductivity: 0.19, thermalExpansion: 70,
                specificHeat: 1466, electricalResistivity: 1e14, relativePermeability: 1,
                relativePermittivity: 2.6, refractiveIndex: 1.4917,
                // One term, fitted to its index and the Abbe number of 57.4 that
                // optical acrylic is quoted at.
                sellmeier: [SIMD2(1.18785426, 0.0105144757)],
                note: "Its index falls by about 1e-4 for each kelvin it warms."
            )
        case .quartz:
            MaterialProperties(
                density: 2650, youngsModulus: 87, thermalConductivity: 8, thermalExpansion: 12,
                specificHeat: 740, electricalResistivity: 1e14, relativePermeability: 1,
                relativePermittivity: 4.5, refractiveIndex: 1.544,
                note: "A crystal: stiffness, conduction and expansion differ along and across its axis; these are in between."
            )
        case .silicon:
            MaterialProperties(
                density: 2329, youngsModulus: 160, thermalConductivity: 149, thermalExpansion: 2.6,
                specificHeat: 705, electricalResistivity: 2.3e3, relativePermeability: 1,
                relativePermittivity: 11.7, refractiveIndex: 3.48,
                // Salzberg and Villa, 1957, as Tatian fitted it.
                sellmeier: [
                    SIMD2(10.6684293, 0.301516485 * 0.301516485), SIMD2(0.0030434748, 1.13475115 * 1.13475115), SIMD2(1.54133408, 1104.0 * 1104.0),
                ],
                transmits: 1200...9000,
                note: "Resistivity is for undoped silicon and falls by orders of magnitude with doping; stiffness depends on direction; the index is at 1550 nm."
            )
        case .copper:
            MaterialProperties(
                density: 8940, youngsModulus: 117, thermalConductivity: 391, thermalExpansion: 17,
                specificHeat: 385, electricalResistivity: 1.72e-8, relativePermeability: 0.99999
            )
        case .nylon:
            MaterialProperties(
                density: 1140, youngsModulus: 2.8, thermalConductivity: 0.25, thermalExpansion: 80,
                specificHeat: 1670, electricalResistivity: 1e13, relativePermeability: 1,
                relativePermittivity: 3.6,
                note: "Nylon takes up water from the air, which softens it and changes its size and permittivity."
            )
        case .abs:
            MaterialProperties(
                density: 1050, youngsModulus: 2.3, thermalConductivity: 0.17, thermalExpansion: 90,
                specificHeat: 1400, electricalResistivity: 1e14, relativePermeability: 1,
                relativePermittivity: 2.9,
                note: "Printed ABS conducts less than molded, by how full the print is."
            )
        case .ptfe:
            MaterialProperties(
                density: 2200, youngsModulus: 0.5, thermalConductivity: 0.25, thermalExpansion: 120,
                specificHeat: 1000, electricalResistivity: 1e16, relativePermeability: 1,
                relativePermittivity: 2.1,
                note: "PTFE creeps under a steady load, and grows by more than 1 % across its 19 °C transition."
            )
        case .steel:
            MaterialProperties(
                density: 7870, youngsModulus: 205, thermalConductivity: 51.9, thermalExpansion: 11.5,
                specificHeat: 486, electricalResistivity: 1.59e-7, relativePermeability: 100,
                note: "Ferromagnetic: its permeability depends on the field and is a rough figure."
            )
        case .stainlessSteel:
            MaterialProperties(
                density: 8000, youngsModulus: 193, thermalConductivity: 16.2, thermalExpansion: 17.3,
                specificHeat: 500, electricalResistivity: 7.2e-7, relativePermeability: 1.008,
                note: "Cold work makes 304 slightly magnetic."
            )
        case .brass:
            MaterialProperties(
                density: 8500, youngsModulus: 97, thermalConductivity: 115, thermalExpansion: 20.5,
                specificHeat: 380, electricalResistivity: 6.6e-8, relativePermeability: 1.00001,
                note: "Free-machining brass has about 3 % lead in it."
            )
        case .castIron:
            MaterialProperties(
                density: 7200, youngsModulus: 100, thermalConductivity: 46, thermalExpansion: 10.8,
                specificHeat: 490, electricalResistivity: 8.0e-7, relativePermeability: 200,
                note: "Ferromagnetic: its permeability depends on the field and is a rough figure. Gray iron does not yield: it breaks in tension near 207 MPa, and is several times stronger in compression."
            )
        case .wood:
            MaterialProperties(
                density: 705, youngsModulus: 12.6, thermalConductivity: 0.16, thermalExpansion: 4,
                specificHeat: 1600, electricalResistivity: 1e10, relativePermeability: 1,
                relativePermittivity: 4,
                note: "Wood is many times stiffer and stronger along its grain than across it, and swells across it with moisture: stiffness, strength and expansion here are along the grain, conduction across it. Its resistivity and permittivity change by orders of magnitude with how much water it holds."
            )
        default: preconditionFailure("\(self) is in opticalGlasses")
        }
    }
}

/// What a body is made of: its name, how a machined piece of it looks, and
/// its figures, all of them, whichever material it is. One of the app's own
/// (`StockMaterial`, here as `PartMaterial.aluminum` and the rest) or one of
/// the document's (`DocumentMaterial`), which is worked out to one of these
/// from what it says and what it is derived from.
///
/// A feature names one, and everything built onto that feature's solid is
/// made of the same until a later feature says otherwise. The feature holds
/// the material as it is, figures and all, and the document writes only its
/// name: when one of the document's own is changed, the features made of it
/// are given it again (`DocumentContents.setMaterials`).
///
/// All it says is held apart from the value, which is one pointer wide: a
/// feature has a material in it, and features are passed about by the
/// hundred, so a material that was its figures laid end to end made every
/// one of them a third larger and the stack too small for a deep build.
@dynamicMemberLookup
public struct PartMaterial: Hashable, Sendable, Identifiable, Codable {
    /// Everything a material says. Each is read and set on the material
    /// itself, `material.name`, `material.properties.density = 2700`.
    public struct Contents: Hashable, Sendable, Codable {
        /// As the document writes it: `material = "stainless steel"`.
        public var name: String
        /// As a list shows it.
        public var title: String
        /// The particular stock the figures are for.
        public var grade: String
        /// The color of a machined surface, in sRGB.
        public var color: SIMD3<Float>
        /// How far a reflection is spread: 0 is a mirror, 1 is chalk.
        public var roughness: Float
        /// The group it is in, by its name: one of the app's
        /// (`StockMaterial.Group`) or one the document made. Every material
        /// is in one: see `MaterialGroup`.
        public var group: String
        /// Whether it reflects as a metal does, in its own color.
        public var isMetal: Bool
        /// How much of what is behind it a surface hides: 1 hides it all.
        public var opacity: Float
        public var properties: MaterialProperties
        /// How much it thins across as it is stretched.
        public var poissonsRatio: Double
        /// MPa: where it begins to yield, or for what breaks first a stress to
        /// design to in tension.
        public var yieldStrength: Double
        /// Whether it breaks before it yields.
        public var isBrittle: Bool
        /// Its loss factor η at 1 kHz and 20 °C: see `StockMaterial.lossFactor`.
        public var lossFactor: Double
        /// How well a bare, clean surface of it radiates heat, from 0 to 1.
        public var emissivity: Double
        /// The one of the app's own whose stiffness and loss it follows with
        /// rate and warmth (`viscoelasticity`), likewise: while it says no
        /// loss factor of its own.
        public var relaxation: StockMaterial?
        /// Whether it is one of the app's own, which a document cannot change.
        public var isBuiltIn: Bool
    }

    /// What it says, never changed once made: a material that is changed
    /// is given another.
    private final class Storage: Sendable {
        let contents: Contents
        init(_ contents: Contents) { self.contents = contents }
    }

    private var storage: Storage

    public subscript<Value>(dynamicMember path: WritableKeyPath<Contents, Value>) -> Value {
        get { storage.contents[keyPath: path] }
        set {
            var changed = storage.contents
            changed[keyPath: path] = newValue
            storage = Storage(changed)
        }
    }

    public static func == (a: PartMaterial, b: PartMaterial) -> Bool {
        a.storage === b.storage || a.storage.contents == b.storage.contents
    }

    public func hash(into hasher: inout Hasher) { hasher.combine(storage.contents) }

    public init(from decoder: Decoder) throws { storage = Storage(try Contents(from: decoder)) }

    public func encode(to encoder: Encoder) throws { try storage.contents.encode(to: encoder) }

    public var id: String { self.name }
    /// As the document writes it.
    public var scriptName: String { self.name }
    public var rawValue: String { self.name }

    public var isTransparent: Bool { self.opacity < 1 }

    /// The strength of the clear, glossy layer over the surface, which is
    /// what a reflection off glass is: there whatever shows through.
    public var clearcoat: Float { isTransparent ? 1 : 0 }

    /// One of the app's own.
    public init(_ stock: StockMaterial) {
        storage = Storage(Contents(
            name: stock.rawValue,
            title: stock.title,
            grade: stock.grade,
            color: stock.color,
            roughness: stock.roughness,
            group: stock.group.rawValue,
            isMetal: stock.isMetal,
            opacity: stock.opacity,
            properties: stock.properties,
            poissonsRatio: stock.poissonsRatio,
            yieldStrength: stock.yieldStrength,
            isBrittle: stock.isBrittle,
            lossFactor: stock.lossFactor,
            emissivity: stock.emissivity,
            relaxation: stock.viscoelasticity == nil ? nil : stock,
            isBuiltIn: true
        ))
    }

    /// One of the app's own, by its name exactly as the document writes it.
    public init?(rawValue: String) {
        guard let stock = StockMaterial(rawValue: rawValue) else { return nil }
        self.init(stock)
    }

    /// One of the app's own, as a person might type it: any case, with or
    /// without the space, or by another name it goes by.
    public init?(scriptName: String) {
        guard let stock = StockMaterial(scriptName: scriptName) else { return nil }
        self.init(stock)
    }

    /// A name as names are told apart: `Stainless Steel`, `stainless-steel`
    /// and `stainlesssteel` are one.
    public static func folded(_ name: String) -> String {
        name.lowercased().filter { !$0.isWhitespace && $0 != "-" && $0 != "_" }
    }

    /// What tells it from every other, figures and all, while the app
    /// runs: two of one name with different figures are different.
    public var stamp: String { "\(self.name)#\(hashValue)" }

    /// The app's own, in the order they are listed.
    public static let allCases: [PartMaterial] = StockMaterial.allCases.map(PartMaterial.init)

    public static let delrin = PartMaterial(.delrin)
    public static let blackDelrin = PartMaterial(.blackDelrin)
    public static let peek = PartMaterial(.peek)
    public static let aluminum = PartMaterial(.aluminum)
    public static let polyimide = PartMaterial(.polyimide)
    public static let alumina = PartMaterial(.alumina)
    public static let glass = PartMaterial(.glass)
    public static let fusedSilica = PartMaterial(.fusedSilica)
    public static let nSF11 = PartMaterial(.nSF11)
    public static let pmma = PartMaterial(.pmma)
    public static let sLAH64 = PartMaterial(.sLAH64)
    public static let quartz = PartMaterial(.quartz)
    public static let silicon = PartMaterial(.silicon)
    public static let copper = PartMaterial(.copper)
    public static let brass = PartMaterial(.brass)
    public static let nylon = PartMaterial(.nylon)
    public static let abs = PartMaterial(.abs)
    public static let ptfe = PartMaterial(.ptfe)
    public static let steel = PartMaterial(.steel)
    public static let stainlessSteel = PartMaterial(.stainlessSteel)
    public static let castIron = PartMaterial(.castIron)
    public static let wood = PartMaterial(.wood)
}

/// Materials that are listed together, as a submenu of the material menu
/// and a section of the Materials sidebar. Every material is in one group,
/// which it says by name (`PartMaterial.group`): there is a group while
/// something is in it, and nothing else says so. A document's own material
/// can be in one of the app's groups or in one of any other name.
public struct MaterialGroup: Hashable, Sendable, Identifiable {
    public var name: String
    public var materials: [PartMaterial]

    /// Groups are told apart as materials are: not by case, a space or a
    /// hyphen.
    public var id: String { PartMaterial.folded(name) }

    /// A group's name as it is kept: the app's spelling for one of the
    /// app's.
    static func spelled(_ name: String) -> String {
        let name = name.oneLine.trimmingCharacters(in: .whitespaces)
        let key = PartMaterial.folded(name)
        return StockMaterial.Group.allCases.first { PartMaterial.folded($0.rawValue) == key }?.rawValue ?? name
    }

    /// `materials` by group: the app's groups first, in their order, then
    /// the others by name, each with its materials in the order given.
    public static func sorted(_ materials: [PartMaterial]) -> [MaterialGroup] {
        var groups = StockMaterial.Group.allCases.map { MaterialGroup(name: $0.rawValue, materials: []) }
        let stock = groups.count
        for material in materials {
            let key = PartMaterial.folded(material.group)
            if let index = groups.firstIndex(where: { $0.id == key }) {
                groups[index].materials.append(material)
            } else {
                groups.append(MaterialGroup(name: material.group, materials: [material]))
            }
        }
        let own = groups[stock...].sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return (groups[..<stock] + own).filter { !$0.materials.isEmpty }
    }
}

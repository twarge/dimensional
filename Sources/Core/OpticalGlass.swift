// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

// The glasses and crystals catalog lenses are made of, beyond the few that
// PartMaterial.swift has with the app's other materials: all that is known
// of each, a row to a glass.
//
// Dispersion: the makers' Sellmeier terms, as refractiveindex.info has them
// (CC0): Schott's catalog of January 2017, Ohara's of November 2017, CDGM's
// of June 2022, and for the crystals the paper each row names. B 270's two
// terms are fitted here to the indices Schott publishes, within 0.0001.
// A lens molded to shape cools fast, and its glass has a lower index than
// the catalog's: D-ZK3 and D-ZLaF52LA are as molded, by a constant that
// brings Thorlabs' molded lenses to the focal lengths it gives them, and
// that LightPath's after-molding sheets agree with.
//
// The rest: Schott's Optical Glass Datasheets and its pages on B 270 and
// BOROFLOAT 33, Ohara's sheets of April 2025, CDGM's catalog, and for the
// crystals Crystran's pages, all read in December 2026. Where a maker gives
// no specific heat or conductivity the figure is a like glass's, and the
// row says so. Strengths are stresses to design to, well under what a
// polished piece breaks at.

/// All a glass or a crystal has as a material.
struct OpticalGlass {
    var title: String
    var grade: String
    var color = SIMD3<Float>(0.95, 0.96, 0.96)
    var opacity: Float = 0.18
    /// Whether it looks a metal, as a semiconductor does polished.
    var isMetal = false
    /// kg/m³, GPa, W/(m·K), µm/(m·K) and J/(kg·K).
    var density: Double, stiffness: Double, poisson: Double, conductivity: Double, expansion: Double, heat: Double
    /// MPa.
    var strength = 40.0
    var resistivity = 1e12, permittivity = 7.0
    /// At the yellow helium line, unless `note` says where.
    var index: Double
    /// See `MaterialProperties.sellmeier`.
    var sellmeier: [SIMD2<Double>]
    var transmits: ClosedRange<Double>?
    var note: String?
}

extension StockMaterial {
    /// Its row here; nil for the app's other materials.
    var optical: OpticalGlass? { Self.opticalGlasses[self] }

    private static let varies = "Resistivity and permittivity vary between glasses."
    private static let likeGlass = "Its specific heat is not published: a like glass's is given. "
    private static let likeGlasses = "Its specific heat and conductivity are not published: a like glass's are given. "

    static let opticalGlasses: [StockMaterial: OpticalGlass] = [
        // Its first term is constant with color.
        .borosilicate: OpticalGlass(
            title: "Borosilicate", grade: "Low-expansion borosilicate (Schott BOROFLOAT 33, as Pyrex is)",
            density: 2230, stiffness: 64, poisson: 0.20, conductivity: 1.2, expansion: 3.25, heat: 830,
            strength: 25, permittivity: 4.6, index: 1.4714,
            sellmeier: [SIMD2(0.3542, 0), SIMD2(0.78657, 0.10856 * 0.10856), SIMD2(0.18285, 4.427 * 4.427)],
            note: "Its expansion is from 20 to 300 °C. N-BK7, a borosilicate crown, is Glass."
        ),
        .b270: OpticalGlass(
            title: "B270", grade: "Clear soda-lime crown (Schott B 270)",
            density: 2560, stiffness: 71.1, poisson: 0.22, conductivity: 1, expansion: 9.4, heat: 800,
            index: 1.5230, sellmeier: [SIMD2(1.2856748, 0.00974), SIMD2(1, 100)],
            note: "Its conductivity is not published: a like glass's is given. Its expansion is from 20 to 300 °C."
        ),
        .nBaK4: OpticalGlass(
            title: "N-BaK4", grade: "Barium crown (Schott N-BAK4)",
            density: 3050, stiffness: 77, poisson: 0.240, conductivity: 0.88, expansion: 7, heat: 680,
            index: 1.56883,
            sellmeier: [SIMD2(1.28834642, 0.00779980626), SIMD2(0.132817724, 0.0315631177), SIMD2(0.945395373, 105.965875)],
            note: varies
        ),
        .nBaF10: OpticalGlass(
            title: "N-BaF10", grade: "Barium flint (Schott N-BAF10)",
            density: 3750, stiffness: 89, poisson: 0.271, conductivity: 0.78, expansion: 6.2, heat: 560,
            index: 1.67003,
            sellmeier: [SIMD2(1.5851495, 0.00926681282), SIMD2(0.143559385, 0.0424489805), SIMD2(1.08521269, 105.613573)],
            note: varies
        ),
        .nLaK22: OpticalGlass(
            title: "N-LaK22", grade: "Lanthanum crown (Schott N-LAK22)",
            density: 3770, stiffness: 90, poisson: 0.266, conductivity: 0.75, expansion: 6.6, heat: 540,
            index: 1.65113,
            sellmeier: [SIMD2(1.14229781, 0.00585778594), SIMD2(0.535138441, 0.0198546147), SIMD2(1.04088385, 100.834017)],
            note: varies
        ),
        .nF2: OpticalGlass(
            title: "N-F2", grade: "Flint (Schott N-F2)",
            density: 2650, stiffness: 82, poisson: 0.228, conductivity: 1.05, expansion: 7.8, heat: 810,
            index: 1.62005,
            sellmeier: [SIMD2(1.39757037, 0.00995906143), SIMD2(0.159201403, 0.0546931752), SIMD2(1.2686543, 119.248346)],
            note: varies
        ),
        .nSF5: OpticalGlass(
            title: "N-SF5", grade: "Dense flint (Schott N-SF5)",
            density: 2860, stiffness: 87, poisson: 0.237, conductivity: 1, expansion: 7.9, heat: 770,
            index: 1.67271,
            sellmeier: [SIMD2(1.52481889, 0.011254756), SIMD2(0.187085527, 0.0588995392), SIMD2(1.42729015, 129.141675)],
            note: varies
        ),
        .nSF6: OpticalGlass(
            title: "N-SF6", grade: "Dense flint (Schott N-SF6)", color: SIMD3(0.96, 0.95, 0.86), opacity: 0.24,
            density: 3370, stiffness: 93, poisson: 0.262, conductivity: 0.96, expansion: 9, heat: 690,
            index: 1.80518,
            sellmeier: [SIMD2(1.77931763, 0.0133714182), SIMD2(0.338149866, 0.0617533621), SIMD2(2.08734474, 174.01759)],
            note: varies
        ),
        .nSF10: OpticalGlass(
            title: "N-SF10", grade: "Dense flint (Schott N-SF10)", color: SIMD3(0.96, 0.95, 0.88), opacity: 0.22,
            density: 3050, stiffness: 87, poisson: 0.252, conductivity: 0.96, expansion: 9.4, heat: 740,
            index: 1.72828,
            sellmeier: [SIMD2(1.62153902, 0.0122241457), SIMD2(0.256287842, 0.0595736775), SIMD2(1.64447552, 147.468793)],
            note: varies
        ),
        .nSF57: OpticalGlass(
            title: "N-SF57", grade: "Dense flint (Schott N-SF57)", color: SIMD3(0.96, 0.95, 0.84), opacity: 0.25,
            density: 3530, stiffness: 96, poisson: 0.260, conductivity: 0.99, expansion: 8.5, heat: 660,
            index: 1.84666,
            sellmeier: [SIMD2(1.87543831, 0.0141749518), SIMD2(0.37375749, 0.0640509927), SIMD2(2.30001797, 177.389795)],
            note: varies
        ),
        .sLAH64: OpticalGlass(
            title: "S-LAH64", grade: "Dense lanthanum flint (Ohara S-LAH64)", opacity: 0.22,
            density: 4300, stiffness: 122.4, poisson: 0.294, conductivity: 0.856, expansion: 6.2, heat: 500,
            index: 1.788,
            sellmeier: [SIMD2(1.83021453, 0.0090482329), SIMD2(0.29156359, 0.0330756689), SIMD2(1.28544024, 89.3675501)],
            note: likeGlass + varies
        ),
        .sTIH53: OpticalGlass(
            title: "S-TIH53", grade: "Dense flint (Ohara S-TIH53)", color: SIMD3(0.96, 0.95, 0.84), opacity: 0.25,
            density: 3540, stiffness: 96, poisson: 0.266, conductivity: 1, expansion: 8.8, heat: 660,
            index: 1.84666,
            sellmeier: [SIMD2(1.87904886, 0.014412177), SIMD2(0.369719775, 0.063881799), SIMD2(2.33730863, 182.66818)],
            note: likeGlass + varies
        ),
        .dZK3: OpticalGlass(
            title: "D-ZK3", grade: "Crown for molding, as molded (CDGM D-ZK3)",
            density: 2830, stiffness: 97.67, poisson: 0.234, conductivity: 0.9, expansion: 7.2, heat: 680,
            index: 1.58646,
            sellmeier: [
                SIMD2(-0.008475, 0), SIMD2(1.33936811, 0.00760612309), SIMD2(0.148690268, 0.0238444644), SIMD2(1.00954033, 89.0419787),
            ],
            note: "Molding lowers its index by 0.0027. " + likeGlasses + varies
        ),
        .dZLaF52LA: OpticalGlass(
            title: "D-ZLaF52LA", grade: "Dense lanthanum flint for molding, as molded (CDGM D-ZLaF52LA)", opacity: 0.22,
            density: 4560, stiffness: 115.06, poisson: 0.300, conductivity: 0.85, expansion: 6.6, heat: 500,
            index: 1.80593,
            sellmeier: [
                SIMD2(-0.014719, 0), SIMD2(1.88205933, 0.00984915169), SIMD2(0.302908859, 0.0406191391), SIMD2(1.2538738, 95.893604),
            ],
            note: "Molding lowers its index by 0.0041. " + likeGlasses + varies
        ),
        // Malitson, 1963.
        .calciumFluoride: OpticalGlass(
            title: "Calcium Fluoride", grade: "Optical-grade crystal (CaF₂)", color: SIMD3(0.96, 0.97, 0.98), opacity: 0.12,
            density: 3180, stiffness: 75.8, poisson: 0.26, conductivity: 9.71, expansion: 18.85, heat: 854,
            strength: 36, resistivity: 1e16, permittivity: 6.8, index: 1.4338,
            sellmeier: [
                SIMD2(0.5675888, 0.050263605 * 0.050263605), SIMD2(0.4710914, 0.1003909 * 0.1003909), SIMD2(3.8484723, 34.64904 * 34.64904),
            ],
            transmits: 130...10000, note: "A crystal: its stiffness depends on direction."
        ),
        // Dodge, 1984.
        .magnesiumFluoride: OpticalGlass(
            title: "Magnesium Fluoride", grade: "Optical-grade crystal (MgF₂)", color: SIMD3(0.96, 0.97, 0.98), opacity: 0.12,
            density: 3180, stiffness: 138, poisson: 0.276, conductivity: 29.4, expansion: 10.5, heat: 1003,
            strength: 49, resistivity: 1e16, permittivity: 5, index: 1.3777,
            sellmeier: [
                SIMD2(0.48755108, 0.04338408 * 0.04338408), SIMD2(0.39875031, 0.09461442 * 0.09461442), SIMD2(2.3120353, 23.793604 * 23.793604),
            ],
            transmits: 120...7000,
            note: "A crystal: conduction and expansion differ along and across its axis, and are in between here. Its index is the ordinary ray's."
        ),
        // Malitson, 1964.
        .bariumFluoride: OpticalGlass(
            title: "Barium Fluoride", grade: "Optical-grade crystal (BaF₂)", color: SIMD3(0.96, 0.97, 0.98), opacity: 0.12,
            density: 4890, stiffness: 53.07, poisson: 0.343, conductivity: 11.72, expansion: 18.1, heat: 410,
            strength: 26, resistivity: 1e16, permittivity: 7.3, index: 1.4744,
            sellmeier: [
                SIMD2(0.643356, 0.057789 * 0.057789), SIMD2(0.506762, 0.10968 * 0.10968), SIMD2(3.8261, 46.3864 * 46.3864),
            ],
            transmits: 150...12000, note: "A crystal: its stiffness depends on direction."
        ),
        // Connolly and others, 1979, as Tatian fitted it.
        .zincSelenide: OpticalGlass(
            title: "Zinc Selenide", grade: "Polycrystalline (ZnSe)", color: SIMD3(0.97, 0.80, 0.35), opacity: 0.4,
            density: 5270, stiffness: 67.2, poisson: 0.28, conductivity: 18, expansion: 7.1, heat: 339,
            strength: 55, resistivity: 1e10, permittivity: 9, index: 2.6246,
            sellmeier: [
                SIMD2(4.45813734, 0.200859853 * 0.200859853), SIMD2(0.467216334, 0.391371166 * 0.391371166),
                SIMD2(2.8956629, 47.1362108 * 47.1362108),
            ],
            transmits: 550...18000, note: "Its index at 10.6 µm is 2.403."
        ),
        // Burnett and others, 2016.
        .germanium: OpticalGlass(
            title: "Germanium", grade: "Optical-grade germanium (Ge)", color: SIMD3(0.45, 0.45, 0.47), opacity: 1, isMetal: true,
            density: 5330, stiffness: 102.7, poisson: 0.28, conductivity: 58.6, expansion: 6.1, heat: 310,
            strength: 70, resistivity: 0.46, permittivity: 16, index: 4.004,
            sellmeier: [SIMD2(0.4886331, 1.393959), SIMD2(14.5142535, 0.1626427), SIMD2(0.0091224, 752.19)],
            transmits: 2000...14000,
            note: "The index is at 10.6 µm: it passes no visible light. Resistivity is for undoped germanium, and falls with doping."
        ),
        // Malitson and Dodge, 1972.
        .sapphire: OpticalGlass(
            title: "Sapphire", grade: "Synthetic sapphire (Al₂O₃)", color: SIMD3(0.96, 0.97, 0.98), opacity: 0.16,
            density: 3970, stiffness: 335, poisson: 0.25, conductivity: 27.2, expansion: 5.3, heat: 763,
            strength: 275, resistivity: 1e14, permittivity: 10, index: 1.7682,
            sellmeier: [
                SIMD2(1.4313493, 0.0726631 * 0.0726631), SIMD2(0.65054713, 0.1193242 * 0.1193242), SIMD2(5.3414021, 18.028251 * 18.028251),
            ],
            transmits: 200...5000,
            note: "A crystal: expansion differs along and across its axis, and is in between here. Its index is the ordinary ray's."
        ),
    ]
}

// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation

// Wood screws: DIN's, with the DIN 7998 thread, and ASME B18.6.1's. Each is
// one of the shapes the machine screws have, its head drawn as theirs is,
// on a shank that runs straight down to a point (FastenerShapes.swift), its
// thread a sharp ridge from its core d3 out to its diameter, cut where it is
// modeled. Fasteners.swift says what each number means; a wood screw's
// numbers also have d3, its thread's core, and the holes drilled for it:
// pilot, blind in what it is screwed into, and shank, right through what it
// holds down for its shank to pass.
//
// Its size is named for its diameter, with no M: a 5 mm wood screw 40 long
// is a 5×40 DIN 7997; an inch one by its gauge, #8.
//
// The holes: a metric one's pilot is 0.7 of its diameter, EN 1995-1-1's
// (Eurocode 5, 10.4.5) lead hole for the threaded part, to the tenth
// below, so no wider than its core; its
// shank's, DIN 74-1's d1 for form A, ISO 273's medium clearance; and a
// countersunk one's countersink DIN 74-1's form A, 90° and d2 across. An
// inch one's are Aspen Fasteners' (`asmeWoodHoleTable`): ASME B18.6.1 has
// no table of them.
//
// Sizes a table here leaves out are those whose numbers could not be found:
// DIN 97's 1.6 and 5.5 and DIN 7997's 2 and 5.5 (DIN 7998's thread for 1.6
// and 5.5, and DIN 7997 2's recess); DIN 7997's 7 and 8, which DIN's table
// of masses for it has no lengths for; ASME B18.6.1's #7 and #9 with a
// cross recess (its size of recess). EN 14592 says how a timber screw must
// perform, not what it measures, and DIN 7505, the chipboard screw it
// replaced, was withdrawn, so neither is here; nor is ASME B18.6.1's round
// head, for want of a table of it.

extension FastenerCatalog {

    /// DIN's wood screws are threaded from the point for 0.6 of their
    /// length, the least DIN 96's, 97's and 7997's drawings give (b ≥
    /// 0.6 l, as fasten.it has them), and come to a point 40° across (its
    /// 20° each side of the axis), which they do not dimension: as the
    /// workbench draws them (FSmakeWoodScrew.py).
    static let dinWood = FastenerStandard.Wood(threaded: 0.6, point: 0.5 / tan(20 * Double.pi / 180))

    /// ASME B18.6.1's are threaded for 2/3 of their length (its 2.4.1, as
    /// the workbench has it) and taper to the point over a diameter.
    static let asmeWood = FastenerStandard.Wood(threaded: 2.0 / 3, point: 1)

    /// The lengths DIN's tables of masses for DIN 96 and DIN 97 (12.1986)
    /// have a row for, as fasten.it has them; each size is in all of them
    /// from its shortest to its longest. Some are marked X, "commercial
    /// sizes", rather than given a mass: they are here as well.
    static let din96Lengths: [Double] = [8, 10, 12, 14, 16, 18, 20, 25, 30, 35, 40, 45, 50, 60, 70, 80]

    /// DIN 7997's, as fasten.it has its table of masses.
    static let din7997Lengths: [Double] = [10, 12, 16, 20, 25, 30, 35, 40, 45, 50, 60, 70, 80]

    /// DIN 74-1 (2003), table 1, form A, the countersink for a countersunk
    /// wood screw (DIN 95, 97, 7995 and 7997), by d: d1, the hole for its
    /// shank, which is ISO 273's medium clearance (DIN EN 20273) and 4.5,
    /// 5.5 and 7 besides, and d2, the countersink's diameter, 90° ± 1°. It
    /// has no 10.
    static let din74A: [Double: (clearance: Double, countersink: Double)] = [
        1.6: (1.8, 3.7), 2: (2.4, 4.6), 2.5: (2.9, 5.7), 3: (3.4, 6.5), 3.5: (3.9, 7.6), 4: (4.5, 8.6),
        4.5: (5, 9.5), 5: (5.5, 10.4), 5.5: (6, 11.4), 6: (6.6, 12.4), 7: (7.6, 14.4), 8: (9, 16.4),
    ]

    /// A DIN wood screw `standard` with the holes drilled for each of its
    /// sizes: its pilot 0.7 of its diameter, to the tenth below, which
    /// keeps it within DIN 7998's core (EN 1995-1-1, 10.4.5 (1): the lead
    /// hole for the threaded part about 70 % of the shank's diameter); the
    /// hole for its shank DIN 74-1's d1, or past 8,
    /// ISO 273's medium clearance; a countersunk one's countersink DIN
    /// 74-1's form A. Sold in those of `series` from its shortest length to
    /// its longest, where there is one.
    static func dinWoodHoles(_ standard: FastenerStandard, soldIn series: [Double]? = nil) -> FastenerStandard {
        var made = standard
        for index in made.sizes.indices {
            let size = made.sizes[index], d = size.diameter
            if let series, let range = size.lengths { made.sizes[index].sold = series.filter { range.contains($0) } }
            made.sizes[index].numbers["pilot"] = (7 * d).rounded(.down) / 10
            made.sizes[index].numbers["shank"] = din74A[d]?.clearance ?? HoleRecipe.metricClearance[d]
            if standard.shape == .countersunk, let sink = din74A[d] {
                made.mouths[size.name] = .countersink(diameter: sink.countersink, angle: 90)
            }
        }
        return made
    }

    /// The holes drilled for ASME B18.6.1's wood screws, in inches, by
    /// gauge, as Aspen Fasteners' wood screw spec sheet has them (its table
    /// 4, "for reference only"; aspenfasteners.com/content/pdf/
    /// woodscrew_spec_sheet.pdf): right through what is held down, its body
    /// hole for a cut thread, the body's mean diameter to the nearest 1/64;
    /// and blind, its pilot for hardwood, which Machinery's Handbook (31st
    /// ed., Pilot Hole Drill Sizes for Wood Screws) gives as well for #2 to
    /// #14.
    static let asmeWoodHoleTable: [String: (shank: Double, pilot: Double)] = [
        "#0": (1.0 / 16, 1.0 / 32), "#1": (5.0 / 64, 1.0 / 32), "#2": (5.0 / 64, 3.0 / 64), "#3": (3.0 / 32, 1.0 / 16),
        "#4": (7.0 / 64, 1.0 / 16), "#5": (1.0 / 8, 5.0 / 64), "#6": (9.0 / 64, 5.0 / 64), "#7": (5.0 / 32, 3.0 / 32),
        "#8": (5.0 / 32, 3.0 / 32), "#9": (11.0 / 64, 7.0 / 64), "#10": (3.0 / 16, 7.0 / 64), "#12": (7.0 / 32, 1.0 / 8),
        "#14": (15.0 / 64, 9.0 / 64), "#16": (17.0 / 64, 5.0 / 32), "#18": (19.0 / 64, 3.0 / 16),
        "#20": (5.0 / 16, 13.0 / 64), "#24": (3.0 / 8, 7.0 / 32),
    ]

    /// An ASME B18.6.1 `standard` with the holes drilled for each of its
    /// sizes, from `asmeWoodHoleTable`.
    static func asmeWoodHoles(_ standard: FastenerStandard) -> FastenerStandard {
        var made = standard
        for index in made.sizes.indices {
            guard let holes = asmeWoodHoleTable[made.sizes[index].name] else { continue }
            made.sizes[index].numbers["shank"] = holes.shank * 25.4
            made.sizes[index].numbers["pilot"] = holes.pilot * 25.4
        }
        return made
    }

    /// DIN 96: slotted half round head wood screw.
    static let din96 = dinWoodHoles(FastenerStandard(
        id: "DIN96", code: "DIN 96", title: "Slotted half round head wood screw", shape: .buttonHead, drive: .slot,
        sizes: [
            row("2", 2, 0.9, width: 4, height: 1.4, drive: 0.5, depth: 0.8, lengths: 8...20, n: ["d3": 1.4]),
            row("2.5", 2.5, 1.1, width: 5, height: 1.7, drive: 0.6, depth: 1, lengths: 8...30, n: ["d3": 1.7]),
            row("3", 3, 1.35, width: 6, height: 2.1, drive: 0.8, depth: 1.2, lengths: 10...40, n: ["d3": 2.1]),
            row("3.5", 3.5, 1.6, width: 7, height: 2.4, drive: 0.8, depth: 1.4, lengths: 10...60, n: ["d3": 2.4]),
            row("4", 4, 1.8, width: 8, height: 2.8, drive: 1, depth: 1.6, lengths: 12...60, n: ["d3": 2.8]),
            row("4.5", 4.5, 2, width: 9, height: 3.1, drive: 1, depth: 1.8, lengths: 16...60, n: ["d3": 3.1]),
            row("5", 5, 2.2, width: 10, height: 3.5, drive: 1.2, depth: 2.1, lengths: 16...70, n: ["d3": 3.5]),
            row("6", 6, 2.6, width: 12, height: 4.2, drive: 1.6, depth: 2.4, lengths: 20...80, n: ["d3": 4.2]),
            row("7", 7, 3.2, width: 14, height: 4.9, drive: 2, depth: 3, lengths: 20...80, n: ["d3": 4.9]),
            row("8", 8, 3.6, width: 16, height: 5.6, drive: 2, depth: 3.2, lengths: 20...80, n: ["d3": 5.6]),
        ],
        source: "DIN 96, as FsData/din96def.csv has it: dk, k, n (the slot), t, d3 and P (DIN 7998's thread); lengths from DIN's table of masses for it (12.1986), as fasten.it has it.",
        wood: dinWood
    ), soldIn: din96Lengths)

    /// DIN 97: slotted countersunk wood screw.
    static let din97 = countersunk(dinWoodHoles(FastenerStandard(
        id: "DIN97", code: "DIN 97", title: "Slotted countersunk wood screw", shape: .countersunk, drive: .slot,
        sizes: [
            row("2", 2, 0.9, width: 3.8, height: 1.2, drive: 0.5, depth: 0.5, lengths: 8...20, n: ["d3": 1.4]),
            row("2.5", 2.5, 1.1, width: 4.7, height: 1.5, drive: 0.6, depth: 0.6, lengths: 8...30, n: ["d3": 1.7]),
            row("3", 3, 1.35, width: 5.6, height: 1.65, drive: 0.8, depth: 0.725, lengths: 10...40, n: ["d3": 2.1]),
            row("3.5", 3.5, 1.6, width: 6.5, height: 1.93, drive: 0.8, depth: 0.85, lengths: 10...60, n: ["d3": 2.4]),
            row("4", 4, 1.8, width: 7.5, height: 2.2, drive: 1, depth: 0.95, lengths: 12...60, n: ["d3": 2.8]),
            row("4.5", 4.5, 2, width: 8.3, height: 2.35, drive: 1, depth: 1.05, lengths: 16...60, n: ["d3": 3.1]),
            row("5", 5, 2.2, width: 9.2, height: 2.5, drive: 1.2, depth: 1.15, lengths: 16...80, n: ["d3": 3.5]),
            row("6", 6, 2.6, width: 11, height: 3, drive: 1.6, depth: 1.4, lengths: 20...80, n: ["d3": 4.2]),
            row("7", 7, 3.2, width: 12.5, height: 3.5, drive: 2, depth: 1.65, lengths: 40...80, n: ["d3": 4.9]),
            row("8", 8, 3.6, width: 14.5, height: 4, drive: 2, depth: 1.85, lengths: 40...80, n: ["d3": 5.6]),
            row("10", 10, 4.5, width: 18, height: 5, drive: 2.5, depth: 2.3, lengths: 40...80, n: ["d3": 7]),
        ],
        source: "DIN 97 (12.2016), as fasten.it's table of it has it: D (dk), k max, n nom, t's mean; d3 and P, DIN 7998's thread, from FsData/din96def.csv (din571def.csv for 10); lengths from DIN's table of masses for it (12.1986), as fasten.it has it. DIN 74-1 has no countersink for 10: its is 90°, as wide as its head rounded up to a tenth, as other countersunk screws' are.",
        wood: dinWood
    ), soldIn: din96Lengths))

    /// DIN 7997: cross recessed countersunk wood screw.
    static let din7997 = countersunk(dinWoodHoles(FastenerStandard(
        id: "DIN7997", code: "DIN 7997", title: "Cross recessed countersunk wood screw", shape: .countersunk, drive: .cross,
        sizes: [
            row("2.5", 2.5, 1.1, width: 4.7, height: 1.5, drive: 2.7, lengths: 10...20, recess: "1", n: ["d3": 1.7]),
            row("3", 3, 1.35, width: 5.6, height: 1.65, drive: 2.9, lengths: 10...40, recess: "1", n: ["d3": 2.1]),
            row("3.5", 3.5, 1.6, width: 6.5, height: 1.93, drive: 3.9, lengths: 10...45, recess: "2", n: ["d3": 2.4]),
            row("4", 4, 1.8, width: 7.5, height: 2.2, drive: 4.4, lengths: 12...60, recess: "2", n: ["d3": 2.8]),
            row("4.5", 4.5, 2, width: 8.3, height: 2.35, drive: 4.6, lengths: 16...60, recess: "2", n: ["d3": 3.1]),
            row("5", 5, 2.2, width: 9.2, height: 2.5, drive: 4.8, lengths: 16...80, recess: "2", n: ["d3": 3.5]),
            row("6", 6, 2.6, width: 11, height: 3, drive: 6.6, lengths: 20...80, recess: "3", n: ["d3": 4.2]),
        ],
        source: "DIN 7997 (12.2016), as fasten.it's table of it has it: dk, k max, its cross recess's number and m (type H); d3 and P, DIN 7998's thread, from FsData/din96def.csv; lengths from DIN's table of masses for it, as fasten.it has it, which has none for 7 or 8.",
        wood: dinWood
    ), soldIn: din7997Lengths))

    /// DIN 571: hex head wood screw.
    static let din571 = dinWoodHoles(FastenerStandard(
        id: "DIN571", code: "DIN 571", title: "Hex head wood screw", shape: .hexHead,
        sizes: [
            row("4", 4, 1.8, width: 7, height: 2.8, lengths: 16...40, n: ["d3": 2.8]),
            row("5", 5, 2.2, width: 8, height: 3.5, lengths: 16...40, n: ["d3": 3.5]),
            row("6", 6, 2.6, width: 10, height: 4, lengths: 20...60, n: ["d3": 4.2]),
            row("8", 8, 3.6, width: 13, height: 5.5, lengths: 25...100, n: ["d3": 5.6]),
            row("10", 10, 4.5, width: 17, height: 7, lengths: 30...100, n: ["d3": 7]),
            row("12", 12, 5, width: 19, height: 8, lengths: 35...120, n: ["d3": 9]),
            row("16", 16, 6, width: 24, height: 10, lengths: 50...160, n: ["d3": 12]),
            row("20", 20, 7, width: 30, height: 13, lengths: 60...200, n: ["d3": 15]),
        ],
        source: "DIN 571, as FsData/din571def.csv has it: ds, s, k, d3 and P (DIN 7998's thread); lengths from its DIN571range.",
        wood: dinWood
    ))

    // ASME B18.6.1's, from FsData/asmeb18.6.1.2def.csv, in inches: its
    // gauge's basic diameter, which is its table's E (the body's largest)
    // less 0.004; P; A max, the head's sharp diameter, as `width`, and the
    // mean of A max and A min, its real one, as `head`; H; J and T, the
    // slot; d3 as E less twice F, the thread's depth, as the workbench
    // draws it; lengths from its range; the holes from `asmeWoodHoleTable`. A cross recess is
    // ASMEB18.6.1.3extra's cT and mH; an oval head's dome is
    // ASMEB18.6.1.4extra's O, the head's whole height, less H. Its head is
    // 82°, and its countersink too.

    /// ASME B18.6.1: slotted flat countersunk head wood screw.
    static let asmeB18_6_1_2 = inchCountersunk(asmeWoodHoles(FastenerStandard(
        id: "ASMEB18.6.1.2", code: "ASME B18.6.1", title: "Slotted flat head wood screw", shape: .countersunk, drive: .slot,
        sizes: [
            row("#0", 0.06 * 25.4, 25.4 / 32, width: 0.119 * 25.4, height: 0.035 * 25.4, drive: 0.023 * 25.4, depth: 0.015 * 25.4, lengths: 0.25 * 25.4...0.5 * 25.4, head: 0.109 * 25.4, n: ["d3": 0.044 * 25.4]),
            row("#1", 0.073 * 25.4, 25.4 / 28, width: 0.146 * 25.4, height: 0.043 * 25.4, drive: 0.026 * 25.4, depth: 0.019 * 25.4, lengths: 0.25 * 25.4...0.5 * 25.4, head: 0.1345 * 25.4, n: ["d3": 0.057 * 25.4]),
            row("#2", 0.086 * 25.4, 25.4 / 26, width: 0.172 * 25.4, height: 0.051 * 25.4, drive: 0.031 * 25.4, depth: 0.023 * 25.4, lengths: 0.25 * 25.4...0.5 * 25.4, head: 0.1595 * 25.4, n: ["d3": 0.07 * 25.4]),
            row("#3", 0.099 * 25.4, 25.4 / 24, width: 0.199 * 25.4, height: 0.059 * 25.4, drive: 0.035 * 25.4, depth: 0.027 * 25.4, lengths: 0.25 * 25.4...0.625 * 25.4, head: 0.185 * 25.4, n: ["d3": 0.075 * 25.4]),
            row("#4", 0.112 * 25.4, 25.4 / 22, width: 0.225 * 25.4, height: 0.067 * 25.4, drive: 0.039 * 25.4, depth: 0.03 * 25.4, lengths: 0.375 * 25.4...1.5 * 25.4, head: 0.21 * 25.4, n: ["d3": 0.084 * 25.4]),
            row("#5", 0.125 * 25.4, 25.4 / 20, width: 0.252 * 25.4, height: 0.075 * 25.4, drive: 0.043 * 25.4, depth: 0.034 * 25.4, lengths: 0.375 * 25.4...1.5 * 25.4, head: 0.236 * 25.4, n: ["d3": 0.093 * 25.4]),
            row("#6", 0.138 * 25.4, 25.4 / 18, width: 0.279 * 25.4, height: 0.083 * 25.4, drive: 0.048 * 25.4, depth: 0.038 * 25.4, lengths: 0.375 * 25.4...2 * 25.4, head: 0.2615 * 25.4, n: ["d3": 0.102 * 25.4]),
            row("#7", 0.151 * 25.4, 25.4 / 16, width: 0.305 * 25.4, height: 0.091 * 25.4, drive: 0.048 * 25.4, depth: 0.041 * 25.4, lengths: 0.375 * 25.4...2 * 25.4, head: 0.2865 * 25.4, n: ["d3": 0.111 * 25.4]),
            row("#8", 0.164 * 25.4, 25.4 / 15, width: 0.332 * 25.4, height: 0.1 * 25.4, drive: 0.054 * 25.4, depth: 0.045 * 25.4, lengths: 0.5 * 25.4...3 * 25.4, head: 0.312 * 25.4, n: ["d3": 0.122 * 25.4]),
            row("#9", 0.177 * 25.4, 25.4 / 14, width: 0.358 * 25.4, height: 0.108 * 25.4, drive: 0.054 * 25.4, depth: 0.049 * 25.4, lengths: 0.625 * 25.4...3 * 25.4, head: 0.337 * 25.4, n: ["d3": 0.129 * 25.4]),
            row("#10", 0.19 * 25.4, 25.4 / 13, width: 0.385 * 25.4, height: 0.116 * 25.4, drive: 0.06 * 25.4, depth: 0.053 * 25.4, lengths: 0.625 * 25.4...3.5 * 25.4, head: 0.3625 * 25.4, n: ["d3": 0.134 * 25.4]),
            row("#12", 0.216 * 25.4, 25.4 / 11, width: 0.438 * 25.4, height: 0.132 * 25.4, drive: 0.067 * 25.4, depth: 0.06 * 25.4, lengths: 0.75 * 25.4...3.5 * 25.4, head: 0.4135 * 25.4, n: ["d3": 0.158 * 25.4]),
            row("#14", 0.242 * 25.4, 25.4 / 10, width: 0.507 * 25.4, height: 0.153 * 25.4, drive: 0.075 * 25.4, depth: 0.07 * 25.4, lengths: 0.75 * 25.4...4 * 25.4, head: 0.4795 * 25.4, n: ["d3": 0.176 * 25.4]),
            row("#16", 0.268 * 25.4, 25.4 / 9, width: 0.544 * 25.4, height: 0.164 * 25.4, drive: 0.075 * 25.4, depth: 0.075 * 25.4, lengths: 1.5 * 25.4...5 * 25.4, head: 0.5145 * 25.4, n: ["d3": 0.196 * 25.4]),
            row("#18", 0.294 * 25.4, 25.4 / 8, width: 0.635 * 25.4, height: 0.191 * 25.4, drive: 0.084 * 25.4, depth: 0.083 * 25.4, lengths: 2.5 * 25.4...5 * 25.4, head: 0.6015 * 25.4, n: ["d3": 0.214 * 25.4]),
            row("#20", 0.32 * 25.4, 25.4 / 8, width: 0.65 * 25.4, height: 0.196 * 25.4, drive: 0.084 * 25.4, depth: 0.09 * 25.4, lengths: 2 * 25.4...5 * 25.4, head: 0.616 * 25.4, n: ["d3": 0.232 * 25.4]),
            row("#24", 0.372 * 25.4, 25.4 / 7, width: 0.762 * 25.4, height: 0.23 * 25.4, drive: 0.094 * 25.4, depth: 0.106 * 25.4, lengths: 2 * 25.4...6 * 25.4, head: 0.7235 * 25.4, n: ["d3": 0.276 * 25.4]),
        ],
        source: "ASME B18.6.1, slotted flat heads, as FsData/asmeb18.6.1.2def.csv has it in inches: E less 0.004, P, A max and A min, H, J, T, E less 2F; lengths from its ASMEB18.6.1.2range. Its head and countersink are 82°.",
        isInch: true,
        wood: asmeWood
    )))

    /// ASME B18.6.1: cross recessed flat countersunk head wood screw.
    static let asmeB18_6_1_3 = inchCountersunk(asmeWoodHoles(FastenerStandard(
        id: "ASMEB18.6.1.3", code: "ASME B18.6.1", title: "Phillips flat head wood screw", shape: .countersunk, drive: .cross,
        sizes: [
            row("#0", 0.06 * 25.4, 25.4 / 32, width: 0.119 * 25.4, height: 0.035 * 25.4, drive: 0.062 * 25.4, lengths: 0.25 * 25.4...0.5 * 25.4, head: 0.109 * 25.4, recess: "0", n: ["d3": 0.044 * 25.4]),
            row("#1", 0.073 * 25.4, 25.4 / 28, width: 0.146 * 25.4, height: 0.043 * 25.4, drive: 0.07 * 25.4, lengths: 0.25 * 25.4...0.5 * 25.4, head: 0.1345 * 25.4, recess: "0", n: ["d3": 0.057 * 25.4]),
            row("#2", 0.086 * 25.4, 25.4 / 26, width: 0.172 * 25.4, height: 0.051 * 25.4, drive: 0.096 * 25.4, lengths: 0.25 * 25.4...0.5 * 25.4, head: 0.1595 * 25.4, recess: "1", n: ["d3": 0.07 * 25.4]),
            row("#3", 0.099 * 25.4, 25.4 / 24, width: 0.199 * 25.4, height: 0.059 * 25.4, drive: 0.1 * 25.4, lengths: 0.25 * 25.4...0.625 * 25.4, head: 0.185 * 25.4, recess: "1", n: ["d3": 0.075 * 25.4]),
            row("#4", 0.112 * 25.4, 25.4 / 22, width: 0.225 * 25.4, height: 0.067 * 25.4, drive: 0.122 * 25.4, lengths: 0.375 * 25.4...1.5 * 25.4, head: 0.21 * 25.4, recess: "1", n: ["d3": 0.084 * 25.4]),
            row("#5", 0.125 * 25.4, 25.4 / 20, width: 0.252 * 25.4, height: 0.075 * 25.4, drive: 0.148 * 25.4, lengths: 0.375 * 25.4...1.5 * 25.4, head: 0.236 * 25.4, recess: "2", n: ["d3": 0.093 * 25.4]),
            row("#6", 0.138 * 25.4, 25.4 / 18, width: 0.279 * 25.4, height: 0.083 * 25.4, drive: 0.168 * 25.4, lengths: 0.375 * 25.4...2 * 25.4, head: 0.2615 * 25.4, recess: "2", n: ["d3": 0.102 * 25.4]),
            row("#8", 0.164 * 25.4, 25.4 / 15, width: 0.332 * 25.4, height: 0.1 * 25.4, drive: 0.182 * 25.4, lengths: 0.5 * 25.4...3 * 25.4, head: 0.312 * 25.4, recess: "2", n: ["d3": 0.122 * 25.4]),
            row("#10", 0.19 * 25.4, 25.4 / 13, width: 0.385 * 25.4, height: 0.116 * 25.4, drive: 0.198 * 25.4, lengths: 0.625 * 25.4...3.5 * 25.4, head: 0.3625 * 25.4, recess: "2", n: ["d3": 0.134 * 25.4]),
            row("#12", 0.216 * 25.4, 25.4 / 11, width: 0.438 * 25.4, height: 0.132 * 25.4, drive: 0.262 * 25.4, lengths: 0.75 * 25.4...3.5 * 25.4, head: 0.4135 * 25.4, recess: "3", n: ["d3": 0.158 * 25.4]),
            row("#14", 0.242 * 25.4, 25.4 / 10, width: 0.507 * 25.4, height: 0.153 * 25.4, drive: 0.283 * 25.4, lengths: 0.75 * 25.4...4 * 25.4, head: 0.4795 * 25.4, recess: "3", n: ["d3": 0.176 * 25.4]),
            row("#16", 0.268 * 25.4, 25.4 / 9, width: 0.544 * 25.4, height: 0.164 * 25.4, drive: 0.303 * 25.4, lengths: 1.5 * 25.4...5 * 25.4, head: 0.5145 * 25.4, recess: "3", n: ["d3": 0.196 * 25.4]),
            row("#18", 0.294 * 25.4, 25.4 / 8, width: 0.635 * 25.4, height: 0.191 * 25.4, drive: 0.365 * 25.4, lengths: 2.5 * 25.4...5 * 25.4, head: 0.6015 * 25.4, recess: "4", n: ["d3": 0.214 * 25.4]),
            row("#20", 0.32 * 25.4, 25.4 / 8, width: 0.65 * 25.4, height: 0.196 * 25.4, drive: 0.378 * 25.4, lengths: 2 * 25.4...5 * 25.4, head: 0.616 * 25.4, recess: "4", n: ["d3": 0.232 * 25.4]),
            row("#24", 0.372 * 25.4, 25.4 / 7, width: 0.762 * 25.4, height: 0.23 * 25.4, drive: 0.393 * 25.4, lengths: 2 * 25.4...6 * 25.4, head: 0.7235 * 25.4, recess: "4", n: ["d3": 0.276 * 25.4]),
        ],
        source: "ASME B18.6.1, cross recessed flat heads, as FsData/asmeb18.6.1.2def.csv has it in inches (as the slotted ones), its recess from asmeb18.6.1.3def.csv (ASMEB18.6.1.3extra: cT, mH), which has none for #7 or #9. Its head and countersink are 82°.",
        isInch: true,
        wood: asmeWood
    )))

    /// ASME B18.6.1: slotted oval countersunk head wood screw.
    static let asmeB18_6_1_4 = inchCountersunk(asmeWoodHoles(FastenerStandard(
        id: "ASMEB18.6.1.4", code: "ASME B18.6.1", title: "Slotted oval head wood screw", shape: .raisedCountersunk, drive: .slot,
        sizes: [
            row("#0", 0.06 * 25.4, 25.4 / 32, width: 0.119 * 25.4, height: 0.035 * 25.4, drive: 0.023 * 25.4, depth: 0.015 * 25.4, lengths: 0.25 * 25.4...0.5 * 25.4, head: 0.109 * 25.4, n: ["d3": 0.044 * 25.4, "f": 0.021 * 25.4]),
            row("#1", 0.073 * 25.4, 25.4 / 28, width: 0.146 * 25.4, height: 0.043 * 25.4, drive: 0.026 * 25.4, depth: 0.019 * 25.4, lengths: 0.25 * 25.4...0.5 * 25.4, head: 0.1345 * 25.4, n: ["d3": 0.057 * 25.4, "f": 0.025 * 25.4]),
            row("#2", 0.086 * 25.4, 25.4 / 26, width: 0.172 * 25.4, height: 0.051 * 25.4, drive: 0.031 * 25.4, depth: 0.023 * 25.4, lengths: 0.25 * 25.4...0.5 * 25.4, head: 0.1595 * 25.4, n: ["d3": 0.07 * 25.4, "f": 0.029 * 25.4]),
            row("#3", 0.099 * 25.4, 25.4 / 24, width: 0.199 * 25.4, height: 0.059 * 25.4, drive: 0.035 * 25.4, depth: 0.027 * 25.4, lengths: 0.25 * 25.4...0.625 * 25.4, head: 0.185 * 25.4, n: ["d3": 0.075 * 25.4, "f": 0.033 * 25.4]),
            row("#4", 0.112 * 25.4, 25.4 / 22, width: 0.225 * 25.4, height: 0.067 * 25.4, drive: 0.039 * 25.4, depth: 0.03 * 25.4, lengths: 0.375 * 25.4...1.5 * 25.4, head: 0.21 * 25.4, n: ["d3": 0.084 * 25.4, "f": 0.037 * 25.4]),
            row("#5", 0.125 * 25.4, 25.4 / 20, width: 0.252 * 25.4, height: 0.075 * 25.4, drive: 0.043 * 25.4, depth: 0.034 * 25.4, lengths: 0.375 * 25.4...1.5 * 25.4, head: 0.236 * 25.4, n: ["d3": 0.093 * 25.4, "f": 0.041 * 25.4]),
            row("#6", 0.138 * 25.4, 25.4 / 18, width: 0.279 * 25.4, height: 0.083 * 25.4, drive: 0.048 * 25.4, depth: 0.038 * 25.4, lengths: 0.375 * 25.4...2 * 25.4, head: 0.2615 * 25.4, n: ["d3": 0.102 * 25.4, "f": 0.045 * 25.4]),
            row("#7", 0.151 * 25.4, 25.4 / 16, width: 0.305 * 25.4, height: 0.091 * 25.4, drive: 0.048 * 25.4, depth: 0.041 * 25.4, lengths: 0.375 * 25.4...2 * 25.4, head: 0.2865 * 25.4, n: ["d3": 0.111 * 25.4, "f": 0.049 * 25.4]),
            row("#8", 0.164 * 25.4, 25.4 / 15, width: 0.332 * 25.4, height: 0.1 * 25.4, drive: 0.054 * 25.4, depth: 0.045 * 25.4, lengths: 0.5 * 25.4...3 * 25.4, head: 0.312 * 25.4, n: ["d3": 0.122 * 25.4, "f": 0.052 * 25.4]),
            row("#9", 0.177 * 25.4, 25.4 / 14, width: 0.358 * 25.4, height: 0.108 * 25.4, drive: 0.054 * 25.4, depth: 0.049 * 25.4, lengths: 0.625 * 25.4...3 * 25.4, head: 0.337 * 25.4, n: ["d3": 0.129 * 25.4, "f": 0.056 * 25.4]),
            row("#10", 0.19 * 25.4, 25.4 / 13, width: 0.385 * 25.4, height: 0.116 * 25.4, drive: 0.06 * 25.4, depth: 0.053 * 25.4, lengths: 0.625 * 25.4...3.5 * 25.4, head: 0.3625 * 25.4, n: ["d3": 0.134 * 25.4, "f": 0.06 * 25.4]),
            row("#12", 0.216 * 25.4, 25.4 / 11, width: 0.438 * 25.4, height: 0.132 * 25.4, drive: 0.067 * 25.4, depth: 0.06 * 25.4, lengths: 0.75 * 25.4...3.5 * 25.4, head: 0.4135 * 25.4, n: ["d3": 0.158 * 25.4, "f": 0.068 * 25.4]),
            row("#14", 0.242 * 25.4, 25.4 / 10, width: 0.507 * 25.4, height: 0.153 * 25.4, drive: 0.075 * 25.4, depth: 0.07 * 25.4, lengths: 0.75 * 25.4...4 * 25.4, head: 0.4795 * 25.4, n: ["d3": 0.176 * 25.4, "f": 0.079 * 25.4]),
            row("#16", 0.268 * 25.4, 25.4 / 9, width: 0.544 * 25.4, height: 0.164 * 25.4, drive: 0.075 * 25.4, depth: 0.075 * 25.4, lengths: 1.5 * 25.4...5 * 25.4, head: 0.5145 * 25.4, n: ["d3": 0.196 * 25.4, "f": 0.084 * 25.4]),
            row("#18", 0.294 * 25.4, 25.4 / 8, width: 0.635 * 25.4, height: 0.191 * 25.4, drive: 0.084 * 25.4, depth: 0.083 * 25.4, lengths: 2.5 * 25.4...5 * 25.4, head: 0.6015 * 25.4, n: ["d3": 0.214 * 25.4, "f": 0.099 * 25.4]),
            row("#20", 0.32 * 25.4, 25.4 / 8, width: 0.65 * 25.4, height: 0.196 * 25.4, drive: 0.084 * 25.4, depth: 0.09 * 25.4, lengths: 2 * 25.4...5 * 25.4, head: 0.616 * 25.4, n: ["d3": 0.232 * 25.4, "f": 0.1 * 25.4]),
            row("#24", 0.372 * 25.4, 25.4 / 7, width: 0.762 * 25.4, height: 0.23 * 25.4, drive: 0.094 * 25.4, depth: 0.106 * 25.4, lengths: 2 * 25.4...6 * 25.4, head: 0.7235 * 25.4, n: ["d3": 0.276 * 25.4, "f": 0.117 * 25.4]),
        ],
        source: "ASME B18.6.1, slotted oval heads, as FsData/asmeb18.6.1.2def.csv has it in inches (as the flat ones), the dome over the rim asmeb18.6.1.4def.csv's O (ASMEB18.6.1.4extra) less H. Its head and countersink are 82°.",
        isInch: true,
        wood: asmeWood
    )))

    /// ASME B18.6.1: cross recessed oval countersunk head wood screw.
    static let asmeB18_6_1_5 = inchCountersunk(asmeWoodHoles(FastenerStandard(
        id: "ASMEB18.6.1.5", code: "ASME B18.6.1", title: "Phillips oval head wood screw", shape: .raisedCountersunk, drive: .cross,
        sizes: [
            row("#0", 0.06 * 25.4, 25.4 / 32, width: 0.119 * 25.4, height: 0.035 * 25.4, drive: 0.062 * 25.4, lengths: 0.25 * 25.4...0.5 * 25.4, head: 0.109 * 25.4, recess: "0", n: ["d3": 0.044 * 25.4, "f": 0.021 * 25.4]),
            row("#1", 0.073 * 25.4, 25.4 / 28, width: 0.146 * 25.4, height: 0.043 * 25.4, drive: 0.07 * 25.4, lengths: 0.25 * 25.4...0.5 * 25.4, head: 0.1345 * 25.4, recess: "0", n: ["d3": 0.057 * 25.4, "f": 0.025 * 25.4]),
            row("#2", 0.086 * 25.4, 25.4 / 26, width: 0.172 * 25.4, height: 0.051 * 25.4, drive: 0.096 * 25.4, lengths: 0.25 * 25.4...0.5 * 25.4, head: 0.1595 * 25.4, recess: "1", n: ["d3": 0.07 * 25.4, "f": 0.029 * 25.4]),
            row("#3", 0.099 * 25.4, 25.4 / 24, width: 0.199 * 25.4, height: 0.059 * 25.4, drive: 0.1 * 25.4, lengths: 0.25 * 25.4...0.625 * 25.4, head: 0.185 * 25.4, recess: "1", n: ["d3": 0.075 * 25.4, "f": 0.033 * 25.4]),
            row("#4", 0.112 * 25.4, 25.4 / 22, width: 0.225 * 25.4, height: 0.067 * 25.4, drive: 0.122 * 25.4, lengths: 0.375 * 25.4...1.5 * 25.4, head: 0.21 * 25.4, recess: "1", n: ["d3": 0.084 * 25.4, "f": 0.037 * 25.4]),
            row("#5", 0.125 * 25.4, 25.4 / 20, width: 0.252 * 25.4, height: 0.075 * 25.4, drive: 0.148 * 25.4, lengths: 0.375 * 25.4...1.5 * 25.4, head: 0.236 * 25.4, recess: "2", n: ["d3": 0.093 * 25.4, "f": 0.041 * 25.4]),
            row("#6", 0.138 * 25.4, 25.4 / 18, width: 0.279 * 25.4, height: 0.083 * 25.4, drive: 0.168 * 25.4, lengths: 0.375 * 25.4...2 * 25.4, head: 0.2615 * 25.4, recess: "2", n: ["d3": 0.102 * 25.4, "f": 0.045 * 25.4]),
            row("#8", 0.164 * 25.4, 25.4 / 15, width: 0.332 * 25.4, height: 0.1 * 25.4, drive: 0.182 * 25.4, lengths: 0.5 * 25.4...3 * 25.4, head: 0.312 * 25.4, recess: "2", n: ["d3": 0.122 * 25.4, "f": 0.052 * 25.4]),
            row("#10", 0.19 * 25.4, 25.4 / 13, width: 0.385 * 25.4, height: 0.116 * 25.4, drive: 0.198 * 25.4, lengths: 0.625 * 25.4...3.5 * 25.4, head: 0.3625 * 25.4, recess: "2", n: ["d3": 0.134 * 25.4, "f": 0.06 * 25.4]),
            row("#12", 0.216 * 25.4, 25.4 / 11, width: 0.438 * 25.4, height: 0.132 * 25.4, drive: 0.262 * 25.4, lengths: 0.75 * 25.4...3.5 * 25.4, head: 0.4135 * 25.4, recess: "3", n: ["d3": 0.158 * 25.4, "f": 0.068 * 25.4]),
            row("#14", 0.242 * 25.4, 25.4 / 10, width: 0.507 * 25.4, height: 0.153 * 25.4, drive: 0.283 * 25.4, lengths: 0.75 * 25.4...4 * 25.4, head: 0.4795 * 25.4, recess: "3", n: ["d3": 0.176 * 25.4, "f": 0.079 * 25.4]),
            row("#16", 0.268 * 25.4, 25.4 / 9, width: 0.544 * 25.4, height: 0.164 * 25.4, drive: 0.303 * 25.4, lengths: 1.5 * 25.4...5 * 25.4, head: 0.5145 * 25.4, recess: "3", n: ["d3": 0.196 * 25.4, "f": 0.084 * 25.4]),
            row("#18", 0.294 * 25.4, 25.4 / 8, width: 0.635 * 25.4, height: 0.191 * 25.4, drive: 0.365 * 25.4, lengths: 2.5 * 25.4...5 * 25.4, head: 0.6015 * 25.4, recess: "4", n: ["d3": 0.214 * 25.4, "f": 0.099 * 25.4]),
            row("#20", 0.32 * 25.4, 25.4 / 8, width: 0.65 * 25.4, height: 0.196 * 25.4, drive: 0.378 * 25.4, lengths: 2 * 25.4...5 * 25.4, head: 0.616 * 25.4, recess: "4", n: ["d3": 0.232 * 25.4, "f": 0.1 * 25.4]),
            row("#24", 0.372 * 25.4, 25.4 / 7, width: 0.762 * 25.4, height: 0.23 * 25.4, drive: 0.393 * 25.4, lengths: 2 * 25.4...6 * 25.4, head: 0.7235 * 25.4, recess: "4", n: ["d3": 0.276 * 25.4, "f": 0.117 * 25.4]),
        ],
        source: "ASME B18.6.1, cross recessed oval heads, as FsData/asmeb18.6.1.2def.csv, asmeb18.6.1.3def.csv and asmeb18.6.1.4def.csv have them in inches (as the flat and slotted oval ones), with no recess for #7 or #9. Its head and countersink are 82°.",
        isInch: true,
        wood: asmeWood
    )))
}

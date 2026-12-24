// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

// The standards added from the Fasteners workbench's tables wholesale
// (FsData/, December 2026), each size from M1.6 to M24 that is not a
// second-choice one (in brackets there): written out from those files by a
// script, each standard saying which file and columns its numbers are, so
// that they can be checked against it number for number. Fasteners.swift
// says what each number means for each shape.

extension FastenerCatalog {

    /// DIN 7984: low head socket cap screw.
    static let din7984 = FastenerStandard(
        id: "DIN7984", code: "DIN 7984", title: "Low head socket cap screw", shape: .cylinderHead, drive: .hexSocket,
        sizes: [
            row("M3", 3, 0.5, width: 5.5, height: 2, drive: 2, depth: 1.5, b: 12, lengths: 5...20),
            row("M4", 4, 0.7, width: 7, height: 2.8, drive: 2.5, depth: 2.3, b: 14, lengths: 6...25),
            row("M5", 5, 0.8, width: 8.5, height: 3.5, drive: 3, depth: 2.7, b: 16, lengths: 8...30),
            row("M6", 6, 1, width: 10, height: 4, drive: 4, depth: 3, b: 18, lengths: 10...40),
            row("M8", 8, 1.25, width: 13, height: 5, drive: 5, depth: 3.8, b: 22, lengths: 12...60),
            row("M10", 10, 1.5, width: 16, height: 6, drive: 7, depth: 4.5, b: 26, lengths: 16...70),
            row("M12", 12, 1.75, width: 18, height: 7, drive: 8, depth: 5, b: 30, lengths: 20...80),
            row("M16", 16, 2, width: 24, height: 9, drive: 12, depth: 5.5, b: 38, lengths: 30...80),
            row("M20", 20, 2.5, width: 30, height: 11, drive: 14, depth: 7.5, b: 46, lengths: 40...100),
            row("M24", 24, 3, width: 36, height: 13, drive: 17, depth: 8, b: 54, lengths: 50...100),
        ],
        source: "DIN 7984, as FsData/din7984def.csv has it: dk_max, k, s_mean, t, b; lengths from its DIN7984range.",
        mouths: lowCounterbores
    )

    /// DIN 6912: low head socket cap screw, pilot recess.
    static let din6912 = FastenerStandard(
        id: "DIN6912", code: "DIN 6912", title: "Low head socket cap screw, pilot recess", shape: .cylinderHead, drive: .hexSocket,
        sizes: [
            row("M4", 4, 0.7, width: 7, height: 2.8, drive: 3, depth: 1.6, b: 14, lengths: 10...50, n: ["t2": 3.3]),
            row("M5", 5, 0.8, width: 8.5, height: 3.5, drive: 4, depth: 2, b: 16, lengths: 10...60, n: ["t2": 4]),
            row("M6", 6, 1, width: 10, height: 4, drive: 5, depth: 2.5, b: 18, lengths: 10...70, n: ["t2": 5]),
            row("M8", 8, 1.25, width: 13, height: 5, drive: 6, depth: 3, b: 22, lengths: 12...80, n: ["t2": 6.5]),
            row("M10", 10, 1.5, width: 16, height: 6.5, drive: 8, depth: 3.5, b: 26, lengths: 16...90, n: ["t2": 7.5]),
            row("M12", 12, 1.75, width: 18, height: 7.5, drive: 10, depth: 4, b: 30, lengths: 16...100, n: ["t2": 9]),
            row("M16", 16, 2, width: 24, height: 10, drive: 14, depth: 5.5, b: 38, lengths: 20...140, n: ["t2": 11.5]),
            row("M20", 20, 2.5, width: 30, height: 12, drive: 17, depth: 6.5, b: 46, lengths: 30...180, n: ["t2": 14]),
            row("M24", 24, 3, width: 36, height: 14, drive: 19, depth: 7, b: 54, lengths: 60...200, n: ["t2": 16]),
        ],
        source: "DIN 6912, as FsData/din6912def.csv has it: dk_max, k, s_mean, t1 (the socket), t2 (the pilot recess under it), b; lengths from its DIN6912range.",
        mouths: lowCounterbores
    )

    /// ISO 14579: torx socket head cap screw.
    static let iso14579 = FastenerStandard(
        id: "ISO14579", code: "ISO 14579", title: "Torx socket head cap screw", shape: .cylinderHead, drive: .hexalobular,
        sizes: [
            row("M2", 2, 0.4, width: 3.8, height: 2, depth: 0.8, b: 16, lengths: 3...20, recess: "T6"),
            row("M2.5", 2.5, 0.45, width: 4.5, height: 2.5, depth: 1, b: 17, lengths: 4...25, recess: "T8"),
            row("M3", 3, 0.5, width: 5.5, height: 3, depth: 1.2, b: 18, lengths: 5...30, recess: "T10"),
            row("M4", 4, 0.7, width: 7, height: 4, depth: 1.7, b: 20, lengths: 6...40, recess: "T20"),
            row("M5", 5, 0.8, width: 8.5, height: 5, depth: 1.9, b: 22, lengths: 8...50, recess: "T25"),
            row("M6", 6, 1, width: 10, height: 6, depth: 2.3, b: 24, lengths: 10...60, recess: "T30"),
            row("M8", 8, 1.25, width: 13, height: 8, depth: 3.2, b: 28, lengths: 12...80, recess: "T45"),
            row("M10", 10, 1.5, width: 16, height: 10, depth: 3.8, b: 32, lengths: 16...100, recess: "T50"),
            row("M12", 12, 1.75, width: 18, height: 12, depth: 5, b: 36, lengths: 20...120, recess: "T55"),
            row("M16", 16, 2, width: 24, height: 16, depth: 6.8, b: 44, lengths: 25...160, recess: "T70"),
            row("M20", 20, 2.5, width: 30, height: 20, depth: 9, b: 52, lengths: 30...200, recess: "T90"),
        ],
        source: "ISO 14579:2011, its head ISO 4762's: dk_max, k, b from FsData/iso4762def.csv, and its recess and t_mean from iso14579def.csv; lengths from its ISO14579range.",
        mouths: capCounterbores
    )

    /// ISO 14580: torx cheese head screw.
    static let iso14580 = counterbored(FastenerStandard(
        id: "ISO14580", code: "ISO 14580", title: "Torx cheese head screw", shape: .cylinderHead, drive: .hexalobular,
        sizes: [
            row("M2", 2, 0.4, width: 3.8, height: 1.55, depth: 0.8, b: 25, lengths: 3...20, recess: "T6"),
            row("M2.5", 2.5, 0.45, width: 4.5, height: 1.85, depth: 0.9, b: 25, lengths: 3...25, recess: "T8"),
            row("M3", 3, 0.5, width: 5.5, height: 2.4, depth: 1.2, b: 25, lengths: 4...30, recess: "T10"),
            row("M4", 4, 0.7, width: 7, height: 3.1, depth: 1.5, b: 38, lengths: 5...40, recess: "T20"),
            row("M5", 5, 0.8, width: 8.5, height: 3.65, depth: 1.7, b: 38, lengths: 6...50, recess: "T25"),
            row("M6", 6, 1, width: 10, height: 4.4, depth: 2.1, b: 38, lengths: 8...60, recess: "T30"),
            row("M8", 8, 1.25, width: 13, height: 5.8, depth: 2.9, b: 38, lengths: 10...80, recess: "T45"),
            row("M10", 10, 1.5, width: 16, height: 6.9, depth: 3.3, b: 38, lengths: 12...80, recess: "T50"),
        ],
        source: "ISO 14580:2011, as FsData/iso1207def.csv (ISO14580def: dk, b) and iso14580def.csv (ISO14580extra: the recess, k, t_mean) have it; lengths from its ISO14580range."
    ))

    /// ISO 1207: slotted cheese head screw.
    static let iso1207 = counterbored(FastenerStandard(
        id: "ISO1207", code: "ISO 1207", title: "Slotted cheese head screw", shape: .cylinderHead, drive: .slot,
        sizes: [
            row("M1.6", 1.6, 0.35, width: 3, height: 1.1, drive: 0.46, depth: 0.45, b: 25, lengths: 2...16),
            row("M2", 2, 0.4, width: 3.8, height: 1.4, drive: 0.56, depth: 0.6, b: 25, lengths: 3...20),
            row("M2.5", 2.5, 0.45, width: 4.5, height: 1.8, drive: 0.66, depth: 0.7, b: 25, lengths: 3...25),
            row("M3", 3, 0.5, width: 5.5, height: 2, drive: 0.86, depth: 0.85, b: 25, lengths: 4...30),
            row("M4", 4, 0.7, width: 7, height: 2.6, drive: 1.26, depth: 1.1, b: 38, lengths: 5...40),
            row("M5", 5, 0.8, width: 8.5, height: 3.3, drive: 1.26, depth: 1.3, b: 38, lengths: 6...50),
            row("M6", 6, 1, width: 10, height: 3.9, drive: 1.66, depth: 1.6, b: 38, lengths: 8...60),
            row("M8", 8, 1.25, width: 13, height: 5, drive: 2.06, depth: 2, b: 38, lengths: 10...80),
            row("M10", 10, 1.5, width: 16, height: 6, drive: 2.56, depth: 2.4, b: 38, lengths: 12...80),
        ],
        source: "ISO 1207:2011, as FsData/iso1207def.csv has it: dk, k, n_min (the slot), t_min, b; lengths from its ISO1207range."
    ))

    /// ISO 4162: hex flange bolt.
    static let iso4162 = FastenerStandard(
        id: "ISO4162", code: "ISO 4162", title: "Hex flange bolt", shape: .flangeHead, drive: .none,
        sizes: [
            row("M5", 5, 0.8, width: 7, height: 5.6, b: 16, lengths: 10...50, n: ["dc": 11.4, "c": 1]),
            row("M6", 6, 1, width: 8, height: 6.8, b: 18, lengths: 12...60, n: ["dc": 13.6, "c": 1.1]),
            row("M8", 8, 1.25, width: 10, height: 8.5, b: 22, lengths: 16...80, n: ["dc": 17, "c": 1.2]),
            row("M10", 10, 1.5, width: 13, height: 9.7, b: 26, lengths: 20...100, n: ["dc": 20.8, "c": 1.5]),
            row("M12", 12, 1.75, width: 15, height: 11.9, b: 30, lengths: 25...120, n: ["dc": 24.7, "c": 1.8]),
            row("M16", 16, 2, width: 21, height: 15.1, b: 38, lengths: 35...160, n: ["dc": 32.8, "c": 2.4]),
        ],
        source: "ISO 4162:2012, as FsData/iso4162def.csv has it: s_max, k_max, d_c_max (the flange), c_min (its rim), b_1 (l ≤ 125); lengths from its ISO4162range."
    )

    /// ISO 15071: hex flange bolt, fine grade.
    static let iso15071 = FastenerStandard(
        id: "ISO15071", code: "ISO 15071", title: "Hex flange bolt, fine grade", shape: .flangeHead, drive: .none,
        sizes: [
            row("M5", 5, 0.8, width: 7, height: 5.6, b: 16, lengths: 10...50, n: ["dc": 11.4, "c": 1]),
            row("M6", 6, 1, width: 8, height: 6.9, b: 18, lengths: 12...60, n: ["dc": 13.6, "c": 1.1]),
            row("M8", 8, 1.25, width: 10, height: 8.5, b: 22, lengths: 16...80, n: ["dc": 17, "c": 1.2]),
            row("M10", 10, 1.5, width: 13, height: 9.7, b: 26, lengths: 20...100, n: ["dc": 20.8, "c": 1.5]),
            row("M12", 12, 1.75, width: 15, height: 12.1, b: 30, lengths: 25...120, n: ["dc": 24.7, "c": 1.8]),
            row("M16", 16, 2, width: 21, height: 15.2, b: 38, lengths: 40...160, n: ["dc": 32.8, "c": 2.4]),
        ],
        source: "ISO 15071:2011, as FsData/iso15071def.csv has it: s_max, k_max, d_c_max (the flange), c_min (its rim), b_1 (l ≤ 125); lengths from its ISO15071range."
    )

    /// EN 1662: hex flange bolt.
    static let en1662 = FastenerStandard(
        id: "EN1662", code: "EN 1662", title: "Hex flange bolt", shape: .flangeHead, drive: .none,
        sizes: [
            row("M5", 5, 0.8, width: 7, height: 5.6, b: 16, lengths: 10...50, n: ["dc": 11.4, "c": 1]),
            row("M6", 6, 1, width: 8, height: 6.9, b: 18, lengths: 12...60, n: ["dc": 13.6, "c": 1.1]),
            row("M8", 8, 1.25, width: 10, height: 8.5, b: 22, lengths: 16...80, n: ["dc": 17, "c": 1.2]),
            row("M10", 10, 1.5, width: 13, height: 9.7, b: 26, lengths: 20...100, n: ["dc": 20.8, "c": 1.5]),
            row("M12", 12, 1.75, width: 16, height: 12.1, b: 30, lengths: 25...120, n: ["dc": 24.7, "c": 1.8]),
            row("M16", 16, 2, width: 21, height: 15.2, b: 38, lengths: 35...160, n: ["dc": 32.8, "c": 2.4]),
        ],
        source: "EN 1662, as FsData/en1662def.csv has it: s, k, dc (the flange), c (its rim), b1 (l ≤ 125); lengths from its EN1662range."
    )

    /// ISO 7380-2: flanged button head screw.
    static let iso7380_2 = FastenerStandard(
        id: "ISO7380-2", code: "ISO 7380-2", title: "Flanged button head screw", shape: .buttonHead, drive: .hexSocket,
        sizes: [
            row("M3", 3, 0.5, width: 5.2, height: 1.65, drive: 2.03, depth: 1.04, b: 18, lengths: 6...30, n: ["dc": 6.9, "c": 0.7]),
            row("M4", 4, 0.7, width: 7.2, height: 2.2, drive: 2.54, depth: 1.3, b: 20, lengths: 6...40, n: ["dc": 9.4, "c": 0.8]),
            row("M5", 5, 0.8, width: 8.8, height: 2.75, drive: 3.05, depth: 1.56, b: 22, lengths: 8...50, n: ["dc": 11.8, "c": 1]),
            row("M6", 6, 1, width: 10, height: 3.3, drive: 4.05, depth: 2.08, b: 24, lengths: 10...60, n: ["dc": 13.6, "c": 1.2]),
            row("M8", 8, 1.25, width: 13.2, height: 4.4, drive: 5.05, depth: 2.6, b: 28, lengths: 12...80, n: ["dc": 17.8, "c": 1.5]),
            row("M10", 10, 1.5, width: 16.5, height: 5.5, drive: 6.05, depth: 3.12, b: 32, lengths: 16...90, n: ["dc": 21.9, "c": 2]),
            row("M12", 12, 1.75, width: 19.4, height: 6.6, drive: 8.06, depth: 4.16, b: 36, lengths: 20...90, n: ["dc": 26, "c": 2.4]),
            row("M16", 16, 2, width: 26, height: 8.8, drive: 10.06, depth: 5.2, b: 44, lengths: 25...90, n: ["dc": 34, "c": 2.8]),
        ],
        source: "ISO 7380-2:2011, as FsData/iso7380def.csv has it: dk, k, dk_c (the collar), c (its height), s_mean, t_min, b; lengths from its ISO7380-2range."
    )

    /// ISO 1580: slotted pan head screw.
    static let iso1580 = FastenerStandard(
        id: "ISO1580", code: "ISO 1580", title: "Slotted pan head screw", shape: .cylinderHead, drive: .slot,
        sizes: [
            row("M1.6", 1.6, 0.35, width: 3.2, height: 1, drive: 0.46, depth: 0.4, b: 25, lengths: 2.5...16, n: ["rf": 0.5]),
            row("M2", 2, 0.4, width: 4, height: 1.3, drive: 0.56, depth: 0.5, b: 25, lengths: 3...20, n: ["rf": 0.6]),
            row("M2.5", 2.5, 0.45, width: 5, height: 1.5, drive: 0.66, depth: 0.6, b: 25, lengths: 4...25, n: ["rf": 0.8]),
            row("M3", 3, 0.5, width: 5.6, height: 1.8, drive: 0.86, depth: 0.7, b: 25, lengths: 5...30, n: ["rf": 0.9]),
            row("M4", 4, 0.7, width: 8, height: 2.4, drive: 1.26, depth: 1, b: 38, lengths: 6...40, n: ["rf": 1.2]),
            row("M5", 5, 0.8, width: 9.5, height: 3, drive: 1.26, depth: 1.2, b: 38, lengths: 8...50, n: ["rf": 1.5]),
            row("M6", 6, 1, width: 12, height: 3.6, drive: 1.66, depth: 1.4, b: 38, lengths: 8...60, n: ["rf": 1.8]),
            row("M8", 8, 1.25, width: 16, height: 4.8, drive: 2.06, depth: 1.9, b: 38, lengths: 10...80, n: ["rf": 2.4]),
            row("M10", 10, 1.5, width: 20, height: 6, drive: 2.56, depth: 2.4, b: 38, lengths: 12...80, n: ["rf": 3]),
        ],
        source: "ISO 1580:2011, as FsData/iso1580def.csv has it: dk_max, k, rf (the top's radius), n_min (the slot), t_mean, b; lengths from its ISO1580range."
    )

    /// ISO 7045: phillips pan head screw.
    static let iso7045 = FastenerStandard(
        id: "ISO7045", code: "ISO 7045", title: "Phillips pan head screw", shape: .panHead, drive: .cross,
        sizes: [
            row("M1.6", 1.6, 0.35, width: 3.2, height: 1.3, drive: 1.7, b: 25, lengths: 3...16, recess: "0", n: ["rf": 2.5]),
            row("M2", 2, 0.4, width: 4, height: 1.6, drive: 1.9, b: 25, lengths: 3...20, recess: "0", n: ["rf": 3.2]),
            row("M2.5", 2.5, 0.45, width: 5, height: 2.1, drive: 2.7, b: 25, lengths: 3...25, recess: "1", n: ["rf": 4]),
            row("M3", 3, 0.5, width: 5.6, height: 2.4, drive: 3, b: 25, lengths: 4...30, recess: "1", n: ["rf": 5]),
            row("M4", 4, 0.7, width: 8, height: 3.1, drive: 4.4, b: 38, lengths: 5...40, recess: "2", n: ["rf": 6.5]),
            row("M5", 5, 0.8, width: 9.5, height: 3.7, drive: 4.9, b: 38, lengths: 6...45, recess: "2", n: ["rf": 8]),
            row("M6", 6, 1, width: 12, height: 4.6, drive: 6.9, b: 38, lengths: 8...60, recess: "3", n: ["rf": 10]),
            row("M8", 8, 1.25, width: 16, height: 6, drive: 9, b: 38, lengths: 10...60, recess: "4", n: ["rf": 13]),
            row("M10", 10, 1.5, width: 20, height: 7.5, drive: 10.1, b: 38, lengths: 12...60, recess: "4", n: ["rf": 16]),
        ],
        source: "ISO 7045:2011, as FsData/iso7045def.csv has it: dk_max, k, rf, b, and its H cross recess: cT (the number) and mH (across it)."
    )

    /// ISO 14583: torx pan head screw.
    static let iso14583 = FastenerStandard(
        id: "ISO14583", code: "ISO 14583", title: "Torx pan head screw", shape: .panHead, drive: .hexalobular,
        sizes: [
            row("M2", 2, 0.4, width: 4, height: 1.6, depth: 0.7, b: 25, lengths: 3...20, recess: "T6", n: ["rf": 3.2]),
            row("M2.5", 2.5, 0.45, width: 5, height: 2.1, depth: 0.975, b: 25, lengths: 3...25, recess: "T8", n: ["rf": 4]),
            row("M3", 3, 0.5, width: 5.6, height: 2.4, depth: 1.14, b: 25, lengths: 4...30, recess: "T10", n: ["rf": 5]),
            row("M4", 4, 0.7, width: 8, height: 3.1, depth: 1.465, b: 38, lengths: 5...40, recess: "T20", n: ["rf": 6.5]),
            row("M5", 5, 0.8, width: 9.5, height: 3.7, depth: 1.715, b: 38, lengths: 6...50, recess: "T25", n: ["rf": 8]),
            row("M6", 6, 1, width: 12, height: 4.6, depth: 2.22, b: 38, lengths: 8...60, recess: "T30", n: ["rf": 10]),
            row("M8", 8, 1.25, width: 16, height: 6, depth: 2.985, b: 38, lengths: 10...60, recess: "T45", n: ["rf": 13]),
            row("M10", 10, 1.5, width: 20, height: 7.5, depth: 3.82, b: 38, lengths: 12...60, recess: "T50", n: ["rf": 16]),
        ],
        source: "ISO 14583:2011, as FsData/iso14583def.csv has it: dk, k, rf, its recess and t, b_min; lengths from its ISO14583range."
    )

    /// ISO 2009: slotted countersunk screw.
    static let iso2009 = countersunk(FastenerStandard(
        id: "ISO2009", code: "ISO 2009", title: "Slotted countersunk screw", shape: .countersunk, drive: .slot,
        sizes: [
            row("M1.6", 1.6, 0.35, width: 3.6, height: 1, drive: 0.46, depth: 0.4, b: 25, lengths: 2.5...16, head: 2.8),
            row("M2", 2, 0.4, width: 4.4, height: 1.2, drive: 0.56, depth: 0.5, b: 25, lengths: 3...20, head: 3.6),
            row("M2.5", 2.5, 0.45, width: 5.5, height: 1.5, drive: 0.66, depth: 0.6, b: 25, lengths: 4...25, head: 4.5),
            row("M3", 3, 0.5, width: 6.3, height: 1.65, drive: 0.86, depth: 0.7, b: 25, lengths: 5...30, head: 5.3),
            row("M4", 4, 0.7, width: 9.4, height: 2.7, drive: 1.26, depth: 1.1, b: 38, lengths: 6...40, head: 8.2),
            row("M5", 5, 0.8, width: 10.4, height: 2.7, drive: 1.26, depth: 1.2, b: 38, lengths: 8...50, head: 9.2),
            row("M6", 6, 1, width: 12.6, height: 3.3, drive: 1.66, depth: 1.4, b: 38, lengths: 8...60, head: 11.2),
            row("M8", 8, 1.25, width: 17.3, height: 4.65, drive: 2.06, depth: 2, b: 38, lengths: 10...80, head: 15.6),
            row("M10", 10, 1.5, width: 20, height: 5, drive: 2.56, depth: 2.3, b: 38, lengths: 12...80, head: 18.1),
        ],
        source: "ISO 2009:2011, as FsData/iso2009def.csv has it: dk_theo, csh_diam (the head's real diameter), csh_height (k), n_min (the slot), t_mean, b; lengths from its ISO2009range.",
        mouths: countersinks(iso2009Countersinks)
    ))

    /// ISO 7046-1: phillips countersunk screw.
    static let iso7046 = countersunk(FastenerStandard(
        id: "ISO7046", code: "ISO 7046-1", title: "Phillips countersunk screw", shape: .countersunk, drive: .cross,
        sizes: [
            row("M1.6", 1.6, 0.35, width: 3.6, height: 1, drive: 1.6, b: 25, lengths: 2.5...16, head: 2.8, recess: "0"),
            row("M2", 2, 0.4, width: 4.4, height: 1.2, drive: 1.9, b: 25, lengths: 3...20, head: 3.6, recess: "0"),
            row("M2.5", 2.5, 0.45, width: 5.5, height: 1.5, drive: 2.9, b: 25, lengths: 4...25, head: 4.5, recess: "1"),
            row("M3", 3, 0.5, width: 6.3, height: 1.65, drive: 3.2, b: 25, lengths: 5...30, head: 5.3, recess: "1"),
            row("M4", 4, 0.7, width: 9.4, height: 2.7, drive: 4.6, b: 38, lengths: 6...40, head: 8.2, recess: "2"),
            row("M5", 5, 0.8, width: 10.4, height: 2.7, drive: 5.2, b: 38, lengths: 8...50, head: 9.2, recess: "2"),
            row("M6", 6, 1, width: 12.6, height: 3.3, drive: 6.8, b: 38, lengths: 8...60, head: 11.2, recess: "3"),
            row("M8", 8, 1.25, width: 17.3, height: 4.65, drive: 8.9, b: 38, lengths: 10...80, head: 15.6, recess: "4"),
            row("M10", 10, 1.5, width: 20, height: 5, drive: 10, b: 38, lengths: 12...80, head: 18.1, recess: "4"),
        ],
        source: "ISO 7046-1:2011, as FsData/iso2009def.csv (ISO7046def: dk_theo, csh_diam, csh_height, b) and iso7046def.csv (ISO7046extra: cT, mH, its H cross recess) have it.",
        mouths: countersinks(iso7046Countersinks)
    ))

    /// ISO 14581: torx countersunk screw.
    static let iso14581 = countersunk(FastenerStandard(
        id: "ISO14581", code: "ISO 14581", title: "Torx countersunk screw", shape: .countersunk, drive: .hexalobular,
        sizes: [
            row("M2", 2, 0.4, width: 4.4, height: 1.2, depth: 0.64, b: 16, lengths: 6...30, head: 3.8, recess: "T6"),
            row("M2.5", 2.5, 0.45, width: 5.5, height: 1.5, depth: 0.79, b: 17, lengths: 6...30, head: 4.7, recess: "T8"),
            row("M3", 3, 0.5, width: 6.3, height: 1.65, depth: 0.83, b: 18, lengths: 8...30, head: 5.5, recess: "T10"),
            row("M4", 4, 0.7, width: 9.4, height: 2.7, depth: 1.53, b: 20, lengths: 8...40, head: 8.4, recess: "T20"),
            row("M5", 5, 0.8, width: 10.4, height: 2.7, depth: 1.51, b: 22, lengths: 8...50, head: 9.3, recess: "T25"),
            row("M6", 6, 1, width: 12.6, height: 3.3, depth: 1.78, b: 24, lengths: 8...60, head: 11.3, recess: "T30"),
            row("M8", 8, 1.25, width: 17.3, height: 4.65, depth: 2.54, b: 28, lengths: 10...80, head: 15.8, recess: "T45"),
            row("M10", 10, 1.5, width: 20, height: 5, depth: 2.8, b: 32, lengths: 12...100, head: 18.3, recess: "T50"),
        ],
        source: "ISO 14581:2013, as FsData/iso14581def.csv has it: dk_theo, csh_diam, csh_height, its recess and t_mean, b; lengths from its ISO14581range. Its head is as high as the 90° cone from dk_theo to the shank, as the workbench builds it: FsData gives it ISO 14582's high heads' csh_height.",
        mouths: countersinks(iso2009Countersinks)
    ))

    /// ISO 14582: torx countersunk screw, high head.
    static let iso14582 = countersunk(FastenerStandard(
        id: "ISO14582", code: "ISO 14582", title: "Torx countersunk screw, high head", shape: .countersunk, drive: .hexalobular,
        sizes: [
            row("M3", 3, 0.5, width: 7.4, height: 2.2, depth: 1.1, b: 18, lengths: 8...30, head: 6.5, recess: "T10"),
            row("M4", 4, 0.7, width: 10.02, height: 3.01, depth: 1.6, b: 20, lengths: 8...40, head: 9, recess: "T20"),
            row("M5", 5, 0.8, width: 12, height: 3.5, depth: 1.8, b: 22, lengths: 8...50, head: 10.8, recess: "T25"),
            row("M6", 6, 1, width: 14.44, height: 4.22, depth: 2.2, b: 24, lengths: 8...60, head: 13.1, recess: "T30"),
            row("M8", 8, 1.25, width: 19.38, height: 5.69, depth: 2.8, b: 28, lengths: 10...80, head: 17.8, recess: "T45"),
            row("M10", 10, 1.5, width: 23, height: 6.5, depth: 3.3, b: 32, lengths: 12...100, head: 21.1, recess: "T50"),
        ],
        source: "ISO 14582:2013, as FsData/iso14582def.csv has it: dk_theo, csh_diam, csh_height, its recess and t_mean, b; lengths from its ISO14582range. FreeCAD's Hole has no table for it: its countersink is its head's theoretical diameter, 90°."
    ))

    /// ISO 2010: slotted raised countersunk screw.
    static let iso2010 = countersunk(FastenerStandard(
        id: "ISO2010", code: "ISO 2010", title: "Slotted raised countersunk screw", shape: .raisedCountersunk, drive: .slot,
        sizes: [
            row("M1.6", 1.6, 0.35, width: 3.6, height: 1, drive: 0.46, depth: 0.7, b: 25, lengths: 2.5...16, head: 2.8, n: ["rf": 3]),
            row("M2", 2, 0.4, width: 4.4, height: 1.2, drive: 0.56, depth: 0.9, b: 25, lengths: 3...20, head: 3.6, n: ["rf": 4]),
            row("M2.5", 2.5, 0.45, width: 5.5, height: 1.5, drive: 0.66, depth: 1.1, b: 25, lengths: 4...25, head: 4.5, n: ["rf": 5]),
            row("M3", 3, 0.5, width: 6.3, height: 1.65, drive: 0.86, depth: 1.3, b: 25, lengths: 5...30, head: 5.3, n: ["rf": 6]),
            row("M4", 4, 0.7, width: 9.4, height: 2.7, drive: 1.26, depth: 1.8, b: 38, lengths: 6...40, head: 8.2, n: ["rf": 9.5]),
            row("M5", 5, 0.8, width: 10.4, height: 2.7, drive: 1.26, depth: 2.2, b: 38, lengths: 8...50, head: 9.2, n: ["rf": 9.5]),
            row("M6", 6, 1, width: 12.6, height: 3.3, drive: 1.66, depth: 2.6, b: 38, lengths: 8...60, head: 11.2, n: ["rf": 12]),
            row("M8", 8, 1.25, width: 17.3, height: 4.65, drive: 2.06, depth: 3.5, b: 38, lengths: 10...80, head: 15.6, n: ["rf": 16.5]),
            row("M10", 10, 1.5, width: 20, height: 5, drive: 2.56, depth: 4.1, b: 38, lengths: 12...80, head: 18.1, n: ["rf": 19.5]),
        ],
        source: "ISO 2010:2011, as FsData/iso2009def.csv (ISO2010def: dk_theo, csh_diam, csh_height, n_min, b) and Raised_countersunk_def.csv (rf, the raised top's radius, and t_mean) have it.",
        mouths: countersinks(iso2009Countersinks)
    ))

    /// ISO 7047: phillips raised countersunk screw.
    static let iso7047 = countersunk(FastenerStandard(
        id: "ISO7047", code: "ISO 7047", title: "Phillips raised countersunk screw", shape: .raisedCountersunk, drive: .cross,
        sizes: [
            row("M1.6", 1.6, 0.35, width: 3.6, height: 1, drive: 1.9, b: 25, lengths: 3...16, head: 2.8, recess: "0", n: ["rf": 3]),
            row("M2", 2, 0.4, width: 4.4, height: 1.2, drive: 2, b: 25, lengths: 3...20, head: 3.6, recess: "0", n: ["rf": 4]),
            row("M2.5", 2.5, 0.45, width: 5.5, height: 1.5, drive: 3, b: 25, lengths: 3...25, head: 4.5, recess: "1", n: ["rf": 5]),
            row("M3", 3, 0.5, width: 6.3, height: 1.65, drive: 3.4, b: 25, lengths: 4...30, head: 5.3, recess: "1", n: ["rf": 6]),
            row("M4", 4, 0.7, width: 9.4, height: 2.7, drive: 5.2, b: 38, lengths: 5...40, head: 8.2, recess: "2", n: ["rf": 9.5]),
            row("M5", 5, 0.8, width: 10.4, height: 2.7, drive: 5.4, b: 38, lengths: 6...45, head: 9.2, recess: "2", n: ["rf": 9.5]),
            row("M6", 6, 1, width: 12.6, height: 3.3, drive: 7.3, b: 38, lengths: 8...60, head: 11.2, recess: "3", n: ["rf": 12]),
            row("M8", 8, 1.25, width: 17.3, height: 4.65, drive: 9.6, b: 38, lengths: 10...60, head: 15.6, recess: "4", n: ["rf": 16.5]),
            row("M10", 10, 1.5, width: 20, height: 5, drive: 10.4, b: 38, lengths: 12...60, head: 18.1, recess: "4", n: ["rf": 19.5]),
        ],
        source: "ISO 7047:2011, as FsData/iso2009def.csv (ISO7047def: dk_theo, csh_diam, csh_height, b) and Raised_countersunk_def.csv (rf, cT, mH) have it.",
        mouths: countersinks(iso7046Countersinks)
    ))

    /// ISO 14584: torx raised countersunk screw.
    static let iso14584 = countersunk(FastenerStandard(
        id: "ISO14584", code: "ISO 14584", title: "Torx raised countersunk screw", shape: .raisedCountersunk, drive: .hexalobular,
        sizes: [
            row("M2", 2, 0.4, width: 4.4, height: 1.2, depth: 0.7, b: 25, lengths: 3...20, head: 3.8, recess: "T6", n: ["rf": 4, "f": 0.5]),
            row("M2.5", 2.5, 0.45, width: 5.5, height: 1.5, depth: 1, b: 25, lengths: 3...25, head: 4.7, recess: "T8", n: ["rf": 5, "f": 0.6]),
            row("M3", 3, 0.5, width: 6.3, height: 1.65, depth: 1.2, b: 25, lengths: 4...30, head: 5.5, recess: "T10", n: ["rf": 6, "f": 0.7]),
            row("M4", 4, 0.7, width: 9.4, height: 2.7, depth: 1.5, b: 38, lengths: 5...40, head: 8.4, recess: "T20", n: ["rf": 9.5, "f": 1]),
            row("M5", 5, 0.8, width: 10.4, height: 2.7, depth: 1.7, b: 38, lengths: 6...50, head: 9.3, recess: "T25", n: ["rf": 9.5, "f": 1.2]),
            row("M6", 6, 1, width: 12.6, height: 3.3, depth: 2.2, b: 38, lengths: 8...60, head: 11.3, recess: "T30", n: ["rf": 12, "f": 1.4]),
            row("M8", 8, 1.25, width: 17.3, height: 4.65, depth: 3, b: 38, lengths: 10...60, head: 15.8, recess: "T45", n: ["rf": 16.5, "f": 2]),
            row("M10", 10, 1.5, width: 20, height: 5, depth: 3.8, b: 38, lengths: 12...60, head: 18.3, recess: "T50", n: ["rf": 19.5, "f": 2.3]),
        ],
        source: "ISO 14584:2011, as FsData/iso14584def.csv has it: dk_theo, csh_diam, csh_height, f (the raised top), rf, its recess and t_mean, b; lengths from its ISO14584range.",
        mouths: countersinks(iso2009Countersinks)
    ))

    /// ISO 4026: set screw, flat point.
    static let iso4026 = FastenerStandard(
        id: "ISO4026", code: "ISO 4026", title: "Set screw, flat point", shape: .setScrew, drive: .hexSocket,
        sizes: [
            row("M1.6", 1.6, 0.35, drive: 0.7, depth: 1.1, lengths: 2...5, n: ["dp": 0.8, "df": 1.3]),
            row("M2", 2, 0.4, drive: 0.9, depth: 1.25, lengths: 3...10, n: ["dp": 1, "df": 1.5]),
            row("M2.5", 2.5, 0.45, drive: 1.3, depth: 1.6, lengths: 3...10, n: ["dp": 1.5, "df": 2]),
            row("M3", 3, 0.5, drive: 1.5, depth: 1.6, lengths: 3...20, n: ["dp": 2, "df": 2.4]),
            row("M4", 4, 0.7, drive: 2, depth: 2, lengths: 4...20, n: ["dp": 2.5, "df": 3.2]),
            row("M5", 5, 0.8, drive: 2.5, depth: 2.5, lengths: 5...25, n: ["dp": 3.5, "df": 4.1]),
            row("M6", 6, 1, drive: 3, depth: 2.75, lengths: 6...35, n: ["dp": 4, "df": 4.9]),
            row("M8", 8, 1.25, drive: 4, depth: 4, lengths: 8...40, n: ["dp": 5.5, "df": 6.6]),
            row("M10", 10, 1.5, drive: 5, depth: 5, lengths: 10...40, n: ["dp": 7, "df": 8.3]),
            row("M12", 12, 1.75, drive: 6, depth: 6.4, lengths: 16...40, n: ["dp": 8.5, "df": 10.1]),
            row("M16", 16, 2, drive: 8, depth: 8.2, lengths: 20...40, n: ["dp": 12, "df": 13.8]),
            row("M20", 20, 2.5, drive: 10, depth: 10, lengths: 20...50, n: ["dp": 15, "df": 17.2]),
            row("M24", 24, 3, drive: 12, depth: 12.5, lengths: 25...60, n: ["dp": 18, "df": 20.1]),
        ],
        source: "ISO 4026:2003, as FsData/iso4026def.csv has it: s, t, dp (the point), df (the top's chamfer); lengths from its ISO4026range.",
        point: .flat
    )

    /// ISO 4027: set screw, cone point.
    static let iso4027 = FastenerStandard(
        id: "ISO4027", code: "ISO 4027", title: "Set screw, cone point", shape: .setScrew, drive: .hexSocket,
        sizes: [
            row("M1.6", 1.6, 0.35, drive: 0.7, depth: 1.1, lengths: 2...5, n: ["dp": 0.36, "df": 1.3]),
            row("M2", 2, 0.4, drive: 0.9, depth: 1.25, lengths: 3...10, n: ["dp": 0.45, "df": 1.5]),
            row("M2.5", 2.5, 0.45, drive: 1.3, depth: 1.6, lengths: 3...10, n: ["dp": 0.56, "df": 2]),
            row("M3", 3, 0.5, drive: 1.5, depth: 1.6, lengths: 3...20, n: ["dp": 0.68, "df": 2.4]),
            row("M4", 4, 0.7, drive: 2, depth: 2, lengths: 4...20, n: ["dp": 0.9, "df": 3.2]),
            row("M5", 5, 0.8, drive: 2.5, depth: 2.5, lengths: 5...25, n: ["dp": 1.1, "df": 4.1]),
            row("M6", 6, 1, drive: 3, depth: 2.75, lengths: 6...35, n: ["dp": 1.2, "df": 4.9]),
            row("M8", 8, 1.25, drive: 4, depth: 4, lengths: 8...40, n: ["dp": 1.7, "df": 6.6]),
            row("M10", 10, 1.5, drive: 5, depth: 5, lengths: 10...40, n: ["dp": 2.2, "df": 8.3]),
            row("M12", 12, 1.75, drive: 6, depth: 6.4, lengths: 16...40, n: ["dp": 2.7, "df": 10.1]),
            row("M16", 16, 2, drive: 8, depth: 8.2, lengths: 20...40, n: ["dp": 3.6, "df": 13.8]),
            row("M20", 20, 2.5, drive: 10, depth: 10, lengths: 20...50, n: ["dp": 4.6, "df": 17.2]),
            row("M24", 24, 3, drive: 12, depth: 12.5, lengths: 25...60, n: ["dp": 5.6, "df": 20.1]),
        ],
        source: "ISO 4027:2003, as FsData/iso4026def.csv has it: s, t, dt (the point), df (the top's chamfer); lengths from its ISO4027range.",
        point: .cone
    )

    /// ISO 4029: set screw, cup point.
    static let iso4029 = FastenerStandard(
        id: "ISO4029", code: "ISO 4029", title: "Set screw, cup point", shape: .setScrew, drive: .hexSocket,
        sizes: [
            row("M1.6", 1.6, 0.35, drive: 0.7, depth: 1.1, lengths: 2...5, n: ["dp": 0.8, "df": 1.3]),
            row("M2", 2, 0.4, drive: 0.9, depth: 1.25, lengths: 3...10, n: ["dp": 1, "df": 1.5]),
            row("M2.5", 2.5, 0.45, drive: 1.3, depth: 1.6, lengths: 3...10, n: ["dp": 1.5, "df": 2]),
            row("M3", 3, 0.5, drive: 1.5, depth: 1.6, lengths: 3...20, n: ["dp": 2, "df": 2.4]),
            row("M4", 4, 0.7, drive: 2, depth: 2, lengths: 4...20, n: ["dp": 2.5, "df": 3.2]),
            row("M5", 5, 0.8, drive: 2.5, depth: 2.5, lengths: 5...25, n: ["dp": 3.5, "df": 4.1]),
            row("M6", 6, 1, drive: 3, depth: 2.75, lengths: 6...35, n: ["dp": 4, "df": 4.9]),
            row("M8", 8, 1.25, drive: 4, depth: 4, lengths: 8...40, n: ["dp": 5.5, "df": 6.6]),
            row("M10", 10, 1.5, drive: 5, depth: 5, lengths: 10...40, n: ["dp": 7, "df": 8.3]),
            row("M12", 12, 1.75, drive: 6, depth: 6.4, lengths: 16...40, n: ["dp": 8.5, "df": 10.1]),
            row("M16", 16, 2, drive: 8, depth: 8.2, lengths: 20...40, n: ["dp": 12, "df": 13.8]),
            row("M20", 20, 2.5, drive: 10, depth: 10, lengths: 20...50, n: ["dp": 15, "df": 17.2]),
            row("M24", 24, 3, drive: 12, depth: 12.5, lengths: 25...60, n: ["dp": 18, "df": 20.1]),
        ],
        source: "ISO 4029:2003, as FsData/iso4026def.csv has it: s, t, dp (the point), df (the top's chamfer); lengths from its ISO4029range.",
        point: .cup
    )

    /// ISO 4028: set screw, dog point.
    static let iso4028 = FastenerStandard(
        id: "ISO4028", code: "ISO 4028", title: "Set screw, dog point", shape: .setScrew, drive: .hexSocket,
        sizes: [
            row("M1.6", 1.6, 0.35, drive: 0.7, depth: 1.5, lengths: 2...8, n: ["dp": 0.8, "z": 1.05]),
            row("M2", 2, 0.4, drive: 0.9, depth: 1.7, lengths: 2.5...10, n: ["dp": 1, "z": 1.25]),
            row("M2.5", 2.5, 0.45, drive: 1.3, depth: 2, lengths: 3...12, n: ["dp": 1.5, "z": 1.5]),
            row("M3", 3, 0.5, drive: 1.5, depth: 2, lengths: 4...16, n: ["dp": 2, "z": 1.75]),
            row("M4", 4, 0.7, drive: 2, depth: 2.5, lengths: 5...30, n: ["dp": 2.5, "z": 2.25]),
            row("M5", 5, 0.8, drive: 2.5, depth: 3, lengths: 6...25, n: ["dp": 3.5, "z": 2.75]),
            row("M6", 6, 1, drive: 3, depth: 3.5, lengths: 8...30, n: ["dp": 4, "z": 3.25]),
            row("M8", 8, 1.25, drive: 4, depth: 5, lengths: 8...40, n: ["dp": 5.5, "z": 4.3]),
            row("M10", 10, 1.5, drive: 5, depth: 6, lengths: 10...50, n: ["dp": 7, "z": 5.3]),
            row("M12", 12, 1.75, drive: 6, depth: 8, lengths: 12...60, n: ["dp": 8.5, "z": 6.3]),
            row("M16", 16, 2, drive: 8, depth: 10, lengths: 16...60, n: ["dp": 12, "z": 8.36]),
            row("M20", 20, 2.5, drive: 10, depth: 12, lengths: 20...60, n: ["dp": 15, "z": 10.36]),
            row("M24", 24, 3, drive: 12, depth: 15, lengths: 25...60, n: ["dp": 18, "z": 12.43]),
        ],
        source: "ISO 4028:2003, as FsData/iso4028def.csv has it: s_nom, te_min, d_p_max (the dog), z_long_max (its length); lengths from its ISO4028range.",
        point: .dog
    )

    /// ISO 7379: shoulder screw.
    static let iso7379 = counterbored(FastenerStandard(
        id: "ISO7379", code: "ISO 7379", title: "Shoulder screw", shape: .shoulder, drive: .hexSocket,
        sizes: [
            row("M3", 3, 0.5, width: 7, height: 3, drive: 2, depth: 1.8, b: 7, lengths: 4...30, n: ["d1": 4]),
            row("M4", 4, 0.7, width: 9, height: 4, drive: 2.5, depth: 2.4, b: 8, lengths: 5...40, n: ["d1": 5]),
            row("M5", 5, 0.8, width: 10, height: 4.5, drive: 3, depth: 2.7, b: 9.5, lengths: 10...80, n: ["d1": 6]),
            row("M6", 6, 1, width: 13, height: 5.5, drive: 4, depth: 3.3, b: 11, lengths: 16...100, n: ["d1": 8]),
            row("M8", 8, 1.25, width: 16, height: 7, drive: 5, depth: 4.2, b: 13, lengths: 16...100, n: ["d1": 10]),
            row("M10", 10, 1.5, width: 18, height: 9, drive: 6, depth: 5.4, b: 16, lengths: 16...100, n: ["d1": 12]),
            row("M12", 12, 1.75, width: 24, height: 11, drive: 8, depth: 6.6, b: 18, lengths: 25...100, n: ["d1": 16]),
            row("M16", 16, 2, width: 30, height: 14, drive: 10, depth: 8.4, b: 22, lengths: 30...100, n: ["d1": 20]),
            row("M20", 20, 2.5, width: 36, height: 16, drive: 12, depth: 9.6, b: 27, lengths: 50...100, n: ["d1": 24]),
        ],
        source: "ISO 7379:1983, as FsData/iso7379def.csv has it: d1 (the shoulder), d3 (the head), l3 (its height), SW, l2 (the thread's length, its undercut included); its length is the shoulder's, from its ISO7379range. The socket is 0.6 l3 deep."
    ))

    /// Threaded rod: threaded rod.
    static let threadedRod = FastenerStandard(
        id: "ThreadedRod", code: "Threaded rod", title: "Threaded rod", shape: .threadedRod, drive: .none,
        sizes: [
            row("M1.6", 1.6, 0.35),
            row("M2", 2, 0.4),
            row("M2.5", 2.5, 0.45),
            row("M3", 3, 0.5),
            row("M4", 4, 0.7),
            row("M5", 5, 0.8),
            row("M6", 6, 1),
            row("M8", 8, 1.25),
            row("M10", 10, 1.5),
            row("M12", 12, 1.75),
            row("M16", 16, 2),
            row("M20", 20, 2.5),
            row("M24", 24, 3),
        ],
        source: "Metric coarse threaded rod, cut to any length, as the workbench's ThreadedRod (FsData/tuningTable.csv) makes it: the thread's pitch."
    )

    /// ISO 8734: dowel pin, hardened.
    static let iso8734 = FastenerStandard(
        id: "ISO8734", code: "ISO 8734", title: "Dowel pin, hardened", shape: .dowelPin, drive: .none,
        sizes: [
            row("1", 1, 0, lengths: 3...10, sold: [3, 4, 5, 6, 8, 10], n: ["c": 0.2]),
            row("1.5", 1.5, 0, lengths: 4...16, sold: [4, 5, 6, 8, 10, 12, 14, 16], n: ["c": 0.3]),
            row("2", 2, 0, lengths: 5...20, sold: [5, 6, 8, 10, 12, 14, 16, 18, 20], n: ["c": 0.35]),
            row("2.5", 2.5, 0, lengths: 6...24, sold: [6, 8, 10, 12, 14, 16, 18, 20, 22, 24], n: ["c": 0.4]),
            row("3", 3, 0, lengths: 8...30, sold: [8, 10, 12, 14, 16, 18, 20, 22, 24, 26, 28, 30], n: ["c": 0.5]),
            row("4", 4, 0, lengths: 10...40, sold: [10, 12, 14, 16, 18, 20, 22, 24, 26, 28, 30, 32, 35, 40], n: ["c": 0.63]),
            row("5", 5, 0, lengths: 12...50, sold: [12, 14, 16, 18, 20, 22, 24, 26, 28, 30, 32, 35, 40, 45, 50], n: ["c": 0.8]),
            row("6", 6, 0, lengths: 14...60, sold: [14, 16, 18, 20, 22, 24, 26, 28, 30, 32, 35, 40, 45, 50, 55, 60], n: ["c": 1.2]),
            row("8", 8, 0, lengths: 18...80, sold: [18, 20, 22, 24, 26, 28, 30, 32, 35, 40, 45, 50, 55, 60, 65, 70, 75, 80], n: ["c": 1.6]),
            row("10", 10, 0, lengths: 22...100, sold: [22, 24, 26, 28, 30, 32, 35, 40, 45, 50, 55, 60, 65, 70, 75, 80, 85, 90, 95, 100], n: ["c": 2]),
            row("12", 12, 0, lengths: 26...100, sold: [26, 28, 30, 32, 35, 40, 45, 50, 55, 60, 65, 70, 75, 80, 85, 90, 95, 100], n: ["c": 2.5]),
            row("16", 16, 0, lengths: 40...100, sold: [40, 45, 50, 55, 60, 65, 70, 75, 80, 85, 90, 95, 100], n: ["c": 3]),
            row("20", 20, 0, lengths: 50...100, sold: [50, 55, 60, 65, 70, 75, 80, 85, 90, 95, 100], n: ["c": 3.5]),
        ],
        source: "ISO 8734:1997, as FsData/iso8734def.csv has it: d, c (the chamfer); lengths from its ISO8734range. Its hole is reamed to d."
    )

    /// ISO 2338: parallel pin, unhardened.
    static let iso2338 = FastenerStandard(
        id: "ISO2338", code: "ISO 2338", title: "Parallel pin, unhardened", shape: .dowelPin, drive: .none,
        sizes: [
            row("1", 1, 0, lengths: 4...10, sold: [4, 5, 6, 8, 10], n: ["c": 0.2]),
            row("1.2", 1.2, 0, lengths: 4...12, sold: [4, 5, 6, 8, 10, 12], n: ["c": 0.25]),
            row("1.5", 1.5, 0, lengths: 4...16, sold: [4, 5, 6, 8, 10, 12, 14, 16], n: ["c": 0.3]),
            row("2", 2, 0, lengths: 6...20, sold: [6, 8, 10, 12, 14, 16, 18, 20], n: ["c": 0.35]),
            row("2.5", 2.5, 0, lengths: 6...24, sold: [6, 8, 10, 12, 14, 16, 18, 20, 22, 24], n: ["c": 0.4]),
            row("3", 3, 0, lengths: 8...30, sold: [8, 10, 12, 14, 16, 18, 20, 22, 24, 26, 28, 30], n: ["c": 0.5]),
            row("4", 4, 0, lengths: 8...40, sold: [8, 10, 12, 14, 16, 18, 20, 22, 24, 26, 28, 30, 32, 35, 40], n: ["c": 0.63]),
            row("5", 5, 0, lengths: 10...50, sold: [10, 12, 14, 16, 18, 20, 22, 24, 26, 28, 30, 32, 35, 40, 45, 50], n: ["c": 0.8]),
            row("6", 6, 0, lengths: 12...60, sold: [12, 14, 16, 18, 20, 22, 24, 26, 28, 30, 32, 35, 40, 45, 50, 55, 60], n: ["c": 1.2]),
            row("8", 8, 0, lengths: 14...80, sold: [14, 16, 18, 20, 22, 24, 26, 28, 30, 32, 35, 40, 45, 50, 55, 60, 65, 70, 75, 80], n: ["c": 1.6]),
            row("10", 10, 0, lengths: 18...95, sold: [18, 20, 22, 24, 26, 28, 30, 32, 35, 40, 45, 50, 55, 60, 65, 70, 75, 80, 85, 90, 95], n: ["c": 2]),
            row("12", 12, 0, lengths: 22...140, sold: [22, 24, 26, 28, 30, 32, 35, 40, 45, 50, 55, 60, 65, 70, 75, 80, 85, 90, 95, 100, 120, 140], n: ["c": 2.5]),
            row("16", 16, 0, lengths: 26...180, sold: [26, 28, 30, 32, 35, 40, 45, 50, 55, 60, 65, 70, 75, 80, 85, 90, 95, 100, 120, 140, 160, 180], n: ["c": 3]),
            row("20", 20, 0, lengths: 35...200, sold: [35, 40, 45, 50, 55, 60, 65, 70, 75, 80, 85, 90, 95, 100, 120, 140, 160, 180, 200], n: ["c": 3.5]),
        ],
        source: "ISO 2338:1997, as FsData/iso2338def.csv has it: d, c (the chamfer); lengths from its ISO2338range. Its hole is reamed to d."
    )

    /// ISO 8752: spring pin, heavy duty.
    static let iso8752 = FastenerStandard(
        id: "ISO8752", code: "ISO 8752", title: "Spring pin, heavy duty", shape: .springPin, drive: .none,
        sizes: [
            row("1", 1, 0, lengths: 4...20, sold: [4, 5, 6, 8, 10, 12, 14, 16, 18, 20], n: ["d1": 1.25, "a": 0.25, "s": 0.2]),
            row("1.5", 1.5, 0, lengths: 4...20, sold: [4, 5, 6, 8, 10, 12, 14, 16, 18, 20], n: ["d1": 1.75, "a": 0.35, "s": 0.3]),
            row("2", 2, 0, lengths: 4...30, sold: [4, 5, 6, 8, 10, 12, 14, 16, 18, 20, 22, 24, 26, 28, 30], n: ["d1": 2.35, "a": 0.45, "s": 0.4]),
            row("2.5", 2.5, 0, lengths: 4...30, sold: [4, 5, 6, 8, 10, 12, 14, 16, 18, 20, 22, 24, 26, 28, 30], n: ["d1": 2.85, "a": 0.5, "s": 0.5]),
            row("3", 3, 0, lengths: 4...40, sold: [4, 5, 6, 8, 10, 12, 14, 16, 18, 20, 22, 24, 26, 28, 30, 32, 35, 40], n: ["d1": 3.4, "a": 0.6, "s": 0.6]),
            row("3.5", 3.5, 0, lengths: 4...40, sold: [4, 5, 6, 8, 10, 12, 14, 16, 18, 20, 22, 24, 26, 28, 30, 32, 35, 40], n: ["d1": 3.9, "a": 0.7, "s": 0.75]),
            row("4", 4, 0, lengths: 4...50, sold: [4, 5, 6, 8, 10, 12, 14, 16, 18, 20, 22, 24, 26, 28, 30, 32, 35, 40, 45, 50], n: ["d1": 4.5, "a": 0.75, "s": 0.8]),
            row("4.5", 4.5, 0, lengths: 5...50, sold: [5, 6, 8, 10, 12, 14, 16, 18, 20, 22, 24, 26, 28, 30, 32, 35, 40, 45, 50], n: ["d1": 5, "a": 0.9, "s": 1]),
            row("5", 5, 0, lengths: 5...80, sold: [5, 6, 8, 10, 12, 14, 16, 18, 20, 22, 24, 26, 28, 30, 32, 35, 40, 45, 50, 55, 60, 65, 70, 75, 80], n: ["d1": 5.5, "a": 1, "s": 1]),
            row("6", 6, 0, lengths: 10...100, sold: [10, 12, 14, 16, 18, 20, 22, 24, 26, 28, 30, 32, 35, 40, 45, 50, 55, 60, 65, 70, 75, 80, 85, 90, 95, 100], n: ["d1": 6.55, "a": 1.3, "s": 1.2]),
            row("8", 8, 0, lengths: 10...120, sold: [10, 12, 14, 16, 18, 20, 22, 24, 26, 28, 30, 32, 35, 40, 45, 50, 55, 60, 65, 70, 75, 80, 85, 90, 95, 100, 120], n: ["d1": 8.65, "a": 1.8, "s": 1.5]),
            row("10", 10, 0, lengths: 10...160, sold: [10, 12, 14, 16, 18, 20, 22, 24, 26, 28, 30, 32, 35, 40, 45, 50, 55, 60, 65, 70, 75, 80, 85, 90, 95, 100, 120, 140, 160], n: ["d1": 10.65, "a": 2.2, "s": 2]),
        ],
        source: "ISO 8752:2009, as FsData/iso8752def.csv has it: d_1 (across it before it goes in), a (its chamfer), s (its wall); lengths from its ISO8752range. Its hole is the nominal diameter, which it closes to."
    )

    /// ISO 13337: spring pin, light duty.
    static let iso13337 = FastenerStandard(
        id: "ISO13337", code: "ISO 13337", title: "Spring pin, light duty", shape: .springPin, drive: .none,
        sizes: [
            row("2", 2, 0, lengths: 4...30, sold: [4, 5, 6, 8, 10, 12, 14, 16, 18, 20, 22, 24, 26, 28, 30], n: ["d1": 2.35, "a": 0.3, "s": 0.2]),
            row("2.5", 2.5, 0, lengths: 4...30, sold: [4, 5, 6, 8, 10, 12, 14, 16, 18, 20, 22, 24, 26, 28, 30], n: ["d1": 2.85, "a": 0.35, "s": 0.25]),
            row("3", 3, 0, lengths: 4...40, sold: [4, 5, 6, 8, 10, 12, 14, 16, 18, 20, 22, 24, 26, 28, 30, 32, 35, 40], n: ["d1": 3.4, "a": 0.35, "s": 0.3]),
            row("3.5", 3.5, 0, lengths: 4...40, sold: [4, 5, 6, 8, 10, 12, 14, 16, 18, 20, 22, 24, 26, 28, 30, 32, 35, 40], n: ["d1": 3.9, "a": 0.4, "s": 0.35]),
            row("4", 4, 0, lengths: 4...50, sold: [4, 5, 6, 8, 10, 12, 14, 16, 18, 20, 22, 24, 26, 28, 30, 32, 35, 40, 45, 50], n: ["d1": 4.5, "a": 0.6, "s": 0.5]),
            row("4.5", 4.5, 0, lengths: 6...50, sold: [6, 8, 10, 12, 14, 16, 18, 20, 22, 24, 26, 28, 30, 32, 35, 40, 45, 50], n: ["d1": 5, "a": 0.6, "s": 0.5]),
            row("5", 5, 0, lengths: 6...80, sold: [6, 8, 10, 12, 14, 16, 18, 20, 22, 24, 26, 28, 30, 32, 35, 40, 45, 50, 55, 60, 65, 70, 75, 80], n: ["d1": 5.5, "a": 0.6, "s": 0.5]),
            row("6", 6, 0, lengths: 10...100, sold: [10, 12, 14, 16, 18, 20, 22, 24, 26, 28, 30, 32, 35, 40, 45, 50, 55, 60, 65, 70, 75, 80, 85, 90, 95, 100], n: ["d1": 6.55, "a": 0.8, "s": 0.75]),
            row("8", 8, 0, lengths: 10...120, sold: [10, 12, 14, 16, 18, 20, 22, 24, 26, 28, 30, 32, 35, 40, 45, 50, 55, 60, 65, 70, 75, 80, 85, 90, 95, 100, 120], n: ["d1": 8.65, "a": 1.65, "s": 0.75]),
            row("10", 10, 0, lengths: 10...160, sold: [10, 12, 14, 16, 18, 20, 22, 24, 26, 28, 30, 32, 35, 40, 45, 50, 55, 60, 65, 70, 75, 80, 85, 90, 95, 100, 120, 140, 160], n: ["d1": 10.65, "a": 2.2, "s": 1]),
            row("12", 12, 0, lengths: 10...180, sold: [10, 12, 14, 16, 18, 20, 22, 24, 26, 28, 30, 32, 35, 40, 45, 50, 55, 60, 65, 70, 75, 80, 85, 90, 95, 100, 120, 140, 160, 180], n: ["d1": 12.65, "a": 2.2, "s": 1]),
            row("13", 13, 0, lengths: 10...180, sold: [10, 12, 14, 16, 18, 20, 22, 24, 26, 28, 30, 32, 35, 40, 45, 50, 55, 60, 65, 70, 75, 80, 85, 90, 95, 100, 120, 140, 160, 180], n: ["d1": 13.65, "a": 2.2, "s": 1.2]),
            row("14", 14, 0, lengths: 10...200, sold: [10, 12, 14, 16, 18, 20, 22, 24, 26, 28, 30, 32, 35, 40, 45, 50, 55, 60, 65, 70, 75, 80, 85, 90, 95, 100, 120, 140, 160, 180, 200], n: ["d1": 14.65, "a": 2.2, "s": 1.5]),
            row("16", 16, 0, lengths: 10...200, sold: [10, 12, 14, 16, 18, 20, 22, 24, 26, 28, 30, 32, 35, 40, 45, 50, 55, 60, 65, 70, 75, 80, 85, 90, 95, 100, 120, 140, 160, 180, 200], n: ["d1": 16.65, "a": 2.2, "s": 1.5]),
            row("18", 18, 0, lengths: 10...200, sold: [10, 12, 14, 16, 18, 20, 22, 24, 26, 28, 30, 32, 35, 40, 45, 50, 55, 60, 65, 70, 75, 80, 85, 90, 95, 100, 120, 140, 160, 180, 200], n: ["d1": 18.7, "a": 2.2, "s": 1.7]),
            row("20", 20, 0, lengths: 10...200, sold: [10, 12, 14, 16, 18, 20, 22, 24, 26, 28, 30, 32, 35, 40, 45, 50, 55, 60, 65, 70, 75, 80, 85, 90, 95, 100, 120, 140, 160, 180, 200], n: ["d1": 20.7, "a": 2.2, "s": 2]),
        ],
        source: "ISO 13337:2009, as FsData/iso13337def.csv has it: d_1, a, s; lengths from its ISO13337range. Its hole is the nominal diameter."
    )

    /// ISO 4033: hex nut, style 2.
    static let iso4033 = FastenerStandard(
        id: "ISO4033", code: "ISO 4033", title: "Hex nut, style 2", shape: .hexNut, drive: .none,
        sizes: [
            row("M5", 5, 0.8, width: 8, height: 5.1),
            row("M6", 6, 1, width: 10, height: 5.7),
            row("M8", 8, 1.25, width: 13, height: 7.5),
            row("M10", 10, 1.5, width: 16, height: 9.3),
            row("M12", 12, 1.75, width: 18, height: 12),
            row("M16", 16, 2, width: 24, height: 16.4),
            row("M20", 20, 2.5, width: 30, height: 20.3),
            row("M24", 24, 3, width: 36, height: 23.9),
        ],
        source: "ISO 4033:2012, as FsData/iso4033def.csv has it: s_nom, m."
    )

    /// ISO 4035: thin hex nut.
    static let iso4035 = FastenerStandard(
        id: "ISO4035", code: "ISO 4035", title: "Thin hex nut", shape: .hexNut, drive: .none,
        sizes: [
            row("M1.6", 1.6, 0.35, width: 3.2, height: 1),
            row("M2", 2, 0.4, width: 4, height: 1.2),
            row("M2.5", 2.5, 0.45, width: 5, height: 1.6),
            row("M3", 3, 0.5, width: 5.5, height: 1.8),
            row("M4", 4, 0.7, width: 7, height: 2.2),
            row("M5", 5, 0.8, width: 8, height: 2.7),
            row("M6", 6, 1, width: 10, height: 3.2),
            row("M8", 8, 1.25, width: 13, height: 4),
            row("M10", 10, 1.5, width: 16, height: 5),
            row("M12", 12, 1.75, width: 18, height: 6),
            row("M16", 16, 2, width: 24, height: 8),
            row("M20", 20, 2.5, width: 30, height: 10),
            row("M24", 24, 3, width: 36, height: 12),
        ],
        source: "ISO 4035:2012, as FsData/iso4035def.csv has it: s_nom, m."
    )

    /// ISO 7040: nylon-insert lock nut.
    static let iso7040 = FastenerStandard(
        id: "ISO7040", code: "ISO 7040", title: "Nylon-insert lock nut", shape: .lockNut, drive: .none,
        sizes: [
            row("M3", 3, 0.5, width: 5.5, height: 4.5, n: ["m": 2.15, "dw": 4.57]),
            row("M4", 4, 0.7, width: 7, height: 6, n: ["m": 2.9, "dw": 5.88]),
            row("M5", 5, 0.8, width: 8, height: 6.8, n: ["m": 4.4, "dw": 6.88]),
            row("M6", 6, 1, width: 10, height: 8, n: ["m": 4.9, "dw": 8.88]),
            row("M8", 8, 1.25, width: 13, height: 9.5, n: ["m": 6.44, "dw": 11.63]),
            row("M10", 10, 1.5, width: 16, height: 11.9, n: ["m": 8.04, "dw": 14.63]),
            row("M12", 12, 1.75, width: 18, height: 14.9, n: ["m": 10.37, "dw": 16.63]),
            row("M16", 16, 2, width: 24, height: 19.1, n: ["m": 14.1, "dw": 22.49]),
            row("M20", 20, 2.5, width: 30, height: 22.8, n: ["m": 16.9, "dw": 27.7]),
            row("M24", 24, 3, width: 36, height: 27.1, n: ["m": 20.2, "dw": 33.25]),
        ],
        source: "ISO 7040:2012, as FsData/iso7040def.csv has it: s_max, h_max (its height, the insert's collar included), m_min (its hexagon's), d_w_min."
    )

    /// ISO 10511: thin nylon-insert lock nut.
    static let iso10511 = FastenerStandard(
        id: "ISO10511", code: "ISO 10511", title: "Thin nylon-insert lock nut", shape: .lockNut, drive: .none,
        sizes: [
            row("M3", 3, 0.5, width: 5.5, height: 3.9, n: ["m": 1.55, "dw": 4.56]),
            row("M4", 4, 0.7, width: 7, height: 5, n: ["m": 1.95, "dw": 5.9]),
            row("M5", 5, 0.8, width: 8, height: 5, n: ["m": 2.45, "dw": 6.9]),
            row("M6", 6, 1, width: 10, height: 6, n: ["m": 2.9, "dw": 8.9]),
            row("M8", 8, 1.25, width: 13, height: 6.76, n: ["m": 3.7, "dw": 11.6]),
            row("M10", 10, 1.5, width: 16, height: 8.56, n: ["m": 4.7, "dw": 14.6]),
            row("M12", 12, 1.75, width: 18, height: 10.23, n: ["m": 5.7, "dw": 16.6]),
            row("M16", 16, 2, width: 24, height: 12.42, n: ["m": 7.42, "dw": 22.5]),
            row("M20", 20, 2.5, width: 30, height: 14.9, n: ["m": 9.1, "dw": 27.7]),
            row("M24", 24, 3, width: 36, height: 17.8, n: ["m": 10.9, "dw": 33.2]),
        ],
        source: "ISO 10511:2012, as FsData/iso10511def.csv has it: s_max, h_max (its height, the insert's collar included), m_min (its hexagon's), d_w_min."
    )

    /// DIN 985: nylon-insert lock nut, low.
    static let din985 = FastenerStandard(
        id: "DIN985", code: "DIN 985", title: "Nylon-insert lock nut, low", shape: .lockNut, drive: .none,
        sizes: [
            row("M3", 3, 0.5, width: 5.5, height: 4, n: ["m": 2.4, "dw": 4.6]),
            row("M4", 4, 0.7, width: 7, height: 5, n: ["m": 2.9, "dw": 5.9]),
            row("M5", 5, 0.8, width: 8, height: 5, n: ["m": 3.2, "dw": 6.9]),
            row("M6", 6, 1, width: 10, height: 6, n: ["m": 4, "dw": 8.9]),
            row("M8", 8, 1.25, width: 13, height: 8, n: ["m": 5.5, "dw": 11.6]),
            row("M10", 10, 1.5, width: 16, height: 10, n: ["m": 6.5, "dw": 15.6]),
            row("M12", 12, 1.75, width: 18, height: 12, n: ["m": 8, "dw": 17.4]),
            row("M16", 16, 2, width: 24, height: 16, n: ["m": 10.5, "dw": 22.5]),
            row("M20", 20, 2.5, width: 30, height: 20, n: ["m": 14, "dw": 27.7]),
            row("M24", 24, 3, width: 36, height: 24, n: ["m": 15, "dw": 33.2]),
        ],
        source: "DIN 985, as FsData/nyloc_def.csv has it: s_nom, h, m, dw."
    )

    /// ISO 4161: hex flange nut.
    static let iso4161 = FastenerStandard(
        id: "ISO4161", code: "ISO 4161", title: "Hex flange nut", shape: .flangeNut, drive: .none,
        sizes: [
            row("M5", 5, 0.8, width: 8, height: 5, n: ["dc": 11.8, "c": 1]),
            row("M6", 6, 1, width: 10, height: 6, n: ["dc": 14.2, "c": 1.1]),
            row("M8", 8, 1.25, width: 13, height: 8, n: ["dc": 17.9, "c": 1.2]),
            row("M10", 10, 1.5, width: 15, height: 10, n: ["dc": 21.8, "c": 1.5]),
            row("M12", 12, 1.75, width: 18, height: 12, n: ["dc": 26, "c": 1.8]),
            row("M16", 16, 2, width: 24, height: 16, n: ["dc": 34.5, "c": 2.4]),
            row("M20", 20, 2.5, width: 30, height: 20, n: ["dc": 42.8, "c": 3]),
        ],
        source: "ISO 4161:2012, as FsData/iso4161def.csv has it: s_max, m_max, d_c_max (the flange), c_min (its rim)."
    )

    /// EN 1661: hex flange nut.
    static let en1661 = FastenerStandard(
        id: "EN1661", code: "EN 1661", title: "Hex flange nut", shape: .flangeNut, drive: .none,
        sizes: [
            row("M5", 5, 0.8, width: 8, height: 5, n: ["dc": 11.8, "c": 1]),
            row("M6", 6, 1, width: 10, height: 6, n: ["dc": 14.2, "c": 1.1]),
            row("M8", 8, 1.25, width: 13, height: 8, n: ["dc": 17.9, "c": 1.2]),
            row("M10", 10, 1.5, width: 16, height: 10, n: ["dc": 21.8, "c": 1.5]),
            row("M12", 12, 1.75, width: 18, height: 12, n: ["dc": 26, "c": 1.8]),
            row("M16", 16, 2, width: 24, height: 16, n: ["dc": 34.5, "c": 2.4]),
            row("M20", 20, 2.5, width: 30, height: 20, n: ["dc": 42.8, "c": 3]),
        ],
        source: "EN 1661, as FsData/en1661def.csv has it: s, m, dc (the flange), c (its rim)."
    )

    /// ISO 7090: plain washer, chamfered.
    static let iso7090 = FastenerStandard(
        id: "ISO7090", code: "ISO 7090", title: "Plain washer, chamfered", shape: .washer, drive: .none,
        sizes: [
            row("M5", 5, 0.8, width: 10, height: 1, bore: 5.3),
            row("M6", 6, 1, width: 12, height: 1.6, bore: 6.4),
            row("M8", 8, 1.25, width: 16, height: 1.6, bore: 8.4),
            row("M10", 10, 1.5, width: 20, height: 2, bore: 10.5),
            row("M12", 12, 1.75, width: 24, height: 2.5, bore: 13),
            row("M16", 16, 2, width: 30, height: 3, bore: 17),
            row("M20", 20, 2.5, width: 37, height: 3, bore: 21),
            row("M24", 24, 3, width: 44, height: 4, bore: 25),
        ],
        source: "ISO 7090:2000, as FsData/iso7090def.csv has it: d1_min, d2_max, h (nominal)."
    )

    /// ISO 7092: plain washer, small series.
    static let iso7092 = FastenerStandard(
        id: "ISO7092", code: "ISO 7092", title: "Plain washer, small series", shape: .washer, drive: .none,
        sizes: [
            row("M1.6", 1.6, 0.35, width: 3.5, height: 0.3, bore: 1.7),
            row("M2", 2, 0.4, width: 4.5, height: 0.3, bore: 2.2),
            row("M2.5", 2.5, 0.45, width: 5, height: 0.5, bore: 2.7),
            row("M3", 3, 0.5, width: 6, height: 0.5, bore: 3.2),
            row("M4", 4, 0.7, width: 8, height: 0.5, bore: 4.3),
            row("M5", 5, 0.8, width: 9, height: 1, bore: 5.3),
            row("M6", 6, 1, width: 11, height: 1.6, bore: 6.4),
            row("M8", 8, 1.25, width: 15, height: 1.6, bore: 8.4),
            row("M10", 10, 1.5, width: 18, height: 1.6, bore: 10.5),
            row("M12", 12, 1.75, width: 20, height: 2, bore: 13),
            row("M16", 16, 2, width: 28, height: 2.5, bore: 17),
            row("M20", 20, 2.5, width: 34, height: 3, bore: 21),
            row("M24", 24, 3, width: 39, height: 4, bore: 25),
        ],
        source: "ISO 7092:2000, as FsData/iso7092def.csv has it: d1_min, d2_max, h (nominal)."
    )

    /// ISO 7093-1: plain washer, large series.
    static let iso7093 = FastenerStandard(
        id: "ISO7093-1", code: "ISO 7093-1", title: "Plain washer, large series", shape: .washer, drive: .none,
        sizes: [
            row("M3", 3, 0.5, width: 9, height: 0.8, bore: 3.2),
            row("M4", 4, 0.7, width: 12, height: 1, bore: 4.3),
            row("M5", 5, 0.8, width: 15, height: 1, bore: 5.3),
            row("M6", 6, 1, width: 18, height: 1.6, bore: 6.4),
            row("M8", 8, 1.25, width: 24, height: 2, bore: 8.4),
            row("M10", 10, 1.5, width: 30, height: 2.5, bore: 10.5),
            row("M12", 12, 1.75, width: 37, height: 3, bore: 13),
            row("M16", 16, 2, width: 50, height: 3, bore: 17),
            row("M20", 20, 2.5, width: 60, height: 4, bore: 21),
            row("M24", 24, 3, width: 72, height: 5, bore: 25),
        ],
        source: "ISO 7093-1:2000, as FsData/iso7093def.csv has it: d1_min, d2_max, h (nominal)."
    )

    /// IUT: heat-set insert.
    static let iutHeatInsert = FastenerStandard(
        id: "IUTHeatInsert", code: "IUT", title: "Heat-set insert", shape: .heatInsert, drive: .none,
        sizes: [
            row("M2", 2, 0.4, width: 3.73, height: 4, n: ["D": 3.23, "C": 3.07]),
            row("M2.5", 2.5, 0.45, width: 4.55, height: 5.74, n: ["D": 4, "C": 3.86]),
            row("M3", 3, 0.5, width: 4.55, height: 5.74, n: ["D": 4, "C": 3.86]),
            row("M4", 4, 0.7, width: 6.17, height: 8.15, n: ["D": 5.67, "C": 5.51]),
            row("M5", 5, 0.8, width: 6.93, height: 9.52, n: ["D": 6.43, "C": 6.27]),
            row("M6", 6, 1, width: 8.69, height: 12.7, n: ["D": 8, "C": 7.87]),
        ],
        source: "Heat-staked inserts for plastic, IUT[A/B/C], as FsData/HeatInserts.csv has them: ExtDia (across its knurl), Length, D (the hole it is pressed into), C (across its plain band)."
    )

    /// PEM CLS: self-clinching nut.
    static let pemPressNut = FastenerStandard(
        id: "PEMPressNut", code: "PEM CLS", title: "Self-clinching nut", shape: .pressNut, drive: .none,
        sizes: [
            row("M2", 2, 0.4, width: 6.35, height: 1.5, n: ["C": 4.2, "a": 0.97]),
            row("M2.5", 2.5, 0.45, width: 6.35, height: 1.5, n: ["C": 4.2, "a": 0.97]),
            row("M3", 3, 0.5, width: 6.35, height: 1.5, n: ["C": 4.2, "a": 0.97]),
            row("M4", 4, 0.7, width: 7.87, height: 2, n: ["C": 5.38, "a": 0.97]),
            row("M5", 5, 0.8, width: 8.64, height: 2, n: ["C": 6.33, "a": 0.97]),
            row("M6", 6, 1, width: 11.18, height: 4.08, n: ["C": 8.73, "a": 1.38]),
            row("M8", 8, 1.25, width: 12.7, height: 5.47, n: ["C": 10.47, "a": 1.38]),
            row("M10", 10, 1.5, width: 17.35, height: 7.48, n: ["C": 13.97, "a": 2.21]),
            row("M12", 12, 1.75, width: 20.57, height: 8.5, n: ["C": 16.95, "a": 3.05]),
        ],
        source: "PEM self-clinching nuts (CLS), as FsData/PEMFasteners.csv has them: E (its head), T (its height), C (its shank, and the hole it is pressed into), and the shank's length for thickness code 1."
    )

    /// PEM SO: self-clinching standoff.
    static let pemStandoff = FastenerStandard(
        id: "PEMStandoff", code: "PEM SO", title: "Self-clinching standoff", shape: .pressStandoff, drive: .none,
        sizes: [
            row("M3", 3, 0.5, width: 4.8, sold: [3, 4, 6, 8, 10, 12, 14, 16, 18], n: ["C": 4.2]),
            row("M4", 4, 0.7, width: 7.9, sold: [3, 4, 6, 8, 10, 12, 14, 16, 18, 20, 22, 25], n: ["C": 7.12]),
            row("M5", 5, 0.8, width: 7.9, sold: [3, 4, 6, 8, 10, 12, 14, 16, 18, 20, 22, 25], n: ["C": 7.12]),
        ],
        source: "PEM self-clinching standoffs (SO), threaded through, as FsData/PEMFasteners.csv has them: H (across its hexagon's flats), C (its shank, and the hole it is pressed into); the lengths of its PEMStandofflength, as far as its PEMStandoffrange."
    )

    /// PEM FH: self-clinching stud.
    static let pemStud = FastenerStandard(
        id: "PEMStud", code: "PEM FH", title: "Self-clinching stud", shape: .pressStud, drive: .none,
        sizes: [
            row("M2.5", 2.5, 0.45, width: 4.1, height: 1.95, sold: [6, 8, 10, 12, 15, 18], n: ["d": 2.05]),
            row("M3", 3, 0.5, width: 4.6, height: 2.1, sold: [6, 8, 10, 12, 15, 18, 20, 25], n: ["d": 2.5]),
            row("M4", 4, 0.7, width: 5.9, height: 2.4, sold: [6, 8, 10, 12, 15, 18, 20, 25, 30, 35], n: ["d": 3.3]),
            row("M5", 5, 0.8, width: 6.5, height: 2.7, sold: [8, 10, 12, 15, 18, 20, 25, 30, 35], n: ["d": 4.2]),
            row("M6", 6, 1, width: 8.2, height: 3, sold: [10, 12, 15, 18, 20, 25, 30, 35], n: ["d": 5]),
            row("M8", 8, 1.25, width: 9.6, height: 3.7, sold: [12, 15, 18, 20, 25, 30, 35], n: ["d": 6.75]),
        ],
        source: "PEM self-clinching studs (FH), as FsData/PEMFasteners.csv has them: H (its head), S (its height), d (the groove under it); the lengths of its PEMStudrange. Its hole is its thread's diameter."
    )

    /// Würth WA-SSTII: pCB standoff, male-female.
    static let pcbStandoff = FastenerStandard(
        id: "PCBStandoff", code: "Würth WA-SSTII", title: "PCB standoff, male-female", shape: .pcbStandoff, drive: .none,
        sizes: [
            row("M2.5", 2.5, 0.45, width: 5, sold: [5, 6, 7, 8, 9, 10, 12, 15, 17, 18, 20, 25, 30], n: ["thread": 6]),
            row("M3", 3, 0.5, width: 5.5, sold: [5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 22, 23, 25, 27, 28, 30, 35, 40, 45, 50, 55, 60], n: ["thread": 6]),
            row("M4", 4, 0.7, width: 7, sold: [5, 6, 8, 10, 12, 15, 20, 25, 30, 35, 40], n: ["thread": 8]),
            row("M5", 5, 0.8, width: 8, sold: [8, 10, 15, 20, 25, 30, 40, 50, 60, 70], n: ["thread": 10]),
            row("M6", 6, 1, width: 10, sold: [15, 20, 25, 30, 35, 40, 45, 50, 60], n: ["thread": 10]),
        ],
        source: "Würth WA-SSTII hexagonal standoffs, threaded outside at one end and inside at the other, as FsData/PcbStandoff.csv has them: the width across flats made in the most lengths, thr_len (the outside thread's length), and its lengths for that width."
    )

    /// DIN 471: retaining ring for shafts.
    static let din471 = FastenerStandard(
        id: "DIN471", code: "DIN 471", title: "Retaining ring for shafts", shape: .externalRing, drive: .none,
        sizes: [
            row("3", 3, 0, height: 0.4, n: ["d3": 2.7, "a": 2, "b": 0.8, "d5": 1, "d2": 2.8]),
            row("4", 4, 0, height: 0.4, n: ["d3": 3.7, "a": 2.2, "b": 0.9, "d5": 1, "d2": 3.8]),
            row("5", 5, 0, height: 0.6, n: ["d3": 4.7, "a": 2.5, "b": 1.1, "d5": 1, "d2": 4.8]),
            row("6", 6, 0, height: 0.7, n: ["d3": 5.6, "a": 2.7, "b": 1.3, "d5": 1.2, "d2": 5.7]),
            row("7", 7, 0, height: 0.8, n: ["d3": 6.5, "a": 3.1, "b": 1.4, "d5": 1.2, "d2": 6.7]),
            row("8", 8, 0, height: 0.8, n: ["d3": 7.4, "a": 3.2, "b": 1.5, "d5": 1.2, "d2": 7.6]),
            row("9", 9, 0, height: 1, n: ["d3": 8.4, "a": 3.3, "b": 1.7, "d5": 1.2, "d2": 8.6]),
            row("10", 10, 0, height: 1, n: ["d3": 9.3, "a": 3.3, "b": 1.8, "d5": 1.5, "d2": 9.6]),
            row("11", 11, 0, height: 1, n: ["d3": 10.2, "a": 3.3, "b": 1.8, "d5": 1.5, "d2": 10.5]),
            row("12", 12, 0, height: 1, n: ["d3": 11, "a": 3.3, "b": 1.8, "d5": 1.7, "d2": 11.5]),
            row("13", 13, 0, height: 1, n: ["d3": 11.9, "a": 3.4, "b": 2, "d5": 1.7, "d2": 12.4]),
            row("14", 14, 0, height: 1, n: ["d3": 12.9, "a": 3.5, "b": 2.1, "d5": 1.7, "d2": 13.4]),
            row("15", 15, 0, height: 1, n: ["d3": 13.8, "a": 3.6, "b": 2.2, "d5": 1.7, "d2": 14.3]),
            row("16", 16, 0, height: 1, n: ["d3": 14.7, "a": 3.7, "b": 2.2, "d5": 1.7, "d2": 15.2]),
            row("17", 17, 0, height: 1, n: ["d3": 15.7, "a": 3.8, "b": 2.3, "d5": 1.7, "d2": 16.2]),
            row("18", 18, 0, height: 1.2, n: ["d3": 16.5, "a": 3.9, "b": 2.4, "d5": 2, "d2": 17]),
            row("19", 19, 0, height: 1.2, n: ["d3": 17.5, "a": 3.9, "b": 2.5, "d5": 2, "d2": 18]),
            row("20", 20, 0, height: 1.2, n: ["d3": 18.5, "a": 4, "b": 2.6, "d5": 2, "d2": 19]),
            row("21", 21, 0, height: 1.2, n: ["d3": 19.5, "a": 4.1, "b": 2.7, "d5": 2, "d2": 20]),
            row("22", 22, 0, height: 1.2, n: ["d3": 20.5, "a": 4.2, "b": 2.8, "d5": 2, "d2": 21]),
            row("23", 23, 0, height: 1.2, n: ["d3": 21.5, "a": 4.3, "b": 2.9, "d5": 2, "d2": 22]),
            row("24", 24, 0, height: 1.2, n: ["d3": 22.2, "a": 4.4, "b": 3, "d5": 2, "d2": 22.9]),
            row("25", 25, 0, height: 1.2, n: ["d3": 23.2, "a": 4.4, "b": 3, "d5": 2, "d2": 23.9]),
            row("26", 26, 0, height: 1.2, n: ["d3": 24.2, "a": 4.5, "b": 3.1, "d5": 2, "d2": 24.9]),
            row("27", 27, 0, height: 1.2, n: ["d3": 24.9, "a": 4.6, "b": 3.1, "d5": 2, "d2": 25.6]),
            row("28", 28, 0, height: 1.5, n: ["d3": 25.9, "a": 4.7, "b": 3.2, "d5": 2, "d2": 26.6]),
            row("29", 29, 0, height: 1.5, n: ["d3": 26.9, "a": 4.8, "b": 3.4, "d5": 2, "d2": 27.6]),
            row("30", 30, 0, height: 1.5, n: ["d3": 27.9, "a": 5, "b": 3.5, "d5": 2, "d2": 28.6]),
            row("31", 31, 0, height: 1.5, n: ["d3": 28.6, "a": 5, "b": 3.5, "d5": 2.5, "d2": 29.3]),
            row("32", 32, 0, height: 1.5, n: ["d3": 29.6, "a": 5.2, "b": 3.6, "d5": 2.5, "d2": 30.3]),
            row("33", 33, 0, height: 1.5, n: ["d3": 30.5, "a": 5.2, "b": 3.7, "d5": 2.5, "d2": 31.3]),
            row("34", 34, 0, height: 1.5, n: ["d3": 31.5, "a": 5.4, "b": 3.8, "d5": 2.5, "d2": 32.3]),
            row("35", 35, 0, height: 1.5, n: ["d3": 32.2, "a": 5.6, "b": 3.9, "d5": 2.5, "d2": 33]),
            row("36", 36, 0, height: 1.75, n: ["d3": 33.2, "a": 5.6, "b": 4, "d5": 2.5, "d2": 34]),
            row("37", 37, 0, height: 1.75, n: ["d3": 34.2, "a": 5.7, "b": 4.1, "d5": 2.5, "d2": 35]),
            row("38", 38, 0, height: 1.75, n: ["d3": 35.2, "a": 5.8, "b": 4.2, "d5": 2.5, "d2": 36]),
            row("39", 39, 0, height: 1.75, n: ["d3": 36, "a": 5.9, "b": 4.3, "d5": 2.5, "d2": 37]),
            row("40", 40, 0, height: 1.75, n: ["d3": 36.5, "a": 6, "b": 4.4, "d5": 2.5, "d2": 37.5]),
            row("41", 41, 0, height: 1.75, n: ["d3": 37.5, "a": 6.2, "b": 4.5, "d5": 2.5, "d2": 38.5]),
            row("42", 42, 0, height: 1.75, n: ["d3": 38.5, "a": 6.5, "b": 4.5, "d5": 2.5, "d2": 39.5]),
            row("44", 44, 0, height: 1.75, n: ["d3": 40.5, "a": 6.6, "b": 4.6, "d5": 2.5, "d2": 41.5]),
            row("45", 45, 0, height: 1.75, n: ["d3": 41.5, "a": 6.7, "b": 4.7, "d5": 2.5, "d2": 42.5]),
            row("46", 46, 0, height: 1.75, n: ["d3": 42.5, "a": 6.7, "b": 4.8, "d5": 2.5, "d2": 43.5]),
            row("47", 47, 0, height: 1.75, n: ["d3": 43.5, "a": 6.8, "b": 4.9, "d5": 2.5, "d2": 44.5]),
            row("48", 48, 0, height: 1.75, n: ["d3": 44.5, "a": 6.9, "b": 5, "d5": 2.5, "d2": 45.5]),
            row("50", 50, 0, height: 2, n: ["d3": 45.8, "a": 6.9, "b": 5.1, "d5": 2.5, "d2": 47]),
        ],
        source: "DIN 471, as FsData/din471def.csv has it, by the shaft's diameter: S (its thickness), d_3 (inside it, free), a_Max (its lugs), b (its width at the back), d5_Min (the lugs' holes), groove_dia."
    )

    /// DIN 472: retaining ring for bores.
    static let din472 = FastenerStandard(
        id: "DIN472", code: "DIN 472", title: "Retaining ring for bores", shape: .internalRing, drive: .none,
        sizes: [
            row("8", 8, 0, height: 0.8, n: ["d3": 8.7, "a": 2.4, "b": 1.1, "d5": 1, "d2": 8.4]),
            row("9", 9, 0, height: 0.8, n: ["d3": 9.8, "a": 2.5, "b": 1.3, "d5": 1, "d2": 9.4]),
            row("10", 10, 0, height: 1, n: ["d3": 10.8, "a": 3.2, "b": 1.4, "d5": 1.2, "d2": 10.4]),
            row("11", 11, 0, height: 1, n: ["d3": 11.8, "a": 3.3, "b": 1.5, "d5": 1.2, "d2": 11.4]),
            row("12", 12, 0, height: 1, n: ["d3": 13, "a": 3.4, "b": 1.7, "d5": 1.5, "d2": 12.5]),
            row("13", 13, 0, height: 1, n: ["d3": 14.1, "a": 3.6, "b": 1.8, "d5": 1.5, "d2": 13.6]),
            row("14", 14, 0, height: 1, n: ["d3": 15.1, "a": 3.7, "b": 1.9, "d5": 1.7, "d2": 14.6]),
            row("15", 15, 0, height: 1, n: ["d3": 16.2, "a": 3.7, "b": 2, "d5": 1.7, "d2": 15.7]),
            row("16", 16, 0, height: 1, n: ["d3": 17.3, "a": 3.8, "b": 2, "d5": 1.7, "d2": 16.8]),
            row("17", 17, 0, height: 1, n: ["d3": 18.3, "a": 3.9, "b": 2.1, "d5": 1.7, "d2": 17.8]),
            row("18", 18, 0, height: 1, n: ["d3": 19.5, "a": 4.1, "b": 2.2, "d5": 2, "d2": 19]),
            row("19", 19, 0, height: 1, n: ["d3": 20.5, "a": 4.1, "b": 2.2, "d5": 2, "d2": 20]),
            row("20", 20, 0, height: 1, n: ["d3": 21.5, "a": 4.2, "b": 2.3, "d5": 2, "d2": 21]),
            row("21", 21, 0, height: 1, n: ["d3": 22.5, "a": 4.2, "b": 2.4, "d5": 2, "d2": 22]),
            row("22", 22, 0, height: 1, n: ["d3": 23.5, "a": 4.2, "b": 2.5, "d5": 2, "d2": 23]),
            row("23", 23, 0, height: 1.2, n: ["d3": 24.6, "a": 4.2, "b": 2.5, "d5": 2, "d2": 24.1]),
            row("24", 24, 0, height: 1.2, n: ["d3": 25.9, "a": 4.4, "b": 2.6, "d5": 2, "d2": 25.2]),
            row("25", 25, 0, height: 1.2, n: ["d3": 26.9, "a": 4.5, "b": 2.7, "d5": 2, "d2": 26.2]),
            row("26", 26, 0, height: 1.2, n: ["d3": 27.9, "a": 4.7, "b": 2.8, "d5": 2, "d2": 27.2]),
            row("27", 27, 0, height: 1.2, n: ["d3": 29.1, "a": 4.7, "b": 2.9, "d5": 2, "d2": 28.4]),
            row("28", 28, 0, height: 1.2, n: ["d3": 30.1, "a": 4.8, "b": 2.9, "d5": 2, "d2": 20.4]),
            row("29", 29, 0, height: 1.2, n: ["d3": 31.1, "a": 4.8, "b": 3, "d5": 2, "d2": 30.4]),
            row("30", 30, 0, height: 1.2, n: ["d3": 32.1, "a": 4.8, "b": 3, "d5": 2, "d2": 31.4]),
            row("31", 31, 0, height: 1.2, n: ["d3": 33.4, "a": 5.2, "b": 3.2, "d5": 2.5, "d2": 32.7]),
            row("32", 32, 0, height: 1.2, n: ["d3": 34.4, "a": 5.4, "b": 3.2, "d5": 2.5, "d2": 33.7]),
            row("33", 33, 0, height: 1.2, n: ["d3": 35.5, "a": 5.4, "b": 3.3, "d5": 2.5, "d2": 34.7]),
            row("34", 34, 0, height: 1.5, n: ["d3": 36.5, "a": 5.4, "b": 3.3, "d5": 2.5, "d2": 35.7]),
            row("35", 35, 0, height: 1.5, n: ["d3": 37.8, "a": 5.4, "b": 3.4, "d5": 2.5, "d2": 37]),
            row("36", 36, 0, height: 1.5, n: ["d3": 38.8, "a": 5.4, "b": 3.5, "d5": 2.5, "d2": 38]),
            row("37", 37, 0, height: 1.5, n: ["d3": 39.8, "a": 5.5, "b": 3.6, "d5": 2.5, "d2": 39]),
            row("38", 38, 0, height: 1.5, n: ["d3": 40.8, "a": 5.5, "b": 3.7, "d5": 2.5, "d2": 40]),
            row("39", 39, 0, height: 1.5, n: ["d3": 42.5, "a": 5.6, "b": 3.8, "d5": 2.5, "d2": 41]),
            row("40", 40, 0, height: 1.75, n: ["d3": 43.5, "a": 5.8, "b": 3.9, "d5": 2.5, "d2": 42.5]),
            row("41", 41, 0, height: 1.75, n: ["d3": 44.5, "a": 5.9, "b": 4, "d5": 2.5, "d2": 43.5]),
            row("42", 42, 0, height: 1.75, n: ["d3": 45.5, "a": 5.9, "b": 4.1, "d5": 2.5, "d2": 44.5]),
            row("43", 43, 0, height: 1.75, n: ["d3": 46.5, "a": 5.9, "b": 4.2, "d5": 2.5, "d2": 45.5]),
            row("44", 44, 0, height: 1.75, n: ["d3": 47.5, "a": 6, "b": 4.2, "d5": 2.5, "d2": 46.5]),
            row("45", 45, 0, height: 1.75, n: ["d3": 48.5, "a": 6.2, "b": 4.3, "d5": 2.5, "d2": 47.5]),
            row("46", 46, 0, height: 1.75, n: ["d3": 49.5, "a": 6.3, "b": 4.4, "d5": 2.5, "d2": 48.5]),
            row("47", 47, 0, height: 1.75, n: ["d3": 50.5, "a": 6.4, "b": 4.4, "d5": 2.5, "d2": 49.5]),
            row("48", 48, 0, height: 1.75, n: ["d3": 51.5, "a": 6.4, "b": 4.5, "d5": 2.5, "d2": 50.5]),
            row("49", 49, 0, height: 1.75, n: ["d3": 52.5, "a": 6.5, "b": 4.5, "d5": 2.5, "d2": 51.5]),
            row("50", 50, 0, height: 2, n: ["d3": 54.2, "a": 6.5, "b": 4.6, "d5": 2.5, "d2": 53]),
        ],
        source: "DIN 472, as FsData/din472def.csv has it, by the bore's diameter: S, d_3 (outside it, free), a_Max, b, d5_Min, groove_dia."
    )

    /// DIN 6799: e-clip.
    static let din6799 = FastenerStandard(
        id: "DIN6799", code: "DIN 6799", title: "E-clip", shape: .eClip, drive: .none,
        sizes: [
            row("1.5", 1.5, 0, width: 4.25, height: 0.4, n: ["a": 1.28, "shaft": 2, "shaftMax": 2.5], other: "2-2.5 mm"),
            row("1.9", 1.9, 0, width: 4.8, height: 0.5, n: ["a": 1.61, "shaft": 2.5, "shaftMax": 3], other: "2.5-3 mm"),
            row("2.3", 2.3, 0, width: 6.3, height: 0.6, n: ["a": 1.94, "shaft": 3, "shaftMax": 4], other: "3-4 mm"),
            row("3.2", 3.2, 0, width: 7.3, height: 0.6, n: ["a": 2.7, "shaft": 4, "shaftMax": 5], other: "4-5 mm"),
            row("4", 4, 0, width: 9.3, height: 0.7, n: ["a": 3.34, "shaft": 5, "shaftMax": 7], other: "5-7 mm"),
            row("5", 5, 0, width: 11.3, height: 0.7, n: ["a": 4.1, "shaft": 6, "shaftMax": 8], other: "6-8 mm"),
            row("6", 6, 0, width: 12.3, height: 0.7, n: ["a": 5.26, "shaft": 7, "shaftMax": 9], other: "7-9 mm"),
            row("7", 7, 0, width: 14.3, height: 0.9, n: ["a": 5.84, "shaft": 8, "shaftMax": 11], other: "8-11 mm"),
            row("8", 8, 0, width: 16.3, height: 1, n: ["a": 6.52, "shaft": 9, "shaftMax": 12], other: "9-12 mm"),
            row("9", 9, 0, width: 18.8, height: 1.1, n: ["a": 7.63, "shaft": 10, "shaftMax": 14], other: "10-14 mm"),
            row("10", 10, 0, width: 20.4, height: 1.2, n: ["a": 8.32, "shaft": 11, "shaftMax": 15], other: "11-15 mm"),
            row("12", 12, 0, width: 23.4, height: 1.3, n: ["a": 10.45, "shaft": 13, "shaftMax": 18], other: "13-18 mm"),
            row("15", 15, 0, width: 29.4, height: 1.5, n: ["a": 12.61, "shaft": 16, "shaftMax": 24], other: "16-24 mm"),
            row("19", 19, 0, width: 37.6, height: 1.75, n: ["a": 15.92, "shaft": 20, "shaftMax": 31], other: "20-31 mm"),
            row("24", 24, 0, width: 44.6, height: 2, n: ["a": 21.88, "shaft": 25, "shaftMax": 38], other: "25-38 mm"),
            row("30", 30, 0, width: 52.6, height: 2.5, n: ["a": 25.8, "shaft": 32, "shaftMax": 42], other: "32-42 mm"),
        ],
        source: "DIN 6799, as FsData/din6799def.csv has it, by the groove's diameter: d3_max (across it), S, a (its opening), and the shafts it is for."
    )
}

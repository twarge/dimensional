// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

// Standard screws, nuts, washers, pins, inserts and retaining rings, as
// FreeCAD's Fasteners workbench makes them: a standard, a size and, for
// what has one, a length, and a solid built from a table of the standard's
// dimensions.
//
// Each standard is a row of the catalog below, and each size a row of its
// table, so another standard is another table of numbers and nothing more,
// as long as it is one of the shapes `FastenerStandard.Shape` knows, with a
// drive `FastenerStandard.Drive` knows.
//
// Where the numbers come from: the tables of the standards themselves, as
// the Fasteners workbench (github.com/shaise/FreeCAD_FastenersWB, FsData/)
// transcribes them, read in December 2026 and checked against the
// standards' published figures. Each standard says which file and which
// columns in `source`. FastenerTables.swift holds those added from it
// wholesale.
//
// Every fastener is built in its own frame, the one FreeCAD's are built in:
// the origin is on the seat, where it bears on what it holds, and +Z points
// out of the hole. A screw's head stands on the seat, from z = 0 up, and its
// shank goes down along -Z; a countersunk head lies below the seat, its top
// flush with it. A nut or a washer stands on the seat, from z = 0 up. What
// has no head (a set screw, a pin, a rod, an insert melted in) has its top
// on the seat and goes down from it, and so does a standoff or a stud
// pressed into sheet, its thin head flush with the face; a press nut stands
// on the face, its shank down in the hole; a PCB standoff stands on the
// face, its threaded end down in the hole; a retaining ring lies on the
// seat, from z = 0 up. A shoulder screw's head stands on the seat as any
// screw's does, where FreeCAD's seat is the end of its shoulder: an import
// moves it up by the shoulder's length.
//
// The thread is cosmetic unless it is asked to be modeled: the shank is its
// nominal diameter and a nut's bore the thread's minor diameter, as CAD
// draws them, and the thread is the pitch and length the inspector shows.
// Modeled, ISO 68-1's basic profile is cut as a helix, from below the tip to
// b from it, or out of a nut's bore.
//
// A fastener may sit on a round edge of another solid and follow it: see
// `Fastener.Seat`. And a hole may be fitted to a fastener, its clearance,
// counterbore or countersink taken from the tables here, or for a pin, an
// insert, a shoulder or a ring, the hole it is pressed or slid into
// (`Hole.fit`).

/// One standard's sizes, and how to make a fastener of it.
public struct FastenerStandard: Identifiable, Hashable, Sendable {
    /// The shapes a fastener can have.
    public enum Shape: String, Hashable, Sendable {
        /// A round head, its top flat or rounded at its edge: a socket head
        /// cap screw (ISO 4762), one with a low head (DIN 7984), a cheese
        /// head (ISO 1207), a slotted pan head (ISO 1580).
        case cylinderHead
        /// A hexagon head: ISO 4017, ISO 4014.
        case hexHead
        /// A hexagon head on a flange: ISO 4162, EN 1662.
        case flangeHead
        /// A low domed head, on a collar or not: ISO 7380-1, ISO 7380-2.
        case buttonHead
        /// A head whose top is a dome: ISO 7045, ISO 14583.
        case panHead
        /// A 90° countersunk head: ISO 10642, ISO 2009.
        case countersunk
        /// A 90° countersunk head whose top is a dome: ISO 2010, ISO 7047.
        case raisedCountersunk
        /// Threaded all along with a socket in its top, and a point: ISO 4026–4029.
        case setScrew
        /// A head on a ground shoulder, and a shorter thread below it: ISO 7379.
        case shoulder
        /// Threaded rod, cut to length.
        case threadedRod
        /// A solid pin, chamfered: ISO 8734, ISO 2338.
        case dowelPin
        /// A rolled pin split along its length: ISO 8752, ISO 13337.
        case springPin
        /// A hexagon nut: ISO 4032.
        case hexNut
        /// A hexagon nut with a collar holding a nylon insert: ISO 7040.
        case lockNut
        /// A hexagon nut on a flange: ISO 4161.
        case flangeNut
        /// A flat washer: ISO 7089.
        case washer
        /// A split spring lock washer, rectangular in section: DIN 127 B.
        case lockWasher
        /// A knurled insert melted into plastic: IUT.
        case heatInsert
        /// A nut pressed into sheet: PEM CLS.
        case pressNut
        /// A hexagon standoff pressed into sheet, threaded through: PEM SO.
        case pressStandoff
        /// A stud pressed into sheet, its head flush: PEM FH.
        case pressStud
        /// A hexagon standoff threaded outside at one end, inside at the other.
        case pcbStandoff
        /// A ring sprung into a groove round a shaft: DIN 471.
        case externalRing
        /// A ring sprung into a groove in a bore: DIN 472.
        case internalRing
        /// A clip pushed sideways into a groove round a shaft: DIN 6799.
        case eClip

        /// What kind of thing it is.
        public var kind: Kind {
            switch self {
            case .cylinderHead, .hexHead, .flangeHead, .buttonHead, .panHead, .countersunk, .raisedCountersunk, .shoulder: .screw
            case .setScrew: .setScrew
            case .threadedRod: .rod
            case .dowelPin, .springPin: .pin
            case .hexNut, .lockNut, .flangeNut: .nut
            case .washer, .lockWasher: .washer
            case .heatInsert, .pressNut, .pressStandoff, .pressStud, .pcbStandoff: .insert
            case .externalRing, .internalRing, .eClip: .ring
            }
        }

        /// Whether it has a length of its own: a screw, a pin, a rod or a
        /// standoff has; a nut, a washer, an insert melted or pressed in
        /// whole, or a ring has not.
        public var hasLength: Bool {
            switch kind {
            case .screw, .setScrew, .rod, .pin: true
            case .insert: self == .pressStandoff || self == .pressStud || self == .pcbStandoff
            case .nut, .washer, .ring: false
            }
        }

        /// Whether its head is a cone that sinks into its hole, with
        /// nothing under it.
        public var isCountersunk: Bool { self == .countersunk || self == .raisedCountersunk }

        /// Whether it goes into a hole made for it rather than one a screw
        /// goes through or that is threaded: a pin, an insert pressed or
        /// melted in, a shoulder's ground part, a ring in a bore.
        public var takesOwnHole: Bool {
            switch self {
            case .dowelPin, .springPin, .heatInsert, .pressNut, .pressStandoff, .pressStud, .shoulder, .internalRing: true
            default: false
            }
        }

        /// What it is called in a list of features.
        public var noun: String {
            switch self {
            case .cylinderHead, .hexHead, .flangeHead, .buttonHead, .panHead, .countersunk, .raisedCountersunk: "Screw"
            case .shoulder: "Shoulder Screw"
            case .setScrew: "Set Screw"
            case .threadedRod: "Threaded Rod"
            case .dowelPin: "Dowel Pin"
            case .springPin: "Spring Pin"
            case .hexNut, .flangeNut: "Nut"
            case .lockNut: "Lock Nut"
            case .washer: "Washer"
            case .lockWasher: "Lock Washer"
            case .heatInsert: "Insert"
            case .pressNut: "Press Nut"
            case .pressStandoff, .pcbStandoff: "Standoff"
            case .pressStud: "Stud"
            case .externalRing, .internalRing: "Retaining Ring"
            case .eClip: "E-Clip"
            }
        }
    }

    /// The kinds of thing there are tables for, as a list of them groups them.
    public enum Kind: String, CaseIterable, Identifiable, Hashable, Sendable {
        case screw, setScrew, rod, pin, nut, washer, insert, ring

        public var id: String { rawValue }

        public var title: String {
            switch self {
            case .screw: "Screws"
            case .setScrew: "Set Screws"
            case .rod: "Threaded Rod"
            case .pin: "Pins"
            case .nut: "Nuts"
            case .washer: "Washers"
            case .insert: "Inserts and Standoffs"
            case .ring: "Retaining Rings"
            }
        }
    }

    /// What turns it: the recess in its head, or nothing.
    public enum Drive: String, CaseIterable, Identifiable, Hashable, Sendable {
        /// A hexagon socket, for an Allen key.
        case hexSocket = "hex"
        /// A hexalobular socket (Torx), ISO 10664.
        case hexalobular = "torx"
        /// A cross recess, type H (Phillips), ISO 4757.
        case cross = "phillips"
        /// A slot across the head.
        case slot
        /// None: a hexagon head or nut, a pin.
        case none

        public var id: String { rawValue }

        public var title: String {
            switch self {
            case .hexSocket: "Hex Socket"
            case .hexalobular: "Torx"
            case .cross: "Phillips"
            case .slot: "Slotted"
            case .none: "None"
            }
        }
    }

    /// The point of a set screw.
    public enum Point: String, Hashable, Sendable {
        case flat, cone, dog, cup
    }

    /// One size of a standard. Which of the numbers it uses, and what each
    /// means, depends on the standard's shape:
    ///
    /// | shape              | `width`        | `height`        | `drive`         | `driveDepth` | `bore` | `numbers`               |
    /// |--------------------|----------------|-----------------|-----------------|--------------|--------|-------------------------|
    /// | cylinder head      | head ⌀ dk      | head k          | socket s, slot n | socket t     |        | rf: the top's rounding  |
    /// | hex head           | across flats s | head k          |                 |              |        |                         |
    /// | flange head        | across flats s | head k          |                 |              |        | dc, c: the flange       |
    /// | button head        | head ⌀ dk      | head k          | socket s        | socket t     |        | dc, c: the collar       |
    /// | pan head           | head ⌀ dk      | head k          | slot n, cross m | recess t     |        | rf: the dome's radius   |
    /// | countersunk        | head ⌀ dk      | head k          | as pan head     | recess t     |        |                         |
    /// | raised countersunk | head ⌀ dk      | head k          | as pan head     | recess t     |        | rf, f: the dome         |
    /// | set screw          |                |                 | socket s        | socket t     |        | dp, df, z: the point    |
    /// | shoulder           | head ⌀ dk      | head k          | socket s        | socket t     |        | d1: the shoulder        |
    /// | dowel pin          |                |                 |                 |              |        | c: the chamfer          |
    /// | spring pin         |                |                 |                 |              |        | d1, a, s                |
    /// | hex nut            | across flats s | height m        |                 |              |        |                         |
    /// | lock nut           | across flats s | height h        |                 |              |        | m: the hexagon's, dw    |
    /// | flange nut         | across flats s | height m        |                 |              |        | dc, c: the flange       |
    /// | washer, lock washer| outside ⌀ d2   | thickness h, s  |                 |              | ⌀ d1   |                         |
    /// | heat insert        | outside ⌀      | length          |                 |              |        | D: its hole, C          |
    /// | press nut          | head ⌀ E       | height T        |                 |              |        | C: its shank, a         |
    /// | press standoff     | across flats H |                 |                 |              |        | C: its barrel           |
    /// | press stud         | head ⌀ H       | head S          |                 |              |        |                         |
    /// | PCB standoff       | across flats   |                 |                 |              |        | thread: the male end's  |
    /// | external, internal ring |           | thickness S     |                 |              |        | d3, a, b, d5, d2        |
    /// | E-clip             | across it d3   | thickness S     |                 |              |        | a: its opening          |
    ///
    /// A Torx or Phillips recess is named in `recess` ("T30", "2"), and a
    /// Phillips recess is `drive` across at the top. A wood screw's
    /// `numbers` have d3, its thread's core, and the holes drilled for it:
    /// pilot, where it is screwed in, and shank, the clearance for it in
    /// what it holds down.
    public struct Size: Identifiable, Hashable, Sendable {
        /// "M6"; for a pin or a ring, its diameter: "6".
        public var name: String
        /// The thread's nominal (major) diameter; a pin's, or the shaft's
        /// or bore's a ring is for.
        public var diameter: Double
        /// The thread's pitch; nothing for what is not threaded.
        public var pitch: Double
        public var width: Double
        public var height: Double
        public var drive = 0.0
        public var driveDepth = 0.0
        public var bore = 0.0
        /// How long the thread is on a screw long enough not to be
        /// threaded all the way (b); nil for threaded to the head.
        public var threadLength: Double?
        /// The lengths it is made in, shortest and longest.
        public var lengths: ClosedRange<Double>?
        /// A countersunk head's real diameter, where `width` is the
        /// theoretical one its cone would have at a sharp edge: the head is
        /// that wide at the top, and runs straight down until it meets the
        /// cone.
        public var head: Double?
        /// A Torx recess's size, "T30", or a Phillips recess's number, "2".
        public var recess: String?
        /// The lengths it is sold in, where those are not the preferred ones
        /// within `lengths`: a standoff's.
        public var sold: [Double]?
        /// The rest of its standard's numbers, by the standard's own symbols:
        /// see the table above.
        public var numbers: [String: Double] = [:]
        /// What FreeCAD calls it where that is not `name`: an E-clip's
        /// range of shafts, "7-9 mm".
        public var other: String?

        public var id: String { name }

        /// One of `numbers`, by its symbol.
        public subscript(_ symbol: String) -> Double? { numbers[symbol] }
    }

    /// FreeCAD's name for it, which is also what a script calls it:
    /// "ISO4762".
    public var id: String
    /// "ISO 4762".
    public var code: String
    /// "Socket head cap screw".
    public var title: String
    public var shape: Shape
    /// What turns it.
    public var drive = Drive.none
    public var sizes: [Size]
    /// Where its numbers come from.
    public var source: String
    /// What a hole for each size has at its mouth for the head to sit in,
    /// by the size's name: none for a head that sits on the surface.
    public var mouths: [String: Feature.Hole.Mouth] = [:]
    /// A set screw's point.
    public var point: Point?
    /// Whether it is an inch standard: its sizes named by their threads,
    /// "1/4-20", or the screws they are for, "1/4", and its lengths
    /// fractions of an inch.
    public var isInch = false
    /// Of a wood screw, what its standard says of it beyond its table: how
    /// much of it is threaded and how long its point is. Nil for any other.
    public var wood: Wood?

    /// A wood screw's thread and point. Its thread is its standard's own
    /// (DIN 7998, ASME B18.6.1's), a ridge 60° across from its core, the
    /// size's d3, out to its diameter, `pitch` apart.
    public struct Wood: Hashable, Sendable {
        /// How much of its length is threaded, from its point up: b ≈ 0.6 l
        /// for DIN's, 2/3 l for ASME's.
        public var threaded: Double
        /// How long its point is, in its diameters.
        public var point: Double
    }

    /// Whether it is a wood screw, pointed and threaded to cut its own
    /// thread in what it is screwed into.
    public var isWood: Bool { wood != nil }

    /// What one of it is called: "Screw", "Wood Screw", "Nut".
    public var noun: String { isWood ? "Wood Screw" : shape.noun }

    /// How long the thread of `size` is on one `length` long, where it is
    /// not threaded all the way to the head (b); nil where it is.
    public func threadLength(of size: Size, length: Double) -> Double? {
        wood.map { $0.threaded * length } ?? size.threadLength
    }

    /// The size called `name`, as here or as FreeCAD calls it: "M6",
    /// "6 mm", "7-9 mm", "1/4in" (its coarse thread). Of an inch washer, a
    /// screw's thread says the screw it is for: "1/4-20" is "1/4".
    public func size(_ name: String) -> Size? {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        if let found = sizes.first(where: { $0.name == trimmed || $0.other == trimmed }) { return found }
        if isInch {
            // By the screw's size alone: its coarse thread, or a washer's.
            var bare = trimmed.hasSuffix("in") ? String(trimmed.dropLast(2)).trimmingCharacters(in: .whitespaces) : trimmed
            if let dash = bare.firstIndex(of: "-"), !sizes.contains(where: { $0.name.contains("-") }) {
                bare = String(bare[..<dash])
            }
            return sizes.first { $0.name == bare } ?? sizes.first { $0.name.hasPrefix(bare + "-") }
        }
        guard trimmed.hasSuffix("mm") else { return nil }
        let bare = trimmed.dropLast(2).trimmingCharacters(in: .whitespaces)
        return sizes.first { $0.name == bare }
    }

    /// What a part made to it is called after its size: its code, which
    /// says which it is of an ISO or DIN standard ("ISO 4762"). An ASME
    /// standard has many kinds, so its kind before it: "socket head cap
    /// screw, ASME B18.3"; but a wood screw, as one is asked for, its code
    /// with its drive and head after it, short, in brackets, which is all
    /// that tells ASME B18.6.1's four apart: "ASME B18.6.1 (Phillips
    /// flat)".
    public var designation: String {
        guard isInch else { return code }
        if isWood { return code + " (" + Self.lowered(title.replacingOccurrences(of: " head wood screw", with: "")) + ")" }
        return Self.lowered(title) + ", " + code
    }

    /// `text` with its first word lowercased, but not a name's
    /// ("Phillips") or one with a capital in it.
    static func lowered(_ text: String) -> String {
        let word = text.prefix { $0 != " " }
        let kept = word == "Phillips" || word.dropFirst().contains(where: \.isUppercase)
        return kept ? text : text.prefix(1).lowercased() + text.dropFirst()
    }

    /// A length of it as its standard says one: "20" in millimeters, or an
    /// inch standard's fraction of an inch, "3/4".
    public func lengthText(_ length: Double) -> String {
        isInch ? Inches.length(length) : ScriptNumber.text(length)
    }

    /// What a hole for `size` has at its mouth, if anything.
    public func mouth(_ size: Size) -> Feature.Hole.Mouth? { mouths[size.name] }

    /// The diameter of the hole made for it, where it goes into one of its
    /// own (`Shape.takesOwnHole`): a pin's hole is reamed to the pin; an
    /// insert's or a press nut's is the one its maker says; a shoulder
    /// screw's is its shoulder's; a ring's bore is the size it is for.
    public func holeDiameter(_ size: Size) -> Double? {
        switch shape {
        case .dowelPin, .springPin, .pressStud, .internalRing: size.diameter
        case .heatInsert: size["D"]
        case .pressNut, .pressStandoff: size["C"]
        case .shoulder: size["d1"]
        default: nil
        }
    }

    /// The hole drilled for `size` of a wood screw: right through what it
    /// holds down, the clearance for its shank; blind, in what it is
    /// screwed into, its pilot. Nil for what is not a wood screw.
    public func woodHole(_ size: Size, through: Bool) -> Double? {
        guard isWood else { return nil }
        return through ? size["shank"] : size["pilot"]
    }

    /// The lengths a screw, pin, rod or standoff of `size` is sold in,
    /// from the preferred lengths: none for a nut or a washer, nor for a
    /// rod, which is cut to any.
    public func lengths(of size: Size) -> [Double] {
        guard shape.hasLength else { return [] }
        if let sold = size.sold { return sold }
        guard let range = size.lengths else { return [] }
        let preferred = isInch ? FastenerStandard.inchLengths : FastenerStandard.preferredLengths
        return preferred.filter { range.contains($0) || abs($0 - range.lowerBound) < 1e-6 || abs($0 - range.upperBound) < 1e-6 }
    }

    /// The lengths inch screws are usually sold in, as ASME B18.3 lists
    /// them for socket screws: from 1/16 by 32nds and 16ths to 1/2, eighths
    /// to 1, quarters to 3 1/2, halves to 6, then whole inches to 8; in
    /// millimeters.
    public static let inchLengths: [Double] = (
        [1, 1.5, 2, 2.5, 3, 3.5, 4, 5, 6, 7, 8, 10, 12, 14, 16, 20, 24, 28, 32, 36, 40, 44, 48, 52, 56, 64, 72, 80, 88, 96, 112, 128]
            .map { $0 / 16 }
    ).map { $0 * 25.4 }

    /// The preferred nominal lengths of metric screws (ISO 888), up to
    /// 200 mm.
    public static let preferredLengths: [Double] = [
        2, 2.5, 3, 4, 5, 6, 8, 10, 12, 14, 16, 20, 25, 30, 35, 40, 45, 50, 55, 60, 65, 70, 75, 80, 90, 100, 110, 120,
        130, 140, 150, 160, 180, 200,
    ]
}

/// Every standard there is a table for.
public enum FastenerCatalog {
    public static let standards: [FastenerStandard] = [
        // Screws
        iso4762, din912, iso14579, din7984, din6912, iso1207, iso14580, iso1580, iso7045, iso14583,
        iso7380, iso7380_2, iso10642, iso2009, iso7046, iso14581, iso14582, iso2010, iso7047, iso14584,
        iso4017, iso4014, din933, iso4162, iso15071, en1662, iso7379,
        // Set screws, rod and pins
        iso4026, iso4027, iso4028, iso4029, threadedRod, iso8734, iso2338, iso8752, iso13337,
        // Nuts and washers
        iso4032, din934, iso4033, iso4035, iso7040, din985, iso10511, iso4161, en1661,
        iso7089, iso7090, iso7092, iso7093, din127,
        // Inserts and rings
        iutHeatInsert, pemPressNut, pemStandoff, pemStud, pcbStandoff, din471, din472, din6799,
        // Inch screws (FastenerInchTables.swift)
        asmeB18_3_1A, asmeB18_3_1G, asmeB18_6_3_10A, asmeB18_6_3_10B, asmeB18_6_3_9B, asmeB18_6_3_9A,
        asmeB18_3_3A, asmeB18_3_3B, asmeB18_3_2, asmeB18_6_3_1B, asmeB18_6_3_1A, asmeB18_6_3_4B, asmeB18_6_3_4A,
        asmeB18_2_1_6, asmeB18_2_1_8, asmeB18_3_4,
        // Inch set screws and rod
        asmeB18_3_5A, asmeB18_3_5B, asmeB18_3_5C, asmeB18_3_5D, threadedRodInch,
        // Inch nuts and washers
        asmeB18_2_2_1A, asmeB18_2_2_4A, asmeB18_2_2_4B, asmeB18_2_2_12,
        asmeB18_21_1_12A, asmeB18_21_1_12B, asmeB18_21_1_12C, asmeB18_21_1,
        // Wood screws (FastenerWoodTables.swift)
        din7997, din97, din96, din571, asmeB18_6_1_3, asmeB18_6_1_2, asmeB18_6_1_5, asmeB18_6_1_4,
    ]

    /// Every standard of `kind`.
    public static func standards(_ kind: FastenerStandard.Kind) -> [FastenerStandard] {
        standards.filter { $0.shape.kind == kind }
    }

    /// The clearance hole for each size, medium series (ISO 273), as
    /// FreeCAD's Hole has it.
    public static let clearance: [String: Double] = [
        "M1.6": 1.8, "M2": 2.4, "M2.5": 2.9, "M3": 3.4, "M4": 4.5, "M5": 5.5, "M6": 6.6, "M8": 9, "M10": 11,
        "M12": 13.5, "M16": 17.5, "M20": 22, "M24": 26,
    ]

    /// The counterbore a socket head cap screw sits in: FreeCAD's
    /// PartDesign Hole table for ISO 4762 (Resources/Hole/iso4762.json).
    static let capCounterbores: [String: Feature.Hole.Mouth] = [
        "M1.6": .counterbore(diameter: 3.5, depth: 1.7),
        "M2": .counterbore(diameter: 4.3, depth: 2.1), "M2.5": .counterbore(diameter: 5, depth: 3),
        "M3": .counterbore(diameter: 6, depth: 3.4), "M4": .counterbore(diameter: 8, depth: 4.4),
        "M5": .counterbore(diameter: 10, depth: 5.4), "M6": .counterbore(diameter: 11, depth: 6.4),
        "M8": .counterbore(diameter: 15, depth: 8.6), "M10": .counterbore(diameter: 18, depth: 10.6),
        "M12": .counterbore(diameter: 20, depth: 12.6), "M16": .counterbore(diameter: 26, depth: 16.6),
        "M20": .counterbore(diameter: 33, depth: 20.6), "M24": .counterbore(diameter: 40, depth: 24.8),
    ]

    /// The counterbore a low head cap screw sits in: FreeCAD's PartDesign
    /// Hole table for DIN 7984 (Resources/Hole/din7984.json).
    static let lowCounterbores: [String: Feature.Hole.Mouth] = [
        "M2": .counterbore(diameter: 4.3, depth: 1.6), "M2.5": .counterbore(diameter: 5, depth: 2),
        "M3": .counterbore(diameter: 6, depth: 2.4), "M4": .counterbore(diameter: 8, depth: 3.2),
        "M5": .counterbore(diameter: 10, depth: 4), "M6": .counterbore(diameter: 11, depth: 4.7),
        "M8": .counterbore(diameter: 15, depth: 6), "M10": .counterbore(diameter: 18, depth: 7),
        "M12": .counterbore(diameter: 20, depth: 8), "M16": .counterbore(diameter: 26, depth: 10.5),
        "M20": .counterbore(diameter: 33, depth: 12.5), "M24": .counterbore(diameter: 40, depth: 14.5),
    ]

    /// The countersinks for slotted flat heads, 90°: FreeCAD's PartDesign
    /// Hole table for ISO 2009 (Resources/Hole/iso2009.json). Torx flat
    /// heads (ISO 14581) have the same heads.
    static let iso2009Countersinks: [String: Double] = [
        "M2": 4.3, "M2.5": 5.3, "M3": 6.3, "M4": 9.5, "M5": 10.5, "M6": 12.7, "M8": 17.7, "M10": 20.2, "M12": 24.7,
    ]

    /// The countersinks for Phillips flat heads, 90°: FreeCAD's PartDesign
    /// Hole table for ISO 7046 (Resources/Hole/iso7046.json).
    static let iso7046Countersinks: [String: Double] = [
        "M1.6": 3.6, "M2": 4.4, "M2.5": 5.5, "M3": 6.3, "M4": 9.4, "M5": 10.4, "M6": 12.6, "M8": 17.3, "M10": 20,
    ]

    static func countersinks(_ diameters: [String: Double]) -> [String: Feature.Hole.Mouth] {
        diameters.mapValues { .countersink(diameter: $0, angle: 90) }
    }

    /// An inch `standard` with the counterbore each of its sizes sits in:
    /// a socket head cap screw's of its thread (`HoleRecipe.counterbore`)
    /// where its head goes into that with room round it, and otherwise a
    /// sixteenth wider than its head, rounded up to a 64th; as deep as its
    /// head and a 64th more.
    static func inchCounterbored(_ standard: FastenerStandard) -> FastenerStandard {
        var made = standard
        for size in standard.sizes {
            var across = ((size.width / 25.4 + 1.0 / 16) * 64).rounded(.up) / 64 * 25.4
            if let screw = ThreadSize.named(size.name) {
                // The socket head cap screws' own table is the one the
                // others' counterbores are looked up in.
                let cap = standard.id == "ASMEB18.3.1A"
                    ? HoleRecipe.inchCounterbore(for: screw, head: size.width) : HoleRecipe.counterbore(for: screw).diameter
                if cap >= size.width + 0.25 { across = cap }
            }
            made.mouths[size.name] = .counterbore(diameter: across, depth: size.height + 25.4 / 64)
        }
        return made
    }

    /// An inch `standard` with the 82° countersink each of its sizes sits
    /// in, as wide as its head's theoretical diameter rounded up to a
    /// thousandth of an inch.
    static func inchCountersunk(_ standard: FastenerStandard) -> FastenerStandard {
        var made = standard
        for size in standard.sizes {
            let across = ((size.width / 25.4 * 1000) - 1e-6).rounded(.up) / 1000 * 25.4
            made.mouths[size.name] = .countersink(diameter: across, angle: 82)
        }
        return made
    }

    /// `standard` with a counterbore for each of its sizes, by DIN 974-1:
    /// as wide as a socket head cap screw's of the size where its head goes
    /// into that with room round it, and otherwise a millimeter wider than
    /// its head; as deep as its head and 0.4 mm more.
    static func counterbored(_ standard: FastenerStandard) -> FastenerStandard {
        var made = standard
        for size in standard.sizes {
            let across: Double
            if case let .counterbore(cap, _)? = capCounterbores[size.name], cap >= size.width + 0.5 {
                across = cap
            } else {
                across = (size.width + 1).rounded(.up)
            }
            made.mouths[size.name] = .counterbore(diameter: across, depth: size.height + 0.4)
        }
        return made
    }

    /// How deep a blind hole made for `size` of `standard` usually is:
    /// twice a pin's diameter, which is how far it goes into each part;
    /// an insert's length and a millimeter for what it melts. Nil for a hole
    /// that goes through: a press nut's, standoff's or stud's in a sheet, a
    /// shoulder's, a ring's bore.
    public static func usualHoleDepth(_ standard: FastenerStandard, _ size: FastenerStandard.Size) -> Double? {
        switch standard.shape {
        case .dowelPin, .springPin: max(1, (2 * size.diameter * 10).rounded(.up) / 10)
        case .heatInsert: ((size.height + 1) * 10).rounded(.up) / 10
        default: nil
        }
    }

    /// `standard` with a countersink for each of its sizes that has none
    /// in FreeCAD's Hole tables: 90°, as wide as its head's theoretical
    /// diameter rounded up to a tenth.
    static func countersunk(_ standard: FastenerStandard) -> FastenerStandard {
        var made = standard
        for size in standard.sizes where made.mouths[size.name] == nil {
            made.mouths[size.name] = .countersink(diameter: (size.width * 10).rounded(.up) / 10, angle: 90)
        }
        return made
    }

    public static func standard(_ id: String) -> FastenerStandard? {
        let wanted = id.replacingOccurrences(of: " ", with: "").uppercased()
        return standards.first { $0.id.uppercased() == wanted || $0.id.uppercased() == wanted + "-1" }
    }

    /// The size of `standard` that fits a round edge of `diameter`: the
    /// largest whose thread is no wider than it, which is the screw a
    /// clearance hole is drilled for; for a countersunk screw, whose seat is
    /// the rim of the countersink, the largest whose head is no wider; for
    /// what goes into a hole of its own, the largest whose hole is no wider.
    /// Nil when the edge is smaller than every size.
    public static func size(of standard: FastenerStandard, fitting diameter: Double) -> FastenerStandard.Size? {
        let across: (FastenerStandard.Size) -> Double
        if standard.shape.isCountersunk {
            across = { $0.width }
        } else if standard.shape.takesOwnHole {
            across = { standard.holeDiameter($0) ?? $0.diameter }
        } else {
            across = { $0.diameter }
        }
        return standard.sizes.last { across($0) <= diameter + 1e-6 }
    }

    typealias Size = FastenerStandard.Size

    /// A row of a table: the size's name, its diameter and pitch, then the
    /// shape's numbers in the order of `Size`.
    static func row(
        _ name: String, _ d: Double, _ p: Double, width: Double = 0, height: Double = 0, drive: Double = 0,
        depth: Double = 0, bore: Double = 0, b: Double? = nil, lengths: ClosedRange<Double>? = nil, head: Double? = nil,
        recess: String? = nil, sold: [Double]? = nil, n numbers: [String: Double] = [:], other: String? = nil
    ) -> Size {
        Size(
            name: name, diameter: d, pitch: p, width: width, height: height, drive: drive, driveDepth: depth,
            bore: bore, threadLength: b, lengths: lengths, head: head, recess: recess, sold: sold, numbers: numbers,
            other: other
        )
    }

    /// ISO 4762:2004, hexagon socket head cap screws.
    static let iso4762 = FastenerStandard(
        id: "ISO4762", code: "ISO 4762", title: "Socket head cap screw", shape: .cylinderHead, drive: .hexSocket,
        sizes: [
            row("M1.6", 1.6, 0.35, width: 3, height: 1.6, drive: 1.56, depth: 0.7, b: 15, lengths: 2.5...16),
            row("M2", 2, 0.4, width: 3.8, height: 2, drive: 1.56, depth: 1.0, b: 16, lengths: 3...20),
            row("M2.5", 2.5, 0.45, width: 4.5, height: 2.5, drive: 2.06, depth: 1.1, b: 17, lengths: 4...25),
            row("M3", 3, 0.5, width: 5.5, height: 3, drive: 2.56, depth: 1.3, b: 18, lengths: 5...30),
            row("M4", 4, 0.7, width: 7, height: 4, drive: 3.06, depth: 2.0, b: 20, lengths: 6...40),
            row("M5", 5, 0.8, width: 8.5, height: 5, drive: 4.06, depth: 2.5, b: 22, lengths: 8...50),
            row("M6", 6, 1.0, width: 10, height: 6, drive: 5.06, depth: 3.0, b: 24, lengths: 8...60),
            row("M8", 8, 1.25, width: 13, height: 8, drive: 6.06, depth: 4.0, b: 28, lengths: 10...80),
            row("M10", 10, 1.5, width: 16, height: 10, drive: 8.07, depth: 5.0, b: 32, lengths: 16...100),
            row("M12", 12, 1.75, width: 18, height: 12, drive: 10.07, depth: 6.0, b: 36, lengths: 20...120),
            row("M16", 16, 2, width: 24, height: 16, drive: 14.08, depth: 8, b: 44, lengths: 25...160),
            row("M20", 20, 2.5, width: 30, height: 20, drive: 17.1, depth: 10, b: 52, lengths: 30...200),
            row("M24", 24, 3, width: 36, height: 24, drive: 19.15, depth: 12, b: 60, lengths: 40...200),
        ],
        source: "ISO 4762:2004 Table 1, as FsData/iso4762def.csv has it: dk_max, k, s_mean (socket), t, b; lengths from its ISO4762range, but for M20's, which the standard has from 30 to 200 and the table from 16 to 100.",
        mouths: capCounterbores
    )

    /// DIN 912, withdrawn for ISO 4762, whose dimensions it shares.
    static let din912 = FastenerStandard(
        id: "DIN912", code: "DIN 912", title: "Socket head cap screw", shape: .cylinderHead, drive: .hexSocket,
        sizes: iso4762.sizes,
        source: "DIN 912 was replaced by ISO 4762 and has its dimensions: the ISO 4762 table.", mouths: capCounterbores
    )

    /// ISO 4017:2014, hexagon head screws threaded to the head.
    static let iso4017 = FastenerStandard(
        id: "ISO4017", code: "ISO 4017", title: "Hex head screw, fully threaded", shape: .hexHead,
        sizes: [
            row("M1.6", 1.6, 0.35, width: 3.2, height: 1.1, lengths: 2...16),
            row("M2", 2, 0.4, width: 4, height: 1.4, lengths: 4...20),
            row("M2.5", 2.5, 0.45, width: 5, height: 1.7, lengths: 5...25),
            row("M3", 3, 0.5, width: 5.5, height: 2, lengths: 6...30),
            row("M4", 4, 0.7, width: 7, height: 2.8, lengths: 8...40),
            row("M5", 5, 0.8, width: 8, height: 3.5, lengths: 10...50),
            row("M6", 6, 1.0, width: 10, height: 4, lengths: 12...60),
            row("M8", 8, 1.25, width: 13, height: 5.3, lengths: 16...80),
            row("M10", 10, 1.5, width: 16, height: 6.4, lengths: 20...100),
            row("M12", 12, 1.75, width: 18, height: 7.5, lengths: 25...120),
            row("M16", 16, 2, width: 24, height: 10, lengths: 30...150),
            row("M20", 20, 2.5, width: 30, height: 12.5, lengths: 40...160),
            row("M24", 24, 3, width: 36, height: 15, lengths: 50...180),
        ],
        source: "ISO 4017:2014 Table 1, as FsData/iso4017head.csv has it: s, k. Length ranges are the usual commercial ones to M12, and its ISO4017range beyond."
    )

    /// ISO 4014:2011, hexagon head bolts, threaded b from the tip (the b
    /// for lengths to 125 mm, 2d + 6).
    static let iso4014 = FastenerStandard(
        id: "ISO4014", code: "ISO 4014", title: "Hex head bolt, part threaded", shape: .hexHead,
        sizes: [
            row("M1.6", 1.6, 0.35, width: 3.2, height: 1.1, b: 9, lengths: 12...16),
            row("M2", 2, 0.4, width: 4, height: 1.4, b: 10, lengths: 16...20),
            row("M2.5", 2.5, 0.45, width: 5, height: 1.7, b: 11, lengths: 16...25),
            row("M3", 3, 0.5, width: 5.5, height: 2, b: 12, lengths: 20...30),
            row("M4", 4, 0.7, width: 7, height: 2.8, b: 14, lengths: 25...50),
            row("M5", 5, 0.8, width: 8, height: 3.5, b: 16, lengths: 25...50),
            row("M6", 6, 1.0, width: 10, height: 4, b: 18, lengths: 30...120),
            row("M8", 8, 1.25, width: 13, height: 5.3, b: 22, lengths: 30...120),
            row("M10", 10, 1.5, width: 16, height: 6.4, b: 26, lengths: 35...120),
            row("M12", 12, 1.75, width: 18, height: 7.5, b: 30, lengths: 50...120),
            row("M16", 16, 2, width: 24, height: 10, b: 38, lengths: 55...200),
            row("M20", 20, 2.5, width: 30, height: 12.5, b: 46, lengths: 60...200),
            row("M24", 24, 3, width: 36, height: 15, b: 54, lengths: 80...200),
        ],
        source: "ISO 4014:2011 Table 1, as FsData/iso4014head.csv has it: s, k, b1 (l ≤ 125); lengths from its ISO4014range, to 120 up to M12 and to 200 beyond."
    )

    /// DIN 933, hexagon head screws threaded to the head: ISO 4017 but for
    /// the across-flats of M10 and M12.
    static let din933 = FastenerStandard(
        id: "DIN933", code: "DIN 933", title: "Hex head screw, fully threaded", shape: .hexHead,
        sizes: [
            row("M1.6", 1.6, 0.35, width: 3.2, height: 1.1, lengths: 2...16),
            row("M2", 2, 0.4, width: 4, height: 1.4, lengths: 4...20),
            row("M2.5", 2.5, 0.45, width: 5, height: 1.7, lengths: 5...25),
            row("M3", 3, 0.5, width: 5.5, height: 2, lengths: 5...30),
            row("M4", 4, 0.7, width: 7, height: 2.8, lengths: 6...40),
            row("M5", 5, 0.8, width: 8, height: 3.5, lengths: 8...50),
            row("M6", 6, 1.0, width: 10, height: 4, lengths: 12...60),
            row("M8", 8, 1.25, width: 13, height: 5.3, lengths: 16...80),
            row("M10", 10, 1.5, width: 17, height: 6.4, lengths: 20...100),
            row("M12", 12, 1.75, width: 19, height: 7.5, lengths: 25...120),
            row("M16", 16, 2, width: 24, height: 10, lengths: 30...150),
            row("M20", 20, 2.5, width: 30, height: 12.5, lengths: 40...160),
            row("M24", 24, 3, width: 36, height: 15, lengths: 50...180),
        ],
        source: "DIN 933, as FsData/din933def.csv has it: s, k; lengths from its DIN933range."
    )

    /// ISO 7380-1:2011, hexagon socket button head screws. The standard
    /// starts at M3.
    static let iso7380 = FastenerStandard(
        id: "ISO7380-1", code: "ISO 7380-1", title: "Button head screw", shape: .buttonHead, drive: .hexSocket,
        sizes: [
            row("M3", 3, 0.5, width: 5.7, height: 1.65, drive: 2.03, depth: 1.04, b: 18, lengths: 6...12),
            row("M4", 4, 0.7, width: 7.6, height: 2.2, drive: 2.54, depth: 1.3, b: 20, lengths: 6...20),
            row("M5", 5, 0.8, width: 9.5, height: 2.75, drive: 3.05, depth: 1.56, b: 22, lengths: 8...30),
            row("M6", 6, 1.0, width: 10.5, height: 3.3, drive: 4.05, depth: 2.08, b: 24, lengths: 10...30),
            row("M8", 8, 1.25, width: 14, height: 4.4, drive: 5.05, depth: 2.6, b: 28, lengths: 10...40),
            row("M10", 10, 1.5, width: 17.5, height: 5.5, drive: 6.05, depth: 3.12, b: 32, lengths: 16...40),
            row("M12", 12, 1.75, width: 21, height: 6.6, drive: 8.06, depth: 4.16, b: 36, lengths: 20...50),
            row("M16", 16, 2, width: 28, height: 8.8, drive: 10.06, depth: 5.2, b: 44, lengths: 25...90),
        ],
        source: "ISO 7380-1:2011 Table 1, as FsData/iso7380def.csv has it: dk, k, s_mean, t_min. Length ranges are the usual commercial ones to M12, and its ISO7380-1range at M16."
    )

    /// ISO 10642:2004, hexagon socket countersunk head screws, which start
    /// at M3. Their length is overall, head included, and the head is the
    /// theoretical 90° cone.
    static let iso10642 = FastenerStandard(
        id: "ISO10642", code: "ISO 10642", title: "Countersunk socket screw", shape: .countersunk, drive: .hexSocket,
        sizes: [
            row("M3", 3, 0.5, width: 6.72, height: 1.86, drive: 2.06, depth: 1.1, b: 18, lengths: 8...30, head: 6),
            row("M4", 4, 0.7, width: 8.96, height: 2.48, drive: 2.56, depth: 1.5, b: 20, lengths: 8...40, head: 8),
            row("M5", 5, 0.8, width: 11.2, height: 3.1, drive: 3.06, depth: 1.9, b: 22, lengths: 8...50, head: 10),
            row("M6", 6, 1.0, width: 13.44, height: 3.72, drive: 4.06, depth: 2.2, b: 24, lengths: 8...60, head: 12),
            row("M8", 8, 1.25, width: 17.92, height: 4.96, drive: 5.06, depth: 3.0, b: 28, lengths: 10...80, head: 16),
            row("M10", 10, 1.5, width: 22.4, height: 6.2, drive: 6.06, depth: 3.6, b: 32, lengths: 12...100, head: 20.5),
            row("M12", 12, 1.75, width: 26.88, height: 7.44, drive: 8.07, depth: 4.3, b: 36, lengths: 20...100, head: 25),
            row("M16", 16, 2, width: 33.6, height: 8.8, drive: 10.07, depth: 4.8, b: 44, lengths: 30...100, head: 31),
            row("M20", 20, 2.5, width: 40.32, height: 10.16, drive: 12.1, depth: 5.6, b: 52, lengths: 35...100, head: 38),
        ],
        source: "ISO 10642:2004 Table 1, as FsData/iso10642def.csv has it: dk_theo, csh_diam (the head's real diameter), csh_height (k), s_mean, t. Length ranges are the usual commercial ones to M12, and its ISO10642range beyond.",
        // FreeCAD's PartDesign Hole table for ISO 10642
        // (Resources/Hole/iso10642.json), 90°.
        mouths: [
            "M3": .countersink(diameter: 6.7, angle: 90), "M4": .countersink(diameter: 9, angle: 90),
            "M5": .countersink(diameter: 11.2, angle: 90), "M6": .countersink(diameter: 13.4, angle: 90),
            "M8": .countersink(diameter: 17.9, angle: 90), "M10": .countersink(diameter: 22.4, angle: 90),
            "M12": .countersink(diameter: 26.9, angle: 90), "M16": .countersink(diameter: 33.6, angle: 90),
            "M20": .countersink(diameter: 40.3, angle: 90),
        ]
    )

    /// ISO 4032:2012, hexagon regular nuts (style 1).
    static let iso4032 = FastenerStandard(
        id: "ISO4032", code: "ISO 4032", title: "Hex nut", shape: .hexNut,
        sizes: [
            row("M1.6", 1.6, 0.35, width: 3.2, height: 1.3),
            row("M2", 2, 0.4, width: 4, height: 1.6),
            row("M2.5", 2.5, 0.45, width: 5, height: 2),
            row("M3", 3, 0.5, width: 5.5, height: 2.4),
            row("M4", 4, 0.7, width: 7, height: 3.2),
            row("M5", 5, 0.8, width: 8, height: 4.7),
            row("M6", 6, 1.0, width: 10, height: 5.2),
            row("M8", 8, 1.25, width: 13, height: 6.8),
            row("M10", 10, 1.5, width: 16, height: 8.4),
            row("M12", 12, 1.75, width: 18, height: 10.8),
            row("M16", 16, 2, width: 24, height: 14.8),
            row("M20", 20, 2.5, width: 30, height: 18),
            row("M24", 24, 3, width: 36, height: 21.5),
        ],
        source: "ISO 4032:2012 Table 1, as FsData/iso4032def.csv has it: s_nom, m (max)."
    )

    /// DIN 934, hexagon nuts, withdrawn for ISO 4032 and ISO 8673: lower
    /// than ISO 4032's, and wider across flats at M10 and M12.
    static let din934 = FastenerStandard(
        id: "DIN934", code: "DIN 934", title: "Hex nut", shape: .hexNut,
        sizes: [
            row("M1.6", 1.6, 0.35, width: 3.2, height: 1.3),
            row("M2", 2, 0.4, width: 4, height: 1.6),
            row("M2.5", 2.5, 0.45, width: 5, height: 2),
            row("M3", 3, 0.5, width: 5.5, height: 2.4),
            row("M4", 4, 0.7, width: 7, height: 3.2),
            row("M5", 5, 0.8, width: 8, height: 4),
            row("M6", 6, 1.0, width: 10, height: 5),
            row("M8", 8, 1.25, width: 13, height: 6.5),
            row("M10", 10, 1.5, width: 17, height: 8),
            row("M12", 12, 1.75, width: 19, height: 10),
            row("M16", 16, 2, width: 24, height: 13),
            row("M20", 20, 2.5, width: 30, height: 16),
            row("M24", 24, 3, width: 36, height: 19),
        ],
        source: "DIN 934, as FsData/DIN934.csv has it: s_nom, m."
    )

    /// ISO 7089:2000, plain washers, normal series, 200 HV.
    static let iso7089 = FastenerStandard(
        id: "ISO7089", code: "ISO 7089", title: "Plain washer", shape: .washer,
        sizes: [
            row("M1.6", 1.6, 0.35, width: 4, height: 0.3, bore: 1.7),
            row("M2", 2, 0.4, width: 5, height: 0.3, bore: 2.2),
            row("M2.5", 2.5, 0.45, width: 6, height: 0.5, bore: 2.7),
            row("M3", 3, 0.5, width: 7, height: 0.5, bore: 3.2),
            row("M4", 4, 0.7, width: 9, height: 0.8, bore: 4.3),
            row("M5", 5, 0.8, width: 10, height: 1, bore: 5.3),
            row("M6", 6, 1.0, width: 12, height: 1.6, bore: 6.4),
            row("M8", 8, 1.25, width: 16, height: 1.6, bore: 8.4),
            row("M10", 10, 1.5, width: 20, height: 2, bore: 10.5),
            row("M12", 12, 1.75, width: 24, height: 2.5, bore: 13),
            row("M16", 16, 2, width: 30, height: 3, bore: 17),
            row("M20", 20, 2.5, width: 37, height: 3, bore: 21),
            row("M24", 24, 3, width: 44, height: 4, bore: 25),
        ],
        source: "ISO 7089:2000 Table 1, as FsData/iso7089def.csv has it: d1_min, d2_max, h (nominal)."
    )

    /// DIN 127 B, split spring lock washers with square ends, flattened as
    /// they are when screwed down: their thickness is the section's s.
    /// Withdrawn in 1987 and still how they are sold.
    static let din127 = FastenerStandard(
        id: "DIN127", code: "DIN 127 B", title: "Spring lock washer", shape: .lockWasher,
        sizes: [
            row("M2", 2, 0.4, width: 4.4, height: 0.5, bore: 2.1),
            row("M2.5", 2.5, 0.45, width: 5.1, height: 0.6, bore: 2.6),
            row("M3", 3, 0.5, width: 6.2, height: 0.8, bore: 3.1),
            row("M4", 4, 0.7, width: 7.6, height: 0.9, bore: 4.1),
            row("M5", 5, 0.8, width: 9.2, height: 1.2, bore: 5.1),
            row("M6", 6, 1.0, width: 11.8, height: 1.6, bore: 6.1),
            row("M8", 8, 1.25, width: 14.8, height: 2, bore: 8.1),
            row("M10", 10, 1.5, width: 18.1, height: 2.2, bore: 10.2),
            row("M12", 12, 1.75, width: 21.1, height: 2.5, bore: 12.2),
        ],
        source: "DIN 127:1987 Table 1, type B, as fasten.it/en/norms/norm/din_127 has it: d1 min, d2 max, s nom. The Fasteners workbench has no table for it."
    )
}

extension Feature {
    /// A standard screw, nut or washer: FreeCAD's Fasteners workbench's
    /// FSScrewObject. It is a solid of its own, where `placement` puts it,
    /// or where its seat is on another solid.
    public struct Fastener: Codable, Hashable, Sendable {
        /// What a fastener is named where nobody names it, and what one
        /// written with no name is called: under these, with a number or
        /// without, it is shown as what it is (`Feature.label`).
        public static let featureName = "Screw"
        static let featureNames: Set<String> = [featureName, "Screws", "fastener"]

        /// Its standard, by FreeCAD's name for it: "ISO4762".
        public var standard: String
        /// "M6".
        public var size: String
        /// A screw's nominal length: under the head to the tip, or for a
        /// countersunk screw, overall. A nut or a washer has none, and
        /// keeps this only to be given back if it is made a screw again.
        public var length: Double
        /// Its seat: the origin where it bears, +Z out of the hole. See
        /// Fasteners.swift. Seated on an edge, where it was when the
        /// history was last built here, and what tells the edge it is on
        /// from others of the same name: the nearest to it.
        public var placement = Placement.identity
        /// The round edge of another solid it sits on, which it follows:
        /// FreeCAD's BaseObject.
        public var seat: Seat?
        /// The thread cut as a helix rather than shown only by its numbers:
        /// FreeCAD's Thread. Slower to build.
        public var isThreadModeled = false
        /// A left-hand thread, where it is modeled.
        public var isLeftHanded = false
        /// In every hole a Hole feature drilled, with what goes with it
        /// there: sized by the holes, and standing in them, so that its
        /// own size, placement and seat are not used (HoleFasteners.swift).
        public var holes: InHoles?

        /// A round edge of a solid, and how the fastener stands on it.
        public struct Seat: Codable, Hashable, Sendable {
            /// The name of the feature whose solid the edge is on, as that
            /// solid is by the time the fastener comes in the history: the
            /// solid stays in the model.
            public var solid: String
            public var edge: EdgeReference
            /// How far out of the hole from the edge's plane it stands:
            /// FreeCAD's Offset.
            public var offset = 0.0
            /// Turned round, to go in from the other side: FreeCAD's Invert.
            public var isFlipped = false
            /// Degrees it is turned about its axis: FreeCAD's OffsetAngle.
            public var angle = 0.0

            public init(solid: String, edge: EdgeReference) {
                self.solid = solid
                self.edge = edge
            }

            /// Where a fastener on `circle` stands.
            public func placement(on circle: EdgeCircle) -> Placement {
                var rotation = circle.seat.rotation
                if isFlipped { rotation = rotation * simd_quatd(angle: .pi, axis: SIMD3(1, 0, 0)) }
                if angle != 0 { rotation = rotation * simd_quatd(angle: angle * .pi / 180, axis: SIMD3(0, 0, 1)) }
                return Placement(position: circle.center + rotation.act(SIMD3(0, 0, offset)), rotation: rotation)
            }

            /// Where a fastener on this edge of `solid` stands: on the round
            /// edge it names nearest `near`.
            func placement(on solid: KernelSolid, near: SIMD3<Double>) throws -> Placement {
                let (mesh, topology) = try Kernel.mesh(solid)
                let circles = topology.resolve(edge).numbers.compactMap(mesh.circle(ofEdge:))
                guard let nearest = circles.min(by: { simd_length($0.center - near) < simd_length($1.center - near) }) else {
                    throw KernelError(
                        topology.resolve(edge).isLost
                            ? "The edge it sits on, \(edge.title), is gone."
                            : "The edge it sits on, \(edge.title), is not round."
                    )
                }
                return placement(on: nearest)
            }
        }

        public init(standard: String = "ISO4762", size: String = "M6", length: Double = 20, placement: Placement = .identity) {
            self.standard = standard
            self.size = size
            self.length = length
            self.placement = placement
        }

        /// Its standard and size from the catalog, or why not.
        public func resolved() throws -> (FastenerStandard, FastenerStandard.Size) {
            guard let found = FastenerCatalog.standard(standard) else {
                throw KernelError("There is no table for the standard \(standard).")
            }
            guard let row = found.size(size) else {
                throw KernelError("\(found.code) has no size \(size).")
            }
            return (found, row)
        }

        /// Fitted to a round edge: standing on it as its seat says, or
        /// facing out of its hole, and made the size of its standard that
        /// fits it, where one does; a screw's length kept if that size is
        /// made in it, or else the nearest it is made in.
        public mutating func fit(to circle: EdgeCircle) {
            placement = seat?.placement(on: circle) ?? circle.seat
            guard let (found, _) = try? resolved(),
                  let fitting = FastenerCatalog.size(of: found, fitting: circle.radius * 2) else { return }
            choose(size: fitting.name)
        }

        /// Made `size` of its standard, its length kept if a screw of that
        /// size is made in it, or else the nearest it is made in.
        public mutating func choose(size name: String) {
            size = name
            guard let (found, row) = try? resolved() else { return }
            let lengths = found.lengths(of: row)
            if let range = row.lengths, !range.contains(length),
               let nearest = lengths.min(by: { abs($0 - length) < abs($1 - length) }) {
                length = nearest
            }
        }

        /// Made to `standard`: the same size, if it has it, or else the
        /// nearest diameter it has.
        public mutating func choose(standard id: String) {
            guard let next = FastenerCatalog.standard(id) else { return }
            let diameter = (try? resolved())?.1.diameter ?? 6
            standard = next.id
            let row = next.size(size) ?? next.sizes.min { abs($0.diameter - diameter) < abs($1.diameter - diameter) }
            if let row { choose(size: row.name) }
        }

        /// What it is drawn with: a screwdriver for a screw, a hexagon for
        /// a nut, rings for a washer, a capsule for a pin, a cylinder for an
        /// insert, a broken ring for a retaining ring.
        public var symbol: Symbol {
            switch (try? resolved())?.0.shape.kind {
            case .nut: "hexagon"
            case .washer: "circle.circle"
            case .pin: "capsule.portrait"
            case .insert: "cylinder"
            case .ring: "circle.dashed"
            default: "screwdriver"
            }
        }

        /// What a list of features calls it: "M6×20 ISO 4762", "6×20 ISO
        /// 8734", "M6 ISO 4032", "1/4-20×3/4 socket head cap screw, ASME
        /// B18.3", "1/4 narrow plain washer, ASME B18.21.1", "#8×1 ASME
        /// B18.6.1 (Phillips flat)".
        public var title: String {
            guard let (found, _) = try? resolved() else { return "\(size) \(standard)" }
            let said = found.designation
            return found.shape.hasLength ? "\(size)×\(found.lengthText(length)) \(said)" : "\(size) \(said)"
        }

        /// What a feature of `count` of it is called where nobody has
        /// called it anything: its title, and how many there are where
        /// there is more than one, "M4×12 ISO 4762 ×4".
        public func label(count: Int) -> String {
            count > 1 ? "\(title) ×\(count)" : title
        }

        /// How far down the shank its thread reaches from the tip, as the
        /// height (below the seat) where it ends: b from the tip where the
        /// screw is longer than that, and otherwise as near the head as a
        /// thread can be cut, two pitches short of it.
        func threadTop(_ standard: FastenerStandard, _ row: FastenerStandard.Size) -> Double {
            let clear = (standard.shape.isCountersunk ? row.height : 0) + 2 * row.pitch
            let unthreaded = standard.threadLength(of: row, length: length).map { length - $0 } ?? 0
            return -Swift.max(unthreaded, clear)
        }

        /// Built: where its seat says on `on`, the solid its seat is on,
        /// or where its placement says.
        func build(name: String, on solid: KernelSolid?) throws -> KernelSolid {
            var at = placement
            if let seat {
                guard let solid else { throw KernelError("There is no solid named \(Feature.shortName(seat.solid)) for it to sit on.") }
                at = try seat.placement(on: solid, near: placement.position - placement.zAxis * seat.offset)
            }
            return try Self.solid(of: try operations(name: name, placement: at))
        }
    }
}

extension Feature.Hole {
    /// Drilled for `fastener`: the clearance hole for a screw's size (ISO
    /// 273, medium), with the counterbore or countersink its standard sits
    /// in, where it has one; tapped for a set screw; and for a pin, an
    /// insert, a shoulder screw's shoulder or a ring in a bore, the hole its
    /// standard says it goes into, which then says what it takes; and for a
    /// wood screw, made to take it: right through, the clearance for its
    /// shank in what it holds down, or blind, its pilot in what it is
    /// screwed into, with the countersink its head sits in. Its depth stays
    /// as it is.
    public mutating func fit(_ fastener: Feature.Fastener) throws {
        let (standard, row) = try fastener.resolved()
        let shape = standard.shape
        if shape.kind == .ring, shape != .internalRing {
            throw KernelError("\(standard.code) goes round a shaft, in a groove: it has no hole.")
        }
        if shape == .setScrew {
            guard let screw = ThreadSize.named(row.name) else { throw KernelError("There is no thread \(row.name).") }
            // Its class, depth and hand are kept while it is the same thread.
            let same = thread.flatMap { $0.size == screw.name ? $0 : nil }
            diameter = screw.tapDrill
            thread = HoleThread(
                size: screw.name, tolerance: same?.tolerance ?? screw.nutClass, depth: same?.depth,
                isLeftHanded: same?.isLeftHanded ?? false, isModeled: same?.isModeled ?? false
            )
            clearance = nil
            takes = nil
            mouth = .plain
            return
        }
        if let across = standard.woodHole(row, through: depth == nil) {
            diameter = across
            takes = Takes(standard: standard.id, size: row.name)
            clearance = nil
            thread = nil
            mouth = standard.mouth(row) ?? .plain
            return
        }
        if shape.takesOwnHole, let across = standard.holeDiameter(row) {
            diameter = across
            takes = Takes(standard: standard.id, size: row.name)
            clearance = nil
            thread = nil
            mouth = standard.mouth(row) ?? .plain
            return
        }
        guard let clearance = FastenerCatalog.clearance[row.name] ?? ThreadSize.named(row.name).map(HoleRecipe.clearance(for:)) else {
            throw KernelError("There is no clearance hole for \(row.name).")
        }
        diameter = clearance
        takes = nil
        // Sized by its screw, where the screw is a thread of the table and
        // this is its clearance there.
        if thread == nil, let screw = ThreadSize.named(row.name), abs(HoleRecipe.clearance(for: screw) - clearance) < 1e-9 {
            self.clearance = Clearance(size: screw.name)
        } else {
            self.clearance = nil
        }
        mouth = standard.mouth(row) ?? .plain
    }
}

// MARK: Placing on a hole

/// A round edge: where its center is, the way its plane faces, and its
/// radius.
public struct EdgeCircle: Equatable, Sendable {
    public var center: SIMD3<Double>
    public var normal: SIMD3<Double>
    public var radius: Double

    /// The seat of a fastener on this edge, as `Fastener.placement`: at its
    /// center, +Z along `normal`. Its X is kept as near the document's X as
    /// the plane allows, so a hexagon lines up the same way on every hole.
    public var seat: Placement {
        let z = simd_normalize(normal)
        let rotation: simd_quatd
        if simd_dot(z, SIMD3(0, 0, -1)) > 1 - 1e-12 {
            rotation = simd_quatd(angle: .pi, axis: SIMD3(1, 0, 0))
        } else {
            rotation = simd_quatd(from: SIMD3(0, 0, 1), to: z)
        }
        return Placement(position: center, rotation: rotation)
    }
}

extension DimensionalMesh {
    /// The circle edge `edge` (FreeCAD's N in "EdgeN") traces, with its
    /// normal pointing out of the hole: away from the side its faces go to.
    /// Nil when it is not round or the mesh does not trace it.
    public func circle(ofEdge edge: Int) -> EdgeCircle? {
        var points = [SIMD3<Double>]()
        for segment in 0..<edgeCount where edgeID(ofSegment: segment) == UInt32(edge) {
            for end in 0..<2 {
                let p = SIMD3<Double>(vertices[Int(edgeIndices[segment * 2 + end])].position)
                if !points.contains(where: { simd_length($0 - p) < 1e-6 }) { points.append(p) }
            }
        }
        guard var found = EdgeCircle.fit(points) else { return nil }
        // Out of the hole: what bounds a hole within the circle's radius,
        // its side or a countersink's cone, is on one side of its plane,
        // and the fastener goes in that way; the other side is the open
        // mouth.
        var side = 0.0
        let tolerance = Swift.max(found.radius * 0.02, 1e-4)
        for vertex in vertices {
            let offset = SIMD3<Double>(vertex.position) - found.center
            let along = simd_dot(offset, found.normal)
            let across = simd_length(offset - along * found.normal)
            if across < found.radius + tolerance, abs(along) > tolerance { side += along > 0 ? 1 : -1 }
        }
        if side > 0 { found.normal = -found.normal }
        return found
    }
}

extension EdgeCircle {
    /// The circle through points that lie on one, or nil when they do not:
    /// fewer than three, all in a line, or not all on the circle through
    /// three of them spread round it.
    public static func fit(_ points: [SIMD3<Double>]) -> EdgeCircle? {
        guard points.count >= 3 else { return nil }
        let a = points[0]
        let b = points[points.count / 3]
        let c = points[2 * points.count / 3]
        let ab = b - a, ac = c - a
        let normal = simd_cross(ab, ac)
        let area = simd_length(normal)
        guard area > 1e-12 else { return nil }
        // The circumcenter of a, b, c.
        let center = a + (simd_length_squared(ac) * simd_cross(normal, ab) + simd_length_squared(ab) * simd_cross(ac, normal))
            / (2 * area * area)
        let radius = simd_length(a - center)
        let n = normal / area
        for p in points {
            guard abs(simd_length(p - center) - radius) < radius * 0.01 + 1e-6,
                  abs(simd_dot(p - center, n)) < radius * 0.01 + 1e-6 else { return nil }
        }
        return EdgeCircle(center: center, normal: n, radius: radius)
    }
}

// MARK: Fitting a hole

extension DocumentContents {
    /// The Hole feature the fastener `id` sits in: the one an edge of its
    /// seat is named after.
    public func hole(under id: UUID) -> Feature? {
        guard case let .fastener(fastener)? = feature(id)?.kind, let seat = fastener.seat else { return nil }
        let sources = [seat.edge.a.source, seat.edge.b.source]
        return features.first { candidate in
            guard sources.contains(candidate.name), case .hole = candidate.kind else { return false }
            return true
        }
    }

    /// The hole the fastener `id` sits in, drilled for it (`Hole.fit`),
    /// and the fastener seated again where its head now bears: on the
    /// floor of a counterbore, or on the rim of a plain or countersunk
    /// hole, which is where the hole meets the face its sketch is on.
    public mutating func fitHole(under id: UUID) throws {
        guard let fastenerIndex = features.firstIndex(where: { $0.id == id }),
              case var .fastener(fastener) = features[fastenerIndex].kind, var seat = fastener.seat,
              let found = hole(under: id), let holeIndex = features.firstIndex(where: { $0.id == found.id }),
              case var .hole(hole) = found.kind
        else { throw KernelError("It does not sit in a hole.") }
        try hole.fit(fastener)
        let name = found.name
        func face(_ segment: Int) -> FaceReference { FaceReference("\(name).e\(segment)") }
        switch hole.mouth {
        case .counterbore, .counterdrill:
            // The floor's inner edge, where it meets the hole's side.
            seat.edge = EdgeReference(a: face(2), b: face(3), exact: true)
        case .plain, .countersink:
            // The rim, on the face the hole's sketch lies on, or else the
            // face of the seat that is not the hole's.
            let surface = feature(hole.sketch)?.attachment?.face
                ?? [seat.edge.a, seat.edge.b].first { $0.source != name }
            guard let surface else { throw KernelError("The face the hole is drilled into is not known.") }
            seat.edge = EdgeReference(a: surface, b: face(1), exact: true)
        }
        fastener.seat = seat
        features[holeIndex].kind = .hole(hole)
        features[fastenerIndex].kind = .fastener(fastener)
    }
}

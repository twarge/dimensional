// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

// A hole as it is asked for at the bench: "an M6 tapped 12 deep", "clearance
// for 1/4-20, counterbored, through". The Hole tool and the inspector say a
// hole this way, and this works out the drill, the counterbore or
// countersink and the thread a Feature.Hole is then given.
//
// Clearance holes are ISO 273's fine, medium and coarse series, and ASME
// B18.2.8's close, normal and loose fits, each the drill it names;
// counterbores are for socket head cap screws (DIN 974-1 for ISO 4762, the
// usual chart for ASME B18.3); countersinks are for flat head screws, 90°
// for ISO 10642 and 82° for ASME B18.3's. A Feature.Hole keeps only what it
// is cut as and the thread, so a recipe is read back from those
// (`init(hole:)`).

/// Which table a hole's size comes from.
public enum HoleStandard: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case isoMetric
    case unifiedCoarse
    case unifiedFine
    /// On no standard: a plain hole whose every size is given by hand.
    case custom

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .isoMetric: "ISO Metric"
        case .unifiedCoarse: "UNC"
        case .unifiedFine: "UNF"
        case .custom: "Custom"
        }
    }

    /// The sizes it offers, smallest first.
    public var sizes: [ThreadSize] {
        switch self {
        case .isoMetric: ThreadSize.all.filter { $0.name.hasPrefix("M") }.sorted { ($0.diameter, -$0.pitch) < ($1.diameter, -$1.pitch) }
        case .unifiedCoarse: ThreadSize.all.filter { $0.name.hasSuffix("UNC") }
        case .unifiedFine: ThreadSize.all.filter { $0.name.hasSuffix("UNF") }
        case .custom: []
        }
    }

    /// Whether its sizes are in inches.
    public var isInch: Bool { self == .unifiedCoarse || self == .unifiedFine }

    /// The standard a thread size is from.
    public static func of(_ size: ThreadSize) -> HoleStandard {
        if size.name.hasSuffix("UNC") { return .unifiedCoarse }
        if size.name.hasSuffix("UNF") { return .unifiedFine }
        return .isoMetric
    }
}

/// What a hole of a standard size is for.
public enum HoleFit: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    /// Drilled at the tap drill and threaded.
    case tapped
    /// Wide enough for the screw to pass.
    case clearance

    public var id: String { rawValue }
    public var title: String { self == .tapped ? "Tapped" : "Clearance" }
}

/// How much room a clearance hole leaves its screw: ISO 273's fine, medium
/// and coarse series, which ASME B18.2.8 calls close, normal and loose.
public enum ClearanceClass: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case fine, medium, coarse

    public var id: String { rawValue }

    /// As the standard of a screw of `inch` or metric calls it.
    public func word(inch: Bool) -> String {
        guard inch else { return rawValue }
        switch self {
        case .fine: return "close"
        case .medium: return "normal"
        case .coarse: return "loose"
        }
    }

    public func title(inch: Bool) -> String { word(inch: inch).capitalized }

    /// By either standard's word for it.
    public static func named(_ word: String) -> ClearanceClass? {
        switch word {
        case "fine", "close": .fine
        case "medium", "normal": .medium
        case "coarse", "loose": .coarse
        default: nil
        }
    }
}

/// What is at a hole's mouth, as the tool offers it.
public enum HoleMouthKind: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case plain, counterbore, countersink
    /// A counterbore whose floor is coned, as a counterdrill leaves it.
    case counterdrill

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .plain: "Plain"
        case .counterbore: "Counterbore"
        case .countersink: "Countersink"
        case .counterdrill: "Counterdrill"
        }
    }

    /// The kind of `mouth`.
    public init(_ mouth: Feature.Hole.Mouth) {
        switch mouth {
        case .plain: self = .plain
        case .counterbore: self = .counterbore
        case .countersink: self = .countersink
        case .counterdrill: self = .counterdrill
        }
    }
}

/// A hole said as a standard, a size and what it is for.
public struct HoleRecipe: Hashable, Sendable {
    public var standard = HoleStandard.isoMetric
    /// The thread size's name ("M6x1", "1/4-20 UNC"); unused for a custom hole.
    public var size = "M6x1"
    public var fit = HoleFit.clearance
    /// Of a clearance hole: how much room it leaves the screw.
    public var clearanceClass = ClearanceClass.medium
    public var mouth = HoleMouthKind.plain
    /// Of a custom hole: its diameter.
    public var drill = 5.0
    /// The diameter where it is not what the standard gives its size, as
    /// the mouth's sizes are below; unused for a custom hole.
    public var ownDiameter: Double?
    /// How deep its side goes; nil for through all.
    public var depth: Double?
    /// A tapped hole says its thread, which a drawing calls out and draws
    /// with thin lines; off, it is only its tap drill.
    public var cosmeticThread = true
    /// The thread said is also cut in the model, its groove screwed into
    /// the bore out to the major diameter (`HoleThread.isModeled`).
    public var modeledThread = false
    /// The mouth's sizes where they are not what the standard gives its
    /// screw: its diameter, its depth (a counterbore's or a counterdrill's)
    /// and its angle (a countersink's or a counterdrill's). Nil for the
    /// standard's; any other change to the recipe goes back to that.
    public var mouthDiameter: Double?
    public var mouthDepth: Double?
    public var mouthAngle: Double?
    /// Drilled out of the face rather than into it.
    public var isReversed = false
    /// Of a hole made for a pin, an insert, a shoulder screw's shoulder or
    /// a ring in a bore rather than for a screw: what it takes, which sizes
    /// it in place of its standard, size and fit.
    public var takes: Feature.Hole.Takes?
    /// Degrees its side leans in from the mouth, as a tapered hole's does.
    public var taper = 0.0
    /// The angle of the point a blind hole ends in, as a drill leaves it;
    /// nil for a flat bottom.
    public var point: Double? = 118

    public init() {}

    public init(
        standard: HoleStandard, size: String = "", fit: HoleFit = .clearance, mouth: HoleMouthKind = .plain,
        drill: Double = 5, depth: Double? = nil, cosmeticThread: Bool = true
    ) {
        self.standard = standard
        self.size = size
        self.fit = fit
        self.mouth = mouth
        self.drill = drill
        self.depth = depth
        self.cosmeticThread = cosmeticThread
    }

    /// The thread size it names, when it names one of its standard and is
    /// not made to take something else.
    public var thread: ThreadSize? {
        guard takes == nil, standard != .custom, let found = ThreadSize.named(size), HoleStandard.of(found) == standard else { return nil }
        return found
    }

    /// Whether its sizes are its own, and none are looked up.
    public var isCustom: Bool { takes == nil && standard == .custom }

    /// The diameter it is drilled at.
    public var diameter: Double { isCustom ? drill : ownDiameter ?? standardDiameter }

    /// The diameter its standard gives its size.
    private var standardDiameter: Double {
        if let takes, let (standard, row) = takes.resolved,
           let across = standard.holeDiameter(row) ?? standard.woodHole(row, through: depth == nil) { return across }
        guard let thread else { return drill }
        return fit == .tapped ? thread.tapDrill : Self.clearance(for: thread, class: clearanceClass) ?? Self.clearance(for: thread)
    }

    /// What a callout would call it: "M6×1 tapped", "Clearance 1/4-20 UNC", "⌀5".
    public var title: String {
        if let takes {
            // A wood screw's: the clearance for its shank right through
            // what it holds down, or blind, its pilot.
            let which = takes.resolved?.0.isWood == true ? (depth == nil ? " clearance" : " pilot") : ""
            return "⌀" + ScriptNumber.text(diameter) + which + " " + takes.title
        }
        guard let thread else { return "⌀" + ScriptNumber.text(drill) }
        let name = thread.isCoarse && standard == .isoMetric ? "M" + ScriptNumber.text(thread.diameter) : thread.name
        guard fit == .clearance else { return "\(name) tapped" }
        return "Clearance \(name)" + (clearanceClass == .medium ? "" : " " + clearanceClass.word(inch: standard.isInch))
    }

    /// A first depth for a blind hole: twice the screw's diameter, rounded
    /// to a millimeter; ten millimeters for a custom hole.
    public var usualDepth: Double {
        if let takes, let (standard, row) = takes.resolved {
            return FastenerCatalog.usualHoleDepth(standard, row) ?? max(1, (row.diameter * 2).rounded())
        }
        guard let thread else { return 10 }
        return max(1, (thread.diameter * 2).rounded())
    }

    /// The same recipe at another size or fit, with its depth what such a
    /// hole usually is: a clearance hole goes through, a tapped one is blind.
    /// Made custom, it is the hole it was, every size of it now its own.
    public func changed(_ change: (inout HoleRecipe) -> Void) -> HoleRecipe {
        var new = self
        change(&new)
        if new.isCustom, !isCustom {
            new.drill = diameter
            new.ownDiameter = nil
            (new.mouthDiameter, new.mouthDepth, new.mouthAngle) = mouthSizes
            return new
        }
        if new.standard != standard, new.standard != .custom, new.thread == nil {
            // The nearest size of the new standard to the old one.
            let was = thread?.diameter ?? drill
            new.size = new.standard.sizes.min { abs($0.diameter - was) < abs($1.diameter - was) }?.name ?? ""
        }
        if new.fit != fit || new.standard != standard || new.takes != takes {
            if let made = new.takes, let (standard, row) = made.resolved {
                // A wood screw's hole stays as deep as it was: blind, its
                // pilot, and right through, its shank's clearance.
                if !standard.isWood { new.depth = FastenerCatalog.usualHoleDepth(standard, row) }
            } else {
                new.depth = new.thread != nil && new.fit == .clearance ? nil : new.usualDepth
            }
        }
        // A shoulder screw's hole takes its head in its standard's
        // counterbore.
        if let made = new.takes, made != takes, let (standard, row) = made.resolved {
            new.mouth = HoleMouthKind(standard.mouth(row) ?? .plain)
        }
        // What is sized by hand is sized for the screw it was: another
        // screw takes the standard's again, and so does another mouth.
        let isResized = new.standard != standard || new.size != size || new.fit != fit || new.takes != takes
        if isResized || new.clearanceClass != clearanceClass, new.ownDiameter == ownDiameter { new.ownDiameter = nil }
        // A custom hole's stays as it is, unless the hole is now as wide.
        if new.isCustom, let across = new.mouthDiameter, across <= new.drill { new.mouthDiameter = nil }
        if isResized || new.mouth != mouth {
            if new.mouthDiameter == mouthDiameter { new.mouthDiameter = nil }
            if new.mouthDepth == mouthDepth { new.mouthDepth = nil }
            if new.mouthAngle == mouthAngle { new.mouthAngle = nil }
        }
        return new
    }

    /// The hole it goes on as in the next body: what a screw goes through
    /// here it is screwed into there, and nothing of its mouth.
    public var continued: HoleRecipe {
        changed {
            if $0.takes == nil, $0.thread != nil { $0.fit = .tapped }
            $0.mouth = .plain
        }
    }

    /// The mouth's sizes as the standard gives them for its screw, or for a
    /// custom hole in proportion to its diameter: its diameter, its depth and its
    /// angle, each nil where its kind of mouth has none.
    public var standardMouth: (diameter: Double?, depth: Double?, angle: Double?) {
        // What a hole takes says its mouth, where its standard has one of
        // the kind asked for.
        if let takes, let (standard, row) = takes.resolved, let made = standard.mouth(row) {
            switch (mouth, made) {
            case let (.counterbore, .counterbore(diameter, depth)), let (.counterdrill, .counterbore(diameter, depth)):
                return (diameter, depth, mouth == .counterdrill ? 90 : nil)
            case let (.countersink, .countersink(diameter, angle)):
                return (diameter, nil, angle)
            default:
                break
            }
        }
        let thread = takes == nil ? self.thread : nil
        switch mouth {
        case .plain:
            return (nil, nil, nil)
        case .counterbore:
            let made: (diameter: Double, depth: Double) = thread.map(Self.counterbore(for:)) ?? (diameter * 1.8, diameter / 2)
            return (made.diameter, made.depth, nil)
        case .countersink:
            let made: (diameter: Double, angle: Double) = thread.map(Self.countersink(for:)) ?? (diameter * 2, 90)
            return (made.diameter, nil, made.angle)
        case .counterdrill:
            let made: (diameter: Double, depth: Double) = thread.map(Self.counterbore(for:)) ?? (diameter * 1.8, diameter / 2)
            return (made.diameter, made.depth, 90)
        }
    }

    /// The mouth's sizes as it is cut: those given by hand, and otherwise
    /// the standard's.
    public var mouthSizes: (diameter: Double?, depth: Double?, angle: Double?) {
        let standard = standardMouth
        return (
            standard.diameter.map { mouthDiameter ?? $0 },
            standard.depth.map { mouthDepth ?? $0 },
            standard.angle.map { mouthAngle ?? $0 }
        )
    }

    /// Writes it into a hole, keeping what it does not say: where the hole
    /// is drilled from.
    public func apply(to hole: inout Feature.Hole) {
        hole.diameter = diameter
        hole.depth = depth
        // A blind drilled hole ends in the drill's point.
        hole.point = depth == nil ? nil : point
        hole.taper = taper
        hole.isReversed = isReversed
        let thread = self.thread
        let sizes = mouthSizes
        switch mouth {
        case .plain:
            hole.mouth = .plain
        case .counterbore:
            hole.mouth = .counterbore(diameter: sizes.diameter ?? diameter, depth: sizes.depth ?? 0)
        case .countersink:
            hole.mouth = .countersink(diameter: sizes.diameter ?? diameter, angle: sizes.angle ?? 90)
        case .counterdrill:
            hole.mouth = .counterdrill(diameter: sizes.diameter ?? diameter, depth: sizes.depth ?? 0, angle: sizes.angle ?? 90)
        }
        hole.takes = takes
        if let thread, takes == nil, fit == .tapped, cosmeticThread {
            // As deep as the hole where it is shallow, and otherwise one and
            // a half diameters, the usual engagement.
            let full = depth.map { min($0, (thread.diameter * 1.5 * 10).rounded() / 10) }
            // Its class and hand are kept while it is the same thread, and
            // one tapped as deep as a tap reaches stays so in a blind hole.
            let same = hole.thread.flatMap { $0.size == thread.name ? $0 : nil }
            let tapped = depth != nil && hole.thread?.isTapped == true
            hole.thread = HoleThread(
                size: thread.name, tolerance: same?.tolerance ?? thread.nutClass, depth: full == depth || tapped ? nil : full,
                isTapped: tapped, isLeftHanded: hole.thread?.isLeftHanded ?? false, isModeled: modeledThread
            )
        } else {
            hole.thread = nil
        }
        // A clearance hole is sized by the screw it is for.
        if let thread, takes == nil, fit == .clearance {
            hole.clearance = Feature.Hole.Clearance(size: thread.name, fit: clearanceClass)
        } else {
            hole.clearance = nil
        }
    }

    /// The sizes of `hole` that are not what the standard gives it.
    private mutating func readOwnSizes(of hole: Feature.Hole) {
        if !isCustom, abs(hole.diameter - standardDiameter) > 1e-6 { ownDiameter = hole.diameter }
        let standard = standardMouth
        func own(_ value: Double, _ standard: Double?) -> Double? {
            guard let standard else { return nil }
            return abs(value - standard) < 1e-9 ? nil : value
        }
        switch hole.mouth {
        case .plain:
            break
        case let .counterbore(diameter, depth):
            mouthDiameter = own(diameter, standard.diameter)
            mouthDepth = own(depth, standard.depth)
        case let .countersink(diameter, angle):
            mouthDiameter = own(diameter, standard.diameter)
            mouthAngle = own(angle, standard.angle)
        case let .counterdrill(diameter, depth, angle):
            mouthDiameter = own(diameter, standard.diameter)
            mouthDepth = own(depth, standard.depth)
            mouthAngle = own(angle, standard.angle)
        }
    }

    /// The recipe a hole was made from, read back from what it says: what
    /// it takes, the screw it is a clearance for, or its thread; and a hole
    /// that says none of them is a custom one, whatever its diameter.
    public init(hole: Feature.Hole) {
        depth = hole.depth
        taper = hole.taper
        isReversed = hole.isReversed
        // A hole through all has no point; made blind, it takes a drill's.
        point = hole.depth == nil ? 118 : hole.point
        mouth = HoleMouthKind(hole.mouth)
        // Once its screw is known, the sizes that are not the standard's
        // for it are kept as given by hand.
        defer { readOwnSizes(of: hole) }
        drill = hole.diameter
        // What it takes names it.
        if let takes = hole.takes, takes.resolved != nil {
            self.takes = takes
            return
        }
        if let clearance = hole.clearance, let screw = ThreadSize.named(clearance.size) {
            standard = HoleStandard.of(screw)
            size = screw.name
            fit = .clearance
            clearanceClass = clearance.fit
            return
        }
        if let thread = hole.thread?.standard {
            standard = HoleStandard.of(thread)
            size = thread.name
            fit = .tapped
            modeledThread = hole.thread?.isModeled ?? false
            return
        }
        standard = .custom
        size = ""
        fit = .clearance
    }

    /// The same, but for a custom hole the size its diameter is that of,
    /// when it is one's: what screw would go in it.
    public init(guessing hole: Feature.Hole) {
        self.init(hole: hole)
        guard isCustom else { return }
        cosmeticThread = false
        // A clearance hole, the coarse size before the fine one.
        for standard in [HoleStandard.isoMetric, .unifiedCoarse, .unifiedFine] {
            if let size = standard.sizes.sorted(by: { $0.isCoarse && !$1.isCoarse }).first(where: {
                abs(Self.clearance(for: $0) - hole.diameter) < 1e-6
            }) {
                self.standard = standard
                self.size = size.name
                fit = .clearance
                cosmeticThread = true
                return
            }
        }
        // A tap drill with its thread left off.
        for standard in [HoleStandard.isoMetric, .unifiedCoarse, .unifiedFine] {
            if let size = standard.sizes.first(where: { $0.isCoarse && abs($0.tapDrill - hole.diameter) < 1e-6 }) {
                self.standard = standard
                self.size = size.name
                fit = .tapped
                return
            }
        }
    }

    // MARK: Tables

    /// ISO 273 medium clearance holes, by nominal diameter in millimeters.
    static let metricClearance: [Double: Double] = [
        1.6: 1.8, 2: 2.4, 2.5: 2.9, 3: 3.4, 3.5: 3.9, 4: 4.5, 5: 5.5, 6: 6.6, 8: 9, 10: 11, 12: 13.5, 14: 15.5,
        16: 17.5, 20: 22, 24: 26,
    ]
    /// ISO 273 fine and coarse clearance holes, by nominal diameter in millimeters.
    static let metricFineClearance: [Double: Double] = [
        1.6: 1.7, 2: 2.2, 2.5: 2.7, 3: 3.2, 3.5: 3.7, 4: 4.3, 5: 5.3, 6: 6.4, 8: 8.4, 10: 10.5, 12: 13, 14: 15,
        16: 17, 20: 21, 24: 25,
    ]
    static let metricCoarseClearance: [Double: Double] = [
        1.6: 2, 2: 2.6, 2.5: 3.1, 3: 3.6, 3.5: 4.2, 4: 4.8, 5: 5.8, 6: 7, 8: 10, 10: 12, 12: 14.5, 14: 16.5,
        16: 18.5, 20: 24, 24: 28,
    ]
    /// ASME B18.2.8-1999's clearance holes for inch screws, by nominal
    /// diameter in inches: the drill of its close, normal and loose fits,
    /// and the drill's diameter, as amesweb.info's chart of it has them
    /// (the 1/4 row checked against another quotation of the standard).
    /// It has no #12 or 9/16 row here.
    static let inchClearances: [Double: [(drill: String, diameter: Double)]] = [
        0.060: [("#51", 0.067), ("#48", 0.076), ("3/32", 0.09375)],
        0.073: [("#46", 0.081), ("#43", 0.089), ("#37", 0.104)],
        0.086: [("3/32", 0.09375), ("#38", 0.1015), ("#32", 0.116)],
        0.099: [("#36", 0.1065), ("#32", 0.116), ("#30", 0.1285)],
        0.112: [("#31", 0.120), ("#30", 0.1285), ("#27", 0.144)],
        0.125: [("9/64", 0.140625), ("5/32", 0.15625), ("11/64", 0.171875)],
        0.138: [("#23", 0.154), ("#18", 0.1695), ("#13", 0.185)],
        0.164: [("#15", 0.180), ("#9", 0.196), ("#3", 0.213)],
        0.190: [("#5", 0.2055), ("#2", 0.221), ("B", 0.238)],
        0.25: [("17/64", 0.265625), ("9/32", 0.28125), ("19/64", 0.296875)],
        0.3125: [("21/64", 0.328125), ("11/32", 0.34375), ("23/64", 0.359375)],
        0.375: [("25/64", 0.390625), ("13/32", 0.40625), ("27/64", 0.421875)],
        0.4375: [("29/64", 0.453125), ("15/32", 0.46875), ("31/64", 0.484375)],
        0.5: [("17/32", 0.53125), ("9/16", 0.5625), ("39/64", 0.609375)],
        0.625: [("21/32", 0.65625), ("11/16", 0.6875), ("47/64", 0.734375)],
        0.75: [("25/32", 0.78125), ("13/16", 0.8125), ("29/32", 0.90625)],
        0.875: [("29/32", 0.90625), ("15/16", 0.9375), ("1 1/32", 1.03125)],
        1: [("1 1/32", 1.03125), ("1 3/32", 1.09375), ("1 5/32", 1.15625)],
    ]
    /// Counterbores for ISO 4762 socket head cap screws (DIN 974-1), by
    /// nominal diameter: the counterbore's diameter.
    static let metricCounterbore: [Double: Double] = [
        1.6: 3.5, 2: 4.4, 2.5: 5.5, 3: 6.5, 3.5: 7, 4: 8, 5: 10, 6: 11, 8: 15, 10: 18, 12: 20, 14: 24, 16: 26,
        20: 33, 24: 40,
    ]
    /// Counterbores for inch socket head cap screws, by nominal diameter,
    /// in inches, as the usual chart has them; for another size, its ASME
    /// B18.3 head and a sixteenth, rounded up to a 64th.
    static let inchCounterbore: [Double: Double] = [
        0.112: 0.219, 0.138: 0.281, 0.164: 0.312, 0.19: 0.375, 0.25: 0.438, 0.3125: 0.531, 0.375: 0.625, 0.5: 0.812,
    ]

    private static func lookUp(_ table: [Double: Double], _ key: Double) -> Double? {
        table.first { abs($0.key - key) < 1e-6 }?.value
    }

    /// The drill of ASME B18.2.8's `fit` for an inch screw of `size`, and
    /// its diameter in millimeters; nil for a size its table leaves out.
    public static func inchClearance(for size: ThreadSize, class fit: ClearanceClass) -> (drill: String, diameter: Double)? {
        let inches = size.diameter / 25.4
        guard let row = inchClearances.first(where: { abs($0.key - inches) < 1e-6 })?.value else { return nil }
        let drill = row[fit == .fine ? 0 : fit == .medium ? 1 : 2]
        return (drill.drill, drill.diameter * 25.4)
    }

    /// The clearance hole for a screw of `size`: ISO 273's medium series,
    /// ASME B18.2.8's normal fit.
    public static func clearance(for size: ThreadSize) -> Double {
        if HoleStandard.of(size).isInch {
            // A size the table leaves out: as much room as its neighbors'.
            return inchClearance(for: size, class: .medium)?.diameter
                ?? ((size.diameter / 25.4 * 1.08 * 1000).rounded(.up) / 1000) * 25.4
        }
        return lookUp(metricClearance, size.diameter) ?? (size.diameter * 1.1 * 10).rounded() / 10
    }

    /// The clearance hole for a screw of `size` leaving the room of `fit`;
    /// nil where there is no table for it: the fine and coarse ones of a
    /// size ISO 273's table here leaves out, the close and loose ones of an
    /// inch size ASME B18.2.8's does.
    public static func clearance(for size: ThreadSize, class fit: ClearanceClass) -> Double? {
        switch fit {
        case .medium: return clearance(for: size)
        case .fine, .coarse:
            if HoleStandard.of(size).isInch { return inchClearance(for: size, class: fit)?.diameter }
            return lookUp(fit == .fine ? metricFineClearance : metricCoarseClearance, size.diameter)
        }
    }

    /// The counterbore a socket head cap screw of `size` sits in: its
    /// diameter, and its depth, the head's height (the screw's diameter)
    /// and a little to sit below the surface: 0.4 mm, or a 64th of an
    /// inch under an inch screw.
    public static func counterbore(for size: ThreadSize) -> (diameter: Double, depth: Double) {
        if HoleStandard.of(size).isInch {
            let head = FastenerCatalog.asmeB18_3_1A.size(size.screwName)?.width
            return (inchCounterbore(for: size, head: head), size.diameter + 25.4 / 64)
        }
        return (lookUp(metricCounterbore, size.diameter) ?? (size.diameter * 1.8).rounded(), size.diameter + 0.4)
    }

    /// The counterbore's diameter for an inch socket head cap screw of
    /// `size` whose head is `head` across: the usual chart's, or a 16th
    /// round its head rounded up to a 64th. Given its head, so that ASME
    /// B18.3's own table can be counterbored as it is made.
    static func inchCounterbore(for size: ThreadSize, head: Double?) -> Double {
        let head = head ?? size.diameter * 1.5
        return (lookUp(inchCounterbore, size.diameter / 25.4) ?? ((head / 25.4 + 1.0 / 16) * 64).rounded(.up) / 64) * 25.4
    }

    /// The countersink a flat head screw of `size` sits in: the head's
    /// diameter and the angle between its sides: ISO 10642's 90°, as wide as
    /// 2.24 diameters; ASME B18.3's 82°, as wide as its head's theoretical
    /// diameter rounded up to a thousandth of an inch.
    public static func countersink(for size: ThreadSize) -> (diameter: Double, angle: Double) {
        if HoleStandard.of(size).isInch {
            let head = FastenerCatalog.asmeB18_3_2.size(size.screwName)?.width ?? size.diameter * 2.2
            return (((head / 25.4 * 1000) - 1e-6).rounded(.up) / 1000 * 25.4, 82)
        }
        return ((size.diameter * 2.24 * 10).rounded() / 10, 90)
    }

    /// The drill a hole is made with, by its name on a drill chart, where
    /// it is an inch size's: "#7" for a 1/4-20 tap drill, "9/32" for its
    /// normal clearance. Nil for a metric or custom hole, or one of its own
    /// diameter.
    public var drillName: String? {
        guard takes == nil, ownDiameter == nil, let thread, thread.isInch else { return nil }
        if fit == .tapped { return thread.drillName }
        return Self.inchClearance(for: thread, class: clearanceClass)?.drill
    }
}

// MARK: Placing holes on a face

extension DocumentContents {
    /// Adds holes drilled into `target` at points on a flat face: a sketch
    /// of points on the face's plane, attached to the face where it has a
    /// name, and a Hole of the recipe at each of them.
    ///
    /// `plane` is the face's plane in the coordinates of the part the
    /// target is in, its Z out of the solid, and `points` are on it.
    @discardableResult
    public mutating func addHoles(
        at points: [SIMD2<Double>], on plane: Placement, face: FaceReference?, into target: UUID,
        recipe: HoleRecipe, sketchID: UUID = UUID(), holeID: UUID = UUID()
    ) -> (sketch: Feature, hole: Feature) {
        var sketch = Feature.Sketch()
        sketch.plane = plane
        if let face { sketch.attachment = Feature.Sketch.Attachment(face: face) }
        for point in points { sketch.add(.point(point)) }
        let container = partOf[target]
        var made = Feature(id: sketchID, name: freeName("Sketch"), kind: .sketch(sketch))
        made.container = container
        features.append(made)
        var hole = Feature.Hole(sketch: sketchID, target: target)
        recipe.apply(to: &hole)
        features.append(Feature(id: holeID, name: freeName("Hole"), kind: .hole(hole)))
        // Each called what nothing written beside it is.
        provisional.bases[sketchID] = "Sketch"
        provisional.bases[holeID] = "Hole"
        settleNames(of: [sketchID, holeID])
        return (feature(sketchID) ?? made, feature(holeID) ?? features[features.count - 1])
    }

    /// Holes where a sketch already in the document says: at the center of
    /// each of its circles and arcs, whatever size they are drawn, and at
    /// each of its points, all of the recipe's size. The sketch is left as
    /// it is and drives them, so that moving a circle in it moves its hole.
    ///
    /// Into another body than the one the sketch lies on, or where `fromEntry`
    /// says so, they are measured from where they go into it.
    @discardableResult
    public mutating func addHoles(
        at sketch: UUID, into target: UUID, recipe: HoleRecipe, fromEntry: Bool = false, holeID: UUID = UUID()
    ) -> Feature {
        var hole = Feature.Hole(sketch: sketch, target: target)
        hole.startsAtEntry = fromEntry || isOnAnotherBody(sketch, than: target)
        recipe.apply(to: &hole)
        features.append(Feature(id: holeID, name: freeName("Hole"), kind: .hole(hole)))
        provisional.bases[holeID] = "Hole"
        settleNames(of: [holeID])
        return feature(holeID) ?? features[features.count - 1]
    }

    /// Whether a sketch lies on a face of another body than `solid`'s.
    public func isOnAnotherBody(_ sketch: UUID, than solid: UUID) -> Bool {
        guard let source = feature(sketch)?.attachment?.source,
              let host = features.first(where: { $0.name == source }).flatMap({ body(containing: $0.id) }),
              let body = body(containing: solid) else { return false }
        return host.base != body.base
    }

    /// The Hole features drilled at the same places as `hole`, it among
    /// them, as they come in the history: what one row of screws goes
    /// through, each body's hole its own size.
    public func holeSeries(of hole: Feature.Hole) -> [Feature] {
        features.filter { feature in
            guard case let .hole(other) = feature.kind else { return false }
            return other.sketch == hole.sketch
        }
    }
}

extension Feature.Hole {
    /// The diameter its thread or its screw gives it: a tapped hole's tap
    /// drill, a clearance hole's diameter for its screw and fit. Nil for a
    /// plain drilled hole, or where there is no table for its size.
    public var standardDiameter: Double? {
        if let takes {
            return takes.resolved.flatMap { $0.0.holeDiameter($0.1) ?? $0.0.woodHole($0.1, through: depth == nil) }
        }
        if let clearance {
            return ThreadSize.named(clearance.size).flatMap { HoleRecipe.clearance(for: $0, class: clearance.fit) }
        }
        return thread.flatMap { ThreadSize.named($0.size)?.tapDrill }
    }
}

/// What a hole is made for, as the Hole tool asks it: a screw, whose thread
/// sizes it, or what goes into a hole of its own, or a wood screw, whose
/// standard does.
public enum HoleUse: String, CaseIterable, Identifiable, Hashable, Sendable {
    case screw, woodScrew, pin, insert, shoulder, ring

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .screw: "Screw"
        case .woodScrew: "Wood Screw"
        case .pin: "Pin"
        case .insert: "Insert"
        case .shoulder: "Shoulder Screw"
        case .ring: "Retaining Ring"
        }
    }

    /// What a hole of its own for `shape` is made for.
    public init(shape: FastenerStandard.Shape) {
        switch shape {
        case .dowelPin, .springPin: self = .pin
        case .heatInsert, .pressNut, .pressStandoff, .pressStud: self = .insert
        case .shoulder: self = .shoulder
        case .internalRing: self = .ring
        default: self = .screw
        }
    }

    /// What a hole made to take `standard` is made for.
    public init(_ standard: FastenerStandard) {
        self = standard.isWood ? .woodScrew : Self(shape: standard.shape)
    }

    /// The standards a hole for it takes; none for a screw's.
    public var standards: [FastenerStandard] {
        guard self != .screw else { return [] }
        return FastenerCatalog.standards.filter { ($0.shape.takesOwnHole || $0.isWood) && Self($0) == self }
    }
}

extension HoleRecipe {
    /// What it is made for.
    public var use: HoleUse { takes?.resolved.map { HoleUse($0.0) } ?? .screw }

    /// The size across of what goes into it, by which another standard's
    /// nearest size is chosen.
    private var nominal: Double { takes?.resolved?.1.diameter ?? thread?.diameter ?? drill }

    /// Made for `use`, with its first standard at the size nearest the one
    /// it is: an M6 clearance hole for a pin is one for a 6 mm pin.
    public mutating func make(for use: HoleUse) {
        guard use != self.use else { return }
        guard let standard = use.standards.first else {
            // Back to a screw at its nearest size, or a custom hole as it was.
            let (was, across) = (nominal, diameter)
            takes = nil
            if standard == .custom { drill = across } else if let near = standard.sizes.filter({ $0.isCoarse || standard != .isoMetric }).min(by: {
                abs($0.diameter - was) < abs($1.diameter - was)
            }) {
                size = near.name
            }
            return
        }
        take(standard: standard.id)
    }

    /// Made to take the standard called `id`, at its size of the same
    /// name, or else the nearest.
    /// `HoleStandard.custom`'s id takes nothing: a hole of its own sizes.
    public mutating func take(standard id: String) {
        if id == HoleStandard.custom.id {
            takes = nil
            standard = .custom
            return
        }
        guard let standard = FastenerCatalog.standard(id) else { return }
        let was = nominal
        let row = takes.flatMap { standard.size($0.size) }
            ?? standard.sizes.min { abs($0.diameter - was) < abs($1.diameter - was) }
        guard let row else { return }
        takes = Feature.Hole.Takes(standard: standard.id, size: row.name)
    }
}

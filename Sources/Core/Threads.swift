// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

// Screw threads cut in holes: their sizes and pitches, the drill each is
// tapped from, and how a drawing names them.
//
// A thread here is cosmetic, as FreeCAD's is: the hole is cut at its tap
// drill and the thread is known by its numbers, which a drawing writes in
// the hole's callout and shows by the thin lines a thread is drawn with.
//
// Sizes, pitches and tap drills are the usual ones: ISO 261/262 metric
// coarse and fine with the tap drill d − P (ISO 2306 rounds a few, as shops
// do), and Unified (ASME B1.1) coarse and fine, #0 to 1 inch, with the
// drill of a tap drill chart for 75 % of the thread: its number, letter or
// fraction, and its diameter, here in millimeters.

/// A thread cut in a hole.
public struct HoleThread: Codable, Hashable, Sendable {
    /// What it is, as a callout writes it before its class: "M6x1",
    /// "1/4-20 UNC". An "x" is written "×".
    public var size: String
    /// Its tolerance class: "6H" for an ISO metric nut thread, "2B" for a
    /// Unified one. Empty where the drawing should not say.
    public var tolerance: String
    /// How deep the full thread goes from the mouth; nil for as deep as
    /// the hole, or right through.
    public var depth: Double?
    /// Of a blind hole: threaded as deep as a tap reaches in it, the hole's
    /// depth less DIN 76's runout for its pitch, as FreeCAD's Tapped
    /// (DIN76) is; `depth` is then nil. Right through, it goes right
    /// through. `length(inHoleOf:)` works it out.
    public var isTapped = false
    public var isLeftHanded = false
    /// Whether it is cut in the model, its groove screwed into the bore out
    /// to the major diameter, rather than only said; FreeCAD's ModelThread.
    /// A drawing still shows it the conventional way, with thin lines.
    public var isModeled = false

    public init(
        size: String, tolerance: String = "", depth: Double? = nil, isTapped: Bool = false, isLeftHanded: Bool = false,
        isModeled: Bool = false
    ) {
        self.size = size
        self.tolerance = tolerance
        self.depth = depth
        self.isTapped = isTapped
        self.isLeftHanded = isLeftHanded
        self.isModeled = isModeled
    }

    /// The thread as a callout names it: "M6×1-6H", "1/4-20 UNC-2B",
    /// with "LH" after a left-hand one.
    public var designation: String {
        var text = size.replacingOccurrences(of: "x", with: "×")
        if !tolerance.isEmpty { text += "-" + tolerance }
        if isLeftHanded { text += " LH" }
        return text
    }

    /// How much wider than its nominal size its class lets its major
    /// diameter be at least, in millimeters: ISO 965-1's fundamental
    /// deviation for a nut thread, by its class's letter (E, F, G; H and
    /// Unified's B classes none), at `pitch`.
    public func allowance(pitch: Double) -> Double {
        let micrometers: Double = switch tolerance.uppercased().last {
        case "E" where !isUnified: 50 + 11 * pitch
        case "F" where !isUnified: 30 + 11 * pitch
        case "G" where !isUnified: 15 + 11 * pitch
        default: 0
        }
        return micrometers / 1000
    }

    /// Whether it is a Unified thread, sized in inches.
    public var isUnified: Bool { size.contains(" UN") }

    /// A length in decimal inches as ASME writes them, to two places and
    /// with no leading zero: 12.7 mm is ".50".
    public static func inchText(_ millimeters: Double) -> String { Inches.decimal(millimeters, places: 2) }

    /// Its size in the table, if it is one there.
    public var standard: ThreadSize? { ThreadSize.named(size) }

    /// How deep it is threaded in a hole said to be `holeDepth` deep (nil
    /// right through): its own depth where it has one; a tapped one's the
    /// hole's depth less DIN 76's runout, none where that leaves nothing;
    /// and otherwise nil, as deep as the hole.
    public func length(inHoleOf holeDepth: Double?) -> Double? {
        if let depth { return depth }
        guard isTapped, let holeDepth, let pitch = standard?.pitch else { return nil }
        return Swift.max(0, holeDepth - Self.runout(pitch: pitch))
    }

    /// DIN 76-1's runout of an internal thread of `pitch`, in millimeters:
    /// how far short of a blind hole's depth a tap leaves the full thread.
    /// The row of the first pitch as coarse, as FreeCAD's table has it
    /// (measured of FreeCAD 26.3: 5.1 for P1, 7.3 for 1/4-20's 1.27), and
    /// beyond it four pitches.
    public static func runout(pitch: Double) -> Double {
        let table: [(pitch: Double, runout: Double)] = [
            (0.2, 1.3), (0.25, 1.5), (0.3, 1.8), (0.35, 2.1), (0.4, 2.3), (0.45, 2.6), (0.5, 2.8), (0.6, 3.4),
            (0.7, 3.8), (0.75, 4.0), (0.8, 4.2), (1.0, 5.1), (1.25, 6.2), (1.5, 7.3), (1.75, 8.3), (2.0, 9.3),
            (2.5, 11.2), (3.0, 13.1), (3.5, 15.2), (4.0, 16.8), (4.5, 18.4), (5.0, 20.8), (5.5, 22.4), (6.0, 24.0),
        ]
        return table.first { $0.pitch >= pitch - 1e-9 }?.runout ?? 4 * pitch
    }
}

/// Lengths in inches as a shop writes them.
public enum Inches {
    /// `millimeters` in decimal inches to `places` places, the zeros
    /// after it kept and none before the point, as ASME Y14.5 writes them:
    /// 6.35 mm is ".250", 38.1 mm "1.500". `per` is the millimeters in
    /// the unit it is said in, for feet or yards said the same way.
    public static func decimal(_ millimeters: Double, places: Int = 3, per: Double = 25.4) -> String {
        var text = String(format: "%.\(max(0, places))f", millimeters / per)
        if text.hasPrefix("0.") { text.removeFirst() }
        if text.hasPrefix("-0.") { text.remove(at: text.index(after: text.startIndex)) }
        return text == "-.000" || text == "-" ? "0" : text
    }

    /// `millimeters` as a whole number of inches and a fraction of one to
    /// the 64th, as a screw's length is said: 19.05 mm is "3/4", 31.75 mm
    /// "1 1/4", 25.4 mm "1". Nil where it is not a 64th.
    public static func fraction(_ millimeters: Double) -> String? {
        let sixtyFourths = millimeters / 25.4 * 64
        let whole64 = sixtyFourths.rounded()
        guard abs(sixtyFourths - whole64) < 1e-3, whole64 > 0 else { return nil }
        var numerator = Int(whole64) % 64, denominator = 64
        let whole = Int(whole64) / 64
        while numerator > 0, numerator % 2 == 0 { numerator /= 2; denominator /= 2 }
        if numerator == 0 { return "\(whole)" }
        return whole > 0 ? "\(whole) \(numerator)/\(denominator)" : "\(numerator)/\(denominator)"
    }

    /// A screw's length as it is sold: a fraction where it is one, and
    /// otherwise decimal inches.
    public static func length(_ millimeters: Double) -> String {
        fraction(millimeters) ?? decimal(millimeters)
    }
}

/// A standard thread size.
public struct ThreadSize: Hashable, Sendable {
    /// "M6x1", "M8x1", "1/4-20 UNC".
    public var name: String
    /// The nominal (major) diameter, in millimeters.
    public var diameter: Double
    /// The pitch, in millimeters.
    public var pitch: Double
    /// The drill the hole is made with before it is tapped.
    public var tapDrill: Double
    /// Whether it is the coarse pitch of its diameter, which ISO lets a
    /// drawing leave unsaid.
    public var isCoarse: Bool
    /// Its tolerance class for a nut thread, as it is usually given.
    public var nutClass: String
    /// The tap drill's name, where it is one of the drills of a chart and
    /// not a size in millimeters: "#7", "F", "27/64".
    public var drillName: String?

    /// Whether it is sized in inches.
    public var isInch: Bool { name.hasSuffix(" UNC") || name.hasSuffix(" UNF") }

    /// What it is called without its series, as a screw of it is: "1/4-20",
    /// "#10-32"; a metric one as it is.
    public var screwName: String {
        guard isInch, let space = name.lastIndex(of: " ") else { return name }
        return String(name[..<space])
    }

    /// Every size this knows: ISO metric coarse, then fine, then Unified
    /// coarse and fine.
    public static let all: [ThreadSize] = {
        let coarse: [(Double, Double, Double)] = [
            (1.6, 0.35, 1.25), (2, 0.4, 1.6), (2.5, 0.45, 2.05), (3, 0.5, 2.5), (3.5, 0.6, 2.9), (4, 0.7, 3.3),
            (5, 0.8, 4.2), (6, 1, 5), (8, 1.25, 6.8), (10, 1.5, 8.5), (12, 1.75, 10.2), (14, 2, 12), (16, 2, 14),
            (20, 2.5, 17.5), (24, 3, 21),
        ]
        let fine: [(Double, Double, Double)] = [
            (8, 1, 7), (10, 1.25, 8.8), (10, 1, 9), (12, 1.5, 10.5), (12, 1.25, 10.8), (16, 1.5, 14.5), (20, 1.5, 18.5),
            (24, 2, 22),
        ]
        func metric(_ row: (Double, Double, Double), coarse: Bool) -> ThreadSize {
            ThreadSize(
                name: "M\(ScriptNumber.text(row.0))x\(ScriptNumber.text(row.1))", diameter: row.0, pitch: row.1,
                tapDrill: row.2, isCoarse: coarse, nutClass: "6H"
            )
        }
        // Inches: the size, its nominal diameter, threads to the inch, the
        // tap drill and its name.
        let unified: [(String, Double, Double, Double, String)] = [
            ("#1-64 UNC", 0.073, 64, 0.0595, "#53"), ("#2-56 UNC", 0.086, 56, 0.070, "#50"),
            ("#3-48 UNC", 0.099, 48, 0.0785, "#47"), ("#4-40 UNC", 0.112, 40, 0.089, "#43"),
            ("#5-40 UNC", 0.125, 40, 0.1015, "#38"), ("#6-32 UNC", 0.138, 32, 0.1065, "#36"),
            ("#8-32 UNC", 0.164, 32, 0.136, "#29"), ("#10-24 UNC", 0.190, 24, 0.1495, "#25"),
            ("#12-24 UNC", 0.216, 24, 0.177, "#16"), ("1/4-20 UNC", 0.25, 20, 0.201, "#7"),
            ("5/16-18 UNC", 0.3125, 18, 0.257, "F"), ("3/8-16 UNC", 0.375, 16, 0.3125, "5/16"),
            ("7/16-14 UNC", 0.4375, 14, 0.368, "U"), ("1/2-13 UNC", 0.5, 13, 0.4219, "27/64"),
            ("9/16-12 UNC", 0.5625, 12, 0.4844, "31/64"), ("5/8-11 UNC", 0.625, 11, 0.5312, "17/32"),
            ("3/4-10 UNC", 0.75, 10, 0.6562, "21/32"), ("7/8-9 UNC", 0.875, 9, 0.7656, "49/64"),
            ("1-8 UNC", 1, 8, 0.875, "7/8"),
            ("#0-80 UNF", 0.060, 80, 0.0469, "3/64"), ("#1-72 UNF", 0.073, 72, 0.0595, "#53"),
            ("#2-64 UNF", 0.086, 64, 0.070, "#50"), ("#3-56 UNF", 0.099, 56, 0.082, "#45"),
            ("#4-48 UNF", 0.112, 48, 0.0935, "#42"), ("#5-44 UNF", 0.125, 44, 0.104, "#37"),
            ("#6-40 UNF", 0.138, 40, 0.113, "#33"), ("#8-36 UNF", 0.164, 36, 0.136, "#29"),
            ("#10-32 UNF", 0.190, 32, 0.159, "#21"), ("#12-28 UNF", 0.216, 28, 0.182, "#14"),
            ("1/4-28 UNF", 0.25, 28, 0.213, "#3"), ("5/16-24 UNF", 0.3125, 24, 0.272, "I"),
            ("3/8-24 UNF", 0.375, 24, 0.332, "Q"), ("7/16-20 UNF", 0.4375, 20, 0.3906, "25/64"),
            ("1/2-20 UNF", 0.5, 20, 0.4531, "29/64"), ("9/16-18 UNF", 0.5625, 18, 0.5156, "33/64"),
            ("5/8-18 UNF", 0.625, 18, 0.5781, "37/64"), ("3/4-16 UNF", 0.75, 16, 0.6875, "11/16"),
            ("7/8-14 UNF", 0.875, 14, 0.8125, "13/16"), ("1-12 UNF", 1, 12, 0.9219, "59/64"),
        ]
        return coarse.map { metric($0, coarse: true) } + fine.map { metric($0, coarse: false) }
            + unified.map { row in
                ThreadSize(
                    name: row.0, diameter: row.1 * 25.4, pitch: 25.4 / row.2, tapDrill: row.3 * 25.4,
                    isCoarse: row.0.hasSuffix("UNC"), nutClass: "2B", drillName: row.4
                )
            }
    }()

    /// The size called `name`, with or without its pitch where it is a
    /// metric coarse one ("M6" is "M6x1"); FreeCAD's "M6x1.0" is found too.
    public static func named(_ name: String) -> ThreadSize? {
        let said = name.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "×", with: "x")
        if let exact = all.first(where: { $0.name.caseInsensitiveCompare(said) == .orderedSame }) { return exact }
        // An inch screw's thread, its series unsaid: "1/4-20", "#10-32".
        if said.contains("-"), let unified = all.first(where: { $0.isInch && $0.screwName == said }) { return unified }
        // Metric by its numbers, however they are written.
        guard said.uppercased().hasPrefix("M") else { return nil }
        let parts = said.dropFirst().split(separator: "x", omittingEmptySubsequences: false).map { Double($0) }
        guard let first = parts.first, let diameter = first else { return nil }
        if parts.count == 1 { return all.first { $0.isCoarse && $0.name.hasPrefix("M") && abs($0.diameter - diameter) < 1e-9 } }
        guard parts.count == 2, let pitch = parts[1] else { return nil }
        return all.first { $0.name.hasPrefix("M") && abs($0.diameter - diameter) < 1e-9 && abs($0.pitch - pitch) < 1e-9 }
    }

    /// The metric coarse size of a screw `diameter` across: what a screw of
    /// a fastener standard is threaded with.
    public static func metricCoarse(diameter: Double, pitch: Double) -> ThreadSize {
        all.first { $0.name.hasPrefix("M") && abs($0.diameter - diameter) < 1e-9 && abs($0.pitch - pitch) < 1e-9 }
            ?? ThreadSize(
                name: "M\(ScriptNumber.text(diameter))x\(ScriptNumber.text(pitch))", diameter: diameter, pitch: pitch,
                tapDrill: diameter - pitch, isCoarse: false, nutClass: "6H"
            )
    }
}

extension Feature.Hole {
    /// Where a hole's `sketch` marks it to be drilled: the centers of its
    /// circles and arcs, and its points, each once. Construction geometry
    /// marks nothing.
    public static func centers(in sketch: Feature.Sketch) -> [SIMD2<Double>] {
        var centers = [SIMD2<Double>]()
        for piece in sketch.geometry where !piece.isConstruction {
            let at: SIMD2<Double>
            switch piece.kind {
            case .circle, .arc: at = piece.center
            case .point: at = piece.start
            default: continue
            }
            if !centers.contains(where: { simd_length($0 - at) < 1e-9 }) { centers.append(at) }
        }
        return centers
    }

    /// How far in from the mouth its bore begins: below its counterbore,
    /// countersink or counterdrill, or at the mouth.
    var boreStart: Double {
        let lean = tan(taper * .pi / 180)
        func sunk(_ wide: Double, from top: Double, _ angle: Double) -> Double {
            let fall = tan(angle / 2 * .pi / 180) - lean
            return fall > 1e-9 ? top + (wide / 2 - (diameter / 2 - top * lean)) / fall : top
        }
        switch mouth {
        case .plain: return 0
        case let .counterbore(_, depth): return depth
        case let .countersink(wide, angle): return sunk(wide, from: 0, angle)
        case let .counterdrill(wide, depth, angle): return sunk(wide, from: depth, angle)
        }
    }

    /// The kernel operations that cut its modeled thread at each of
    /// `centers` on `plane`, as FreeCAD cuts a hole's: ISO 68-1's internal
    /// groove, 60° flanks from a root P/8 wide at the major diameter (the
    /// nominal one, wider by its class's allowance), reaching in until it
    /// is all but a pitch wide; screwed from half a pitch above the mouth
    /// down to the thread's depth, or where it is as deep as the hole to
    /// 3P/8 short of that, or right through, `reach`. Nothing where its
    /// thread is only cosmetic, of a size not known, no wider than the
    /// bore, or in a tapered hole.
    func threadGrooves(at centers: [SIMD2<Double>], on plane: Placement, reach: Double, name: String) -> [[String: Any]] {
        guard let thread, thread.isModeled, taper == 0, let size = thread.standard else { return [] }
        let pitch = size.pitch
        let major = (size.diameter + thread.allowance(pitch: pitch)) / 2
        guard major > diameter / 2 + 1e-9 else { return [] }
        let end = thread.length(inHoleOf: saidDepth) ?? depth.map { $0 - 3 * pitch / 8 } ?? reach
        guard end > boreStart else { return [] }
        let root = pitch / 16, half = 0.499 * pitch
        let inner = major - (half - root) / tan(Double.pi / 6)
        // Up its axis out of the hole, from the end to above the mouth.
        let (bottom, top) = (-end, pitch / 2)
        let profile = [
            SIMD2(inner, bottom + half), SIMD2(major, bottom + root),
            SIMD2(major, bottom - root), SIMD2(inner, bottom - half),
        ]
        let segments = profile.indices.map { index in
            SketchSegment(id: index + 1, shape: .line(from: profile[index], to: profile[(index + 1) % profile.count])).kernel
        }
        // Out of the hole is the sketch's normal, or against it reversed.
        let out = isReversed ? plane.rotation * simd_quatd(angle: .pi, axis: SIMD3(1, 0, 0)) : plane.rotation
        return centers.map { center in
            let at = plane.place(SIMD3(center.x, center.y, 0))
            // The groove's sketch: x out from the axis, y up it.
            let sketch = Placement(position: at, rotation: out * simd_quatd(angle: .pi / 2, axis: SIMD3(1, 0, 0)))
            let axis = out.act(SIMD3(0, 0, 1))
            return [
                "op": "helix", "segments": segments, "frame": sketch.frame, "origin": at.array, "dir": axis.array,
                "pitch": pitch, "turns": (top - bottom) / pitch, "left": thread.isLeftHanded, "name": name,
            ]
        }
    }
}

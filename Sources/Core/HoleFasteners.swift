// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

// A fastener in every hole a Hole feature drilled:
//
//     Bolts = fasten(Holes, head = hex, length = 30, washer = true,
//                    nut = { washer = true, lockWasher = true })
//     Pins = fasten(Dowels, standard = "ISO8734", length = 16, offset = 6)
//
// The screw is the size the holes are for, the one their clearance or thread
// names (or that their diameter is the clearance or the tap drill of), its
// head the one said, a socket head cap screw if none is, and its drive the
// one said, the head's usual one if none is. Holes for an inch screw take
// the head's ASME standard, and the washers and nut with it are ASME's too.
// It goes in from the holes' mouths, the side their sketch is on, its head
// bearing on a counterbore's floor or else at the mouth, and follows the
// holes as they change. Under its head, out from the part: a plain washer
// (ISO 7092's small series under a cylinder head, whose counterbore it fits,
// and ISO 7089 under any other; ASME's narrow and regular plain washers
// under an inch one), then a split lock washer (DIN 127 B, ASME B18.21.1),
// `offset` above where the head would bear. A hole drilled right through and
// not threaded may have a nut (ISO 4032; under 1/4 an ASME B18.2.2 machine
// screw nut, and a hex nut from 1/4) on the far side, with a plain washer
// and a lock washer between it and the part, all from `depth` along the
// hole, or from where it comes out of the solid. A blind or a tapped hole
// has nothing on its far side.
//
// What has no head stands with its top `offset` above the mouth, or the
// counterbore's floor: a set screw in a tapped hole; a pin, an insert, a
// press standoff or a stud in a hole made to take it, which it is the size
// of, a standoff's or stud's thin head flush; threaded rod; a retaining ring
// in a bore, at its top. A press nut's head stands on the face round the
// hole, and so does a PCB standoff's hexagon. A shoulder screw's head bears
// as a screw's does, its shoulder in a hole made to take it.
//
// It is one feature and one solid, every screw, washer and nut of it, in the
// part the holes are in; a bill of materials counts each of them apart.

/// The head a screw has, which says the standards it is made to.
public enum FastenerHead: String, CaseIterable, Identifiable, Hashable, Sendable {
    case socket, lowHead, cheese, pan, button, countersunk, raisedCountersunk, hex, flange

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .socket: "Socket Head Cap"
        case .lowHead: "Low Head Cap"
        case .cheese: "Cheese Head"
        case .pan: "Pan Head"
        case .button: "Button Head"
        case .countersunk: "Countersunk"
        case .raisedCountersunk: "Raised Countersunk"
        case .hex: "Hex Head"
        case .flange: "Hex Flange"
        }
    }

    /// Its standards, metric then inch, the one each is made to unless
    /// another is said first: each drive's, then the others. An inch
    /// cheese head is a fillister head.
    public var ids: [String] {
        switch self {
        case .socket: ["ISO4762", "ISO14579", "DIN912", "ASMEB18.3.1A"]
        case .lowHead: ["DIN7984", "DIN6912", "ASMEB18.3.1G"]
        case .cheese: ["ISO14580", "ISO1207", "ASMEB18.6.3.10B", "ASMEB18.6.3.10A"]
        case .pan: ["ISO7045", "ISO14583", "ISO1580", "ASMEB18.6.3.9B", "ASMEB18.6.3.9A"]
        case .button: ["ISO7380-1", "ISO7380-2", "ASMEB18.3.3A", "ASMEB18.3.3B"]
        case .countersunk: ["ISO10642", "ISO14581", "ISO7046", "ISO2009", "ISO14582", "ASMEB18.3.2", "ASMEB18.6.3.1B", "ASMEB18.6.3.1A"]
        case .raisedCountersunk: ["ISO7047", "ISO14584", "ISO2010", "ASMEB18.6.3.4B", "ASMEB18.6.3.4A"]
        case .hex: ["ISO4017", "ISO4014", "DIN933", "ASMEB18.2.1.6"]
        case .flange: ["ISO4162", "EN1662", "ISO15071", "ASMEB18.2.1.8"]
        }
    }

    /// The standard it is made to unless another is said: its first
    /// metric or inch one.
    public var standard: String { standard(inch: false) }
    public func standard(inch: Bool) -> String { standards(inch: inch).first?.id ?? ids[0] }

    /// The standards with this head there are tables for.
    public var standards: [FastenerStandard] { ids.compactMap(FastenerCatalog.standard) }
    /// Those in inches, or in millimeters.
    public func standards(inch: Bool) -> [FastenerStandard] { standards.filter { $0.isInch == inch } }

    public func drives(inch: Bool) -> [FastenerStandard.Drive] {
        var found = [FastenerStandard.Drive]()
        for standard in standards(inch: inch) where !found.contains(standard.drive) { found.append(standard.drive) }
        return found
    }

    /// Its first metric or inch standard with `drive`; nil where none has it.
    public func standard(drive: FastenerStandard.Drive, inch: Bool = false) -> String? {
        standards(inch: inch).first { $0.drive == drive }?.id
    }

    /// The head of a standard's screws; nil for what is not a screw with a
    /// head.
    public static func of(_ standard: String) -> FastenerHead? {
        guard let found = FastenerCatalog.standard(standard) else { return nil }
        return allCases.first { $0.ids.contains(found.id) }
    }
}

extension Feature.Fastener {
    /// What a fastener in a Hole feature's holes has with it.
    public struct InHoles: Codable, Hashable, Sendable {
        /// The Hole feature, by name, as a seat's solid is.
        public var hole: String
        /// A plain washer under the head.
        public var washer = false
        /// The plain washer's standard, where it is not the usual one under
        /// its head (`washerStandard(under:)`).
        public var washerStandard: String?
        /// A split lock washer under the head, on the plain one if there is one.
        public var lockWasher = false
        /// How far above where its head would bear it stands: room for
        /// what is not in the model. Of what has no head, how far its top
        /// stands above the mouth; less than nothing, below it.
        public var offset = 0.0
        /// What is on its far side; only a hole right through, not threaded, has it.
        public var nut: Nut?

        public init(hole: String) { self.hole = hole }
    }

    /// A nut on the far side of a hole, and the washers under it.
    public struct Nut: Codable, Hashable, Sendable {
        /// Its standard; nil for the usual one for the screw
        /// (`nutStandard(for:size:)`).
        public var standard: String?
        /// A plain washer against the part.
        public var washer = false
        /// The plain washer's standard, where it is not the usual one
        /// (`nutWasherStandard(for:)`).
        public var washerStandard: String?
        /// A split lock washer under the nut.
        public var lockWasher = false
        /// How far along the hole from its mouth the first of them bears;
        /// nil for where the hole comes out of the solid.
        public var depth: Double?

        public init() {}
    }

    /// The standards of the washers it is given unless others are said.
    public static let washerStandard = "ISO7089"
    public static let lockWasherStandard = "DIN127"

    /// The plain washer under a head of `standard` unless another is said:
    /// ISO 7092's small series under a cylinder head, which goes down into
    /// its counterbore, and ISO 7089 under any other; under an inch head,
    /// ASME's narrow plain washer under a cylinder head and its regular one
    /// under any other.
    public static func washerStandard(under standard: FastenerStandard) -> String {
        if standard.isInch { return standard.shape == .cylinderHead ? "ASMEB18.21.1.12A" : "ASMEB18.21.1.12B" }
        return standard.shape == .cylinderHead ? "ISO7092" : washerStandard
    }

    /// The plain washer under a nut on `standard`'s screw unless another is
    /// said: ISO 7089, or for an inch screw ASME's regular plain washer.
    public static func nutWasherStandard(for standard: FastenerStandard) -> String {
        standard.isInch ? "ASMEB18.21.1.12B" : washerStandard
    }

    /// The split lock washer `standard`'s screw is given: DIN 127 B, or for
    /// an inch screw ASME B18.21.1's regular one.
    public static func lockWasherStandard(for standard: FastenerStandard) -> String {
        standard.isInch ? "ASMEB18.21.1" : lockWasherStandard
    }

    /// The nut on `standard`'s screw of `size` unless another is said: ISO
    /// 4032; on an inch screw, an ASME B18.2.2 hex nut from 1/4, and a
    /// machine screw nut on a smaller one.
    public static func nutStandard(for standard: FastenerStandard, size: FastenerStandard.Size) -> String {
        guard standard.isInch else { return "ISO4032" }
        return size.diameter < 6.35 - 1e-6 ? "ASMEB18.2.2.1A" : "ASMEB18.2.2.4A"
    }

    /// Whether `standard` goes in a hole: anything but a nut, a washer, or a
    /// ring that goes round a shaft.
    public static func goesInHoles(_ standard: FastenerStandard) -> Bool {
        switch standard.shape.kind {
        case .nut, .washer: false
        case .ring: standard.shape == .internalRing
        default: true
        }
    }

    /// Whether `standard` has a head that bears on what it holds, which
    /// washers go under.
    public static func hasWashers(_ standard: FastenerStandard) -> Bool {
        standard.shape.kind == .screw && standard.shape != .shoulder && !standard.shape.isCountersunk
    }

    /// Whether `standard` comes out of a hole's far side, for a nut to go
    /// on: a screw's or a stud's thread, threaded rod, a standoff's
    /// threaded end; not a wood screw's point.
    public static func comesThrough(_ standard: FastenerStandard) -> Bool {
        (standard.shape.kind == .screw && standard.shape != .shoulder && !standard.isWood)
            || [.threadedRod, .pressStud, .pcbStandoff].contains(standard.shape)
    }

    /// One thing in each hole: a screw, a washer or a nut, where it
    /// stands along the hole.
    public struct Stacked: Hashable, Sendable {
        /// It alone: its standard, size and length.
        public var fastener: Feature.Fastener
        /// How far into the hole from its mouth its seat is (Fasteners.swift):
        /// less than nothing above the mouth.
        public var depth: Double
        /// Facing into the hole, as what is on its far side does: its +Z
        /// along the hole. Otherwise out of it, as the screw does.
        public var facesIn: Bool
    }

    /// What it puts in each of `hole`'s holes, from its head down: the
    /// screw, the washers under its head, and on the far side the washers
    /// and the nut, sized for the screw the hole is for. `exit` is how far
    /// along the hole from its mouth it comes out of the solid, which a
    /// nut not told its depth goes at.
    public func stack(in hole: Feature.Hole, exit: Double? = nil) throws -> [Stacked] {
        guard let holes else { throw KernelError("It is not in a Hole feature's holes.") }
        guard let found = FastenerCatalog.standard(standard) else { throw KernelError("There is no table for \(standard).") }
        let shape = found.shape
        guard Self.goesInHoles(found) else {
            switch shape.kind {
            case .nut: throw KernelError("\(found.code) is a nut: it goes on a screw's far side, nut = \"\(found.id)\".")
            case .washer: throw KernelError("\(found.code) is a washer: it goes under a screw's head, washer = \"\(found.id)\".")
            default: throw KernelError("\(found.code) goes round a shaft, not in a hole.")
            }
        }
        guard let row = Self.size(of: found, for: hole) else {
            let screw = hole.screw.map { "an \($0.name) screw" } ?? "a hole ⌀\(ScriptNumber.text(hole.diameter))"
            throw KernelError("\(found.code) has no size for \(screw).")
        }
        if shape == .setScrew, !hole.isTapped {
            throw KernelError("A set screw goes into a tapped hole.")
        }
        func part(_ id: String) throws -> (Feature.Fastener, Double) {
            // A metric wood screw's size has no M: its washer is the one
            // for the machine screw as wide.
            guard let standard = FastenerCatalog.standard(id),
                  let size = standard.size(row.name) ?? (found.isWood ? standard.size("M" + row.name) : nil) else {
                throw KernelError("\(FastenerCatalog.standard(id)?.code ?? id) has no size \(row.name).")
            }
            return (Feature.Fastener(standard: standard.id, size: size.name, length: 0), size.height)
        }
        var screw = self
        screw.holes = nil
        screw.seat = nil
        screw.placement = .identity
        screw.size = row.name
        if !shape.hasLength { screw.length = 0 }
        // Only a screw with a head that bears on what it holds has washers
        // under it.
        let headed = shape.kind == .screw && shape != .shoulder
        if holes.washer || holes.lockWasher {
            if shape.isCountersunk {
                throw KernelError("A countersunk head sits in its countersink: there is no washer under it.")
            }
            guard headed else { throw KernelError("\(found.code) has no head for a washer to go under.") }
        }
        // A headless thing's top stands at the mouth, or a counterbore's
        // floor, and a ring's in the bore.
        var at = hole.seatDepth - holes.offset + (shape == .internalRing ? row.height : 0)
        var stacked = [Stacked]()
        if headed {
            // Up from where the head bears: the washers, then the head. A
            // washer wider than the counterbore spans it, on the face round it.
            let plain = holes.washerStandard ?? Self.washerStandard(under: found)
            let lock = Self.lockWasherStandard(for: found)
            let under = holes.washer ? plain : holes.lockWasher ? lock : nil
            let width = under.flatMap { FastenerCatalog.standard($0)?.size(row.name)?.width }
            at = (width.map { !hole.takes(width: $0) } ?? false ? 0 : hole.seatDepth) - holes.offset
            if holes.washer {
                let (washer, height) = try part(plain)
                stacked.append(Stacked(fastener: washer, depth: at, facesIn: false))
                at -= height
            }
            if holes.lockWasher {
                let (washer, height) = try part(lock)
                stacked.append(Stacked(fastener: washer, depth: at, facesIn: false))
                at -= height
            }
        }
        stacked.insert(Stacked(fastener: screw, depth: at, facesIn: false), at: 0)
        guard let nut = holes.nut else { return stacked }
        // What comes out of the far side: a screw's or a stud's thread,
        // threaded rod, a standoff's threaded end.
        guard Self.comesThrough(found) else {
            throw KernelError("Nothing of \(found.code) comes out of the far side for a nut.")
        }
        guard hole.takesNut else {
            throw KernelError(hole.depth != nil ? "A blind hole has no far side for a nut." : "A tapped hole is the nut: there is none on its far side.")
        }
        let nutID = nut.standard ?? Self.nutStandard(for: found, size: row)
        guard let standard = FastenerCatalog.standard(nutID), standard.shape.kind == .nut else {
            throw KernelError("\(nutID) is not a nut.")
        }
        guard var far = nut.depth ?? exit else {
            throw KernelError("Where the hole comes out of the solid is not known: give its nut a depth.")
        }
        // Out from the far side: the washers, then the nut.
        if nut.washer {
            let (washer, height) = try part(nut.washerStandard ?? Self.nutWasherStandard(for: found))
            stacked.append(Stacked(fastener: washer, depth: far, facesIn: true))
            far += height
        }
        if nut.lockWasher {
            let (lock, height) = try part(Self.lockWasherStandard(for: found))
            stacked.append(Stacked(fastener: lock, depth: far, facesIn: true))
            far += height
        }
        stacked.append(Stacked(fastener: try part(standard.id).0, depth: far, facesIn: true))
        return stacked
    }

    /// The size of `standard` for `hole`: what the hole is made to take,
    /// where it is that standard or another of its kind; for what goes into
    /// a hole of its own, the size whose hole it is, or else the largest
    /// that goes into it; and for a screw, the one the hole is for, or
    /// where it names none, the largest that goes through it, a wood
    /// screw's the one whose own hole it is (`woodHole`), or else the
    /// largest whose hole it is no narrower than.
    public static func size(of standard: FastenerStandard, for hole: Feature.Hole) -> FastenerStandard.Size? {
        if let takes = hole.takes, let (made, row) = takes.resolved, made.shape.kind == standard.shape.kind,
           made.isWood == standard.isWood, let same = made.id == standard.id ? row : standard.size(row.name) {
            return same
        }
        if standard.shape.takesOwnHole {
            let across = { (size: FastenerStandard.Size) in standard.holeDiameter(size) ?? size.diameter }
            return standard.sizes.first { abs(across($0) - hole.diameter) < 0.05 }
                ?? standard.sizes.last { across($0) <= hole.diameter + 1e-6 }
        }
        if let screw = hole.screw {
            // Its thread, coarse or fine, where the standard has it; else
            // a size as wide.
            return standard.sizes.first { $0.name == screw.screwName || $0.name == screw.name }
                ?? standard.sizes.first { abs($0.diameter - screw.diameter) < 1e-6 && abs($0.pitch - screw.pitch) < 1e-6 }
                ?? standard.sizes.first { abs($0.diameter - screw.diameter) < 1e-6 }
        }
        if standard.isWood {
            let across = { (size: FastenerStandard.Size) in standard.woodHole(size, through: hole.depth == nil) ?? size.diameter }
            return standard.sizes.first { abs(across($0) - hole.diameter) < 0.05 }
                ?? standard.sizes.last { across($0) <= hole.diameter + 1e-6 }
        }
        return standard.sizes.last { $0.diameter <= hole.diameter + 1e-6 }
    }

    /// How far, in its diameters, a wood screw's point goes into what it
    /// is screwed into at the least: EN 1995-1-1's (Eurocode 5) least
    /// point-side penetration of a screw's thread, 6d.
    public static let woodPenetration = 6.0

    /// A length its screw is sold in that suits `hole`: through the nut and
    /// two threads past it; into a blind hole as deep as it goes but a
    /// thread; right through a tapped one; and through a clearance hole
    /// with no nut, one and a half diameters into what is beyond, a wood
    /// screw `woodPenetration` diameters into what it is screwed into. A set
    /// screw or a pin is as long as the hole is deep and no longer; a
    /// shoulder at least as long; threaded rod is cut to the length. Nil
    /// where it cannot be told: no table, a standoff, which stands as high
    /// as it is wanted, or nowhere known for the hole to end.
    public func suggestedLength(in hole: Feature.Hole, exit: Double?) -> Double? {
        guard let stack = try? stack(in: hole, exit: exit), let screw = stack.first?.fastener,
              let (standard, row) = try? screw.resolved(), standard.shape.hasLength else { return nil }
        let shape = standard.shape
        let lengths = standard.lengths(of: row)
        guard !lengths.isEmpty || shape == .threadedRod else { return nil }
        // Where its length is measured from: under the head, or for a
        // countersunk screw or what has no head, its top.
        let under = stack[0].depth
        let end = hole.depth ?? exit
        switch shape {
        case .pressStandoff, .pcbStandoff:
            return nil
        case .setScrew, .dowelPin, .springPin:
            guard let end else { return nil }
            return lengths.last { $0 <= end - under + 1e-9 } ?? lengths.first
        case .shoulder:
            guard let end else { return nil }
            return lengths.first { $0 >= end - under - 1e-9 } ?? lengths.last
        default:
            break
        }
        let far = stack.filter(\.facesIn)
        let reach: Double
        if let last = far.last, let (_, nutRow) = try? last.fastener.resolved() {
            reach = last.depth + nutRow.height + 2 * row.pitch - under
        } else if let depth = hole.depth {
            let most = depth - row.pitch - under
            if shape == .threadedRod { return max(1, most.rounded(.down)) }
            return lengths.last { $0 <= most + 1e-9 } ?? lengths.first
        } else if let exit {
            // Into what is beyond: a machine screw a diameter and a half, a
            // wood screw's thread `woodPenetration` diameters.
            let into = hole.isTapped ? 0 : standard.isWood ? Self.woodPenetration * row.diameter : 1.5 * row.diameter
            reach = exit - under + into
        } else {
            return nil
        }
        if shape == .threadedRod { return max(1, reach.rounded(.up)) }
        return lengths.first { $0 >= reach - 1e-9 } ?? lengths.last
    }
}

/// What `fasten` puts in holes, as its tool asks it.
public enum FastenedKind: String, CaseIterable, Identifiable, Hashable, Sendable {
    case screw, woodScrew, setScrew, shoulder, rod, pin, insert, ring

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .screw: "Screw"
        case .woodScrew: "Wood Screw"
        case .setScrew: "Set Screw"
        case .shoulder: "Shoulder Screw"
        case .rod: "Threaded Rod"
        case .pin: "Pin"
        case .insert: "Insert or Standoff"
        case .ring: "Retaining Ring"
        }
    }

    /// What `standard` is, as `fasten` puts it in holes; nil for what does
    /// not go in a hole.
    public init?(_ standard: FastenerStandard) {
        guard Feature.Fastener.goesInHoles(standard) else { return nil }
        switch standard.shape.kind {
        case .screw: self = standard.isWood ? .woodScrew : standard.shape == .shoulder ? .shoulder : .screw
        case .setScrew: self = .setScrew
        case .rod: self = .rod
        case .pin: self = .pin
        case .insert: self = .insert
        case .ring: self = .ring
        case .nut, .washer: return nil
        }
    }

    /// Its standards.
    public var standards: [FastenerStandard] { FastenerCatalog.standards.filter { Self($0) == self } }
}

extension Feature.Fastener {
    /// Whether `hole` is made for what it puts in it: a set screw's is
    /// tapped; a pin's, an insert's, a shoulder's or a ring's is the size
    /// of the hole one of its sizes goes into; a wood screw's is made to
    /// take it, its pilot or its shank's clearance; a screw's or a rod's
    /// is for a screw, tapped or to go through, not one made to take a pin.
    public func suits(_ hole: Feature.Hole) -> Bool {
        guard let found = FastenerCatalog.standard(standard), let row = Self.size(of: found, for: hole) else { return false }
        if found.shape == .setScrew { return hole.isTapped }
        if found.isWood {
            // Made to take it: its pilot, or the clearance for its shank.
            guard let (made, _) = hole.takes?.resolved, made.isWood,
                  let across = found.woodHole(row, through: hole.depth == nil) else { return false }
            return abs(across - hole.diameter) < 0.05
        }
        if found.shape.takesOwnHole {
            return found.holeDiameter(row).map { abs($0 - hole.diameter) < 0.05 } ?? false
        }
        return hole.takes == nil
    }

    /// `hole` drilled for what it puts in it (`Hole.fit`), at the size
    /// nearest the screw, pin or insert it was made for.
    public func fitted(_ hole: Feature.Hole) throws -> Feature.Hole {
        guard let found = FastenerCatalog.standard(standard) else { throw KernelError("There is no table for \(standard).") }
        let was = hole.screw?.diameter ?? hole.takes?.resolved?.1.diameter ?? hole.diameter
        guard let row = found.sizes.min(by: { abs($0.diameter - was) < abs($1.diameter - was) }) else {
            throw KernelError("\(found.code) has no sizes.")
        }
        var sized = self
        sized.holes = nil
        sized.size = row.name
        var made = hole
        try made.fit(sized)
        return made
    }
}

extension Feature.Hole {
    /// The screw it is for: the one its clearance or its thread names, or
    /// that its diameter is the clearance or the tap drill of.
    public var screw: ThreadSize? { HoleRecipe(guessing: self).thread }

    /// Whether it is made for inch hardware: for an inch screw, by its
    /// thread or its clearance, or to take what an inch standard has.
    public var isInch: Bool {
        if let takes { return takes.resolved?.0.isInch ?? false }
        return screw?.isInch ?? false
    }

    /// Whether it is threaded: tapped, or drilled at a tap drill with the
    /// thread left unsaid.
    public var isTapped: Bool {
        if thread != nil { return true }
        guard clearance == nil, takes == nil else { return false }
        let recipe = HoleRecipe(guessing: self)
        return recipe.thread != nil && recipe.fit == .tapped
    }

    /// Whether a screw in it comes out on its far side, where a nut goes:
    /// it goes right through and is not threaded.
    public var takesNut: Bool { depth == nil && !isTapped }

    /// How far below its mouth a screw's head bears: on a counterbore's
    /// floor, and otherwise at the mouth.
    public var seatDepth: Double {
        switch mouth {
        case let .counterbore(_, depth), let .counterdrill(_, depth, _): depth
        case .plain, .countersink: 0
        }
    }

    /// Whether something `width` across goes down into its counterbore
    /// (or counterdrill), to bear on the floor; a hole with neither has no
    /// floor below its mouth, and takes anything.
    public func takes(width: Double) -> Bool {
        switch mouth {
        case let .counterbore(across, _), let .counterdrill(across, _, _): width <= across + 1e-9
        case .plain, .countersink: true
        }
    }

    /// How wide each hole is where it starts: across its counterbore,
    /// countersink or counterdrill, or itself.
    public var rimDiameter: Double {
        switch mouth {
        case let .counterbore(across, _), let .counterdrill(across, _, _), let .countersink(across, _): max(across, diameter)
        case .plain: diameter
        }
    }

    /// How far along each hole from its mouth (`mouths`, going `into` the
    /// solid) it comes out of the solid: the deepest its own wall goes
    /// within its radius, on `mesh`, whose faces `isOwn` says are this
    /// hole's. Nil for a hole none of whose wall is found.
    public func exits(mouths: [SIMD3<Double>], into: SIMD3<Double>, mesh: DimensionalMesh, isOwn: (UInt32) -> Bool) -> [Double?] {
        let way = simd_normalize(into)
        let reach = diameter / 2 * 1.02 + 1e-3
        var own = [SIMD3<Double>]()
        for vertex in mesh.vertices where isOwn(vertex.faceID) { own.append(SIMD3<Double>(vertex.position)) }
        return mouths.map { mouth in
            var deepest: Double?
            for point in own {
                let along = simd_dot(point - mouth, way)
                guard simd_length(point - mouth - along * way) <= reach else { continue }
                deepest = max(deepest ?? along, along)
            }
            return deepest
        }
    }

    /// Where each hole's mouth is on the solid it was drilled into, for one
    /// that starts where it goes in: the nearest to `places`, on its
    /// sketch's plane, that its own faces come. A place none of whose wall
    /// is found stays where it is.
    func mouths(under places: [SIMD3<Double>], into: SIMD3<Double>, mesh: DimensionalMesh, isOwn: (UInt32) -> Bool) -> [SIMD3<Double>] {
        let way = simd_normalize(into)
        let reach = rimDiameter / 2 * 1.02 + 1e-3
        let own = mesh.vertices.filter { isOwn($0.faceID) }.map { SIMD3<Double>($0.position) }
        return places.map { place in
            let nearest = own.compactMap { point -> Double? in
                let along = simd_dot(point - place, way)
                return simd_length(point - place - along * way) <= reach ? along : nil
            }.min()
            return nearest.map { place + $0 * way } ?? place
        }
    }

    /// Where a hole goes into a solid.
    struct Entry {
        /// How far from its sketch's plane.
        var depth: Double
        /// How far above that its cut is open, so that no skin is left over
        /// a mouth in a face that is not square to it.
        var clear: Double

        func isAlike(_ other: Entry) -> Bool { abs(depth - other.depth) < 1e-9 && abs(clear - other.clear) < 1e-9 }
    }

    /// Where the hole at each of `centers` of its sketch goes into `solid`:
    /// the first of the solid that anything of its rim meets, going the way
    /// it is drilled from the sketch's plane. None for one that meets
    /// nothing, and the plane itself for one that starts inside.
    func entries(at centers: [SIMD2<Double>], on plane: Placement, of solid: KernelSolid) throws -> [Entry?] {
        let (mesh, topology) = try Kernel.mesh(solid)
        let way = (isReversed ? 1.0 : -1.0) * plane.zAxis
        let rim = rimDiameter / 2
        let slack = 1e-3
        // Its axis, and round it halfway out and at its rim: a face with a
        // hole in its middle already is met by the rest.
        var spots = [SIMD2<Double>.zero]
        for (count, radius) in [(8, rim / 2), (24, rim * 0.999)] {
            for index in 0..<count {
                let angle = 2 * Double.pi * Double(index) / Double(count)
                spots.append(radius * SIMD2(cos(angle), sin(angle)))
            }
        }
        // The planes of the flat faces met, as the kernel has them: a mesh
        // is too coarse to put a mouth exactly on one.
        var planes = [UInt32: (origin: SIMD3<Double>, normal: SIMD3<Double>)?]()
        func flat(_ face: UInt32) -> (origin: SIMD3<Double>, normal: SIMD3<Double>)? {
            if let known = planes[face] { return known }
            let found = topology.kernelID(ofFace: Int(face)).flatMap { try? Kernel.facePlane(solid, faces: [$0], called: "the face") }
            planes[face] = .some(found)
            return found
        }
        // The first triangle met from a point, and whether it is met from
        // behind: going out of the solid.
        func meets(_ from: SIMD3<Double>, _ way: SIMD3<Double>) -> (distance: Float, face: UInt32, isOut: Bool)? {
            let ray = DimensionalRay(origin: SIMD3<Float>(from), direction: SIMD3<Float>(way))
            guard let hit = mesh.firstTriangle(along: ray) else { return nil }
            let corners = (0..<3).map { mesh.vertices[Int(mesh.indices[hit.triangle * 3 + $0])] }
            let (a, b, c) = (corners[0].position, corners[1].position, corners[2].position)
            return (hit.distance, corners[0].faceID, simd_dot(simd_cross(b - a, c - a), ray.direction) > 0)
        }
        return centers.map { center in
            var first: Entry?
            for spot in spots {
                let from = plane.place(SIMD3(center.x + spot.x, center.y + spot.y, 0))
                guard let hit = meets(from - slack * way, way) else { continue }
                if hit.isOut {
                    // It started inside, if it is out both ways. If not, it
                    // went in unseen, down the seam between two triangles or
                    // along an edge of the solid: the rest say where.
                    if meets(from - slack * way, -way)?.isOut == true { return Entry(depth: 0, clear: 0) }
                    continue
                }
                var entry = Entry(depth: Double(hit.distance) - slack, clear: 0.1 + rim / 20)
                if let face = flat(hit.face) {
                    let square = simd_dot(face.normal, way)
                    if abs(square) > 1e-9 { entry.depth = simd_dot(face.origin - from, face.normal) / square }
                    if abs(square) > 1 - 1e-9 { entry.clear = 0 }
                }
                entry.depth = max(entry.depth, 0)
                if first.map({ entry.depth < $0.depth - 1e-9 }) ?? true { first = entry }
            }
            return first
        }
    }
}

extension DocumentContents {
    /// The Hole feature a fastener in holes is in, and its hole.
    public func holeFeature(of fastener: Feature.Fastener) -> (feature: Feature, hole: Feature.Hole)? {
        guard let name = fastener.holes?.hole, let found = features.first(where: { $0.name == name }),
              case let .hole(hole) = found.kind else { return nil }
        return (found, hole)
    }

    /// The fasteners in the holes of the Hole feature `drilled`.
    public func fasteners(inHolesOf drilled: Feature) -> [Feature] {
        features.filter { feature in
            guard case let .fastener(fastener) = feature.kind else { return false }
            return fastener.holes?.hole == drilled.name
        }
    }

    /// What a fastener feature is called where nobody has called it
    /// anything: what it is, "M6×20 ISO 4762", and in a Hole feature's
    /// holes, sized by them, how many there are, "M4×12 ISO 4762 ×4". Nil
    /// for anything else, and for a fastener in holes there is no telling
    /// the size of, which is then called by its name.
    public func automaticLabel(of feature: Feature) -> String? {
        guard case let .fastener(fastener) = feature.kind else { return nil }
        guard fastener.holes != nil else { return fastener.label(count: 1) }
        guard let (_, hole) = holeFeature(of: fastener),
              let screw = try? fastener.stack(in: hole, exit: 0).first else { return nil }
        return screw.fastener.label(count: holeCount(of: hole))
    }

    /// Gives every feature the label it has where nobody has called it
    /// anything, as the document now is (`Feature.automaticLabel`): a
    /// fastener's follows its size, length, standard and holes. Done after
    /// each change, and when a document is read.
    public mutating func nameFasteners() {
        for index in features.indices {
            let said = automaticLabel(of: features[index])
            if features[index].automaticLabel != said { features[index].automaticLabel = said }
        }
    }

    /// How many holes a Hole feature drills: one at each circle, arc and
    /// point of its sketch.
    public func holeCount(of hole: Feature.Hole) -> Int {
        guard case let .sketch(sketch)? = feature(hole.sketch)?.kind else { return 0 }
        return Feature.Hole.centers(in: sketch).count
    }

    /// Each kind of thing a fastener puts in holes, and how many of it:
    /// what a bill of materials counts. Its screws alone, one, for a
    /// fastener that is not in holes or whose holes cannot be worked out.
    public func fastenerItems(of fastener: Feature.Fastener) -> [(fastener: Feature.Fastener, count: Int)] {
        guard fastener.holes != nil else { return [(fastener, 1)] }
        guard let (_, hole) = holeFeature(of: fastener),
              // A nut not told its depth goes where the hole comes out,
              // which only the solid says; what is counted is the same.
              let stack = try? fastener.stack(in: hole, exit: 0) else { return [(fastener, 1)] }
        let count = max(holeCount(of: hole), 1)
        // The same washer under the head and the nut is one thing to buy.
        var items = [(fastener: Feature.Fastener, count: Int)]()
        for each in stack {
            if let index = items.firstIndex(where: { BOMItem.fastenerKey($0.fastener) == BOMItem.fastenerKey(each.fastener) }) {
                items[index].count += count
            } else {
                items.append((each.fastener, count))
            }
        }
        return items
    }
}

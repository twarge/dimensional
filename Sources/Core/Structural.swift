// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

extension Feature {
    /// What works out how far parts bend and how hard they are stressed:
    /// the study itself, a face held, or a load put on faces. None makes a
    /// solid; what the study finds is in `Evaluation.structural`.
    ///
    /// One kind of feature for the three, so that the history has one more
    /// kind and not three: see `docs/design/stress.md`.
    public enum Structural: Codable, Hashable, Sendable {
        case study(StructuralStudy)
        case fixture(Fixture)
        case load(Load)
        /// How two parts that touch hold each other, where it is not as the
        /// study says of all of them.
        case contact(Contact)
    }

    /// How two parts that touch hold each other where they do, in a stress
    /// study: bonded, unless the study or a contact of its own says not.
    public struct Contact: Codable, Hashable, Sendable {
        public enum Kind: String, CaseIterable, Codable, Sendable, Identifiable {
            /// Glued: nothing slides or comes apart.
            case bonded
            /// Pressed together they bear on each other and slide freely,
            /// and pulled they come apart: only a pressure crosses.
            case frictionless
            /// Pressed together they hold as if bonded, and pulled they
            /// come apart: no tension crosses.
            case noTension

            public var id: String { rawValue }
            public var title: String {
                switch self {
                case .bonded: "Bonded"
                case .frictionless: "Frictionless"
                case .noTension: "No Tension"
                }
            }

            public var help: String {
                switch self {
                case .bonded: "Glued where they touch: nothing slides or comes apart."
                case .frictionless: "Pressed together they bear on each other and slide freely; pulled, they come apart. Only a pressure crosses."
                case .noTension: "Pressed together they hold as if glued; pulled, they come apart. No tension crosses."
                }
            }
        }

        /// The two features that name the parts: each part is whatever
        /// that feature's solid has become by the end of the history.
        public var parts: [UUID]
        public var kind = Kind.bonded

        public init(parts: [UUID], kind: Kind = .bonded) {
            self.parts = parts
            self.kind = kind
        }
    }

    /// A linear static study of the parts as they stand: every part, every
    /// fixture and every load in the history, with parts that touch bonded
    /// unless it says otherwise, and warmed by a heat study if it says so.
    public struct StructuralStudy: Codable, Hashable, Sendable {
        /// What the parts are colored by.
        public enum Quantity: String, CaseIterable, Codable, Sendable, Identifiable {
            case vonMises, maxPrincipal, minPrincipal, displacement, dx, dy, dz, safety
            /// The most von Mises stress a point reaches over a shock or a
            /// drop, or three standard deviations of it in a vibration.
            case peak
            /// How hard a point is shaken, in g: the most over a shock, or
            /// its standard deviation in a vibration.
            case acceleration

            public var id: String { rawValue }
            public var title: String {
                switch self {
                case .vonMises: "von Mises Stress"
                case .maxPrincipal: "Largest Principal Stress"
                case .minPrincipal: "Smallest Principal Stress"
                case .displacement: "Displacement"
                case .dx: "Displacement X"
                case .dy: "Displacement Y"
                case .dz: "Displacement Z"
                case .safety: "Factor of Safety"
                case .peak: "Peak von Mises Stress"
                case .acceleration: "Peak Acceleration"
                }
            }

            /// What it is called in a study of `analysis`, where it means
            /// something else there: a vibration's are standard deviations,
            /// and a mode's are of its shape and so of no size.
            public func title(in analysis: Analysis) -> String {
                switch (analysis, self) {
                case (.vibration, .peak): "von Mises Stress, 3σ"
                case (.vibration, .acceleration): "Acceleration, RMS"
                case (.vibration, .displacement): "Displacement, RMS"
                case (.vibration, .dx): "Displacement X, RMS"
                case (.vibration, .dy): "Displacement Y, RMS"
                case (.vibration, .dz): "Displacement Z, RMS"
                case (.vibration, .safety): "Factor of Safety, 3σ"
                case (.modes, .vonMises): "von Mises Stress, Relative"
                case (.modes, .displacement): "Displacement, Relative"
                case (.shock, .vonMises), (.drop, .vonMises): "von Mises Stress Then"
                case (.shock, .displacement), (.drop, .displacement): "Displacement Then"
                default: title
                }
            }

            /// Whether it is a stress, in MPa, rather than a length or a ratio.
            public var isStress: Bool { self == .vonMises || self == .maxPrincipal || self == .minPrincipal || self == .peak }
            public var isDisplacement: Bool { self == .displacement || self == .dx || self == .dy || self == .dz }
        }

        /// What is asked of the parts: how the loads strain them, how they
        /// ring, or what a shock, a vibration or a drop does to them.
        public var analysis = Analysis.stress
        /// How many cells the longest side of the parts is cut into.
        public var resolution = 96
        /// m/s² every part is pulled by: gravity, say, which is (0, 0, -9.81).
        public var acceleration = SIMD3<Double>.zero
        public var quantity = Quantity.vonMises
        /// How many times its real size the displacement is drawn; nil
        /// for whatever makes the largest a twentieth of the parts' size.
        public var exaggeration: Double?
        /// Whether the parts are drawn where the loads move them.
        public var deformed = true
        /// Whether where the stress is past what a part's material yields
        /// at is marked, in red stripes over whatever the parts are
        /// colored by.
        public var marksYield = true
        /// The factor of safety the parts are to keep: a part may be
        /// stressed to its yield strength over this, and is marked where it
        /// is stressed more. One asks only that nothing yields.
        public var safetyFactor = 1.0
        /// Whether, where the parts are drawn moved, they are drawn as they
        /// were too, faint and see-through, to tell how far they went.
        public var ghost = true
        /// Whether the parts are drawn see-through, with what of them is
        /// at the worst end of what they are colored by (`highest`) solid
        /// inside them: bounded by the surface where it is at the level
        /// that share begins, and by the parts' own faces beyond it.
        public var isosurface = false
        /// How much of the parts is shown as at the worst end of what they
        /// are colored by, from 0 to 1: the most stressed, the most moved,
        /// or for a factor of safety the least safe. Ringed on them, or with
        /// `isosurface` drawn solid inside them. A share of the parts, by
        /// the study's nodes, and not of the colors' range: at a sharp
        /// inside corner the largest is one node that reads high.
        public var highest = Self.standardHighest
        /// How the results are looked at, once they have been: the camera,
        /// and where the parts are cut open. Nothing is solved or colored
        /// by it. See `StudyView`.
        public var view: StudyView?
        /// How parts that touch hold each other, where no contact of the
        /// study's own says otherwise: bonded unless it says.
        public var contact = Contact.Kind.bonded
        /// The heat study whose temperatures warm the parts, each growing by
        /// its material's expansion: nil for none.
        public var heat: UUID?
        /// °C at which the parts are free of stress, as they were put
        /// together; nil for the heat study's ambient.
        public var stressFreeAt: Double?
        /// The parts it is of: bodies, parts and instances, each with all
        /// that is in it. None is every part there is, and whatever is
        /// added later. What is left out is not cut into cells, holds
        /// nothing and bears nothing.
        public var parts: [UUID] = []

        // What moves the parts in a study of how they move (see Dynamics.swift).

        /// How many modes are found: the parts' own, for a modes study, and
        /// those a shock or a vibration is worked out by.
        public var modeCount = 10
        /// The mode shown, from 1.
        public var mode = 1
        /// The way the base moves, for a shock or a vibration.
        public var direction = SIMD3<Double>(0, 0, 1)
        /// The share of critical damping added to each mode, over what its
        /// materials lose: joints, mounts, air.
        public var damping = 0.02
        /// How warm the parts are as they ring or are shaken, °C: plastics'
        /// stiffness and loss change with it.
        public var temperature = 20.0
        public var pulse = Pulse.halfSine
        /// The pulse's peak, in g, and how long it lasts, in ms.
        public var peak = 50.0
        public var duration = 11.0
        /// A shock response spectrum to work from instead of a pulse:
        /// (Hz, g), the peak an oscillator of each frequency reaches.
        public var spectrum: [SIMD2<Double>] = []
        /// The base's acceleration spectral density, (Hz, g²/Hz).
        public var psd = Self.standardPSD
        /// How far the parts fall, in mm, and the way they fall.
        public var height = 1000.0
        public var down = SIMD3<Double>(0, 0, -1)
        /// The moment shown of a shock or a drop, in ms from when it
        /// begins; nil for the moment the stress is greatest.
        public var time: Double?
        /// Whether the parts are drawn moving: a mode swinging, a shock or
        /// a drop played over and over.
        public var animates = true

        public init() {}

        public init(_ analysis: Analysis) {
            self.analysis = analysis
            quantity = analysis.standardQuantity
            if analysis != .stress { resolution = 48 }
        }

        public static let resolutions = 16...256
        /// The share of the parts `highest` is unless it is set: a tenth.
        public static let standardHighest = 0.1
        /// The least and the most `highest` may be.
        public static let highestShares = 0.001...1.0
        /// Standard gravity, m/s².
        public static let gravity = 9.80665
    }

    /// One thing a fixture, a load or heat is on: a part whole, or some of
    /// its faces. The faces are named as that solid has them, which is why
    /// the solid is said with them: another solid, or what an instance
    /// shows again, may have faces of the same names.
    public struct Loaded: Codable, Hashable, Sendable {
        /// The feature that names the part: the part is whatever that
        /// feature's solid has become by the end of the history.
        public var part: UUID
        /// The faces of the part it is on; none for the whole part, which
        /// to a fixture or a load is every face it has.
        public var faces: [FaceReference]

        public init(part: UUID, faces: [FaceReference] = []) {
            self.part = part
            self.faces = faces
        }

        /// Whether it is the part whole.
        public var isWhole: Bool { faces.isEmpty }
    }

    /// Parts held still, each whole or by some of its faces.
    public struct Fixture: Codable, Hashable, Sendable {
        public enum Kind: String, CaseIterable, Codable, Sendable, Identifiable {
            /// In every direction.
            case fixed
            /// Only square to the face, which slides in its own plane: a
            /// part on a frictionless floor, or a plane of symmetry. For a
            /// flat face square to x, y or z.
            case roller

            public var id: String { rawValue }
            public var title: String {
                switch self {
                case .fixed: "Fixed"
                case .roller: "Roller or Symmetry"
                }
            }
        }

        /// What it holds, in the order chosen.
        public var on: [Loaded]
        public var kind = Kind.fixed

        public init(on: [Loaded], kind: Kind = .fixed) {
            self.on = on
            self.kind = kind
        }

        /// Faces of one part; with none, the part whole.
        public init(part: UUID, faces: [FaceReference], kind: Kind = .fixed) {
            self.init(on: [Loaded(part: part, faces: faces)], kind: kind)
        }
    }

    /// What is put on parts, each whole or on some of its faces.
    public struct Load: Codable, Hashable, Sendable {
        public enum Kind: Codable, Hashable, Sendable {
            /// Newtons, all told, spread evenly over the faces' area.
            case force(SIMD3<Double>)
            /// MPa, pushing into each face along its own normal; less than
            /// nothing pulls.
            case pressure(Double)
        }

        /// What it is on, in the order chosen.
        public var on: [Loaded]
        public var kind: Kind

        public init(on: [Loaded], kind: Kind = .force(SIMD3(0, 0, -100))) {
            self.on = on
            self.kind = kind
        }

        /// Faces of one part; with none, the part whole.
        public init(part: UUID, faces: [FaceReference], kind: Kind = .force(SIMD3(0, 0, -100))) {
            self.init(on: [Loaded(part: part, faces: faces)], kind: kind)
        }
    }

    /// Part of a structural study, and no solid.
    public var isStructural: Bool {
        if case .structural = kind { true } else { false }
    }

    /// A thermal or a structural study, or what either takes: no solid.
    public var isStudy: Bool { isThermal || isStructural }
}

// A study is opened to be worked in, as a drawing is, and one is open at a
// time, of heat or of stress: the one whose results are on the parts, which
// is the one that is not hidden. What a study is solved with is its own: a
// stress study's fixtures and loads, a heat study's heat, each written in
// its study's braces (`Feature.inStudy`), so that two studies of the same
// parts are held and loaded each in its own way.

extension Feature {
    /// A stress study itself, and not a fixture or a load.
    public var isStressStudy: Bool {
        if case .structural(.study) = kind { true } else { false }
    }

    /// A heat study itself, and not the heat put into it.
    public var isHeatStudy: Bool {
        if case .thermal = kind { true } else { false }
    }

    /// A study itself, of heat or of stress, and not what it is solved with.
    public var isStudyHead: Bool { isStressStudy || isHeatStudy }

    /// What a study is solved with: a fixture, a load, or heat.
    public var isCondition: Bool { isStudy && !isStudyHead }

    /// Whether `study` is the kind of study this is solved in: a fixture
    /// or a load in a stress study, heat in a heat study.
    public func isCondition(of study: Feature) -> Bool {
        isCondition && (isStructural ? study.isStressStudy : study.isHeatStudy)
    }

    /// The study among `features` that is open: the first that is neither
    /// suppressed nor hidden.
    public static func openStudy(in features: [Feature]) -> Feature? {
        features.first { $0.isStudyHead && !$0.isSuppressed && !$0.isHidden }
    }

    /// The stress study among `features` that is open.
    public static func openStressStudy(in features: [Feature]) -> Feature? {
        openStudy(in: features).flatMap { $0.isStressStudy ? $0 : nil }
    }

    /// The stress study that is solved: the open one, or with none open
    /// the first that is not suppressed, whose results are kept off the
    /// parts until it is opened.
    public static func stressStudy(in features: [Feature]) -> Feature? {
        openStressStudy(in: features) ?? features.first { $0.isStressStudy && !$0.isSuppressed }
    }

    /// The heat study that is solved, likewise; with none open, the one
    /// the stress study that is solved takes its temperatures from, if it
    /// takes them from one.
    public static func heatStudy(in features: [Feature]) -> Feature? {
        if let open = openStudy(in: features), open.isHeatStudy { return open }
        if let stress = stressStudy(in: features), case let .structural(.study(study)) = stress.kind, let heat = study.heat,
           let found = features.first(where: { $0.id == heat && $0.isHeatStudy && !$0.isSuppressed }) {
            return found
        }
        return features.first { $0.isHeatStudy && !$0.isSuppressed }
    }
}

extension DocumentContents {
    /// The study that is open, while one is.
    public var openStudy: Feature? { Feature.openStudy(in: features) }

    /// The stress study that is open, while one is.
    public var openStressStudy: Feature? { Feature.openStressStudy(in: features) }

    /// The stress study that is solved, open or not.
    public var stressStudy: Feature? { Feature.stressStudy(in: features) }

    /// The heat study that is solved, open or not.
    public var heatStudy: Feature? { Feature.heatStudy(in: features) }

    /// The study `feature` is solved in, for a fixture, a load or heat.
    public func study(of feature: Feature) -> Feature? {
        guard feature.isCondition, let id = feature.inStudy else { return nil }
        return self.feature(id).flatMap { feature.isCondition(of: $0) ? $0 : nil }
    }

    /// What `study` is solved with, in the order of the history.
    public func conditions(of study: UUID) -> [Feature] {
        features.filter { $0.isCondition && $0.inStudy == study }
    }

    /// Opens the study `id` and shuts every other; with nil, shuts them all.
    public mutating func openStudy(_ id: UUID?) {
        for index in features.indices where features[index].isStudyHead {
            features[index].isHidden = features[index].id != id
        }
    }

    /// Opens the stress study `id` and shuts every other study.
    public mutating func openStressStudy(_ id: UUID?) { openStudy(id) }

    /// Shuts all but one study where a change since `before` has left more
    /// than one open: the one the change opened stays.
    public mutating func keepOneStudyOpen(since before: DocumentContents) {
        let open = features.filter { $0.isStudyHead && !$0.isSuppressed && !$0.isHidden }
        guard open.count > 1 else { return }
        let was = Set(before.features.filter { $0.isStudyHead && !$0.isSuppressed && !$0.isHidden }.map(\.id))
        openStudy((open.last { !was.contains($0.id) } ?? open[0]).id)
    }

    /// Shuts all but the first study that is open: a document written
    /// when a heat study and a stress study could both be.
    public mutating func keepOneStudyOpen() {
        let open = features.filter { $0.isStudyHead && !$0.isSuppressed && !$0.isHidden }
        if open.count > 1 { openStudy(open[0].id) }
    }

    /// Gives each fixture, load and heat that is in no study, or in one
    /// that is gone, to a study of its kind: the open one, or else the one
    /// that is solved. With no such study it stays as it is, in none. And
    /// sets each after its study and that study's others, in the part the
    /// study is in, which is where its braces are.
    public mutating func keepConditionsInStudies() {
        let stress = stressStudy?.id, heat = heatStudy?.id
        for index in features.indices where features[index].isCondition {
            if study(of: features[index]) == nil {
                features[index].inStudy = features[index].isStructural ? stress : heat
            }
        }
        for study in features where study.isStudyHead {
            let held = conditions(of: study.id)
            guard !held.isEmpty else { continue }
            let ids = Set(held.map(\.id))
            guard let at = features.firstIndex(where: { $0.id == study.id }) else { continue }
            let after = features[(at + 1)...].prefix(held.count)
            if after.map(\.id) == held.map(\.id), held.allSatisfy({ $0.container == study.container }) { continue }
            features.removeAll { ids.contains($0.id) }
            guard let place = features.firstIndex(where: { $0.id == study.id }) else { continue }
            features.insert(contentsOf: held.map { condition in
                var condition = condition
                condition.container = study.container
                return condition
            }, at: place + 1)
        }
    }

    /// What goes with `ids` when they are deleted: what each study among
    /// them is solved with.
    public func conditions(deletedWith ids: Set<UUID>) -> Set<UUID> {
        Set(features.filter { feature in feature.isCondition && feature.inStudy.map(ids.contains) == true }.map(\.id))
    }
}

extension DocumentContents {
    /// What a study calls the part `id` names: the body it is in, by the
    /// body's own name, which is what the sidebar calls it; a part or an
    /// instance by its own.
    public func partName(of id: UUID) -> String {
        body(containing: id)?.label ?? feature(id)?.label ?? "Missing"
    }
}

extension Feature {
    /// The parts a study is of, where it chooses them: none for every
    /// part. Nil for what is no study.
    public var studiedParts: [UUID]? {
        get {
            switch kind {
            case let .structural(.study(study)): study.parts
            case let .thermal(study): study.parts
            default: nil
            }
        }
        set {
            guard let parts = newValue else { return }
            switch kind {
            case var .structural(.study(study)): study.parts = parts; kind = .structural(.study(study))
            case var .thermal(study): study.parts = parts; kind = .thermal(study)
            default: break
            }
        }
    }
}

extension Feature.Structural {
    /// What a fixture or a load is on; nothing for a study or a contact.
    public var on: [Feature.Loaded] {
        get {
            switch self {
            case .study, .contact: return []
            case let .fixture(fixture): return fixture.on
            case let .load(load): return load.on
            }
        }
        set {
            switch self {
            case .study, .contact: break
            case var .fixture(fixture): fixture.on = newValue; self = .fixture(fixture)
            case var .load(load): load.on = newValue; self = .load(load)
            }
        }
    }

    /// Whether it is what a study is solved with, on parts of its own: a
    /// fixture, a load or a contact, and not the study.
    public var isOnParts: Bool {
        if case .study = self { false } else { true }
    }

    /// Every part it is on: a fixture's or a load's, a contact's two.
    public var parts: [UUID] {
        switch self {
        case .study: return []
        case .fixture, .load:
            var found = [UUID]()
            for loaded in on where !found.contains(loaded.part) { found.append(loaded.part) }
            return found
        case let .contact(contact): return contact.parts
        }
    }

    /// The faces it is on, of whichever part.
    public var faces: [FaceReference] { on.flatMap(\.faces) }

    /// The same with its part and faces put through `part` and `face`.
    func mapping(part: (UUID) -> UUID, face: (FaceReference) -> FaceReference) -> Feature.Structural {
        switch self {
        case var .study(study):
            // The heat study it is warmed by, as a part is followed.
            study.heat = study.heat.map(part)
            study.parts = study.parts.map(part)
            return .study(study)
        case var .contact(contact):
            contact.parts = contact.parts.map(part)
            return .contact(contact)
        case .fixture, .load:
            var mapped = self
            mapped.on = on.map { Feature.Loaded(part: part($0.part), faces: $0.faces.map(face)) }
            return mapped
        }
    }

    public var title: String {
        switch self {
        case let .study(study): study.analysis == .stress ? "Structural Study" : "\(study.analysis.title) Study"
        case .fixture: "Fixture"
        case .load: "Load"
        case .contact: "Contact"
        }
    }

    public var symbol: Symbol {
        switch self {
        case let .study(study): Symbol(system: study.analysis == .stress ? "square.stack.3d.down.forward" : study.analysis.symbol)
        case let .fixture(fixture): fixture.kind == .fixed ? "pin" : "circle.bottomhalf.filled"
        case let .load(load):
            if case .pressure = load.kind { "arrow.down.to.line.compact" } else { "arrow.down" }
        case .contact: "square.on.square.dashed"
        }
    }
}

/// How a plastic's stiffness and loss change with how fast it is strained
/// and how warm it is: its complex modulus,
///
///   E*(ω, T) = E_g (1 − Σ_k w_k / (1 + (iωτ_k(T))^a_k)),
///
/// a sum of Cole–Cole relaxations. Each takes a share w_k of the glassy
/// modulus E_g away where it is strained slower than it relaxes, ωτ_k < 1,
/// and loses most where ωτ_k = 1. Its breadth a_k, from 0 to 1, is how
/// many decades of frequency it spreads over: 1 is a single relaxation
/// time, less a spread of them. Each is causal, so the stiffening with
/// frequency follows from the loss, d ln E′/d ln ω ≈ 2η/π where the loss
/// varies slowly (Kramers–Kronig). τ_k moves with temperature as an
/// Arrhenius process, with its own activation energy, or, for a glass
/// transition, as Williams, Landel and Ferry's universal shift above it,
/// carried on below it with the same slope. E_g is set so that E′ at 1 Hz
/// and 23 °C is the material's Young's modulus.
public struct Viscoelasticity: Sendable, Hashable {
    /// One transition.
    public struct Relaxation: Sendable, Hashable {
        /// °C at which it relaxes once a second: where ωτ = 1 at 1 Hz.
        public var celsius: Double
        /// kJ/mol, how fast it speeds up as the plastic warms; nil for a
        /// glass transition, which speeds up as Williams, Landel and Ferry
        /// say.
        public var activation: Double?
        /// The Cole–Cole exponent: 1 a single relaxation time, smaller
        /// broader.
        public var breadth: Double
        /// The share of the glassy modulus it takes away.
        public var share: Double

        public init(_ celsius: Double, activation: Double? = nil, breadth: Double, share: Double) {
            self.celsius = celsius
            self.activation = activation
            self.breadth = breadth
            self.share = share
        }

        /// ln(τ(T)/τ(T_k)).
        func shift(celsius t: Double) -> Double {
            let (kelvin, own) = (t + 273.15, celsius + 273.15)
            if let activation { return activation * 1e3 / Viscoelasticity.gas * (1 / kelvin - 1 / own) }
            let (c1, c2) = (17.44, 51.6)
            if kelvin >= own { return -Foundation.log(10) * c1 * (kelvin - own) / (c2 + kelvin - own) }
            // Below it, an Arrhenius shift with the slope Williams, Landel
            // and Ferry's has at the transition.
            return Foundation.log(10) * c1 * own * own / c2 * (1 / kelvin - 1 / own)
        }
    }

    public var relaxations: [Relaxation]
    /// The frequency, Hz, and temperature, °C, its Young's modulus is for.
    public static let reference = (hz: 1.0, celsius: 23.0)
    /// J/(mol·K).
    static let gas = 8.314

    public init(_ relaxations: [Relaxation]) {
        self.relaxations = relaxations
    }

    /// E*/E_g at `hz` and `celsius`.
    func glassy(hz: Double, celsius: Double) -> (real: Double, imaginary: Double) {
        var (real, imaginary) = (1.0, 0.0)
        for r in relaxations {
            // ln (ωτ)^a, with ωτ = 1 at 1 Hz and its own temperature.
            let u = r.breadth * (Foundation.log(Swift.max(hz, 1e-300)) + r.shift(celsius: celsius))
            let (c, s) = (Foundation.cos(Double.pi * r.breadth / 2), Foundation.sin(Double.pi * r.breadth / 2))
            // w / (1 + z), z = e^u (c + i s); far from it, as 1/z or 1 − z.
            let term: (Double, Double)
            if u > 40 {
                term = (Foundation.exp(-u) * c, -Foundation.exp(-u) * s)
            } else if u < -40 {
                term = (1 - Foundation.exp(u) * c, -Foundation.exp(u) * s)
            } else {
                let z = Foundation.exp(u)
                let (a, b) = (1 + z * c, z * s)
                let d = a * a + b * b
                term = (a / d, -b / d)
            }
            real -= r.share * term.0
            imaginary -= r.share * term.1
        }
        return (real, imaginary)
    }

    /// Its stiffness at `hz` and `celsius` over its Young's modulus, and
    /// its loss factor there.
    public func response(hz: Double, celsius: Double) -> (storage: Double, loss: Double) {
        let reference = glassy(hz: Self.reference.hz, celsius: Self.reference.celsius).real
        let (real, imaginary) = glassy(hz: hz, celsius: celsius)
        return (real / reference, imaginary / real)
    }

    /// (Hz, E′/E, η) from 0.1 Hz to 1 MHz, ten to a decade, at `celsius`:
    /// what the kernel interpolates between.
    public func table(celsius: Double) -> [[Double]] {
        (-10...60).map { step in
            let hz = Foundation.pow(10, Double(step) / 10)
            let (storage, loss) = response(hz: hz, celsius: celsius)
            return [hz, storage, loss]
        }
    }
}

extension StockMaterial {
    /// Poisson's ratio: how much it thins across as it is stretched.
    /// Typical handbook figures at room temperature, for the grade in
    /// `grade`.
    public var poissonsRatio: Double {
        if let optical { return optical.poisson }
        return switch self {
        case .delrin, .blackDelrin: 0.35
        case .peek: 0.40
        case .aluminum: 0.33
        case .polyimide: 0.41
        case .alumina: 0.22
        case .glass: 0.206
        case .nSF11: 0.257
        case .pmma: 0.37
        case .fusedSilica: 0.17
        case .quartz: 0.17
        case .silicon: 0.22
        case .copper: 0.34
        case .nylon: 0.39
        case .abs: 0.35
        case .ptfe: 0.46
        case .steel, .stainlessSteel: 0.29
        case .brass: 0.31
        case .castIron: 0.26
        // Along the grain and across it, as a plank is loaded.
        case .wood: 0.37
        default: preconditionFailure("\(self) is in opticalGlasses")
        }
    }

    /// MPa: where it begins to yield, the 0.2 % proof stress, for the
    /// metals and the plastics that yield; for what breaks before it
    /// yields (glass, ceramics, silicon), a stress to design to in
    /// tension, well under what it breaks at.
    public var yieldStrength: Double {
        if let optical { return optical.strength }
        return switch self {
        case .delrin, .blackDelrin: 69
        case .peek: 98
        case .aluminum: 276
        case .polyimide: 86
        case .alumina: 300
        case .glass: 40
        case .nSF11: 40
        case .pmma: 60
        case .fusedSilica: 50
        case .quartz: 50
        case .silicon: 120
        case .copper: 70
        case .nylon: 82
        case .abs: 40
        case .ptfe: 23
        case .steel: 370
        case .stainlessSteel: 215
        case .brass: 310
        // Breaks in tension near 207 MPa without yielding.
        case .castIron: 140
        // Along the grain: about what it crushes at, and half what it
        // bends to breaking at.
        case .wood: 50
        default: preconditionFailure("\(self) is in opticalGlasses")
        }
    }

    /// Its loss factor η: the share of the energy it springs back with
    /// that a cycle of straining it turns into heat, over 2π, which makes
    /// a part of it alone ring with a Q of 1/η. Typical figures at room
    /// temperature, small strains and audio frequencies, an order of
    /// magnitude: the metals, glass and wood after Cremer and Heckl's
    /// *Structure-Borne Sound*. A plastic's is its `viscoelasticity`'s at
    /// 1 kHz and 20 °C; how parts ring takes it at their own frequency and
    /// temperature. As a part rings in a vacuum, held by nothing that
    /// rubs: an assembly's joints, mounts and air lose far more.
    public var lossFactor: Double {
        if let viscoelasticity { return viscoelasticity.response(hz: 1000, celsius: 20).loss }
        if let optical { return optical.isMetal ? 1e-5 : 1e-3 }
        return switch self {
        case .aluminum: 1e-4
        case .alumina: 1e-4
        case .glass, .nSF11: 1e-3
        case .fusedSilica, .quartz, .silicon: 1e-6
        case .copper: 2e-3
        case .steel: 2e-4
        case .stainlessSteel, .brass: 5e-4
        // The graphite flakes in it rub: what cast iron is chosen for.
        case .castIron: 0.01
        case .wood: 0.01
        case .delrin, .blackDelrin, .peek, .polyimide, .pmma, .nylon, .abs, .ptfe: 0.02
        default: preconditionFailure("\(self) is in opticalGlasses")
        }
    }

    /// How a plastic's stiffness and loss change with how fast it is
    /// strained and how warm it is; nil for what barely changes, whose
    /// Young's modulus and loss factor hold at every frequency here. Each
    /// is a few transitions, typical of the grade's dynamic mechanical
    /// analyses: where each is at 1 Hz, how it moves with temperature,
    /// how broad it is and how much stiffness it takes away (see
    /// Viscoelasticity and docs/design/dynamics.md). Its Young's modulus
    /// is what it is strained at 1 Hz and 23 °C.
    public var viscoelasticity: Viscoelasticity? {
        typealias R = Viscoelasticity.Relaxation
        return switch self {
        // β, its ester side groups turning, and its glass transition.
        case .pmma: Viscoelasticity([R(15, activation: 80, breadth: 0.35, share: 0.5), R(118, breadth: 0.62, share: 0.495)])
        // The rubber's glass transition, a broad background, and the
        // styrene–acrylonitrile's glass transition.
        case .abs: Viscoelasticity([R(-85, breadth: 0.35, share: 0.1), R(30, activation: 100, breadth: 0.15, share: 0.3), R(112, breadth: 0.65, share: 0.58)])
        // γ, its amorphous part's glass transition, and α, its crystals'.
        case .delrin, .blackDelrin: Viscoelasticity([R(-75, activation: 85, breadth: 0.3, share: 0.25), R(95, activation: 110, breadth: 0.3, share: 0.62)])
        // γ, β and its glass transition, dry as molded: water taken up
        // from the air brings that down to room temperature.
        case .nylon: Viscoelasticity([R(-140, activation: 40, breadth: 0.3, share: 0.1), R(-60, activation: 60, breadth: 0.25, share: 0.2), R(65, activation: 200, breadth: 0.3, share: 0.5)])
        // γ, its crystals untwisting at 19 °C and coming apart at 30 °C,
        // hardly sooner when strained faster, a background and its glass
        // transition.
        case .ptfe: Viscoelasticity([
            R(-100, activation: 70, breadth: 0.3, share: 0.2), R(19, activation: 1000, breadth: 0.3, share: 0.25),
            R(30, activation: 1000, breadth: 0.3, share: 0.15), R(70, activation: 100, breadth: 0.15, share: 0.15), R(125, breadth: 0.4, share: 0.2),
        ])
        // β and its glass transition, its crystals holding a quarter of its
        // stiffness past it.
        case .peek: Viscoelasticity([R(-50, activation: 60, breadth: 0.25, share: 0.1), R(155, breadth: 0.5, share: 0.65)])
        // γ, β and its glass transition.
        case .polyimide: Viscoelasticity([R(-100, activation: 50, breadth: 0.25, share: 0.08), R(150, activation: 120, breadth: 0.2, share: 0.25), R(380, breadth: 0.5, share: 0.55)])
        default: nil
        }
    }

    /// Whether it breaks before it yields, so that its largest tension
    /// matters more than its von Mises stress.
    public var isBrittle: Bool {
        if optical != nil { return true }
        return switch self {
        case .alumina, .glass, .nSF11, .pmma, .fusedSilica, .quartz, .silicon, .castIron: true
        default: false
        }
    }
}

extension PartMaterial {
    /// How its stiffness and loss change with how fast it is strained and
    /// how warm it is: those of the one of the app's own it follows
    /// (`relaxation`), and nil for what barely changes.
    public var viscoelasticity: Viscoelasticity? { self.relaxation?.viscoelasticity }

    /// Its stiffness strained at `hz` and `celsius`, over its Young's
    /// modulus, and its loss factor there.
    public func response(hz: Double, celsius: Double) -> (storage: Double, loss: Double) {
        viscoelasticity?.response(hz: hz, celsius: celsius) ?? (1, self.lossFactor)
    }

    /// Its complex modulus strained at `hz` and `celsius`, over its Young's
    /// modulus: its storage and its loss modulus.
    public func modulus(hz: Double, celsius: Double) -> (real: Double, imaginary: Double) {
        let (storage, loss) = response(hz: hz, celsius: celsius)
        return (storage, storage * loss)
    }
}

/// What a structural study found: how far every node of the grid moved and
/// how hard it is stressed, and each part's worst.
/// What a part is drawn with in a stress study that is shown
/// (`StructuralAnalysis.drawing(of:body:marksYield:)`): each vertex's
/// color, how near yield it is, how near the most stressed tenth, and the
/// mesh as the loads move it.
public struct PartDrawing: Sendable {
    public var shades: [Float]
    public var yielding: [Float]
    public var highest: [Float]
    public var mesh: DimensionalMesh
}

public struct StructuralAnalysis: Sendable {
    public struct Body: Sendable, Identifiable {
        /// The feature whose solid it is.
        public var id: UUID
        public var label: String
        public var material: PartMaterial?
        public var elements: Int
        /// MPa.
        public var maxStress: Double?
        /// mm.
        public var maxDisplacement: Double?
        public var minSafety: Double?
        /// MPa.
        public var yieldStrength: Double
        public var isHeld: Bool
        /// g: the most it is shaken by a shock, or a vibration's RMS.
        public var maxAcceleration: Double? = nil
        /// A vibration's von Mises stress, RMS, MPa.
        public var rmsStress: Double? = nil
        /// Whether it breaks rather than yields: judged by its largest
        /// principal stress against `yieldStrength`, its strength in
        /// tension, and not by von Mises.
        public var isBrittle = false
        /// Its largest principal stress, MPa: the most it is pulled.
        public var maxPrincipal: Double? = nil

        /// What it is judged by: its yield or strength, and how.
        public var strength: Strength { Strength(stress: yieldStrength, isBrittle: isBrittle) }
    }

    /// What a part may bear, and by which stress that is told: von Mises
    /// for what yields, the largest principal stress for what breaks.
    public struct Strength: Sendable, Equatable {
        /// MPa: a yield, or a strength in tension.
        public var stress: Double
        public var isBrittle = false

        public init(stress: Double, isBrittle: Bool = false) {
            self.stress = stress
            self.isBrittle = isBrittle
        }

        /// The stress at `point` this is set against: its von Mises, or
        /// where it breaks, the most it is pulled, and nothing where it is
        /// only squeezed. Where it moves, the most it reaches.
        public func judged(_ point: Point) -> Double {
            if let envelope = point.envelope { return envelope }
            return isBrittle ? Swift.max(point.principal.0, 0) : point.vonMises
        }
    }

    /// What one point of the model does: how far it moves, in mm, and its
    /// stress, in MPa: xx, yy, zz, yz, xz, xy.
    public struct Point: Sendable {
        public var displacement: SIMD3<Double>
        public var stress: [Double]
        /// In a study of how the parts move: the most von Mises stress the
        /// point reaches (three standard deviations, in a vibration), MPa,
        /// and how hard it is shaken, g.
        public var envelope: Double?
        public var acceleration: Double?

        public init(displacement: SIMD3<Double>, stress: [Double], envelope: Double? = nil, acceleration: Double? = nil) {
            self.displacement = displacement
            self.stress = stress
            self.envelope = envelope
            self.acceleration = acceleration
        }

        /// The stress a factor of safety is taken against: the most it
        /// reaches, where it moves.
        public var worst: Double { envelope ?? vonMises }

        public var vonMises: Double {
            let s = stress
            return (0.5 * (pow(s[0] - s[1], 2) + pow(s[1] - s[2], 2) + pow(s[2] - s[0], 2))
                + 3 * (s[3] * s[3] + s[4] * s[4] + s[5] * s[5])).squareRoot()
        }

        /// σ₁ ≥ σ₂ ≥ σ₃.
        public var principal: (Double, Double, Double) {
            StructuralAnalysis.eigenvalues(stress)
        }
    }

    public var study: UUID
    /// What the study asked: stress, or how the parts move.
    public var kind = Feature.StructuralStudy.Analysis.stress
    public var bodies: [Body] = []
    public var grid = ThermalAnalysis.Grid(origin: .zero, spacing: 1, cells: SIMD3(0, 0, 0))
    /// For each node, x running fastest: its displacement in mm, x, y, z,
    /// then its stress in MPa, xx, yy, zz, yz, xz, xy; NaN for a node of no
    /// element.
    public var nodes: [Float] = []
    /// For a study of how the parts move, two more numbers for each node:
    /// its `Point.envelope` and `Point.acceleration`; NaN for none.
    public var extras: [Float] = []
    /// What a study of how the parts move found, all of it: `nodes` and
    /// `extras` are what of it is shown.
    public var dynamics: Dynamics?
    /// The mode shown, from 0; the moment shown, s, and whether it is the
    /// one the stress is greatest at.
    public var shownMode = 0
    public var shownTime: Double?
    public var isWorstMoment = true
    /// Each cell's part, from 1 in `bodies`; 0 for none.
    public var cellBodies: [UInt16] = []
    public var maxStress: Double?
    public var maxStressAt: SIMD3<Double>?
    /// Where the share of the parts at the worst end of what they are
    /// colored by (`highestShare`) begins, in what they are colored by,
    /// and where that falls among the colors (`shade(_:)`): see
    /// `findHighest()`.
    public var highestFrom: Double?
    public var highestShade: Float?
    /// How many of the nodes in the parts are of each thousandth of the
    /// colors, from the mildest: what a share of the parts is read off,
    /// and what a level on the legend says of how much is beyond it.
    public var shadeCounts: [Int] = []
    /// The share of the parts shown as at the worst end, ringed or solid:
    /// the study's `highest`, as it is shown.
    public var highestShare = Feature.StructuralStudy.standardHighest
    /// Whether that share is drawn solid inside the parts, which are then
    /// see-through, rather than ringed on them: the study's `isosurface`.
    public var showsVolume = false
    public var minStress: Double?
    public var minStressAt: SIMD3<Double>?
    public var maxDisplacement: Double?
    public var maxDisplacementAt: SIMD3<Double>?
    /// Newtons put on, all told, and what the fixtures push back with.
    public var applied = SIMD3<Double>.zero
    public var reaction = SIMD3<Double>.zero
    public var iterations = 0
    public var residual = 0.0
    public var converged = false
    public var levels = 0
    public var problem: String?
    /// Whether it was solved: not where it stands for a study whose results
    /// for the parts as they are now are still to be found, apart from the
    /// build (StudySolving.swift), and has only what is known before that.
    public var isSolved = true
    public var notes: [String] = []
    /// What the parts are colored by, and the range of it the colors
    /// are spread over.
    public var quantity = Feature.StructuralStudy.Quantity.vonMises
    public var range: ClosedRange<Double>?
    /// How many times their real size the displacements are drawn, where
    /// the parts are drawn moved; nil where they are not.
    public var exaggeration: Double?
    /// Whether the parts are drawn by it: the study is shown and found
    /// something.
    public var isShown = false
    /// Which of its bodies each part of the model is, by the part's id,
    /// numbered as `shades(of:body:)` takes them: for drawing it on parts
    /// it is not drawn on, as a picture of it is.
    public var partBodies: [Int: Int] = [:]
    /// The parts of the model it is not of, by their ids, where the study
    /// chooses its parts: drawn faint while it is open, and left out of a
    /// picture of it.
    public var leftOut: Set<Int> = []
    /// New whenever what it draws on the parts would be: what was found,
    /// or how it is shown.
    public var drawn: UInt64 = 0
    /// Whether where the parts are past yield is marked: the study's own
    /// setting, as it is shown.
    public var marksYield = true
    /// The factor of safety the study asks the parts to keep: what they
    /// are marked by, and what the least they have is told against.
    public var safetyFactor = 1.0

    public static let perNode = 9

    public init(study: UUID) {
        self.study = study
    }

    public func body(_ id: UUID) -> Body? { bodies.first { $0.id == id } }

    /// The smallest factor of safety of any part.
    public var minSafety: Double? { bodies.compactMap(\.minSafety).min() }

    /// Whether some part has less of a factor of safety than the study
    /// asks for: with one asked, whether it yields.
    public var isOverstressed: Bool { minSafety.map { $0 < safetyFactor } ?? false }

    /// Whether anything of the parts as they are drawn is marked as
    /// stressed more than it may be. The largest stress is a node's, and
    /// at a sharp inside corner that node lies just off the surface: the
    /// least factor of safety can then be under what is asked with no
    /// stretch of the surface over it, and nothing marked.
    public var isMarked = false

    /// What the point `point` of the model does, between the nodes of the
    /// cell it is in; nil where none of them is in a part.
    public func point(at point: SIMD3<Double>) -> Point? {
        nodes.withUnsafeBufferPointer { nodes in
            extras.withUnsafeBufferPointer { extras in
                Self.point(at: point, grid: grid, nodes: nodes, extras: extras)
            }
        }
    }

    /// `point(at:)`, from `nodes` and `extras` as they lie in memory: for
    /// many threads to look up at once, which reaching into the arrays
    /// themselves would have wait on one another.
    static func point(
        at point: SIMD3<Double>, grid: ThermalAnalysis.Grid, nodes: UnsafeBufferPointer<Float>, extras: UnsafeBufferPointer<Float>
    ) -> Point? {
        guard !nodes.isEmpty else { return nil }
        let n = grid.cells
        let m = SIMD3(n.x + 1, n.y + 1, n.z + 1)
        let at = (point - grid.origin) / grid.spacing
        var low = SIMD3<Int>(0, 0, 0)
        var part = SIMD3<Double>.zero
        for axis in 0..<3 {
            let clamped = Swift.min(Swift.max(at[axis], 0), Double(n[axis]))
            low[axis] = Swift.min(Int(clamped), n[axis] - 1)
            part[axis] = clamped - Double(low[axis])
        }
        // The node's nine numbers: its displacement, then its stress.
        var displacement = SIMD3<Double>.zero
        var stress = SIMD8<Double>.zero
        let hasExtras = extras.count == nodes.count / perNode * 2
        var more = SIMD2<Double>.zero
        var weight = 0.0
        for corner in 0..<8 {
            var index = low
            var share = 1.0
            for axis in 0..<3 {
                let high = (corner >> axis) & 1 == 1
                if high { index[axis] += 1 }
                share *= high ? part[axis] : 1 - part[axis]
            }
            let node = index.x + m.x * (index.y + m.y * index.z)
            let base = node * perNode
            guard !nodes[base].isNaN else { continue }
            // Even a corner the point is nowhere near says something, where
            // no nearer one does.
            let w = Swift.max(share, 1e-6)
            displacement += w * SIMD3(Double(nodes[base]), Double(nodes[base + 1]), Double(nodes[base + 2]))
            for k in 0..<6 { stress[k] += w * Double(nodes[base + 3 + k]) }
            if hasExtras { more += w * SIMD2(Double(extras[2 * node]), Double(extras[2 * node + 1])) }
            weight += w
        }
        guard weight > 0 else { return nil }
        stress /= weight
        more /= weight
        return Point(
            displacement: displacement / weight, stress: [stress[0], stress[1], stress[2], stress[3], stress[4], stress[5]],
            envelope: hasExtras && !more.x.isNaN ? more.x : nil, acceleration: hasExtras && !more.y.isNaN ? more.y : nil
        )
    }

    /// A quantity at a point, given the yield of what the point is in for
    /// a factor of safety.
    public static func value(_ quantity: Feature.StructuralStudy.Quantity, of point: Point, yield: Double) -> Double {
        value(quantity, of: point, strength: Strength(stress: yield))
    }

    /// A quantity at a point, given what the point is in may bear, for a
    /// factor of safety: against its von Mises stress, or where it is
    /// brittle, the most it is pulled.
    public static func value(_ quantity: Feature.StructuralStudy.Quantity, of point: Point, strength: Strength) -> Double {
        if quantity == .safety {
            let judged = strength.judged(point)
            return judged > 0 ? Swift.min(strength.stress / judged, 1e6) : 1e6
        }
        return switch quantity {
        case .vonMises: point.vonMises
        case .maxPrincipal: point.principal.0
        case .minPrincipal: point.principal.2
        case .displacement: simd_length(point.displacement)
        case .dx: point.displacement.x
        case .dy: point.displacement.y
        case .dz: point.displacement.z
        case .safety: 1e6
        case .peak: point.worst
        case .acceleration: point.acceleration ?? 0
        }
    }

    /// What the node `node` does; nil for a node of no part.
    func nodePoint(_ node: Int) -> Point? {
        let base = node * Self.perNode
        guard base + Self.perNode <= nodes.count, !nodes[base].isNaN else { return nil }
        let hasExtras = extras.count == nodes.count / Self.perNode * 2
        let envelope = hasExtras ? Double(extras[2 * node]) : .nan
        let acceleration = hasExtras ? Double(extras[2 * node + 1]) : .nan
        return Point(
            displacement: SIMD3(Double(nodes[base]), Double(nodes[base + 1]), Double(nodes[base + 2])),
            stress: (3..<9).map { Double(nodes[base + $0]) },
            envelope: envelope.isNaN ? nil : envelope, acceleration: acceleration.isNaN ? nil : acceleration
        )
    }

    /// The eigenvalues of a symmetric stress, largest first.
    static func eigenvalues(_ s: [Double]) -> (Double, Double, Double) {
        let (a, b, c, d, e, f) = (s[0], s[1], s[2], s[3], s[4], s[5]) // xx yy zz yz xz xy
        let p1 = f * f + e * e + d * d
        let q = (a + b + c) / 3
        if p1 < 1e-24 * Swift.max(1, q * q) {
            let sorted = [a, b, c].sorted(by: >)
            return (sorted[0], sorted[1], sorted[2])
        }
        let p2 = pow(a - q, 2) + pow(b - q, 2) + pow(c - q, 2) + 2 * p1
        let p = (p2 / 6).squareRoot()
        // B = (A − qI)/p; r = det(B)/2.
        let (ba, bb, bc, bd, be, bf) = ((a - q) / p, (b - q) / p, (c - q) / p, d / p, e / p, f / p)
        let det = ba * (bb * bc - bd * bd) - bf * (bf * bc - bd * be) + be * (bf * bd - bb * be)
        let r = Swift.min(Swift.max(det / 2, -1), 1)
        let phi = acos(r) / 3
        let first = q + 2 * p * cos(phi)
        let third = q + 2 * p * cos(phi + 2 * .pi / 3)
        return (first, 3 * q - first - third, third)
    }

    /// What the part a cell counted from 1 in `bodies` is may bear, and how
    /// that is told.
    public func strength(ofBody index: Int?) -> Strength {
        guard let index, bodies.indices.contains(index - 1) else {
            return bodies.first?.strength
                ?? Strength(stress: Structural.assumed.yieldStrength, isBrittle: Structural.assumed.isBrittle)
        }
        return bodies[index - 1].strength
    }

    /// Where a value falls in the range the colors are spread over, from 0
    /// to 1. A factor of safety is colored the other way: small is red.
    public func shade(_ value: Double) -> Float {
        guard let range, range.upperBound - range.lowerBound > 1e-12 else { return 0.5 }
        let t = Float(Swift.min(Swift.max((value - range.lowerBound) / (range.upperBound - range.lowerBound), 0), 1))
        return quantity == .safety ? 1 - t : t
    }

    /// Each vertex of a part's mesh, colored by the quantity shown; -1
    /// where nothing says. `body` is the part's place in `bodies`, from 1.
    public func shades(of mesh: DimensionalMesh, body: Int?) -> [Float] {
        let strength = strength(ofBody: body)
        return mesh.vertices.map { vertex in
            guard let found = point(at: SIMD3<Double>(vertex.position)) else { return -1 }
            return shade(Self.value(quantity, of: found, strength: strength))
        }
    }

    /// The von Mises stress at each vertex of a part's mesh as a part of
    /// what the part may bear, which is its yield strength over the factor
    /// of safety asked: more than one is too much, and with a factor of one
    /// is past yield. Nothing, where nothing says. No more than a few times
    /// over, which is as much as it takes to say on which side of the line
    /// a point between two is.
    public func yielding(of mesh: DimensionalMesh, body: Int?) -> [Float] {
        let strength = strength(ofBody: body)
        let allowed = strength.stress / Swift.max(safetyFactor, 1)
        guard allowed > 0 else { return [] }
        return mesh.vertices.map { vertex in
            guard let found = point(at: SIMD3<Double>(vertex.position)) else { return 0 }
            return Float(Swift.min(strength.judged(found) / allowed, 4))
        }
    }

    /// Whether the parts show where they are most stressed, ringing that
    /// share of them (`highestShare`): while they are colored by a stress,
    /// or by the factor of safety it leaves, and not by how far they move
    /// or how hard they are shaken; and not while that share is drawn
    /// solid inside them instead.
    public var ringsHighest: Bool {
        problem == nil && !showsVolume && !quantity.isDisplacement && quantity != .acceleration && (highestShade ?? 0) > 0
    }

    /// Whether a share of the parts is picked out at all, ringed or solid:
    /// where the legend offers to say how much.
    public var picksHighest: Bool {
        ringsHighest || (problem == nil && showsVolume && highestShade != nil)
    }

    /// Where a vertex of shade `shade` stands against where the share at
    /// the worst end begins: one where it begins, more within it, running
    /// evenly with the colors between vertices for the ring to fall where
    /// it does (`DimensionalPart.highest`). Zero where nothing says.
    static func highest(ofShade shade: Float, from: Float) -> Float {
        shade < 0 ? 0 : Swift.min(shade / from, 4)
    }

    /// Each vertex of a part's mesh against where the share of the parts at
    /// the worst end begins: one or more is in that share. See
    /// `highest(ofShade:from:)`.
    public func highest(of mesh: DimensionalMesh, body: Int? = nil) -> [Float] {
        highest(ofShades: shades(of: mesh, body: body))
    }

    /// The same, of vertices whose shades are known already.
    public func highest(ofShades shades: [Float]) -> [Float] {
        guard let from = highestShade, from > 0 else { return [] }
        return shades.map { Self.highest(ofShade: $0, from: from) }
    }

    /// How much of the parts is beyond the shade `shade`, toward the worst
    /// end: from the histogram of the nodes (`shadeCounts`), into the
    /// thousandth it falls in as far as it reaches.
    public func share(beyondShade shade: Float) -> Double {
        let total = shadeCounts.reduce(0, +)
        guard total > 0 else { return 0 }
        let bins = shadeCounts.count
        let at = Double(Swift.min(Swift.max(shade, 0), 1)) * Double(bins)
        let bin = Swift.min(Int(at), bins - 1)
        let beyond = shadeCounts[(bin + 1)...].reduce(0, +)
        let into = Double(bin + 1) - at
        return (Double(beyond) + Double(shadeCounts[bin]) * into) / Double(total)
    }

    /// The value at a shade: what the colors say there.
    public func value(atShade shade: Float) -> Double? {
        guard let range else { return nil }
        let t = Double(Swift.min(Swift.max(shade, 0), 1))
        return range.lowerBound + (range.upperBound - range.lowerBound) * (quantity == .safety ? 1 - t : t)
    }

    /// What a part's mesh is drawn with, each vertex looked up once, on as
    /// many threads as there are cores: the same as `shades(of:body:)`,
    /// `yielding(of:body:)` where `marksYield`, `highest(of:)` where the
    /// parts are ringed (`ringsHighest`), and `deformed(_:)`, in a fraction
    /// of the time those take one after another, which on fine cells is
    /// seconds.
    public func drawing(of mesh: DimensionalMesh, body: Int?, marksYield: Bool) -> PartDrawing {
        let count = mesh.vertices.count
        let strength = strength(ofBody: body)
        let allowed = marksYield ? strength.stress / Swift.max(safetyFactor, 1) : 0
        let from = ringsHighest ? highestShade ?? 0 : 0
        let scale = exaggeration ?? 0
        let grid = grid
        var shades = [Float](repeating: -1, count: count)
        var yielding = [Float](repeating: 0, count: allowed > 0 ? count : 0)
        var highest = [Float](repeating: 0, count: from > 0 ? count : 0)
        var moved = mesh
        func each(_ buffers: DrawingBuffers) {
            // Each thread writes vertices of its own, and only reads the
            // rest: the compiler is told so.
            let chunks = Swift.max(1, Swift.min(count / 2048, ProcessInfo.processInfo.activeProcessorCount * 4))
            DispatchQueue.concurrentPerform(iterations: chunks) { chunk in
                let b = buffers
                for index in count * chunk / chunks ..< count * (chunk + 1) / chunks {
                    let at = SIMD3<Double>(b.vertices[index].position)
                    guard let found = Self.point(at: at, grid: grid, nodes: b.nodes, extras: b.extras) else { continue }
                    b.shades[index] = shade(Self.value(quantity, of: found, strength: strength))
                    if allowed > 0 { b.yielding[index] = Float(Swift.min(strength.judged(found) / allowed, 4)) }
                    if from > 0 { b.highest[index] = Self.highest(ofShade: b.shades[index], from: from) }
                    if scale > 0 { b.vertices[index].position = SIMD3<Float>(at + found.displacement * scale) }
                }
            }
        }
        nodes.withUnsafeBufferPointer { nodes in
            extras.withUnsafeBufferPointer { extras in
                shades.withUnsafeMutableBufferPointer { shades in
                    yielding.withUnsafeMutableBufferPointer { yielding in
                        highest.withUnsafeMutableBufferPointer { highest in
                            moved.vertices.withUnsafeMutableBufferPointer { vertices in
                                each(DrawingBuffers(
                                    nodes: nodes, extras: extras, shades: shades, yielding: yielding, highest: highest,
                                    vertices: vertices
                                ))
                            }
                        }
                    }
                }
            }
        }
        return PartDrawing(shades: shades, yielding: yielding, highest: highest, mesh: moved)
    }

    private struct DrawingBuffers: @unchecked Sendable {
        let nodes: UnsafeBufferPointer<Float>
        let extras: UnsafeBufferPointer<Float>
        let shades: UnsafeMutableBufferPointer<Float>
        let yielding: UnsafeMutableBufferPointer<Float>
        let highest: UnsafeMutableBufferPointer<Float>
        let vertices: UnsafeMutableBufferPointer<DimensionalVertex>
    }

    /// The surface inside the parts where the quantity shown is `value`:
    /// each cell of a part cut into six tetrahedra, and each of those by
    /// the plane the value lies on between its corners. Its triangles face
    /// the way the quantity falls, and share no vertex: it is drawn flat.
    public func isosurface(at value: Double) -> DimensionalMesh {
        var mesh = DimensionalMesh(vertices: [], indices: [])
        let n = grid.cells
        guard !nodes.isEmpty, cellBodies.count == grid.count else { return mesh }
        let m = SIMD3(n.x + 1, n.y + 1, n.z + 1)
        // What each node has of the quantity; for a factor of safety its
        // von Mises stress, which the yield of the cell's part is over, and
        // where a part is brittle, the most it is pulled.
        let count = m.x * m.y * m.z
        var field = [Double](repeating: .nan, count: count)
        let brittle = quantity == .safety && bodies.contains(where: \.isBrittle)
        var pulled = [Double](repeating: .nan, count: brittle ? count : 0)
        for node in 0..<count {
            guard let point = nodePoint(node) else { continue }
            field[node] = quantity == .safety ? point.worst : Self.value(quantity, of: point, yield: 1)
            if brittle { pulled[node] = Strength(stress: 1, isBrittle: true).judged(point) }
        }
        let tetrahedra = [[0, 1, 3, 7], [0, 3, 2, 7], [0, 2, 6, 7], [0, 6, 4, 7], [0, 4, 5, 7], [0, 5, 1, 7]]
        for z in 0..<n.z {
            for y in 0..<n.y {
                for x in 0..<n.x {
                    let body = Int(cellBodies[x + n.x * (y + n.y * z)])
                    guard body > 0 else { continue }
                    let strength = quantity == .safety ? self.strength(ofBody: body) : Strength(stress: 1)
                    let yield = strength.stress
                    var at = [SIMD3<Double>](), has = [Double]()
                    for corner in 0..<8 {
                        let i: Int = x + (corner & 1)
                        let j: Int = y + ((corner >> 1) & 1)
                        let k: Int = z + ((corner >> 2) & 1)
                        let raw: Double = (strength.isBrittle ? pulled : field)[i + m.x * (j + m.y * k)]
                        has.append(quantity == .safety ? (raw > 0 ? Swift.min(yield / raw, 1e6) : 1e6) : raw)
                        at.append(grid.origin + SIMD3(Double(i), Double(j), Double(k)) * grid.spacing)
                    }
                    guard !has.contains(where: \.isNaN), let least = has.min(), let most = has.max(), least < value, most >= value
                    else { continue }
                    for corners in tetrahedra {
                        let above = corners.filter { has[$0] >= value }, below = corners.filter { has[$0] < value }
                        guard !above.isEmpty, !below.isEmpty else { continue }
                        func cut(_ a: Int, _ b: Int) -> SIMD3<Double> {
                            at[a] + (at[b] - at[a]) * ((value - has[a]) / (has[b] - has[a]))
                        }
                        var corner = [SIMD3<Double>]()
                        if above.count == 1 {
                            corner = below.map { cut(above[0], $0) }
                        } else if below.count == 1 {
                            corner = above.map { cut(below[0], $0) }
                        } else {
                            corner = [cut(above[0], below[0]), cut(above[0], below[1]), cut(above[1], below[1]), cut(above[1], below[0])]
                        }
                        // Facing from where there is more to where there is less.
                        let low: SIMD3<Double> = below.reduce(SIMD3<Double>.zero) { $0 + at[$1] } / Double(below.count)
                        let high: SIMD3<Double> = above.reduce(SIMD3<Double>.zero) { $0 + at[$1] } / Double(above.count)
                        let downhill = low - high
                        for triangle in corner.count == 3 ? [[0, 1, 2]] : [[0, 1, 2], [0, 2, 3]] {
                            var points = triangle.map { corner[$0] }
                            var normal = simd_cross(points[1] - points[0], points[2] - points[0])
                            guard simd_length(normal) > 1e-18 else { continue }
                            if simd_dot(normal, downhill) < 0 {
                                points.swapAt(1, 2)
                                normal = -normal
                            }
                            normal = simd_normalize(normal)
                            let start = UInt32(mesh.vertices.count)
                            for point in points {
                                mesh.vertices.append(DimensionalVertex(position: SIMD3<Float>(point), normal: SIMD3<Float>(normal)))
                            }
                            mesh.indices += [start, start + 1, start + 2]
                        }
                    }
                }
            }
        }
        return mesh
    }

    /// What of the parts is beyond where the share at their worst end
    /// begins (`highestShade`), as one mesh to draw solid: the surface
    /// inside them where what they are colored by is at that level
    /// (`isosurface(at:)`), facing out of what is beyond it, and the parts'
    /// own faces where they are beyond it, cut from `skins`: each part's
    /// mesh as it is drawn, with each vertex's shade
    /// (`drawing(of:body:marksYield:)`). Each vertex has its shade, for its
    /// color. Where a section cuts the parts, `keeps` says how far a point
    /// is on the side kept, and the surface inside is cut there too: the
    /// parts' faces are cut already, and the face the cut makes is among
    /// them. As the parts were before they moved; nil where nothing is
    /// beyond.
    public func volume(
        skins: [(mesh: DimensionalMesh, shades: [Float])], keeps: ((SIMD3<Float>) -> Float)? = nil
    ) -> (mesh: DimensionalMesh, shades: [Float])? {
        guard let from = highestShade, let level = value(atShade: from) else { return nil }
        var inside = isosurface(at: level)
        if quantity == .safety {
            // The least safe is below its level, which the surface faces.
            for start in stride(from: 0, to: inside.indices.count - 2, by: 3) {
                inside.indices.swapAt(start + 1, start + 2)
            }
            for index in inside.vertices.indices { inside.vertices[index].normal = -inside.vertices[index].normal }
        }
        if let keeps {
            inside = Self.clipped(inside, by: inside.vertices.map { keeps($0.position) }, at: 0).mesh
        }
        var mesh = inside
        var shades = [Float](repeating: from, count: inside.vertices.count)
        for skin in skins where skin.shades.count == skin.mesh.vertices.count {
            let (cut, carried) = Self.clipped(skin.mesh, by: skin.shades, at: from, carrying: skin.shades)
            let start = UInt32(mesh.vertices.count)
            mesh.vertices += cut.vertices
            mesh.indices += cut.indices.map { $0 + start }
            shades += carried
        }
        return mesh.indices.isEmpty ? nil : (mesh, shades)
    }

    /// What of `mesh` has `values` of `level` or more: each triangle cut
    /// where they cross it, as they run evenly along its sides, and no
    /// vertex shared. `carried`, one for each vertex, is cut as the
    /// positions are.
    static func clipped(
        _ mesh: DimensionalMesh, by values: [Float], at level: Float, carrying carried: [Float] = []
    ) -> (mesh: DimensionalMesh, carried: [Float]) {
        var out = DimensionalMesh(vertices: [], indices: [])
        var kept = [Float]()
        guard values.count == mesh.vertices.count else { return (out, kept) }
        let carries = carried.count == mesh.vertices.count
        for start in stride(from: 0, to: mesh.indices.count - 2, by: 3) {
            let corners = (0..<3).map { Int(mesh.indices[start + $0]) }
            let inside = corners.map { values[$0] >= level }
            guard inside.contains(true) else { continue }
            // Round the triangle, the corners kept and where each side
            // crosses the level, in turn: its own way round.
            var polygon = [(vertex: DimensionalVertex, carried: Float)]()
            for side in 0..<3 {
                let a = corners[side], b = corners[(side + 1) % 3]
                if inside[side] { polygon.append((mesh.vertices[a], carries ? carried[a] : 0)) }
                guard inside[side] != inside[(side + 1) % 3] else { continue }
                let t = (level - values[a]) / (values[b] - values[a])
                let p = mesh.vertices[a], q = mesh.vertices[b]
                var vertex = p
                vertex.position = p.position + (q.position - p.position) * t
                let normal = p.normal + (q.normal - p.normal) * t
                vertex.normal = simd_length(normal) > 1e-12 ? simd_normalize(normal) : p.normal
                polygon.append((vertex, carries ? carried[a] + (carried[b] - carried[a]) * t : 0))
            }
            for fan in 1..<(polygon.count - 1) {
                let first = UInt32(out.vertices.count)
                for corner in [polygon[0], polygon[fan], polygon[fan + 1]] {
                    out.vertices.append(corner.vertex)
                    kept.append(corner.carried)
                }
                out.indices += [first, first + 1, first + 2]
            }
        }
        return (out, kept)
    }

    /// A part's mesh moved by its displacements, `exaggeration` times over.
    public func deformed(_ mesh: DimensionalMesh) -> DimensionalMesh {
        guard let scale = exaggeration, scale > 0 else { return mesh }
        var moved = mesh
        for index in moved.vertices.indices {
            let at = SIMD3<Double>(moved.vertices[index].position)
            if let found = point(at: at) {
                moved.vertices[index].position = SIMD3<Float>(at + found.displacement * scale)
            }
        }
        return moved
    }

    /// Where a point drawn on the moved parts was before it moved.
    public func undeformed(_ drawn: SIMD3<Double>) -> SIMD3<Double> {
        guard let scale = exaggeration, scale > 0 else { return drawn }
        var at = drawn
        for _ in 0..<3 {
            guard let found = point(at: at) else { break }
            at = drawn - found.displacement * scale
        }
        return at
    }

    /// Where a point of the parts is drawn, moved or not.
    public func drawn(_ point: SIMD3<Double>) -> SIMD3<Double> {
        guard let scale = exaggeration, scale > 0, let found = self.point(at: point) else { return point }
        return point + found.displacement * scale
    }

    /// Shown as `study` says: colored by its quantity, and moved by its
    /// exaggeration, or by what makes the largest movement a twentieth of
    /// the parts' size.
    mutating func present(_ study: Feature.StructuralStudy) {
        quantity = study.analysis.shows(study.quantity)
        marksYield = study.marksYield && study.analysis.hasStress
        safetyFactor = Swift.max(study.safetyFactor, 1)
        highestShare = Swift.min(Swift.max(study.highest, Feature.StructuralStudy.highestShares.lowerBound), 1)
        showsVolume = study.isosurface
        exaggeration = nil
        guard problem == nil else { return }
        if dynamics != nil { showMoment(of: study) }
        if study.deformed, study.analysis.isDeformed, let largest = maxDisplacement, largest > 0 {
            exaggeration = study.exaggeration ?? Swift.max(1, (0.05 * simd_length(grid.size) / largest).rounded(toFigures: 2))
        }
        spread()
        findHighest()
    }

    /// Where the share of the parts at the worst end of what they are
    /// colored by begins (`highestShare`, a tenth unless the study says):
    /// the value that much of the nodes in them are beyond, toward the
    /// largest, or for a factor of safety the least, each node standing for
    /// as much of them as another. It is a stretch of the parts, where the
    /// largest is a point, and at a sharp inside corner one node of the
    /// grid that reads high. Read off a histogram of the nodes by their
    /// colors, to a thousandth of the range (`shadeCounts`), which is kept
    /// for the legend to say how much is beyond any other level.
    mutating func findHighest() {
        highestFrom = nil
        highestShade = nil
        shadeCounts = []
        guard range != nil else { return }
        let n = grid.cells
        let m = SIMD3(n.x + 1, n.y + 1, n.z + 1)
        // A node's yield is that of a part of a cell beside it, as in
        // `spread()`.
        func yield(_ node: Int) -> Strength {
            let (i, j, k) = (node % m.x, node / m.x % m.y, node / (m.x * m.y))
            for corner in 0..<8 {
                let c = SIMD3(i - (corner & 1), j - (corner >> 1 & 1), k - (corner >> 2 & 1))
                guard c.x >= 0, c.y >= 0, c.z >= 0, c.x < n.x, c.y < n.y, c.z < n.z else { continue }
                let body = cellBodies[c.x + n.x * (c.y + n.y * c.z)]
                if body > 0 { return self.strength(ofBody: Int(body)) }
            }
            return self.strength(ofBody: nil)
        }
        let bins = 1000
        var counts = [Int](repeating: 0, count: bins)
        var total = 0
        let count = nodes.count / Self.perNode
        for node in 0..<count {
            guard let point = nodePoint(node) else { continue }
            let value = Self.value(quantity, of: point, strength: quantity == .safety ? yield(node) : Strength(stress: 0))
            guard value.isFinite else { continue }
            counts[Swift.min(Int(shade(value) * Float(bins)), bins - 1)] += 1
            total += 1
        }
        guard total > 0 else { return }
        shadeCounts = counts
        // From the worst end down, to the bin the share is reached in, and
        // into it as far as the share reaches.
        let wanted = Swift.max(Double(total) * highestShare, 1)
        var above = 0.0
        for bin in stride(from: bins - 1, through: 0, by: -1) {
            let here = Double(counts[bin])
            if above + here >= wanted {
                let into = here > 0 ? (wanted - above) / here : 0
                let shade = Float((Double(bin + 1) - into) / Double(bins))
                highestShade = shade
                highestFrom = value(atShade: shade)
                return
            }
            above += here
        }
    }

    /// The range of `quantity` over every node, for the colors.
    mutating func spread() {
        var low = Double.infinity, high = -Double.infinity
        let n = grid.cells
        let m = SIMD3(n.x + 1, n.y + 1, n.z + 1)
        // A node's yield is that of a part of a cell beside it.
        func yield(_ node: Int) -> Strength {
            let (i, j, k) = (node % m.x, node / m.x % m.y, node / (m.x * m.y))
            for corner in 0..<8 {
                let c = SIMD3(i - (corner & 1), j - (corner >> 1 & 1), k - (corner >> 2 & 1))
                guard c.x >= 0, c.y >= 0, c.z >= 0, c.x < n.x, c.y < n.y, c.z < n.z else { continue }
                let body = cellBodies[c.x + n.x * (c.y + n.y * c.z)]
                if body > 0 { return self.strength(ofBody: Int(body)) }
            }
            return self.strength(ofBody: nil)
        }
        let count = nodes.count / Self.perNode
        for node in 0..<count {
            guard let point = nodePoint(node) else { continue }
            let value = Self.value(quantity, of: point, strength: quantity == .safety ? yield(node) : Strength(stress: 0))
            low = Swift.min(low, value)
            high = Swift.max(high, value)
        }
        guard low <= high else { range = nil; return }
        if quantity == .safety {
            // Above ten times the least, or above 20, all is as safe as anything.
            high = Swift.min(high, Swift.max(low * 10, Swift.min(high, 20)))
        }
        range = low...high
    }
}

/// One solid as a structural study meets it.
struct StructuralBody {
    var feature: UUID
    var label: String
    var solid: KernelSolid
    var info: SolidInfo
    var material: PartMaterial?
}

/// A fixture or a load, by the place of its part among the bodies; a
/// contact, by the places of its two.
struct StructuralCondition {
    var feature: UUID
    var label: String
    var body: Int
    var structural: Feature.Structural
    var other: Int? = nil
    /// The faces of the body a fixture or a load is on; none for every
    /// face it has. One on several parts is a condition for each.
    var faces: [FaceReference] = []
}

/// The temperatures a stress study's parts are warmed to: what a heat study
/// found, and where they are free of stress.
struct StructuralWarmth: @unchecked Sendable {
    var analysis: ThermalAnalysis
    /// °C at which the parts are free of stress.
    var free: Double
    /// The heat study, by its name, to say where the temperatures are from.
    var label: String

    /// How much warmer than `free` the parts are at each cell of `grid`,
    /// x running fastest: read from the heat study's cells of parts only,
    /// so that a cell at a part's surface is not cooled by the air beside
    /// it; nothing where no part is near.
    func warmer(on grid: ThermalAnalysis.Grid, about bodies: [StructuralBody]) -> [Float] {
        let heat = analysis
        let n = grid.cells
        var out = [Float](repeating: 0, count: grid.count)
        guard !heat.temperatures.isEmpty, heat.cellBodies.count == heat.temperatures.count else { return out }
        let pad = SIMD3<Double>(repeating: grid.spacing)
        let boxes = bodies.map { ($0.info.min - pad, $0.info.max + pad) }
        let h = heat.grid
        let m = h.cells
        @Sendable func read(_ point: SIMD3<Double>) -> Double? {
            let at = (point - h.origin) / h.spacing - SIMD3(repeating: 0.5)
            var low = SIMD3<Int>(0, 0, 0)
            var part = SIMD3<Double>.zero
            for axis in 0..<3 {
                let clamped = Swift.min(Swift.max(at[axis], 0), Double(m[axis] - 1))
                low[axis] = Swift.min(Int(clamped), Swift.max(m[axis] - 2, 0))
                part[axis] = clamped - Double(low[axis])
            }
            var sum = 0.0, weight = 0.0
            for corner in 0..<8 {
                var index = low
                var share = 1.0
                for axis in 0..<3 {
                    let high = (corner >> axis) & 1 == 1
                    if high {
                        guard m[axis] > 1 else { share = 0; break }
                        index[axis] += 1
                    }
                    share *= high ? part[axis] : 1 - part[axis]
                }
                let cell = index.x + m.x * (index.y + m.y * index.z)
                let value = heat.temperatures[cell]
                guard !value.isNaN, heat.cellBodies[cell] != 0 else { continue }
                // Even a corner the point is nowhere near says something,
                // where no nearer one of a part does.
                let w = Swift.max(share, 1e-6)
                sum += w * Double(value)
                weight += w
            }
            return weight > 0 ? sum / weight : nil
        }
        let free = free
        out.withUnsafeMutableBufferPointer { buffer in
            // Each thread writes a layer of its own: the compiler is told so.
            let out = WarmthBuffer(floats: buffer)
            DispatchQueue.concurrentPerform(iterations: n.z) { z in
                for y in 0..<n.y {
                    for x in 0..<n.x {
                        let point = grid.origin + (SIMD3(Double(x), Double(y), Double(z)) + 0.5) * grid.spacing
                        guard boxes.contains(where: { all(point .>= $0.0) && all(point .<= $0.1) }),
                              let found = read(point) ?? heat.temperature(at: point)
                        else { continue }
                        // To a thousandth of a kelvin, which is as much as
                        // is worth writing down.
                        out.floats[x + n.x * (y + n.y * z)] = Float(((found - free) * 1000).rounded() / 1000)
                    }
                }
            }
        }
        return out
    }

    private struct WarmthBuffer: @unchecked Sendable {
        let floats: UnsafeMutableBufferPointer<Float>
    }
}

/// Where a fixture or a load is drawn: points on its faces with the way out
/// of each, and for a load, which way it pushes.
public struct StructuralGlyph: Sendable {
    public var feature: UUID
    public var isLoad: Bool
    public var points: [(position: SIMD3<Double>, normal: SIMD3<Double>, push: SIMD3<Double>)]
}

enum Structural {
    private struct Report: Decodable {
        struct Body: Decodable {
            var elements: Int
            var maxStress: Double?
            var maxDisplacement: Double?
            var minSafety: Double?
            var maxPrincipal: Double?
            var followed: Double
            var held: Bool
            var across: Double?
        }

        struct Touched: Decodable {
            var a: Int
            var b: Int
            var cells: Int
            var open: Int
        }

        var bodies: [Body]
        var iterations: Int
        var residual: Double
        var converged: Bool
        var levels: Int
        var unheld: [Int]
        var applied: [Double]
        var reaction: [Double]
        var maxStressAt: [Double]?
        var maxStress: Double?
        var minStressAt: [Double]?
        var minStress: Double?
        var maxDisplacementAt: [Double]?
        var maxDisplacement: Double?
        var held: Int
        var missed: Int
        var contacts: [Touched]?
        var separated: [Int]?
        var rounds: Int?
        var settled: Bool?
    }

    /// What a part with no material is taken to be.
    static let assumed = PartMaterial.aluminum

    /// The fewest cells across a part's thickness its results are trusted
    /// at. The grid is uniform: a plate a cell or two thick bends about as
    /// stiffly as it should where its faces lie on the cells' faces, but
    /// one that lies across them is smeared over the cells it is in, and
    /// any is stressed as an average through its thickness.
    static let fewestAcross = 3.0

    /// What is said of a part `across` cells thick where it is thin (the
    /// kernel's `Elements::across`), studied at `resolution`, where that is
    /// fewer than `fewestAcross`; nil where it is not. `what` is what of it
    /// cannot be trusted. In cells, not millimeters: a cell a part shares
    /// with another counts as full of it.
    static func thinNote(_ label: String, across: Double?, resolution: Int, what: String) -> String? {
        guard let across, across > 0, across < fewestAcross else { return nil }
        let needed = Int((Double(resolution) * fewestAcross / across).rounded(.up))
        let fix = needed <= Feature.StructuralStudy.resolutions.upperBound
            ? "raise the resolution to \(needed)"
            : "the finest resolution would not make it \(Int(fewestAcross)) beside the rest: study it on its own, or with fewer parts about it"
        return "\(label) is about \(String(format: "%.1f", across)) cells thick where it is thin, "
            + "fewer than the \(Int(fewestAcross)) its \(what) can be trusted at; \(fix)."
    }

    /// The cubes a study cuts the space about `bodies` into: a cell to
    /// spare all round, and each side a whole number of the blocks the
    /// coarsest grid of the multigrid is made of.
    static func grid(resolution: Int, about bodies: [StructuralBody]) -> ThermalAnalysis.Grid? {
        guard var low = bodies.first?.info.min, var high = bodies.first?.info.max else { return nil }
        for body in bodies {
            low = simd_min(low, body.info.min)
            high = simd_max(high, body.info.max)
        }
        let resolution = Swift.min(
            Swift.max(resolution, Feature.StructuralStudy.resolutions.lowerBound),
            Feature.StructuralStudy.resolutions.upperBound
        )
        let longest = (high - low).max()
        guard longest > 1e-9, longest.isFinite else { return nil }
        let spacing = longest / Double(resolution)
        // Halved this many times down to a coarsest grid of a few cells.
        let halvings = Swift.max(0, Swift.min(5, Int(log2(Double(resolution + 2) / 4))))
        let block = 1 << halvings
        var cells = SIMD3<Int>(0, 0, 0)
        var origin = low
        for axis in 0..<3 {
            let needed = Int(((high[axis] - low[axis]) / spacing - 1e-9).rounded(.up)) + 2
            cells[axis] = (Swift.max(needed, 1) + block - 1) / block * block
            // The parts' low side on a plane of nodes, a cell in, so that a
            // face square to an axis there is a plane of nodes too.
            origin[axis] = low[axis] - spacing * Double((cells[axis] - needed) / 2 + 1)
        }
        return ThermalAnalysis.Grid(origin: origin, spacing: spacing, cells: cells)
    }

    /// Points spread over the triangles of `faces` of a mesh, finer than
    /// `step`: each with its share of the area, in mm², and the way out.
    static func samples(
        of mesh: DimensionalMesh, faces: Set<Int>, step: Double
    ) -> [(position: SIMD3<Double>, area: Double, normal: SIMD3<Double>)] {
        var out = [(position: SIMD3<Double>, area: Double, normal: SIMD3<Double>)]()
        for t in 0..<mesh.triangleCount {
            let i = (0..<3).map { Int(mesh.indices[t * 3 + $0]) }
            guard faces.contains(Int(mesh.vertices[i[0]].faceID)) else { continue }
            let v = i.map { SIMD3<Double>(mesh.vertices[$0].position) }
            var normal = simd_cross(v[1] - v[0], v[2] - v[0])
            let doubled = simd_length(normal)
            guard doubled > 1e-12 else { continue }
            normal /= doubled
            let given = i.map { SIMD3<Double>(mesh.vertices[$0].normal) }.reduce(.zero, +)
            if simd_dot(given, normal) < 0 { normal = -normal }
            let longest = Swift.max(simd_distance(v[0], v[1]), simd_distance(v[1], v[2]), simd_distance(v[2], v[0]))
            let k = Swift.max(1, Int((longest / step).rounded(.up)))
            let area = doubled / 2 / Double(k * k)
            let (a, b) = ((v[1] - v[0]) / Double(k), (v[2] - v[0]) / Double(k))
            for row in 0..<k {
                for column in 0..<(k - row) {
                    let corner = v[0] + Double(column) * a + Double(row) * b
                    out.append((corner + (a + b) / 3, area, normal))
                    if column + row < k - 1 {
                        out.append((corner + 2 * (a + b) / 3, area, normal))
                    }
                }
            }
        }
        return out
    }

    /// Solves the study: the space about `bodies` cut into cells, each
    /// condition's faces sampled, and what the kernel finds read back.
    /// `progress` is told how far the solving has got, from zero to one.
    /// With `cache`, an answer the kernel gave to the same question before
    /// is taken from there, and one it gives now is kept there.
    static func solve(
        study: Feature.StructuralStudy, id: UUID, bodies: [StructuralBody], conditions: [StructuralCondition],
        warmth: StructuralWarmth? = nil, cache: StudyCache? = nil, progress: ((Double) -> Void)? = nil
    ) -> (analysis: StructuralAnalysis, glyphs: [StructuralGlyph]) {
        let prepared = setUp(study: study, id: id, bodies: bodies, conditions: conditions, warmth: warmth)
        // With nothing to stop it, and asked to solve, it is solved.
        return (try? solve(prepared, study: study, bodies: bodies, cache: cache, progress: progress))
            ?? (prepared.analysis, prepared.glyphs)
    }

    /// The study as far as it goes before the kernel is asked: the space
    /// about `bodies` cut into cells, each condition's faces sampled, and
    /// the question put together. Where the fixtures and loads are drawn
    /// is known from here, with nothing solved.
    static func setUp(
        study: Feature.StructuralStudy, id: UUID, bodies: [StructuralBody], conditions: [StructuralCondition],
        warmth: StructuralWarmth? = nil
    ) -> StructuralSetUp {
        var analysis = StructuralAnalysis(study: id)
        analysis.kind = study.analysis
        analysis.quantity = study.analysis.shows(study.quantity)
        var glyphs = [StructuralGlyph]()
        guard let grid = grid(resolution: study.resolution, about: bodies) else {
            analysis.problem = "There are no parts to study."
            return StructuralSetUp(analysis: analysis, glyphs: glyphs)
        }
        analysis.grid = grid
        func material(_ body: StructuralBody) -> PartMaterial { body.material ?? assumed }
        do {
            // Each part with a condition, tessellated where it stands to
            // find its faces.
            var meshes = [Int: (mesh: DimensionalMesh, topology: SolidTopology)]()
            var fixtures = [[String: Any]]()
            var loads = [[String: Any]]()
            var contacts = [[String: Any]]()
            let step = grid.spacing / 3
            // Each fixture and load on each part it is on, with the points
            // its faces there are sampled at.
            var sampled = [(condition: StructuralCondition, points: [(position: SIMD3<Double>, area: Double, normal: SIMD3<Double>)])]()
            for condition in conditions {
                // A contact is between two parts, and has no faces.
                if case let .contact(contact) = condition.structural {
                    guard study.analysis == .stress else {
                        analysis.notes.append("\(condition.label) does nothing in a \(study.analysis.title.lowercased()) study, where the parts are bonded, and was left out.")
                        continue
                    }
                    guard let other = condition.other, other != condition.body else {
                        analysis.notes.append("\(condition.label) needs two parts, and was left out.")
                        continue
                    }
                    contacts.append(["a": condition.body + 1, "b": other + 1, "kind": contact.kind.rawValue])
                    continue
                }
                switch (study.analysis, condition.structural) {
                case (.stress, _), (.modes, .fixture), (.shock, .fixture), (.vibration, .fixture): break
                case (.drop, .fixture):
                    analysis.notes.append("\(condition.label) holds nothing in a drop, where nothing holds the parts, and was left out.")
                    continue
                default:
                    analysis.notes.append("\(condition.label) does nothing in a \(study.analysis.title.lowercased()) study, and was left out.")
                    continue
                }
                if meshes[condition.body] == nil {
                    meshes[condition.body] = try Kernel.mesh(bodies[condition.body].solid, linear: grid.spacing / 8)
                }
                guard let (mesh, topology) = meshes[condition.body] else { continue }
                var numbers = Set<Int>()
                if condition.faces.isEmpty {
                    // The part whole: every face it has.
                    for vertex in mesh.vertices { numbers.insert(Int(vertex.faceID)) }
                }
                for face in condition.faces {
                    let found = topology.resolve(face).numbers
                    if found.isEmpty {
                        analysis.notes.append("\(condition.label) is on a face \(bodies[condition.body].label) no longer has: \(face.title).")
                    }
                    numbers.formUnion(found)
                }
                let points = samples(of: mesh, faces: numbers, step: step)
                guard !points.isEmpty else {
                    analysis.notes.append("\(condition.label) has no faces of \(bodies[condition.body].label) to act on, and was left out there.")
                    continue
                }
                sampled.append((condition, points))
            }
            // A force is the whole of it, over all the faces it is on, of
            // however many parts: by their area.
            var areas = [UUID: Double]()
            for (condition, points) in sampled { areas[condition.feature, default: 0] += points.reduce(0) { $0 + $1.area } }
            for (condition, points) in sampled {
                let area = points.reduce(0) { $0 + $1.area }
                let whole = areas[condition.feature] ?? area
                var glyph = StructuralGlyph(feature: condition.feature, isLoad: false, points: [])
                // A few of the points, spread out, to draw it by.
                let every = Swift.max(1, points.count / 10)
                switch condition.structural {
                case .study, .contact: continue
                case let .fixture(fixture):
                    var spec: [String: Any] = [
                        "kind": fixture.kind.rawValue, "body": condition.body + 1,
                        "points": points.flatMap { [$0.position.x, $0.position.y, $0.position.z] },
                    ]
                    if fixture.kind == .roller {
                        let normal = points.reduce(SIMD3<Double>.zero) { $0 + $1.normal * $1.area } / area
                        let axis = (0..<3).max { abs(normal[$0]) < abs(normal[$1]) } ?? 0
                        let aligned = points.allSatisfy { abs($0.normal[axis]) > cos(2 * .pi / 180) }
                        guard aligned else {
                            analysis.notes.append(
                                "\(condition.label) is not on a flat face square to x, y or z, which a roller needs, and was left out"
                                    + (condition.faces.isEmpty ? " of \(bodies[condition.body].label): pick the faces it rolls on." : ".")
                            )
                            continue
                        }
                        spec["axis"] = axis
                    }
                    fixtures.append(spec)
                    glyph.points = stride(from: 0, to: points.count, by: every).map {
                        (points[$0].position, points[$0].normal, .zero)
                    }
                case let .load(load):
                    glyph.isLoad = true
                    var forces = [Double]()
                    forces.reserveCapacity(points.count * 3)
                    for point in points {
                        let force: SIMD3<Double> = switch load.kind {
                        case let .force(total): total * (point.area / whole)
                        // N/mm² on mm²: newtons, into the face.
                        case let .pressure(mpa): -point.normal * mpa * point.area
                        }
                        forces += [force.x, force.y, force.z]
                    }
                    loads.append([
                        "body": condition.body + 1,
                        "points": points.flatMap { [$0.position.x, $0.position.y, $0.position.z] },
                        "forces": forces,
                    ])
                    glyph.points = stride(from: 0, to: points.count, by: every).map { index in
                        let push: SIMD3<Double> = switch load.kind {
                        case let .force(total): simd_length(total) > 0 ? simd_normalize(total) : .zero
                        case let .pressure(mpa): mpa >= 0 ? -points[index].normal : points[index].normal
                        }
                        return (points[index].position, points[index].normal, push)
                    }
                }
                glyphs.append(glyph)
            }
            let g = study.analysis == .stress ? study.acceleration : .zero
            var ask: [String: Any] = [
                "origin": [grid.origin.x, grid.origin.y, grid.origin.z],
                "cells": [grid.cells.x, grid.cells.y, grid.cells.z],
                "spacing": grid.spacing,
                "materials": bodies.map { body -> [String: Any] in
                    let m = material(body)
                    var entry: [String: Any] = [
                        "e": m.properties.youngsModulus * 1e9, "nu": m.poissonsRatio,
                        "density": m.properties.density, "yield": m.yieldStrength * 1e6,
                    ]
                    // Said only where so, as a study asked before it was
                    // keeps what it was kept under.
                    if m.isBrittle { entry["brittle"] = true }
                    if study.analysis == .stress, warmth != nil { entry["expansion"] = m.properties.thermalExpansion * 1e-6 }
                    // What it loses as it rings, and how heat flows in it
                    // as it does, which damp the modes.
                    if study.analysis != .stress {
                        entry["loss"] = m.lossFactor
                        entry["conductivity"] = m.properties.thermalConductivity
                        entry["heat"] = m.properties.specificHeat
                        entry["expansion"] = m.properties.thermalExpansion * 1e-6
                    }
                    return entry
                },
                "fixtures": fixtures,
                "loads": loads,
                "acceleration": [g.x, g.y, g.z],
            ]
            if study.analysis == .stress {
                if study.contact != .bonded { ask["contact"] = study.contact.rawValue }
                if !contacts.isEmpty { ask["contacts"] = contacts }
                if let warmth {
                    let warmer = warmth.warmer(on: grid, about: bodies)
                    if warmer.contains(where: { $0 != 0 }) { ask["temperatures"] = warmer.map(Double.init) }
                    for body in bodies where material(body).properties.thermalExpansion == 0 {
                        analysis.notes.append("\(body.label)'s material says no thermal expansion, so it does not grow as it warms.")
                    }
                }
            }
            if study.analysis != .stress {
                ask.merge(dynamicAsk(study)) { $1 }
                // Each plastic's stiffness and loss at each frequency, as
                // warm as the study says, for each mode to ring with; none
                // for what barely changes.
                if study.analysis.isModal {
                    ask["dynamic"] = bodies.map { material($0).viscoelasticity?.table(celsius: study.temperature) ?? [] }
                }
            }
            return StructuralSetUp(
                analysis: analysis, glyphs: glyphs, json: Kernel.encode(ask), meshes: meshes.mapValues(\.mesh),
                hasFixtures: !fixtures.isEmpty, hasLoads: !loads.isEmpty, gravity: g, isWarmed: ask["temperatures"] != nil
            )
        } catch {
            analysis.problem = error.localizedDescription
            return StructuralSetUp(analysis: analysis, glyphs: glyphs)
        }
    }

    /// Solves a study set up (`setUp`): what the kernel finds, or what was
    /// kept of what it found before, read back. `progress` is told how far
    /// the solving has got, from zero to one. Throws only why there is no
    /// answer (`StudyUnsolved`): `handle` was stopped, or with `solvesAnew`
    /// false no answer was kept to look up. A failure of the study's own is
    /// its analysis's problem.
    static func solve(
        _ prepared: StructuralSetUp, study: Feature.StructuralStudy, bodies: [StructuralBody], cache: StudyCache?,
        solvesAnew: Bool = true, handle: StudyHandle? = nil, progress: ((Double) -> Void)? = nil
    ) throws -> (analysis: StructuralAnalysis, glyphs: [StructuralGlyph]) {
        var analysis = prepared.analysis
        let glyphs = prepared.glyphs
        // A problem found setting it up: nothing to ask.
        guard let json = prepared.json else { return (analysis, glyphs) }
        let grid = analysis.grid
        let g = prepared.gravity
        func material(_ body: StructuralBody) -> PartMaterial { body.material ?? assumed }
        do {
            let nodeCount = (grid.cells.x + 1) * (grid.cells.y + 1) * (grid.cells.z + 1)
            let solids = bodies.map(\.solid)
            if study.analysis != .stress {
                func asked() throws -> StudyCache.Answer {
                    guard solvesAnew else { throw StudyUnsolved.notKept }
                    let (report, cells, values) = try Kernel.dynamicStudy(
                        solids, json: json, cells: grid.count, handle: handle, progress: progress
                    )
                    return StudyCache.Answer(report: report, bodies: cells, values: values)
                }
                let found = try cache?.answer(
                    .dynamics, json: json, cells: grid.count, values: nil, solids: solids,
                    infos: bodies.map(\.info), fine: grid.spacing / 8, meshes: prepared.meshes, solve: asked
                ) ?? asked()
                analysis.cellBodies = found.bodies
                try read(
                    dynamic: found.report, values: found.values, study: study, bodies: bodies, into: &analysis,
                    hasFixtures: prepared.hasFixtures
                )
                return (analysis, glyphs)
            }
            func asked() throws -> StudyCache.Answer {
                guard solvesAnew else { throw StudyUnsolved.notKept }
                let (report, cells, nodes) = try Kernel.structuralStudy(
                    solids, json: json, cells: grid.count, nodes: nodeCount, handle: handle, progress: progress
                )
                return StudyCache.Answer(report: report, bodies: cells, values: nodes)
            }
            let found = try cache?.answer(
                .stress, json: json, cells: grid.count, values: nodeCount * StructuralAnalysis.perNode, solids: solids,
                infos: bodies.map(\.info), fine: grid.spacing / 8, meshes: prepared.meshes, solve: asked
            ) ?? asked()
            let (data, cells, nodes) = (found.report, found.bodies, found.values)
            let report = try JSONDecoder().decode(Report.self, from: data)
            analysis.cellBodies = cells
            analysis.iterations = report.iterations
            analysis.residual = report.residual
            analysis.converged = report.converged
            analysis.levels = report.levels
            func vector(_ list: [Double]?) -> SIMD3<Double>? {
                list.flatMap { $0.count == 3 ? SIMD3($0[0], $0[1], $0[2]) : nil }
            }
            analysis.applied = vector(report.applied) ?? .zero
            analysis.reaction = vector(report.reaction) ?? .zero
            for (index, body) in bodies.enumerated() {
                let found = report.bodies[index]
                analysis.bodies.append(StructuralAnalysis.Body(
                    id: body.feature, label: body.label, material: body.material, elements: found.elements,
                    maxStress: found.maxStress, maxDisplacement: found.maxDisplacement, minSafety: found.minSafety,
                    yieldStrength: material(body).yieldStrength, isHeld: found.held,
                    isBrittle: material(body).isBrittle, maxPrincipal: found.maxPrincipal
                ))
                if found.elements == 0 {
                    analysis.notes.append("\(body.label) is too fine for the cells to find and was left out; raise the resolution.")
                } else if found.followed < 0.8 || found.followed > 1.25 {
                    analysis.notes.append("\(body.label) is too fine for the cells to follow well; raise the resolution.")
                } else if let note = thinNote(
                    body.label, across: found.across, resolution: study.resolution, what: "stresses"
                ) {
                    analysis.notes.append(note)
                }
                if body.material == nil {
                    analysis.notes.append("\(body.label) has no material and was taken to be \(assumed.title.lowercased()).")
                }
            }
            for touched in report.contacts ?? [] where touched.open > 0 && touched.cells > 0 {
                let (a, b) = (bodies[touched.a - 1].label, bodies[touched.b - 1].label)
                let share = Double(touched.open) / Double(touched.cells)
                analysis.notes.append(
                    share >= 0.995 ? "\(a) and \(b) have come apart where they touch."
                        : "\(a) and \(b) have come apart over \(Int((share * 100).rounded()))% of where they touch."
                )
            }
            if report.settled == false {
                analysis.notes.append("Which contacts are open had not settled after \(report.rounds ?? 0) solves.")
            }
            if let separated = report.separated, !separated.isEmpty {
                let names = separated.map { bodies[$0 - 1].label }
                analysis.problem = names.count == 1
                    ? "\(names[0]) comes away from what it touches, and nothing else holds it: fix one of its faces, or bond its contact."
                    : "\(ListFormatter.localizedString(byJoining: names)) come away from what they touch, and nothing else holds them: fix a face of each, or bond their contacts."
                return (analysis, glyphs)
            }
            if !report.unheld.isEmpty {
                let names = report.unheld.map { bodies[$0 - 1].label }
                analysis.problem = !prepared.hasFixtures
                    ? "Nothing holds the parts: add a fixture to a face."
                    : names.count == 1
                    ? "\(names[0]) is not held: fix one of its faces, or make it touch a part that is."
                    : "\(ListFormatter.localizedString(byJoining: names)) are not held: fix a face of each, or make them touch a part that is."
                return (analysis, glyphs)
            }
            analysis.nodes = nodes
            analysis.maxStress = report.maxStress
            analysis.maxStressAt = vector(report.maxStressAt)
            analysis.minStress = report.minStress
            analysis.minStressAt = vector(report.minStressAt)
            analysis.maxDisplacement = report.maxDisplacement
            analysis.maxDisplacementAt = vector(report.maxDisplacementAt)
            if !prepared.hasLoads, simd_length(g) == 0, !prepared.isWarmed {
                analysis.notes.append("Nothing loads the parts: add a load to a face, or gravity to the study.")
            }
            if report.missed > 0 {
                analysis.notes.append("Some points of the faces found no part to act on; raise the resolution.")
            }
            if !report.converged {
                analysis.notes.append("The displacements had not settled after \(report.iterations) steps.")
            }
        } catch let unsolved as StudyUnsolved {
            throw unsolved
        } catch {
            analysis.problem = error.localizedDescription
        }
        return (analysis, glyphs)
    }
}

/// A structural study as far as it goes before the kernel is asked
/// (`Structural.setUp`): what is drawn of it before it is solved, and what
/// to solve it from.
struct StructuralSetUp: Sendable {
    /// What is known of it unsolved: its grid, and what became of the
    /// fixtures and loads; or the problem that leaves nothing to solve.
    var analysis: StructuralAnalysis
    /// Where the fixtures and loads are drawn.
    var glyphs: [StructuralGlyph]
    /// What the kernel is asked: none where there is a problem already.
    var json: String?
    /// Each part with a condition, tessellated where it stands, by its
    /// place among the bodies: what an answer is kept under is made from
    /// them too.
    var meshes: [Int: DimensionalMesh] = [:]
    var hasFixtures = false
    var hasLoads = false
    /// What every part is pulled by, m/s².
    var gravity = SIMD3<Double>.zero
    /// Whether the parts are warmed, which loads them as much as a force.
    var isWarmed = false
}

extension Double {
    /// Rounded to `figures` significant figures.
    func rounded(toFigures figures: Int) -> Double {
        guard self != 0, isFinite else { return self }
        let scale = pow(10, Double(figures) - (log10(abs(self))).rounded(.up))
        return (self * scale).rounded() / scale
    }
}

// MARK: Glyphs

extension StructuralGlyph {
    /// What it is drawn with: arrows for a load, pointing at the face, and
    /// small cones for a fixture, standing on it; `size` is the parts'.
    public func mesh(size: Double, moved: (SIMD3<Double>) -> SIMD3<Double>) -> DimensionalMesh {
        var mesh = DimensionalMesh(vertices: [], indices: [])
        let length = size * 0.08
        for point in points {
            let at = moved(point.position)
            if isLoad {
                let push = simd_length(point.push) > 0 ? point.push : -point.normal
                // The tip on the face, the tail out where it comes from.
                Self.arrow(into: &mesh, tip: at, direction: push, length: length)
            } else {
                Self.cone(into: &mesh, tip: at, axis: point.normal, height: length * 0.35, radius: length * 0.18)
            }
        }
        return mesh
    }

    /// An arrow `length` long whose tip is at `tip`, going along `direction`.
    static func arrow(into mesh: inout DimensionalMesh, tip: SIMD3<Double>, direction: SIMD3<Double>, length: Double) {
        let d = simd_normalize(direction)
        let head = length * 0.3
        cone(into: &mesh, tip: tip, axis: -d, height: head, radius: length * 0.1)
        cylinder(into: &mesh, from: tip - d * head, to: tip - d * length, radius: length * 0.035)
    }

    /// Two directions square to `axis` and to each other.
    static func across(_ axis: SIMD3<Double>) -> (SIMD3<Double>, SIMD3<Double>) {
        let other: SIMD3<Double> = abs(axis.x) < 0.9 ? SIMD3(1, 0, 0) : SIMD3(0, 1, 0)
        let u = simd_normalize(simd_cross(axis, other))
        return (u, simd_cross(axis, u))
    }

    /// A cone with its tip at `tip` and its base `height` along `axis`.
    static func cone(into mesh: inout DimensionalMesh, tip: SIMD3<Double>, axis: SIMD3<Double>, height: Double, radius: Double) {
        let a = simd_normalize(axis)
        let (u, v) = across(a)
        let sides = 16
        let base = tip + a * height
        let start = UInt32(mesh.vertices.count)
        for i in 0..<sides {
            let t = Double(i) / Double(sides) * 2 * .pi
            let rim = base + (u * cos(t) + v * sin(t)) * radius
            let out = simd_normalize((u * cos(t) + v * sin(t)) * height - a * radius)
            mesh.vertices.append(DimensionalVertex(position: SIMD3<Float>(rim), normal: SIMD3<Float>(out)))
        }
        mesh.vertices.append(DimensionalVertex(position: SIMD3<Float>(tip), normal: SIMD3<Float>(-a)))
        mesh.vertices.append(DimensionalVertex(position: SIMD3<Float>(base), normal: SIMD3<Float>(a)))
        let (apex, middle) = (start + UInt32(sides), start + UInt32(sides) + 1)
        for i in 0..<sides {
            let (p, q) = (start + UInt32(i), start + UInt32((i + 1) % sides))
            mesh.indices += [apex, q, p, middle, p, q]
        }
    }

    static func cylinder(into mesh: inout DimensionalMesh, from: SIMD3<Double>, to: SIMD3<Double>, radius: Double) {
        let a = simd_normalize(to - from)
        let (u, v) = across(a)
        let sides = 12
        let start = UInt32(mesh.vertices.count)
        for end in [from, to] {
            for i in 0..<sides {
                let t = Double(i) / Double(sides) * 2 * .pi
                let out = u * cos(t) + v * sin(t)
                mesh.vertices.append(DimensionalVertex(position: SIMD3<Float>(end + out * radius), normal: SIMD3<Float>(out)))
            }
        }
        for i in 0..<sides {
            let (p, q) = (start + UInt32(i), start + UInt32((i + 1) % sides))
            let (r, s) = (p + UInt32(sides), q + UInt32(sides))
            mesh.indices += [p, q, s, p, s, r]
        }
    }

    /// A small ball, for where the largest is.
    public static func marker(at point: SIMD3<Double>, radius: Double) -> DimensionalMesh {
        var mesh = DimensionalMesh(vertices: [], indices: [])
        let (rings, sides) = (8, 16)
        for ring in 0...rings {
            let phi = Double(ring) / Double(rings) * .pi
            for side in 0..<sides {
                let theta = Double(side) / Double(sides) * 2 * .pi
                let n = SIMD3(sin(phi) * cos(theta), sin(phi) * sin(theta), cos(phi))
                mesh.vertices.append(DimensionalVertex(position: SIMD3<Float>(point + n * radius), normal: SIMD3<Float>(n)))
            }
        }
        for ring in 0..<rings {
            for side in 0..<sides {
                let p = UInt32(ring * sides + side), q = UInt32(ring * sides + (side + 1) % sides)
                let (r, s) = (p + UInt32(sides), q + UInt32(sides))
                mesh.indices += [p, r, s, p, s, q]
            }
        }
        return mesh
    }
}

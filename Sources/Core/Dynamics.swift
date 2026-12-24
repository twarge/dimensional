// SPDX-License-Identifier: Apache-2.0

import Foundation
import simd

// Studies of how the parts move: how they ring, what a shock or random
// vibration through what holds them does, and what a fall onto a hard floor
// does. Each is a structural study (`Feature.StructuralStudy`) of its own
// kind, under Mechanical with stress, held by the same fixtures and solved on
// the same cubes; the kernel works them out (Kernel/src/structural/dynamics.rs)
// and gives back, for each node of the parts, a few fields of displacement
// and stress and a few numbers more. What is shown is one of those fields,
// or a moment made of them, laid out over the grid as a stress study's
// results are (`StructuralAnalysis.nodes`), so that all that colors and
// moves the parts for a stress study does so for these.

extension Feature.StructuralStudy {
    public enum Analysis: String, CaseIterable, Codable, Sendable, Identifiable {
        case stress, modes, shock, vibration, drop

        public var id: String { rawValue }

        public var title: String {
            switch self {
            case .stress: "Stress"
            case .modes: "Modes"
            case .shock: "Shock"
            case .vibration: "Random Vibration"
            case .drop: "Drop"
            }
        }

        /// What the study is written as: its own name, `stress(…)`.
        public var statement: String { rawValue }

        public init?(statement: String) { self.init(rawValue: statement) }

        /// What is written in its braces.
        public var conditions: [String] {
            switch self {
            case .stress: ["fixture", "load", "contact"]
            case .modes, .shock, .vibration: ["fixture"]
            case .drop: []
            }
        }

        public var symbol: String {
            switch self {
            case .stress: "arrow.down.to.line.compact"
            case .modes: "waveform.path"
            case .shock: "bolt.horizontal"
            case .vibration: "waveform"
            case .drop: "arrow.down.to.line"
            }
        }

        /// What the parts can be colored by in it.
        public var quantities: [Quantity] {
            switch self {
            case .stress: [.vonMises, .maxPrincipal, .minPrincipal, .displacement, .dx, .dy, .dz, .safety]
            case .modes: [.displacement, .dx, .dy, .dz, .vonMises]
            case .shock: [.peak, .vonMises, .maxPrincipal, .minPrincipal, .displacement, .dx, .dy, .dz, .acceleration, .safety]
            case .vibration: [.peak, .displacement, .dx, .dy, .dz, .acceleration, .safety]
            case .drop: [.peak, .vonMises, .maxPrincipal, .minPrincipal, .displacement, .dx, .dy, .dz, .safety]
            }
        }

        /// What a new study of it is colored by.
        public var standardQuantity: Quantity {
            switch self {
            case .stress: .vonMises
            case .modes: .displacement
            case .shock, .vibration, .drop: .peak
            }
        }

        /// `quantity`, where it means something here; else what does.
        public func shows(_ quantity: Quantity) -> Quantity {
            quantities.contains(quantity) ? quantity : standardQuantity
        }

        /// Whether its stresses are real ones, to be held against a yield.
        public var hasStress: Bool { self != .modes }

        /// Whether the parts are drawn moved: not by a vibration, whose
        /// movements are spreads with no way to them.
        public var isDeformed: Bool { self != .vibration }

        /// Whether it is solved by its modes.
        public var isModal: Bool { self == .modes || self == .shock || self == .vibration }
    }

    /// The shape of a shock's pulse.
    public enum Pulse: String, CaseIterable, Codable, Sendable, Identifiable {
        case halfSine, haversine, sawtooth, trapezoid, square

        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .halfSine: "Half Sine"
            case .haversine: "Haversine"
            case .sawtooth: "Terminal-Peak Sawtooth"
            case .trapezoid: "Trapezoid"
            case .square: "Square"
            }
        }

        /// Its acceleration at a share `s` of the way through it, of its peak.
        public func value(at s: Double) -> Double {
            guard s >= 0, s <= 1 else { return 0 }
            switch self {
            case .halfSine: return sin(.pi * s)
            case .haversine: return 0.5 * (1 - cos(2 * .pi * s))
            case .sawtooth: return s
            case .trapezoid: return Swift.min(s / 0.1, 1, (1 - s) / 0.1)
            case .square: return 1
            }
        }
    }

    /// A random vibration's spectrum unless another is given: flat at
    /// 0.04 g²/Hz from 80 to 350 Hz, rising 3 dB an octave below and falling
    /// 3 dB an octave above, as NAVMAT P-9492's screen does: 6.06 g RMS.
    public static let standardPSD: [SIMD2<Double>] = [SIMD2(20, 0.01), SIMD2(80, 0.04), SIMD2(350, 0.04), SIMD2(2000, 0.007)]

    public static let modeCounts = 1...60

    /// What the study is solved for, apart from the parts and what holds
    /// them: two studies alike in it find the same.
    var solveKey: String {
        analysis == .stress
            ? "\(resolution)|\(acceleration)|\(contact)|\(heat?.uuidString ?? "")|\(stressFreeAt ?? .nan)"
            : "\(resolution)|" + Kernel.encode(Structural.dynamicAsk(self))
    }
}

/// How a part drawn by a study of how the parts move moves while it plays:
/// each vertex of its mesh moved by some of each of a few shapes.
public struct PartMotion: Sendable {
    /// For each shape, how far it moves each vertex, as drawn.
    public var shapes: [[SIMD3<Float>]]
    /// How much of each shape there is at each of the moments played,
    /// evenly over `period`; for a swing, one moment, swung to and fro.
    public var weights: [[Float]]
    public var swings: Bool
    /// Seconds to swing or to play through once.
    public var period: Double
    /// Seconds into its loop at which it is as the part is drawn still: a
    /// mode swung full out, or the moment of a shock or a drop that is
    /// shown (`StructuralAnalysis.rest(of:study:)`). Played from there, and
    /// asked to stop, played on to there before it holds.
    public var rest = 0.0

    public init(shapes: [[SIMD3<Float>]], weights: [[Float]], swings: Bool, period: Double) {
        self.shapes = shapes
        self.weights = weights
        self.swings = swings
        self.period = period
    }

    /// Seconds from one beginning to the next: a swing, or a play through
    /// and the moment it is held at the end.
    public var loop: Double { swings ? period : period * 1.15 }

    /// The first time, `seconds` after it began playing or later, that it
    /// is at its rest.
    public func nextRest(after seconds: Double) -> Double {
        rest + Swift.max(((seconds - rest) / loop).rounded(.up), 0) * loop
    }

    /// How much of each shape there is `seconds` after it began playing.
    public func mix(at seconds: Double) -> [Float] {
        guard let first = weights.first else { return [] }
        if swings {
            let s = Float(sin(2 * .pi * seconds / period))
            return first.map { $0 * s }
        }
        // Played through, then held a moment at the end, and again.
        let at = Swift.min(seconds.truncatingRemainder(dividingBy: loop) / period, 1) * Double(weights.count - 1)
        let k = Swift.min(Int(at), weights.count - 1)
        let t = Float(at - Double(k))
        guard k + 1 < weights.count else { return weights[k] }
        return zip(weights[k], weights[k + 1]).map { $0 + ($1 - $0) * t }
    }

    /// How far each vertex is moved `seconds` after it began playing.
    public func offsets(at seconds: Double) -> [SIMD3<Float>] {
        let mix = mix(at: seconds)
        guard let count = shapes.first?.count else { return [] }
        var out = [SIMD3<Float>](repeating: .zero, count: count)
        for (shape, w) in zip(shapes, mix) where w != 0 {
            for i in 0..<count { out[i] += w * shape[i] }
        }
        return out
    }
}

extension StructuralAnalysis {
    /// What a study of how the parts move found.
    public struct Dynamics: Sendable {
        public struct Mode: Sendable {
            /// Hz.
            public var frequency: Double
            /// How much the base moving along x, y and z drives it, √kg.
            public var participation: SIMD3<Double>
            /// Of the mass the base moves, along each.
            public var share: SIMD3<Double>
            public var effectiveMass: SIMD3<Double>
            /// The share of its strain energy in each part, as the
            /// analysis's bodies are laid out.
            public var strain: [Double] = []
            /// The loss factor its materials give it, as the kernel works
            /// it out from `strain`.
            public var loss: Double?
            /// The loss factor of the heat that flows, as it rings, from
            /// what it squeezes to what it stretches: thermoelastic damping.
            public var thermoelastic: Double?
            /// Hz, as the modes were solved, every material as stiff as its
            /// Young's modulus says; `frequency` is where it rings with each
            /// as stiff as it is there. Nil where they are the same.
            public var solved: Double?
            /// How sharply it rings: its frequency over the width of its
            /// peak, from the parts' materials, the heat flowing in them and
            /// the damping added.
            /// Nil for a rigid motion, and for a shock given as a response
            /// spectrum, which says its own damping.
            public var quality: Double?
        }

        /// A moment of a shock or a drop.
        public struct Moment: Sendable {
            /// s.
            public var time: Double
            /// How much of each field it is, for a shock.
            public var coordinates: [Double]
            /// For a shock, the base's acceleration then, m/s²; for a drop,
            /// what the floor pushes with, N.
            public var base: Double
        }

        public var analysis: Feature.StructuralStudy.Analysis
        public var modes: [Mode] = []
        /// Rigid motions of parts nothing holds, left out of the modes.
        public var rigid = 0
        /// kg.
        public var movingMass = 0.0
        /// kg of all the parts, held or not.
        public var mass = 0.0
        public var frames: [Moment] = []
        /// The moment the stress is greatest.
        public var peak: Moment?
        /// Each node the numbers are of: its place among the grid's nodes.
        public var used: [Int32] = []
        /// How many fields of displacement and stress there are, nine
        /// numbers for each node each, and then how many numbers more.
        public var fields = 0
        public var extra = 0
        public var values: [Float] = []
        /// A shock worked out from a response spectrum, not a pulse.
        public var isSpectrum = false
        /// The share of critical damping added to each mode, as the study
        /// last shown says: what its Q was worked out with.
        public var added = 0.0
        /// The parts' materials, in order, and how warm the study says they
        /// are, °C: what each mode's stiffness at each frequency is worked
        /// out from.
        public var materials: [PartMaterial] = []
        public var celsius = 20.0
        /// s.
        public var step = 0.0
        public var steps = 0
        public var duration = 0.0
        /// g RMS, and (Hz, g²/Hz).
        public var inputRMS = 0.0
        public var input: [SIMD2<Double>] = []
        public var response: [SIMD2<Double>] = []
        public var miles: Double?
        public var milesMode: Int?
        /// g, and where.
        public var maxAcceleration: Double?
        public var maxAccelerationAt: SIMD3<Double>?
        /// m/s.
        public var speed = 0.0
        /// s.
        public var contact: ClosedRange<Double>?
        /// N; and how hard the floor slowed the parts on average while
        /// they touched it, g.
        public var peakForce = 0.0
        public var deceleration = 0.0
        public var rebound = 0.0
        /// J: as they land, and at the end moving and strained.
        public var energy = SIMD3<Double>.zero
        /// (s, N).
        public var force: [SIMD2<Double>] = []

        /// The weights of the fields a moment `time` ms after it begins is
        /// made of; nil for the moment the stress is greatest.
        public func weights(at time: Double?) -> [Double] {
            var out = [Double](repeating: 0, count: fields)
            guard fields > 0 else { return out }
            switch analysis {
            case .drop:
                // A field to each moment kept, and the worst last.
                guard let time, frames.count > 0 else {
                    out[fields - 1] = 1
                    return out
                }
                let seconds = time / 1000
                guard let after = frames.firstIndex(where: { $0.time >= seconds }) else {
                    out[frames.count - 1] = 1
                    return out
                }
                guard after > 0 else {
                    out[0] = 1
                    return out
                }
                let (a, b) = (frames[after - 1].time, frames[after].time)
                let t = b > a ? (seconds - a) / (b - a) : 1
                out[after - 1] = 1 - t
                out[after] = t
                return out
            default:
                guard let time, !isSpectrum, frames.count > 1 else {
                    let peak = peak?.coordinates ?? []
                    for k in 0..<Swift.min(peak.count, fields) { out[k] = peak[k] }
                    return out
                }
                let seconds = time / 1000
                let after = frames.firstIndex(where: { $0.time >= seconds }) ?? frames.count - 1
                let before = Swift.max(after - 1, 0)
                let (a, b) = (frames[before].time, frames[after].time)
                let t = b > a ? Swift.min(Swift.max((seconds - a) / (b - a), 0), 1) : 1
                for k in 0..<fields {
                    let x = k < frames[before].coordinates.count ? frames[before].coordinates[k] : 0
                    let y = k < frames[after].coordinates.count ? frames[after].coordinates[k] : 0
                    out[k] = x + (y - x) * t
                }
                return out
            }
        }

        /// The moment shown, s: the one asked for, or the worst.
        public func moment(_ time: Double?) -> Double? {
            if let time { return time / 1000 }
            switch analysis {
            case .drop, .shock: return isSpectrum ? nil : peak?.time
            default: return nil
            }
        }

        /// How long it was followed for, ms.
        public var length: Double { (frames.last?.time ?? 0) * 1000 }

        /// A mode's Q, one over its loss factor: each part's material's
        /// loss factor as much as the mode strains that part (the modal
        /// strain energy method), and twice `added`, a share of critical
        /// damping for what the parts are held and touched by. Nil for a
        /// rigid motion.
        public static func quality(of mode: Mode, materials: [PartMaterial], added: Double) -> Double? {
            guard mode.frequency > 0 else { return nil }
            var loss = 2 * Swift.max(added, 0)
            if let own = mode.loss {
                loss += own
            } else if mode.strain.isEmpty {
                loss += (materials.first ?? Structural.assumed).lossFactor
            } else {
                for (share, material) in zip(mode.strain, materials) { loss += share * material.lossFactor }
            }
            loss += Swift.max(mode.thermoelastic ?? 0, 0)
            return loss > 0 ? 1 / loss : nil
        }

        /// kg: the force the base feels per acceleration it is shaken with
        /// along `axis` at `hz`, its apparent mass, as a shaker's force
        /// gauge reads it. Slow, it is all the parts' mass; at each mode,
        /// about that mode's effective mass times its Q; past them, what
        /// follows the base whatever it does. Each mode answers as an
        /// oscillator with a loss factor of 1/Q, m (1 + iη) / (1 − f²/fᵢ² + iη),
        /// and they are summed as they are in phase or not, so that between
        /// two the base may feel less than either. What is held, and the
        /// modes above those found, follow the base throughout.
        public func apparentMass(at hz: Double, along axis: Int) -> Double {
            apparentMasses(at: hz)[axis]
        }

        /// The apparent mass along x, y and z at `hz`, kg (see
        /// `apparentMass(at:along:)`). A mode whose materials change with
        /// frequency, as plastics do, answers with their complex moduli at
        /// `hz`: m r / (r − f²/f₀²), r its stiffness over what it was
        /// solved with and f₀ the frequency it was solved at, which is
        /// m (1 + iη) / (1 − f²/fᵢ² + iη) where nothing changes.
        public func apparentMasses(at hz: Double) -> SIMD3<Double> {
            var real = SIMD3(repeating: mass), imaginary = SIMD3<Double>.zero
            for mode in modes {
                guard mode.frequency > 0, let q = mode.quality, q > 0 else { continue }
                var (r, f0) = ((real: 1.0, imaginary: 1 / q), mode.frequency)
                if let solved = mode.solved, solved > 0, let own = stiffness(of: mode, at: hz) { (r, f0) = (own, solved) }
                let (a, b) = (r.real - (hz / f0) * (hz / f0), r.imaginary)
                let d = a * a + b * b
                real += mode.effectiveMass * ((r.real * a + r.imaginary * b) / d - 1)
                imaginary += mode.effectiveMass * ((r.imaginary * a - r.real * b) / d)
            }
            return (real * real + imaginary * imaginary).squareRoot()
        }

        /// A mode's stiffness at `hz` over what it was solved with, as a
        /// complex number: its materials' complex moduli at `hz` and the
        /// study's temperature, as much of each as it strains, and the heat
        /// flowing in it and the damping added as loss besides. Its loss
        /// factor is its imaginary part over its real. Nil when how it
        /// strains each material is not known.
        public func stiffness(of mode: Mode, at hz: Double) -> (real: Double, imaginary: Double)? {
            guard !mode.strain.isEmpty, mode.strain.count == materials.count else { return nil }
            var (real, imaginary) = (0.0, 0.0)
            for (share, material) in zip(mode.strain, materials) {
                let m = material.modulus(hz: hz, celsius: celsius)
                real += share * m.real
                imaginary += share * m.imaginary
            }
            guard real > 0 else { return nil }
            return (real, imaginary + real * (Swift.max(mode.thermoelastic ?? 0, 0) + 2 * Swift.max(added, 0)))
        }

        /// The apparent mass along x, y and z, kg, from a third of the
        /// lowest mode to a quarter past the highest found: evenly on a log
        /// scale, and thick across each mode's peak however sharp it is.
        /// Empty where the parts are not held, so that no base shakes them.
        public var spectrum: [(hz: Double, mass: SIMD3<Double>)] {
            let elastic = modes.filter { $0.frequency > 0 && ($0.quality ?? 0) > 0 }
            guard rigid == 0, let low = elastic.map(\.frequency).min(), let high = elastic.map(\.frequency).max() else { return [] }
            let (start, end) = (low / 3, high * 1.25)
            var frequencies = (0...300).map { start * Foundation.pow(end / start, Double($0) / 300) }
            for mode in elastic {
                // Half the width of its peak where it has half its power.
                let half = mode.frequency / (2 * mode.quality!)
                for k in [0, 0.3, 0.6, 1, 1.5, 2, 3, 5, 8, 13, 20, 40] as [Double] {
                    frequencies += [mode.frequency - k * half, mode.frequency + k * half]
                }
            }
            var points = [(hz: Double, mass: SIMD3<Double>)]()
            for hz in frequencies.filter({ $0 >= start && $0 <= end }).sorted() where hz > (points.last?.hz ?? 0) {
                points.append((hz, apparentMasses(at: hz)))
            }
            return points
        }
    }

    /// Lays out over the grid the field or the moment `study` shows: a
    /// mode, scaled so that it moves a point at most one; a moment of a
    /// shock or a drop; a vibration's spreads.
    mutating func showMoment(of study: Feature.StructuralStudy) {
        // Each mode's Q, as it is damped: in a shock and a vibration as
        // the kernel damped it, half the loss factor and what is added.
        if var found = dynamics, found.analysis.isModal {
            let materials = bodies.map { $0.material ?? Structural.assumed }
            found.added = found.isSpectrum ? 0 : study.damping
            found.materials = materials
            found.celsius = study.temperature
            for index in found.modes.indices {
                found.modes[index].quality = found.isSpectrum
                    ? nil : Dynamics.quality(of: found.modes[index], materials: materials, added: study.damping)
            }
            dynamics = found
        }
        guard let dynamics else { return }
        shownMode = Swift.min(Swift.max(study.mode - 1, 0), Swift.max(dynamics.modes.count - 1, 0))
        shownTime = dynamics.moment(study.time)
        isWorstMoment = study.time == nil
        let n = grid.cells
        let count = (n.x + 1) * (n.y + 1) * (n.z + 1)
        let per = Self.perNode
        let used = dynamics.used.count
        guard dynamics.values.count >= (dynamics.fields * per + dynamics.extra) * used else { return }
        var nodes = [Float](repeating: .nan, count: count * per)
        var extras = [Float](repeating: .nan, count: count * 2)
        let values = dynamics.values
        let tail = dynamics.fields * per * used
        func place(_ node: Int32) -> SIMD3<Double> {
            let i = Int(node)
            let m = SIMD3(n.x + 1, n.y + 1, n.z + 1)
            return grid.origin + SIMD3(Double(i % m.x), Double(i / m.x % m.y), Double(i / (m.x * m.y))) * grid.spacing
        }
        switch dynamics.analysis {
        case .modes:
            guard dynamics.fields > 0 else { return }
            let k = Swift.min(Swift.max(study.mode - 1, 0), dynamics.fields - 1)
            var largest: Float = 0, at = 0
            for j in 0..<used {
                let b = (k * used + j) * per
                let length = simd_length(SIMD3(values[b], values[b + 1], values[b + 2]))
                if length > largest { (largest, at) = (length, j) }
            }
            let scale = largest > 0 ? 1 / largest : 0
            var most = 0.0, mostAt = 0
            for (j, node) in dynamics.used.enumerated() {
                let b = (k * used + j) * per
                for c in 0..<per { nodes[Int(node) * per + c] = values[b + c] * scale }
                let vm = Point(displacement: .zero, stress: (3..<9).map { Double(values[b + $0] * scale) }).vonMises
                if vm > most { (most, mostAt) = (vm, j) }
            }
            maxDisplacement = largest > 0 ? 1 : nil
            maxDisplacementAt = used > 0 ? place(dynamics.used[at]) : nil
            maxStress = most
            maxStressAt = used > 0 ? place(dynamics.used[mostAt]) : nil
        case .shock, .drop:
            let weights = dynamics.weights(at: study.time)
            for (j, node) in dynamics.used.enumerated() {
                var sum = [Float](repeating: 0, count: per)
                for (k, w) in weights.enumerated() where w != 0 {
                    let b = (k * used + j) * per
                    let w = Float(w)
                    for c in 0..<per { sum[c] += w * values[b + c] }
                }
                let at = Int(node)
                for c in 0..<per { nodes[at * per + c] = sum[c] }
                let e = tail + j * dynamics.extra
                extras[2 * at] = values[e]
                if dynamics.analysis == .shock { extras[2 * at + 1] = values[e + 1] }
            }
        case .vibration:
            for (j, node) in dynamics.used.enumerated() {
                let e = tail + j * dynamics.extra
                let at = Int(node)
                for c in 0..<per { nodes[at * per + c] = values[e + c] }
                extras[2 * at] = 3 * values[e + 9]
                extras[2 * at + 1] = values[e + 10]
            }
        case .stress:
            return
        }
        self.nodes = nodes
        self.extras = extras
    }

    /// How a part's mesh moves while the study plays: a mode swinging, a
    /// shock's or a drop's moments one after another, each `exaggeration`
    /// times as far as it really is. Nil where it does not play.
    ///
    /// A drop keeps a field for each of its moments, each a shape here, for
    /// every vertex: the shapes are worked out together, a stretch of one
    /// shape's vertices to each thread, reading the fields through raw
    /// buffers, which a Debug build otherwise spends most of its time
    /// checking.
    public func motion(of mesh: DimensionalMesh, study: Feature.StructuralStudy) -> PartMotion? {
        guard let dynamics, let scale = exaggeration, scale > 0, problem == nil, !mesh.vertices.isEmpty else { return nil }
        let used = dynamics.used.count
        let per = Self.perNode
        let times = Float(scale)
        // The fields played, each as many times as far as it is drawn, and
        // how much of each there is at each moment played.
        let fields: [Int]
        let scales: [Float]
        let weights: [[Float]]
        let swings: Bool
        let period: Double
        switch dynamics.analysis {
        case .modes:
            guard dynamics.fields > 0 else { return nil }
            let k = Swift.min(Swift.max(study.mode - 1, 0), dynamics.fields - 1)
            // As it is shown: scaled to move a point at most one.
            let largest = dynamics.values.withUnsafeBufferPointer { values in
                var largest: Float = 0
                for j in 0..<used {
                    let b = (k * used + j) * per
                    largest = Swift.max(largest, simd_length(SIMD3(values[b], values[b + 1], values[b + 2])))
                }
                return largest
            }
            guard largest > 0 else { return nil }
            fields = [k]
            scales = [times / largest]
            weights = [[1]]
            swings = true
            period = 1.2
        case .shock:
            guard !dynamics.isSpectrum, dynamics.frames.count > 1 else { return nil }
            fields = Array(0..<dynamics.fields)
            scales = [Float](repeating: times, count: fields.count)
            weights = dynamics.frames.map { frame in (0..<dynamics.fields).map { Float($0 < frame.coordinates.count ? frame.coordinates[$0] : 0) } }
            swings = false
            period = 4
        case .drop:
            let kept = dynamics.fields - 1
            guard kept > 1 else { return nil }
            fields = Array(0..<kept)
            scales = [Float](repeating: times, count: kept)
            weights = (0..<kept).map { k in (0..<kept).map { Float($0 == k ? 1 : 0) } }
            swings = false
            period = 3
        case .stress, .vibration:
            return nil
        }
        // In plain numbers rather than SIMD ones, which a Debug build works
        // out a call at a time.
        let n = grid.cells
        let (nx, ny, nz) = (n.x, n.y, n.z)
        let (mx, my) = (nx + 1, ny + 1)
        // Each grid node's place among the used ones.
        var place = [Int32](repeating: -1, count: mx * my * (nz + 1))
        dynamics.used.withUnsafeBufferPointer { nodes in
            place.withUnsafeMutableBufferPointer { place in
                for j in 0..<nodes.count { place[Int(nodes[j])] = Int32(j) }
            }
        }
        // Each vertex's corners among the used nodes, and their shares.
        let vertices = mesh.vertices.count
        var corners = [Int32](repeating: -1, count: vertices * 8)
        var shares = [Float](repeating: 0, count: vertices * 8)
        let (ox, oy, oz) = (grid.origin.x, grid.origin.y, grid.origin.z), spacing = grid.spacing
        /// Which cell along an axis a coordinate is in, and how far across.
        func cell(_ value: Float, _ origin: Double, _ cells: Int) -> (Int, Double) {
            let clamped = Swift.min(Swift.max((Double(value) - origin) / spacing, 0), Double(cells))
            let low = Swift.min(Int(clamped), cells - 1)
            return (low, clamped - Double(low))
        }
        mesh.vertices.withUnsafeBufferPointer { points in
            place.withUnsafeBufferPointer { place in
                corners.withUnsafeMutableBufferPointer { corners in
                    shares.withUnsafeMutableBufferPointer { shares in
                        let (place, corners, shares) = (place.baseAddress!, corners.baseAddress!, shares.baseAddress!)
                        var v = 0
                        while v < vertices {
                            let position = points[v].position
                            let (lx, px) = cell(position.x, ox, nx)
                            let (ly, py) = cell(position.y, oy, ny)
                            let (lz, pz) = cell(position.z, oz, nz)
                            var total: Float = 0
                            var corner = 0
                            while corner < 8 {
                                let (hx, hy, hz) = (corner & 1, (corner >> 1) & 1, (corner >> 2) & 1)
                                let share = (hx == 1 ? px : 1 - px) * (hy == 1 ? py : 1 - py) * (hz == 1 ? pz : 1 - pz)
                                let j = place[lx + hx + mx * (ly + hy + my * (lz + hz))]
                                if j >= 0 {
                                    let w = Float(Swift.max(share, 1e-6))
                                    corners[v * 8 + corner] = j
                                    shares[v * 8 + corner] = w
                                    total += w
                                }
                                corner += 1
                            }
                            if total > 0 {
                                var c = v * 8
                                while c < v * 8 + 8 {
                                    shares[c] /= total
                                    c += 1
                                }
                            }
                            v += 1
                        }
                    }
                }
            }
        }
        // Every shape, one after another in a single run of vertices, set
        // to zero and copied out a byte at a time: a Debug build would
        // otherwise go a vector at a time.
        let count = fields.count
        let moved = UnsafeMutableBufferPointer<SIMD3<Float>>.allocate(capacity: count * vertices)
        defer { moved.deallocate() }
        let bytes = MemoryLayout<SIMD3<Float>>.stride * vertices
        if let base = moved.baseAddress { UnsafeMutableRawPointer(base).initializeMemory(as: UInt8.self, repeating: 0, count: bytes * count) }
        let chunks = vertices == 0 ? 1 : Swift.max(1, Swift.min(vertices / 1024, ProcessInfo.processInfo.activeProcessorCount * 2))
        dynamics.values.withUnsafeBufferPointer { values in
            corners.withUnsafeBufferPointer { corners in
                shares.withUnsafeBufferPointer { shares in
                    fields.withUnsafeBufferPointer { fields in
                        scales.withUnsafeBufferPointer { scales in
                            do {
                                // Written a number at a time, four to a
                                // vector, the fourth left zero.
                                let lanes = UnsafeMutableRawPointer(moved.baseAddress!).assumingMemoryBound(to: Float.self)
                                // Read through bare pointers, whose indexing
                                // a Debug build does in place, where a
                                // buffer's is a call that checks it.
                                let b = MotionBuffers(
                                    values: values.baseAddress!, corners: corners.baseAddress!, shares: shares.baseAddress!,
                                    fields: fields.baseAddress!, scales: scales.baseAddress!, moved: lanes
                                )
                                // Each thread writes vertices of its own, and
                                // only reads the rest.
                                DispatchQueue.concurrentPerform(iterations: count * chunks) { job in
                                    let b = b
                                    let (f, chunk) = job.quotientAndRemainder(dividingBy: chunks)
                                    let base = b.fields[f] * used
                                    let times = b.scales[f]
                                    let out = f * vertices
                                    // While loops: a Debug build steps a range
                                    // by calls, eight times a vertex.
                                    var v = vertices * chunk / chunks
                                    let end = vertices * (chunk + 1) / chunks
                                    while v < end {
                                        var (x, y, z): (Float, Float, Float) = (0, 0, 0)
                                        var c = v * 8
                                        while c < v * 8 + 8 {
                                            let j = Int(b.corners[c])
                                            if j >= 0 {
                                                let at = (base + j) * per, w = b.shares[c]
                                                x += w * b.values[at]
                                                y += w * b.values[at + 1]
                                                z += w * b.values[at + 2]
                                            }
                                            c += 1
                                        }
                                        let lane = (out + v) * 4
                                        b.moved[lane] = x * times
                                        b.moved[lane + 1] = y * times
                                        b.moved[lane + 2] = z * times
                                        v += 1
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        let shapes = (0..<count).map { f in
            [SIMD3<Float>](unsafeUninitializedCapacity: vertices) { shape, made in
                if let to = shape.baseAddress, let from = moved.baseAddress {
                    UnsafeMutableRawPointer(to).copyMemory(from: from + f * vertices, byteCount: bytes)
                }
                made = vertices
            }
        }
        return PartMotion(shapes: shapes, weights: weights, swings: swings, period: period)
    }

    private struct MotionBuffers: @unchecked Sendable {
        let values: UnsafePointer<Float>
        let corners: UnsafePointer<Int32>
        let shares: UnsafePointer<Float>
        let fields: UnsafePointer<Int>
        let scales: UnsafePointer<Float>
        /// Each vector's numbers, four to a vector.
        let moved: UnsafeMutablePointer<Float>
    }

    /// Whether `study`, drawn by this, plays its parts when it is asked to:
    /// a mode swung, a shock given as a pulse or a drop, moved at all, and
    /// not see-through.
    public func plays(_ study: Feature.StructuralStudy) -> Bool {
        !study.isosurface && dynamics != nil && (exaggeration ?? 0) > 0 && study.analysis != .vibration
            && !(study.analysis == .shock && study.spectrum.count >= 2)
    }

    /// What a part's motion is worked out from, in a word: what was solved
    /// (`key`), how far it is drawn, the mode, the part's mesh and how
    /// finely it is cut; not how the study is looked at, nor whether it
    /// plays, nor where it rests, which take no time to change.
    public func motionKey(_ key: String, study: Feature.StructuralStudy, fine: Float, revision: UInt64) -> String {
        "\(key)|\(exaggeration ?? -1)|\(study.mode)|\(study.damping)|\(fine)|\(revision)"
    }

    /// `motion`, resting where `study` draws the parts still.
    public func resting(_ motion: PartMotion?, study: Feature.StructuralStudy) -> PartMotion? {
        guard var motion else { return nil }
        motion.rest = rest(of: motion, study: study)
        return motion
    }

    /// Seconds into `motion`'s loop at which it is as `study` draws the
    /// parts still: a mode swung full out, the way it is drawn; or the
    /// moment of a shock or a drop that is shown, its worst unless another
    /// is picked, as near as a moment played comes to it.
    public func rest(of motion: PartMotion, study: Feature.StructuralStudy) -> Double {
        if motion.swings { return motion.period / 4 }
        let count = motion.weights.count
        guard let dynamics, count > 1 else { return 0 }
        let frames = Array(dynamics.frames.prefix(count))
        guard let seconds = study.time.map({ $0 / 1000 }) ?? dynamics.peak?.time, !frames.isEmpty else { return motion.period }
        let k = frames.indices.min { abs(frames[$0].time - seconds) < abs(frames[$1].time - seconds) } ?? count - 1
        return Double(k) / Double(count - 1) * motion.period
    }
}

extension Structural {
    struct DynamicReport: Decodable {
        struct Body: Decodable {
            var elements: Int
            var followed: Double
            var held: Bool
            var across: Double?
            var maxStress: Double?
            var maxDisplacement: Double?
            var minSafety: Double?
            var maxAcceleration: Double?
            var rmsStress: Double?
        }

        struct Mode: Decodable {
            var frequency: Double
            var participation: [Double]
            var effectiveMass: [Double]
            var share: [Double]
            var rigid: Bool
            var strain: [Double]?
            var loss: Double?
            var thermoelastic: Double?
            var solved: Double?
        }

        struct Frame: Decodable {
            var time: Double
            var coordinates: [Double]?
            var base: Double
        }

        var bodies: [Body]
        var used: Int
        var fields: Int
        var extra: Int
        var modes: [Mode]
        var rigid: Int
        var movingMass: Double
        var mass: Double?
        var iterations: Int
        var residual: Double
        var converged: Bool
        var levels: Int
        var unheld: [Int]
        var held: Int
        var missed: Int
        var frames: [Frame]
        var peak: Frame?
        var maxStress: Double?
        var maxStressAt: [Double]?
        var maxDisplacement: Double?
        var maxDisplacementAt: [Double]?
        var maxAcceleration: Double?
        var maxAccelerationAt: [Double]?
        var step: Double
        var steps: Int
        var duration: Double
        var inputRms: Double
        var input: [[Double]]
        var response: [[Double]]
        var miles: Double?
        var milesMode: Int?
        var speed: Double
        var contact: [Double]?
        var peakForce: Double
        var deceleration: Double
        var rebound: Double
        var energy: [Double]
        var force: [[Double]]
    }

    /// What the kernel is asked of a study of how the parts move, on top
    /// of what a stress study asks: in SI units, as it takes them.
    static func dynamicAsk(_ study: Feature.StructuralStudy) -> [String: Any] {
        let g = Feature.StructuralStudy.gravity
        var ask: [String: Any] = [
            "analysis": study.analysis.rawValue,
            "modes": Swift.min(Swift.max(study.modeCount, Feature.StructuralStudy.modeCounts.lowerBound), Feature.StructuralStudy.modeCounts.upperBound),
        ]
        // A modes study's damping is how its spectrum is drawn, which
        // solves nothing again.
        if study.analysis == .shock || study.analysis == .vibration {
            ask["damping"] = Swift.min(Swift.max(study.damping, 0), 0.5)
            ask["direction"] = [study.direction.x, study.direction.y, study.direction.z]
        }
        // How warm the parts are, K: what heat flowing loses with, and what
        // the plastics' tables are for.
        if study.analysis.isModal { ask["temperature"] = study.temperature + 273.15 }
        switch study.analysis {
        case .shock:
            if study.spectrum.count >= 2 {
                ask["spectrum"] = study.spectrum.map { [$0.x, $0.y * g] }
            } else {
                ask["pulse"] = ["shape": study.pulse.rawValue, "peak": study.peak * g, "duration": study.duration / 1000]
            }
        case .vibration:
            ask["psd"] = study.psd.map { [$0.x, $0.y * g * g] }
        case .drop:
            ask["fall"] = [
                "speed": (2 * g * Swift.max(study.height, 0) / 1000).squareRoot(),
                "down": [study.down.x, study.down.y, study.down.z],
            ]
        case .stress, .modes:
            break
        }
        return ask
    }

    /// Reads what the kernel found of a study of how the parts move into
    /// `analysis`, its bodies laid out as `bodies` are.
    static func read(
        dynamic data: Data, values: [Float], study: Feature.StructuralStudy, bodies: [StructuralBody],
        into analysis: inout StructuralAnalysis, hasFixtures: Bool
    ) throws {
        let report = try JSONDecoder().decode(DynamicReport.self, from: data)
        func vector(_ list: [Double]?) -> SIMD3<Double>? {
            list.flatMap { $0.count == 3 ? SIMD3($0[0], $0[1], $0[2]) : nil }
        }
        analysis.iterations = report.iterations
        analysis.residual = report.residual
        analysis.converged = report.converged
        analysis.levels = report.levels
        for (index, body) in bodies.enumerated() where index < report.bodies.count {
            let found = report.bodies[index]
            analysis.bodies.append(StructuralAnalysis.Body(
                id: body.feature, label: body.label, material: body.material, elements: found.elements,
                maxStress: found.maxStress, maxDisplacement: found.maxDisplacement, minSafety: found.minSafety,
                yieldStrength: (body.material ?? assumed).yieldStrength, isHeld: found.held,
                maxAcceleration: found.maxAcceleration, rmsStress: found.rmsStress
            ))
            if found.elements == 0 {
                analysis.notes.append("\(body.label) is too fine for the cells to find and was left out; raise the resolution.")
            } else if found.followed < 0.8 || found.followed > 1.25 {
                analysis.notes.append("\(body.label) is too fine for the cells to follow well; raise the resolution.")
            } else if let note = thinNote(
                body.label, across: found.across, resolution: study.resolution,
                what: study.analysis == .modes ? "frequencies" : "stresses"
            ) {
                analysis.notes.append(note)
            }
            if body.material == nil {
                analysis.notes.append("\(body.label) has no material and was taken to be \(assumed.title.lowercased()).")
            }
        }
        if !report.unheld.isEmpty, study.analysis != .modes {
            let names = report.unheld.compactMap { bodies.indices.contains($0 - 1) ? bodies[$0 - 1].label : nil }
            analysis.problem = !hasFixtures
                ? "Nothing holds the parts: a \(study.analysis == .shock ? "shock" : "vibration") comes in through fixtures. Add one to a face."
                : names.count == 1
                ? "\(names[0]) is not held: fix one of its faces, or make it touch a part that is."
                : "\(ListFormatter.localizedString(byJoining: names)) are not held: fix a face of each, or make them touch a part that is."
            return
        }
        var dynamics = StructuralAnalysis.Dynamics(analysis: study.analysis)
        dynamics.modes = report.modes.map {
            func v(_ list: [Double]) -> SIMD3<Double> { list.count == 3 ? SIMD3(list[0], list[1], list[2]) : .zero }
            return .init(
                frequency: $0.frequency, participation: v($0.participation), share: v($0.share), effectiveMass: v($0.effectiveMass),
                strain: $0.strain ?? [], loss: $0.loss, thermoelastic: $0.thermoelastic, solved: $0.solved
            )
        }
        dynamics.rigid = report.rigid
        dynamics.movingMass = report.movingMass
        dynamics.mass = report.mass ?? report.movingMass
        dynamics.frames = report.frames.map { .init(time: $0.time, coordinates: $0.coordinates ?? [], base: $0.base) }
        dynamics.peak = report.peak.map { .init(time: $0.time, coordinates: $0.coordinates ?? [], base: $0.base) }
        dynamics.fields = report.fields
        dynamics.extra = report.extra
        dynamics.values = values
        dynamics.isSpectrum = study.analysis == .shock && study.spectrum.count >= 2
        dynamics.step = report.step
        dynamics.steps = report.steps
        dynamics.duration = report.duration
        dynamics.inputRMS = report.inputRms
        dynamics.input = report.input.compactMap { $0.count == 2 ? SIMD2($0[0], $0[1]) : nil }
        dynamics.response = report.response.compactMap { $0.count == 2 ? SIMD2($0[0], $0[1]) : nil }
        dynamics.miles = report.miles
        dynamics.milesMode = report.milesMode
        dynamics.maxAcceleration = report.maxAcceleration
        dynamics.maxAccelerationAt = vector(report.maxAccelerationAt)
        dynamics.speed = report.speed
        dynamics.contact = report.contact.flatMap { $0.count == 2 && $0[1] >= $0[0] ? $0[0]...$0[1] : nil }
        dynamics.peakForce = report.peakForce
        dynamics.deceleration = report.deceleration
        dynamics.rebound = report.rebound
        dynamics.energy = vector(report.energy) ?? .zero
        dynamics.force = report.force.compactMap { $0.count == 2 ? SIMD2($0[0], $0[1]) : nil }
        // The nodes the numbers are of: each that is a corner of a cell of
        // a part, in order.
        let n = analysis.grid.cells
        let m = SIMD3(n.x + 1, n.y + 1, n.z + 1)
        var isUsed = [Bool](repeating: false, count: m.x * m.y * m.z)
        for z in 0..<n.z {
            for y in 0..<n.y {
                for x in 0..<n.x where analysis.cellBodies[x + n.x * (y + n.y * z)] > 0 {
                    let at = x + m.x * (y + m.y * z)
                    for corner in [0, 1, m.x, m.x + 1, m.x * m.y, m.x * m.y + 1, m.x * m.y + m.x, m.x * m.y + m.x + 1] {
                        isUsed[at + corner] = true
                    }
                }
            }
        }
        dynamics.used = isUsed.indices.compactMap { isUsed[$0] ? Int32($0) : nil }
        guard dynamics.used.count == report.used,
              values.count == (report.fields * StructuralAnalysis.perNode + report.extra) * report.used else {
            analysis.problem = "The study's results do not fit its parts."
            return
        }
        analysis.dynamics = dynamics
        analysis.maxStress = report.maxStress
        analysis.maxStressAt = vector(report.maxStressAt)
        analysis.maxDisplacement = report.maxDisplacement
        analysis.maxDisplacementAt = vector(report.maxDisplacementAt)
        if report.missed > 0 {
            analysis.notes.append("Some points of the faces found no part to act on; raise the resolution.")
        }
        if !report.converged {
            analysis.notes.append(study.analysis == .drop
                ? "The drop was cut short before the parts had left the floor."
                : "The modes had not settled after \(report.iterations) steps.")
        }
        if study.analysis.isModal, report.rigid > 0 {
            analysis.notes.append(
                "\(report.rigid) rigid motion\(report.rigid == 1 ? "" : "s") of parts nothing holds \(report.rigid == 1 ? "was" : "were") left out."
            )
        }
        if study.analysis == .shock || study.analysis == .vibration {
            // How much of what the base moves its modes take: what they do
            // not the missing mass takes, steadily.
            let d = simd_length(study.direction) > 0 ? simd_normalize(study.direction) : SIMD3(0, 0, 1)
            let taken = dynamics.modes.reduce(0.0) { $0 + simd_dot($1.share, d * d) }
            if taken < 0.8 {
                analysis.notes.append(
                    "The modes found move \(Int((taken * 100).rounded())) % of the mass the base moves; the rest is taken as following the base. Find more modes to be surer."
                )
            }
        }
    }
}

extension Feature.StructuralStudy.Analysis {
    /// What a new study of it is named.
    public var featureName: String {
        switch self {
        case .stress: "Stress"
        case .modes: "Modes"
        case .shock: "Shock"
        case .vibration: "Vibration"
        case .drop: "Drop"
        }
    }
}

extension Feature {
    /// What a structural study asks, for what it is called: Stress, Modes,
    /// Shock, Random Vibration or Drop.
    public var analysisTitle: String {
        if case let .structural(.study(study)) = kind { study.analysis.title } else { "Stress" }
    }
}

extension DocumentContents {
    /// Adds a study of `analysis`, open, beside the structural study `from`
    /// where there is one: with its fixtures, and for a stress study its
    /// loads, copied into the new one's braces. What a fixture or a load
    /// means nothing to is left: a drop is held by nothing.
    @discardableResult
    public mutating func addMechanicalStudy(
        _ analysis: Feature.StructuralStudy.Analysis, from study: UUID? = nil, of parts: [UUID] = []
    ) -> Feature {
        var settings = Feature.StructuralStudy(analysis)
        settings.parts = parts
        let source = study.flatMap { feature($0) }
        if let source, case let .structural(.study(old)) = source.kind {
            // Of the same parts, unless it is told which.
            if parts.isEmpty { settings.parts = old.parts }
            settings.safetyFactor = old.safetyFactor
            settings.marksYield = old.marksYield
            if (old.analysis == .stress) == (analysis == .stress) { settings.resolution = old.resolution }
        }
        var made = add(.structural(.study(settings)), named: analysis.featureName)
        if let index = features.firstIndex(where: { $0.id == made.id }) {
            features[index].container = source?.container
            made = features[index]
        }
        if let source {
            for condition in conditions(of: source.id) {
                guard case let .structural(structural) = condition.kind else { continue }
                switch structural {
                case .fixture: guard analysis.conditions.contains("fixture") else { continue }
                case .load: guard analysis.conditions.contains("load") else { continue }
                case .contact: guard analysis == .stress else { continue }
                case .study: continue
                }
                let copy = add(condition.kind, named: condition.shortName)
                if let index = features.firstIndex(where: { $0.id == copy.id }) {
                    features[index].inStudy = made.id
                    features[index].container = made.container
                    features[index].isSuppressed = condition.isSuppressed
                }
            }
        }
        openStudy(made.id)
        keepConditionsInStudies()
        return made
    }
}

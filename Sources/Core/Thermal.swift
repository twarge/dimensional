// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

/// What the parts stand in, as far as heat goes: what fills the space
/// between them and carries heat across it.
///
/// Apart from `PartMaterial`, which is what a part is cut from: nothing is
/// made of air, and nothing stands in aluminum.
public enum Medium: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case air, water, vacuum

    public var id: String { rawValue }
    public var title: String { rawValue.capitalized }

    /// W/(m·K), still and at room temperature. A vacuum carries nothing.
    public var thermalConductivity: Double {
        switch self {
        case .air: 0.026
        case .water: 0.6
        case .vacuum: 0
        }
    }

    /// kg/m³.
    public var density: Double {
        switch self {
        case .air: 1.18
        case .water: 997
        case .vacuum: 0
        }
    }

    /// J/(kg·K).
    public var specificHeat: Double {
        switch self {
        case .air: 1005
        case .water: 4180
        case .vacuum: 0
        }
    }
}

extension SectionPlane.Axis: Codable {}

extension Feature {
    /// A study of where heat goes: the parts as they stand, in a medium, in
    /// surroundings at one temperature. It makes no solid. What it finds is
    /// in `Evaluation.thermal`.
    public struct ThermalStudy: Codable, Hashable, Sendable {
        /// What the outside of the studied space is to heat.
        public enum Boundary: String, CaseIterable, Codable, Sendable, Identifiable {
            /// The medium is not solved for: each part's surface loses heat
            /// through a film, `h` or the part's own, to the medium beside
            /// it, which is at the temperature of the surroundings outside
            /// the parts, and mixed through to one temperature in each
            /// pocket of it the parts close off, such as the air in a box.
            case surfaces
            /// Loses heat to the surroundings through a film, `h`.
            case convection
            /// Held at the temperature of the surroundings.
            case fixed
            /// Passes nothing.
            case insulated

            public var id: String { rawValue }
            public var title: String {
                switch self {
                case .surfaces: "Convection from Parts"
                case .convection: "Convection at the Edge"
                case .fixed: "Held at Ambient"
                case .insulated: "Insulated"
                }
            }

            /// Whether a film coefficient means anything.
            public var convects: Bool { self == .surfaces || self == .convection }
        }

        public var medium = Medium.air
        /// The temperature of the surroundings, °C.
        public var ambient = 25.0
        public var boundary = Boundary.convection
        /// W/(m²·K), where the boundary convects.
        public var h = 10.0
        /// How far past the parts the studied space goes, each way.
        public var margin = 20.0
        /// How many cells the longest side of that space is cut into.
        public var resolution = 128
        /// m²·K/W where two parts touch; none is a perfect joint.
        public var contact = 0.0
        /// Whether the parts radiate, to the surroundings and to each other.
        public var radiation = false
        /// The axis a slice through the temperatures is drawn square to.
        public var slice: SectionPlane.Axis?
        /// Where along that axis.
        public var slicePosition = 0.0
        /// How the results are looked at, once they have been: the camera,
        /// and where the parts are cut open. Nothing is solved by it. See
        /// `StudyView`.
        public var view: StudyView?
        /// The parts it is of: bodies, parts and instances, each with all
        /// that is in it. None is every part there is, and whatever is
        /// added later. What is left out is not there to the heat.
        public var parts: [UUID] = []
        public init() {}

        public static let resolutions = 8...256

        /// What a study added to a model starts as: the parts in still air,
        /// each surface losing heat by natural convection.
        public static var inAir: ThermalStudy {
            var study = ThermalStudy()
            study.boundary = .surfaces
            study.h = 8
            return study
        }
    }

    /// What is done to a part, or to some of its faces, to heat or cool it.
    public struct Heat: Codable, Hashable, Sendable {
        public enum Load: Codable, Hashable, Sendable {
            /// Watts made evenly through it, or spread over its faces by
            /// area; negative takes heat away.
            case power(Double)
            /// Held at this, °C, giving or taking whatever heat that needs.
            case temperature(Double)
            /// W/(m²·K) its surfaces lose to the air beside them, in place
            /// of the study's, where the study convects from the parts.
            case film(Double)
        }

        public var load: Load
        /// What it is done to, in the order chosen: each a part whole, or
        /// some of its faces.
        public var on: [Loaded]

        public init(on: [Loaded], load: Load = .power(1)) {
            self.on = on
            self.load = load
        }

        /// One part, or with faces only those of it.
        public init(part: UUID, load: Load = .power(1), faces: [FaceReference] = []) {
            self.init(on: [Loaded(part: part, faces: faces)], load: load)
        }

        /// Every part it is on.
        public var parts: [UUID] {
            var found = [UUID]()
            for loaded in on where !found.contains(loaded.part) { found.append(loaded.part) }
            return found
        }

        /// The faces it is on, of whichever part.
        public var faces: [FaceReference] { on.flatMap(\.faces) }
    }

    /// A thermal study or a heat load: part of working out temperatures,
    /// and no solid.
    public var isThermal: Bool {
        switch kind {
        case .thermal, .heat: true
        default: false
        }
    }
}

/// The temperatures the model settles to, by conduction alone.
///
/// The space about the parts is cut into cubes, each of them one part or the
/// medium, and ∇·(k∇T) + q = 0 is solved over them (`Kernel/src/thermal.rs`).
/// Nothing flows and nothing radiates, so in open air, where rising air and
/// radiation carry most of the heat away, the temperatures found are too high.
extension ThermalAnalysis {
    /// Not solved yet, but saying what solving it takes in: whether the
    /// parts will radiate and convect from their surfaces, as the study
    /// says, so that what is said of it meanwhile is so.
    init(id: UUID, settings study: Feature.ThermalStudy) {
        self.init(study: id, medium: study.medium, ambient: study.ambient)
        radiates = study.radiation && study.medium != .water
        convectsFromSurfaces = study.boundary == .surfaces
    }
}

public struct ThermalAnalysis: Sendable {
    public struct Body: Sendable, Identifiable {
        /// The feature whose solid it is.
        public var id: UUID
        public var label: String
        /// What it is made of; nil where the document does not say, and it
        /// was taken to be aluminum.
        public var material: PartMaterial?
        /// W/(m·K).
        public var conductivity: Double
        public var load: Feature.Heat.Load?
        public var cells: Int
        /// How many of its cells nothing settles the temperature of.
        public var unsettled: Int
        /// °C.
        public var min: Double?
        public var mean: Double?
        public var max: Double?
        /// Watts leaving it, into everything it touches. For a part that
        /// makes heat, what it makes; for one held at a temperature, what
        /// holding it there takes.
        public var power: Double
        /// Whether it is thinner than the cells everywhere: it then carries
        /// heat by its real thickness, and is not a cell thick.
        public var isThin = false
        /// How well its surface radiates, from 0 to 1.
        public var emissivity = 0.0
        /// Watts it radiates to the surroundings; nothing where the study
        /// has no radiation.
        public var radiated = 0.0
        /// W/(m²·K) from its surfaces to the air, where the parts convect;
        /// nil where they do not.
        public var film: Double?
    }

    /// What became of a heat load on some faces of a part.
    public struct Face: Sendable, Identifiable {
        /// The heat feature.
        public var id: UUID
        public var label: String
        /// The part, as in `bodies`.
        public var body: UUID
        public var load: Feature.Heat.Load
        /// How many sides of cells were found on the faces: none where they
        /// are too small for the cells.
        public var sides: Int
        /// Their area as those sides stand for it, in mm².
        public var area: Double
        /// The mean temperature of the cells they are on, °C.
        public var mean: Double?
        /// Watts through them: into the part where they are held or heated,
        /// out into the air where they have a film.
        public var watts: Double
    }

    /// Heat crossing from one thing to another.
    public struct Flow: Sendable {
        public enum End: Hashable, Sendable {
            case body(UUID)
            case medium
            case surroundings
        }

        public var from: End
        public var to: End
        /// Always positive: the ends are in the order the heat goes.
        public var watts: Double
    }

    /// The cubes the space was cut into.
    public struct Grid: Sendable {
        /// The low corner.
        public var origin: SIMD3<Double>
        /// A cube's side, in millimeters.
        public var spacing: Double
        public var cells: SIMD3<Int>

        public var count: Int { cells.x * cells.y * cells.z }
        public var size: SIMD3<Double> { SIMD3(Double(cells.x), Double(cells.y), Double(cells.z)) * spacing }
    }

    public var study: UUID
    public var medium: Medium
    public var ambient: Double
    public var bodies: [Body] = []
    /// The loads on faces, in the order the parts and their loads come.
    public var faces: [Face] = []
    /// The medium's own coolest, mean and warmest, where there is any.
    public var mediumRange: (min: Double, mean: Double, max: Double)?
    public var flows: [Flow] = []
    /// Watts put in and taken out, which are the same when it has settled.
    public var powerIn = 0.0
    public var powerOut = 0.0
    public var imbalance = 0.0
    public var iterations = 0
    public var residual = 0.0
    public var converged = false
    public var grid = Grid(origin: .zero, spacing: 1, cells: SIMD3(0, 0, 0))
    /// Each cell's temperature, x running fastest; NaN where nothing
    /// settles it.
    public var temperatures: [Float] = []
    /// Each cell's part, counted from 1 in `bodies`; 0 is the medium.
    public var cellBodies: [UInt16] = []
    /// The coolest and warmest anywhere, which is what colors are spread over.
    public var range: ClosedRange<Double>?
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
    /// Why nothing was found, where nothing was.
    public var problem: String?
    /// Whether it was solved: not where it stands for a study whose
    /// temperatures for the parts as they are now are still to be found,
    /// apart from the build (StudySolving.swift).
    public var isSolved = true
    /// What to know about what was found.
    public var notes: [String] = []
    /// Whether the parts radiate.
    public var radiates = false
    /// Whether the parts' surfaces convect, and the medium is not solved
    /// for: `mediumRange` is then only the air the parts close off.
    public var convectsFromSurfaces = false
    /// How many times the temperatures were found, each with the radiation
    /// the last ones gave.
    public var passes = 1

    /// Whether the heat in is the heat out, to a part in a thousand.
    public var isBalanced: Bool { converged && imbalance <= 1e-3 }

    public func body(_ id: UUID) -> Body? { bodies.first { $0.id == id } }

    /// What became of the heat feature `id`, where it loads faces.
    public func face(_ id: UUID) -> Face? { faces.first { $0.id == id } }

    /// The temperature at a point of the model, between the middles of the
    /// cells about it. With `body`, counted from 1, only that part's cells
    /// are read, so that a point on its surface is not cooled by the air
    /// beside it.
    public func temperature(at point: SIMD3<Double>, in body: Int? = nil) -> Double? {
        guard !temperatures.isEmpty else { return nil }
        let n = grid.cells
        let at = (point - grid.origin) / grid.spacing - SIMD3(repeating: 0.5)
        var low = SIMD3<Int>(0, 0, 0)
        var part = SIMD3<Double>.zero
        for axis in 0..<3 {
            let clamped = Swift.min(Swift.max(at[axis], 0), Double(n[axis] - 1))
            low[axis] = Swift.min(Int(clamped), Swift.max(n[axis] - 2, 0))
            part[axis] = clamped - Double(low[axis])
        }
        func read(_ only: Int?) -> Double? {
            var sum = 0.0, weight = 0.0
            for corner in 0..<8 {
                var index = low
                var share = 1.0
                for axis in 0..<3 {
                    let high = (corner >> axis) & 1 == 1
                    if high {
                        guard n[axis] > 1 else { share = 0; break }
                        index[axis] += 1
                    }
                    share *= high ? part[axis] : 1 - part[axis]
                }
                guard share > 0 else { continue }
                let cell = index.x + n.x * (index.y + n.y * index.z)
                let value = temperatures[cell]
                guard !value.isNaN, only == nil || Int(cellBodies[cell]) == only else { continue }
                sum += share * Double(value)
                weight += share
            }
            return weight > 1e-9 ? sum / weight : nil
        }
        return read(body) ?? (body == nil ? nil : read(nil))
    }

    /// Where a temperature falls between the coolest and the warmest, from
    /// 0 to 1: what a color is picked by.
    public func shade(_ temperature: Double) -> Float {
        guard let range, range.upperBound - range.lowerBound > 1e-9 else { return 0.5 }
        return Float(Swift.min(Swift.max((temperature - range.lowerBound) / (range.upperBound - range.lowerBound), 0), 1))
    }

    /// The colors temperatures are drawn in, coolest first, evenly spread.
    public static let ramp: [SIMD3<Float>] = [
        SIMD3(0.10, 0.18, 0.72), SIMD3(0.10, 0.62, 0.90), SIMD3(0.22, 0.78, 0.38),
        SIMD3(0.98, 0.86, 0.20), SIMD3(0.96, 0.42, 0.12), SIMD3(0.72, 0.08, 0.08),
    ]

    /// The color of a shade from 0 to 1.
    public static func color(shade: Float) -> SIMD3<Float> {
        let along = Swift.min(Swift.max(shade, 0), 1) * Float(ramp.count - 1)
        let low = Swift.min(Int(along), ramp.count - 2)
        return simd_mix(ramp[low], ramp[low + 1], SIMD3(repeating: along - Float(low)))
    }

    /// How warm each vertex of a part's drawn mesh is, as a shade; -1 where
    /// nothing says. Read half a cell inside the surface, where the part is.
    public func shades(of mesh: DimensionalMesh, body: Int) -> [Float] {
        mesh.vertices.map { vertex in
            let inside = SIMD3<Double>(vertex.position) - SIMD3<Double>(vertex.normal) * grid.spacing * 0.5
            return temperature(at: inside, in: body).map(shade) ?? -1
        }
    }

    /// A flat sheet through the cells' middles, square to `axis` at
    /// `position`, and how warm each of its corners is.
    public func slice(axis: SectionPlane.Axis, at position: Double) -> (mesh: DimensionalMesh, shades: [Float])? {
        let n = grid.cells
        let (a, u, v) = (axis.index, (axis.index + 1) % 3, (axis.index + 2) % 3)
        guard !temperatures.isEmpty, n[u] > 1, n[v] > 1 else { return nil }
        let layer = Swift.min(Swift.max(Int(((position - grid.origin[a]) / grid.spacing).rounded(.down)), 0), n[a] - 1)
        var mesh = DimensionalMesh(vertices: [], indices: [])
        var shades = [Float]()
        var normal = SIMD3<Float>.zero
        normal[a] = 1
        for j in 0..<n[v] {
            for i in 0..<n[u] {
                var index = SIMD3<Int>(0, 0, 0)
                (index[a], index[u], index[v]) = (layer, i, j)
                var point = grid.origin
                for axis in 0..<3 { point[axis] += (Double(index[axis]) + 0.5) * grid.spacing }
                point[a] = position
                let value = temperatures[index.x + n.x * (index.y + n.y * index.z)]
                mesh.vertices.append(DimensionalVertex(position: SIMD3<Float>(point), normal: normal))
                shades.append(value.isNaN ? -1 : shade(Double(value)))
            }
        }
        for j in 0..<(n[v] - 1) {
            for i in 0..<(n[u] - 1) {
                let corner = UInt32(i + n[u] * j)
                let (next, above) = (corner + 1, corner + UInt32(n[u]))
                mesh.indices += [corner, next, above + 1, corner, above + 1, above]
            }
        }
        return (mesh, shades)
    }
}

/// One solid as heat meets it.
struct ThermalBody {
    var feature: UUID
    var label: String
    var solid: KernelSolid
    var info: SolidInfo
    var material: PartMaterial?
    /// What the document says its surface radiates, where it says.
    var emissivity: Double?
    /// What the document says its surface loses to the air, where it says.
    var film: Double?
    var load: Feature.Heat.Load?
    /// What is done to some of its faces apart from the rest of it.
    var faceLoads: [ThermalFaceLoad] = []
}

/// A heat load on some faces of a part, with the faces as the kernel numbers them.
struct ThermalFaceLoad {
    /// The heat feature.
    var feature: UUID
    var label: String
    var faces: [Int]
    var load: Feature.Heat.Load
}

extension StockMaterial {
    /// How well a bare, clean surface of it radiates heat near room
    /// temperature, from 0 to 1. Metals depend on their finish more than on
    /// what they are: these are for machined metal, and anodized or painted
    /// metal radiates like the plastics.
    public var emissivity: Double {
        if optical != nil { return isMetal ? 0.6 : 0.9 }
        return switch self {
        case .aluminum: 0.09
        case .copper: 0.05
        case .silicon: 0.6
        case .alumina: 0.8
        case .blackDelrin: 0.95
        case .delrin, .peek, .polyimide, .glass, .fusedSilica, .nSF11, .pmma, .quartz, .nylon, .abs, .ptfe, .wood: 0.9
        // Machined, lightly oxidized.
        case .steel, .stainlessSteel: 0.3
        case .brass: 0.1
        case .castIron: 0.44
        default: preconditionFailure("\(self) is in opticalGlasses")
        }
    }
}

enum Thermal {
    private struct Report: Decodable {
        struct Body: Decodable {
            var cells: Int
            var unsettled: Int
            var min: Double?
            var mean: Double?
            var max: Double?
            var out: Double
            var followed: Double
            var thin: Bool
            var radiated: Double
        }

        struct Flow: Decodable {
            var from: Int
            var to: Int
            var watts: Double

            init(from decoder: Decoder) throws {
                var list = try decoder.unkeyedContainer()
                from = try list.decode(Int.self)
                to = try list.decode(Int.self)
                watts = try list.decode(Double.self)
            }
        }

        struct Face: Decodable {
            var sides: Int
            var area: Double
            var mean: Double?
            var watts: Double
        }

        var bodies: [Body]
        var flows: [Flow]
        var faces: [Face]
        var powerIn: Double
        var powerOut: Double
        var imbalance: Double
        var iterations: Int
        var residual: Double
        var converged: Bool
        var passes: Int
    }

    /// What a part with no material is taken to be made of.
    static let assumed = PartMaterial.aluminum

    /// The cubes a study cuts the space about `bodies` into.
    static func grid(for study: Feature.ThermalStudy, about bodies: [ThermalBody]) -> ThermalAnalysis.Grid? {
        guard var low = bodies.first?.info.min, var high = bodies.first?.info.max else { return nil }
        for body in bodies {
            low = simd_min(low, body.info.min)
            high = simd_max(high, body.info.max)
        }
        let resolution = Swift.min(
            Swift.max(study.resolution, Feature.ThermalStudy.resolutions.lowerBound),
            Feature.ThermalStudy.resolutions.upperBound
        )
        // Where the parts' faces convect, the medium is not solved for and
        // two cells about them are enough to find which air is outside.
        let margin = study.boundary == .surfaces
            ? 2 * (high - low).max() / Double(resolution - 4)
            : Swift.max(study.margin, 0)
        low -= SIMD3(repeating: margin)
        high += SIMD3(repeating: margin)
        let extents = high - low
        let longest = extents.max()
        guard longest > 1e-9, longest.isFinite else { return nil }
        let spacing = longest / Double(resolution)
        var cells = SIMD3<Int>(0, 0, 0)
        var origin = low
        for axis in 0..<3 {
            cells[axis] = Swift.max(Int((extents[axis] / spacing - 1e-9).rounded(.up)), 1)
            // The same margin either side, whatever was rounded up.
            origin[axis] = (low[axis] + high[axis]) / 2 - Double(cells[axis]) * spacing / 2
        }
        return ThermalAnalysis.Grid(origin: origin, spacing: spacing, cells: cells)
    }

    /// Cuts the space about `bodies` into cells, solves for their
    /// temperatures and says what became of each part.
    /// With `cache`, an answer the kernel gave to the same question before
    /// is taken from there, and one it gives now is kept there.
    static func solve(
        study: Feature.ThermalStudy, id: UUID, bodies: [ThermalBody], cache: StudyCache? = nil
    ) -> ThermalAnalysis {
        // With nothing to stop it, and asked to solve, it is solved.
        (try? solve(study: study, id: id, bodies: bodies, cache: cache, solvesAnew: true, handle: nil))
            ?? ThermalAnalysis(study: id, medium: study.medium, ambient: study.ambient)
    }

    /// The same, but for what can leave it with no answer (`StudyUnsolved`):
    /// `handle` stopped before the kernel was asked or after it answered
    /// (the kernel's heat is not stopped partway), or, with `solvesAnew`
    /// false, no answer kept to look up.
    static func solve(
        study: Feature.ThermalStudy, id: UUID, bodies: [ThermalBody], cache: StudyCache?, solvesAnew: Bool,
        handle: StudyHandle?
    ) throws -> ThermalAnalysis {
        var analysis = ThermalAnalysis(study: id, medium: study.medium, ambient: study.ambient)
        guard let grid = grid(for: study, about: bodies) else {
            analysis.problem = "There are no parts to study."
            return analysis
        }
        analysis.grid = grid
        // Water passes no heat as light: what a part radiates into it stays at the part.
        let radiates = study.radiation && study.medium != .water
        analysis.radiates = radiates
        // Nothing carries heat off a surface in a vacuum.
        let surfaces = study.boundary == .surfaces
        analysis.convectsFromSurfaces = surfaces
        func film(_ body: ThermalBody) -> Double {
            study.medium == .vacuum ? 0 : Swift.max(body.film ?? study.h, 0)
        }
        func emissivity(_ body: ThermalBody) -> Double {
            Swift.min(Swift.max(body.emissivity ?? (body.material ?? assumed).emissivity, 0), 1)
        }
        do {
            let ask: [String: Any] = [
                "origin": [grid.origin.x, grid.origin.y, grid.origin.z],
                "cells": [grid.cells.x, grid.cells.y, grid.cells.z],
                "spacing": grid.spacing,
                "conductivity": [study.medium.thermalConductivity]
                    + bodies.map { ($0.material ?? assumed).properties.thermalConductivity },
                "power": [0.0] + bodies.map { body -> Double in
                    if case let .power(watts)? = body.load { watts } else { 0 }
                },
                "fixed": [NSNull()] + bodies.map { body -> Any in
                    if case let .temperature(held)? = body.load { held } else { NSNull() }
                },
                "contact": Swift.max(study.contact, 0),
                "edge": study.boundary.rawValue,
                "h": Swift.max(study.h, 0),
                "ambient": study.ambient,
                "radiation": radiates,
                "emissivity": [0.0] + bodies.map(emissivity),
                "films": [0.0] + bodies.map(film),
                "faceLoads": bodies.enumerated().flatMap { index, body in
                    body.faceLoads.map { load -> [String: Any] in
                        var said: [String: Any] = ["body": index + 1, "faces": load.faces]
                        switch load.load {
                        case let .power(watts): said["power"] = watts
                        case let .temperature(held): said["temperature"] = held
                        case let .film(h): said["film"] = study.medium == .vacuum ? 0 : Swift.max(h, 0)
                        }
                        return said
                    }
                },
            ]
            let json = Kernel.encode(ask)
            let solids = bodies.map(\.solid)
            func asked() throws -> StudyCache.Answer {
                guard solvesAnew else { throw StudyUnsolved.notKept }
                if let handle, !handle.carriesOn() { throw StudyUnsolved.stopped }
                let (report, cells, temperatures) = try Kernel.thermalStudy(solids, json: json, cells: grid.count)
                if handle?.isStopped == true { throw StudyUnsolved.stopped }
                return StudyCache.Answer(report: report, bodies: cells, values: temperatures)
            }
            let found = try cache?.answer(
                .heat, json: json, cells: grid.count, values: grid.count, solids: solids, infos: bodies.map(\.info),
                fine: grid.spacing / 8, solve: asked
            ) ?? asked()
            let (data, cells, temperatures) = (found.report, found.bodies, found.values)
            let report = try JSONDecoder().decode(Report.self, from: data)
            analysis.cellBodies = cells
            analysis.temperatures = temperatures
            analysis.powerIn = report.powerIn
            analysis.powerOut = report.powerOut
            analysis.imbalance = report.imbalance
            analysis.iterations = report.iterations
            analysis.residual = report.residual
            analysis.converged = report.converged
            analysis.passes = report.passes

            func end(_ index: Int) -> ThermalAnalysis.Flow.End { index == 0 ? .medium : .body(bodies[index - 1].feature) }
            var leaving = [Double](repeating: 0, count: bodies.count + 1)
            for flow in report.flows {
                leaving[flow.from] += flow.watts
                leaving[flow.to] -= flow.watts
                guard abs(flow.watts) > 1e-12 else { continue }
                analysis.flows.append(flow.watts > 0
                    ? .init(from: end(flow.from), to: end(flow.to), watts: flow.watts)
                    : .init(from: end(flow.to), to: end(flow.from), watts: -flow.watts))
            }
            for (index, body) in report.bodies.enumerated() {
                leaving[index] += body.out
                guard abs(body.out) > 1e-12 else { continue }
                analysis.flows.append(body.out > 0
                    ? .init(from: end(index), to: .surroundings, watts: body.out)
                    : .init(from: .surroundings, to: end(index), watts: -body.out))
            }
            analysis.flows.sort { $0.watts > $1.watts }

            var coolest = Double.infinity, warmest = -Double.infinity
            for body in report.bodies {
                if let min = body.min, let max = body.max {
                    coolest = Swift.min(coolest, min)
                    warmest = Swift.max(warmest, max)
                }
            }
            if coolest <= warmest { analysis.range = coolest...warmest }
            // A vacuum has no temperature of its own: what its cells come
            // to says nothing, and is not reported.
            if study.medium != .vacuum,
               let medium = report.bodies.first, let min = medium.min, let mean = medium.mean, let max = medium.max {
                analysis.mediumRange = (min, mean, max)
            }
            for (index, body) in bodies.enumerated() {
                let found = report.bodies[index + 1]
                analysis.bodies.append(ThermalAnalysis.Body(
                    id: body.feature, label: body.label, material: body.material,
                    conductivity: (body.material ?? assumed).properties.thermalConductivity, load: body.load,
                    cells: found.cells, unsettled: found.unsettled,
                    min: found.min, mean: found.mean, max: found.max, power: leaving[index + 1],
                    isThin: found.thin, emissivity: emissivity(body), radiated: found.radiated,
                    film: surfaces ? film(body) : nil
                ))
                if found.followed <= 0 {
                    analysis.notes.append("\(body.label) is too fine for the cells to find and was left out; raise the resolution.")
                } else if found.followed < 0.7 || found.followed > 1.4 {
                    analysis.notes.append("\(body.label) is too fine for the cells to follow well; raise the resolution.")
                } else if found.unsettled > 0 {
                    analysis.notes.append(body.load == nil
                        ? "Nothing settles the temperature of \(body.label): no heat reaches it."
                        : "\(body.label) has nowhere to send its heat"
                            + (study.medium == .vacuum && !radiates
                                ? ": a vacuum carries none. Turn on radiation to let it radiate."
                                : surfaces && film(body) == 0 ? ": its film is 0 and it touches nothing." : "."))
                } else if surfaces, found.thin {
                    analysis.notes.append("\(body.label) is thinner than the cells, and loses no heat to the air from its own surface; raise the resolution.")
                }
                if body.material == nil {
                    analysis.notes.append("\(body.label) has no material and was taken to be \(assumed.title.lowercased()).")
                }
            }
            if surfaces, study.medium == .vacuum {
                analysis.notes.append("Nothing convects in a vacuum, so the parts' surfaces lose no heat to it.")
            }
            let faceLoads = bodies.flatMap { body in body.faceLoads.map { (body, $0) } }
            for ((body, load), found) in zip(faceLoads, report.faces) {
                analysis.faces.append(ThermalAnalysis.Face(
                    id: load.feature, label: load.label, body: body.feature, load: load.load,
                    sides: found.sides, area: found.area * 1e6, mean: found.mean, watts: found.watts
                ))
                if found.sides == 0 {
                    analysis.notes.append("The faces \(load.label) loads on \(body.label) are too small for the cells to find; raise the resolution.")
                } else if case .film = load.load, !surfaces {
                    analysis.notes.append("\(load.label) gives faces a film, which counts only where the study convects from the parts.")
                }
            }
            if study.radiation, !radiates {
                analysis.notes.append("Nothing radiates through water, so radiation was left out.")
            }
            if !report.converged {
                analysis.notes.append("The temperatures had not settled after \(report.iterations) steps.")
            } else if report.imbalance > 1e-3 {
                analysis.notes.append("The heat in and the heat out differ by more than a part in a thousand.")
            }
            if report.powerIn == 0, report.powerOut == 0 {
                analysis.notes.append("Nothing is heated: give a part a power or a temperature.")
            }
        } catch let unsolved as StudyUnsolved {
            throw unsolved
        } catch {
            analysis.problem = error.localizedDescription
        }
        return analysis
    }
}

// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import DimensionalKernel
import os
import simd

/// A solid the kernel made. Immutable, so it can be kept, shared between
/// threads and handed to any number of later operations.
public final class KernelSolid: @unchecked Sendable {
    let pointer: OpaquePointer
    /// Its faces and which of them meet, once asked for: the solid never
    /// changes, so neither do they.
    fileprivate let faces = OSAllocatedUnfairLock<SolidTopology?>(initialState: nil)
    /// Its holes, once asked for.
    fileprivate let holes = OSAllocatedUnfairLock<[HoleStack]?>(initialState: nil)
    /// What each of its faces and edges is, once asked for (Landmarks.swift).
    let landmarks = OSAllocatedUnfairLock<SolidLandmarks?>(initialState: nil)
    /// Its part of what a study's answer is kept under, by the fineness its
    /// faces were followed to (`StudyCache.key`), once made.
    let studyPrints = OSAllocatedUnfairLock<[UInt64: Data]>(initialState: [:])
    /// Its area, volume, center and inertia, once asked for (`Kernel.mass`).
    fileprivate let mass = OSAllocatedUnfairLock<SolidMass?>(initialState: nil)

    init(_ pointer: OpaquePointer) { self.pointer = pointer }
    deinit { dm_solid_free(pointer) }
}

/// What a build is stopped by, from any thread: the build looks at it
/// between one feature and the next, and the kernel's booleans, blends,
/// sweeps and edits of faces look at it as they go, so one of those that
/// is under way gives up within a moment. Anything else of the kernel's
/// finishes what it is at. A build that was stopped says so
/// (`Evaluation.isStopped`) and has failed at nothing: what it had built
/// by then is kept, and the next build takes it as it is.
public final class BuildStop: @unchecked Sendable {
    let pointer: OpaquePointer
    private let stopped = OSAllocatedUnfairLock(initialState: false)

    public init() { pointer = dm_stop_new() }
    deinit { dm_stop_free(pointer) }

    /// Asks the build to stop. It does at the next point it looks.
    public func stop() {
        stopped.withLock { $0 = true }
        dm_stop_now(pointer)
    }

    public var isStopped: Bool { stopped.withLock { $0 } }

    /// What the kernel's operations on this thread are stopped by, while
    /// `Kernel.stopped(by:_:)` runs them.
    @TaskLocal static var current: BuildStop?
}

public struct KernelError: Error, LocalizedError, Equatable, Sendable {
    public var message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }

    /// An operation that took away everything there was.
    static let nothingLeft = KernelError("Nothing is left of the solid.")
}

/// What of a solid takes integrating over every face of it: on a solid of
/// hundreds of faces, many times as long as the box round it does.
public struct SolidMass: Decodable, Equatable, Sendable {
    public var volume: Double
    public var area: Double
    public var center: SIMD3<Double>
    /// The inertia of the solid about its center at unit density, in mm⁵:
    /// `∭ (|r|²·I − r rᵀ) dV`, rows of the tensor. Nil from a kernel that
    /// did not say.
    public var inertia: [[Double]]?

    /// Of a solid that could not be measured.
    static let none = SolidMass(volume: 0, area: 0, center: .zero, inertia: nil)
}

/// What the kernel measures of a solid.
///
/// The box, the counts and what an import said are read when the solid is
/// made, of every solid a history makes. The area, the volume, the center
/// and the inertia are read of the solid the first time one of them is
/// asked for, and kept with it (`Kernel.mass`): most of a history's solids
/// are built on by the next feature and never looked at, and measuring each
/// was a third of the time a long history took to build. The evaluator
/// measures those a build leaves to be shown, so what the window reads of
/// them is there already; a solid something was built on is measured when
/// it is asked of, wherever that is.
public struct SolidInfo: Equatable, Sendable {
    public var min: SIMD3<Double>
    public var max: SIMD3<Double>
    public var solids: Int
    public var faces: Int
    /// What an import had to say about what it read.
    public var notes: [String]
    /// The color a STEP file gives most of the solid's surface, where it
    /// was read from one that does: one color for all of it, as a feature
    /// is drawn in one.
    public var color: SIMD3<Float>?
    /// The solid these are of, which the rest is measured of.
    let solid: KernelSolid
    /// Where the solid has been taken since, from where it was built: its
    /// center is told there (`placed(by:)`).
    var frame: Placement?

    public var volume: Double { Kernel.mass(solid).volume }
    public var area: Double { Kernel.mass(solid).area }
    public var center: SIMD3<Double> {
        let built = Kernel.mass(solid).center
        return frame?.place(built) ?? built
    }
    /// The inertia of the solid about its center at unit density, in mm⁵,
    /// along the axes it was built on: see `SolidMass.inertia`.
    public var inertia: [[Double]]? { Kernel.mass(solid).inertia }

    public var extents: SIMD3<Double> { max - min }
    public var diagonal: Double { simd_length(extents) }

    /// The same measures, as they ever were: of one solid, or of two that
    /// measure alike. Two solids are measured to be told apart only where
    /// their boxes and counts are the same.
    public static func == (a: SolidInfo, b: SolidInfo) -> Bool {
        guard a.min == b.min, a.max == b.max, a.solids == b.solids, a.faces == b.faces, a.notes == b.notes,
              a.color == b.color, a.frame == b.frame else { return false }
        return a.solid === b.solid || Kernel.mass(a.solid) == Kernel.mass(b.solid)
    }
}

/// The names behind a drawn solid's numbered faces and edges.
///
/// The canvas knows a face as a number — N in "FaceN", from 1 — because that
/// is what fits in a vertex. The kernel knows it by the names its history gave
/// it (`pad.e3`, `bore.side`), which are what a later feature refers to and
/// what survives a rebuild. This is the table between the two.
public struct SolidTopology: Decodable, Equatable, Sendable {
    public struct Face: Decodable, Equatable, Sendable {
        public var names: [String]
        /// The number the kernel takes the face by in an operation on the
        /// solid this was read from. It means nothing on any other solid.
        public var id: Int?
        /// A point by the face, nearer it than its neighbors: what tells
        /// apart the pieces of a face that has been cut in two.
        public var at: SIMD3<Double>?

        public init(names: [String], id: Int? = nil, at: SIMD3<Double>? = nil) {
            self.names = names
            self.id = id
            self.at = at
        }
    }
    public struct Edge: Decodable, Equatable, Sendable {
        /// The numbers of the faces it joins.
        public var faces: [Int]
        /// The number the kernel knows the edge by on the solid this was
        /// drawn from, where a drawing says: what a measurement asks of.
        public var id: Int?
    }
    public struct Vertex: Decodable, Equatable, Sendable {
        /// Where it is, in its solid's own coordinates.
        public var at: SIMD3<Double>
        /// The numbers of the faces that meet at it.
        public var faces: [Int]
        /// The number the kernel knows the corner by on the solid this was
        /// read from.
        public var id: Int?

        public init(at: SIMD3<Double>, faces: [Int], id: Int? = nil) {
            self.at = at
            self.faces = faces
            self.id = id
        }
    }
    public var faces: [Face]
    public var edges: [Edge]
    /// The corners, where edges end. A corner has no name: the faces that
    /// meet at it say which it is (`VertexReference`).
    public var vertices: [Vertex]

    public init(faces: [Face] = [], edges: [Edge] = [], vertices: [Vertex] = []) {
        self.faces = faces
        self.edges = edges
        self.vertices = vertices
    }

    private enum CodingKeys: String, CodingKey { case faces, edges, vertices }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        faces = try container.decode([Face].self, forKey: .faces)
        edges = try container.decode([Edge].self, forKey: .edges)
        vertices = try container.decodeIfPresent([Vertex].self, forKey: .vertices) ?? []
    }

    public func names(ofFace number: Int) -> [String] {
        faces.indices.contains(number - 1) ? faces[number - 1].names : []
    }

    /// The two faces that say which edge this is, for a fillet or a
    /// chamfer to take. Nil for a seam, or between faces with no names.
    public func edgeReference(_ number: Int) -> EdgeReference? {
        guard edges.indices.contains(number - 1) else { return nil }
        let joined = edges[number - 1].faces
        guard joined.count == 2, joined[0] != joined[1],
              let a = reference(toFace: joined[0]),
              let b = reference(toFace: joined[1])
        else { return nil }
        return EdgeReference(a: a, b: b, exact: true)
    }

    /// The same face or edge in `other`, another drawing of the same solid —
    /// after an edit upstream — where numbers mean
    /// something else but names do not. A face is the one carrying the same
    /// names; an edge is where two such faces meet. Several come back when
    /// the face or edge is now in pieces, none when it is gone or was never
    /// named.
    public func translate(_ element: DimensionalElement, to other: SolidTopology) -> [DimensionalElement] {
        func key(_ number: Int) -> Set<String> { Set(names(ofFace: number)) }
        switch element {
        case let .face(number):
            let wanted = key(number)
            guard !wanted.isEmpty else { return [] }
            return other.faces.indices.filter { Set(other.faces[$0].names) == wanted }.map { .face($0 + 1) }
        case let .edge(number):
            guard edges.indices.contains(number - 1) else { return [] }
            let wanted = Set(edges[number - 1].faces.map(key))
            guard !wanted.contains([]) else { return [] }
            return other.edges.indices.filter { index in
                Set(other.edges[index].faces.map { Set(other.names(ofFace: $0)) }) == wanted
            }.map { .edge($0 + 1) }
        }
    }
}

public enum Kernel {
    /// The springrep release and source digest in this build.
    public static let version: String = take(dm_kernel_version()) ?? "springrep"

    /// Runs one operation. `operation` is the JSON object `Op` in
    /// Kernel/src/lib.rs describes.
    public static func run(_ operation: [String: Any], inputs: [KernelSolid] = []) throws -> KernelSolid {
        try run(json: encode(operation), inputs: inputs)
    }

    /// Runs `work` with every operation it runs on this thread stopped by
    /// `stop` (`run`), where one is given. A thread `work` starts is not
    /// this one, and is to say so for itself.
    public static func stopped<T>(by stop: BuildStop?, _ work: () throws -> T) rethrows -> T {
        guard let stop else { return try work() }
        return try BuildStop.$current.withValue(stop, operation: work)
    }

    public static func run(json: String, inputs: [KernelSolid] = []) throws -> KernelSolid {
        let trace = Trace.begin("Kernel operation")
        defer { trace.end() }
        var error: UnsafeMutablePointer<CChar>?
        let pointers: [OpaquePointer?] = inputs.map(\.pointer)
        let stop = BuildStop.current
        let result = pointers.withUnsafeBufferPointer { buffer in
            dm_op(json, buffer.baseAddress, buffer.count, stop?.pointer, &error)
        }
        // Keeps the inputs, and what stops it, alive until the call has returned.
        withExtendedLifetime(inputs) {}
        withExtendedLifetime(stop) {}
        guard let result else { throw KernelError(take(error) ?? "the kernel gave no result") }
        return KernelSolid(result)
    }

    /// Follows rays of light through `solids`. `json` is the `Ask` in
    /// Kernel/src/optics.rs; what comes back is its `Traced`, one for each ray.
    public static func traceLight(json: String, solids: [KernelSolid]) throws -> Data {
        let trace = Trace.begin("Trace light")
        defer { trace.end() }
        var error: UnsafeMutablePointer<CChar>?
        let pointers: [OpaquePointer?] = solids.map(\.pointer)
        let result = pointers.withUnsafeBufferPointer { buffer in
            dm_optics_trace(buffer.baseAddress, buffer.count, json, &error)
        }
        withExtendedLifetime(solids) {}
        guard let text = take(result) else { throw KernelError(take(error) ?? "the light could not be followed") }
        return Data(text.utf8)
    }

    /// The temperatures heat settles to in and about `solids`. `json` is
    /// the `Ask` in Kernel/src/thermal.rs, which says how the space is cut
    /// into `cells` cells; what comes back is its `Report`, which solid each
    /// cell is counted as (0 for none, otherwise its place in the list from
    /// 1) and each cell's temperature.
    static func thermalStudy(
        _ solids: [KernelSolid], json: String, cells: Int
    ) throws -> (report: Data, bodies: [UInt16], temperatures: [Float]) {
        let trace = Trace.begin("Heat study")
        defer { trace.end() }
        var error: UnsafeMutablePointer<CChar>?
        var bodies = [UInt16](repeating: 0, count: cells)
        var temperatures = [Float](repeating: .nan, count: cells)
        let pointers: [OpaquePointer?] = solids.map(\.pointer)
        let result = pointers.withUnsafeBufferPointer { buffer in
            bodies.withUnsafeMutableBufferPointer { labels in
                temperatures.withUnsafeMutableBufferPointer { out in
                    dm_thermal_study(buffer.baseAddress, buffer.count, json, labels.baseAddress, out.baseAddress, &error)
                }
            }
        }
        withExtendedLifetime(solids) {}
        guard let text = take(result) else { throw KernelError(take(error) ?? "the temperatures could not be found") }
        return (Data(text.utf8), bodies, temperatures)
    }

    /// How far `solids` bend and how hard they are stressed. `json` is the
    /// `Ask` in Kernel/src/structural.rs, which says how the space is cut
    /// into `cells` cells with `nodes` corners; what comes back is its
    /// `Report`, which solid each cell's element is counted as, and each
    /// node's displacement and stress (`StructuralAnalysis.nodes`).
    /// `progress` is told how far it has got as it goes, from zero to
    /// one and never back, on the thread this was called from. `handle`
    /// can stop it partway, when it throws `StudyUnsolved.stopped`, and
    /// change how urgently the thread this was called from works it.
    static func structuralStudy(
        _ solids: [KernelSolid], json: String, cells: Int, nodes: Int, handle: StudyHandle? = nil,
        progress: ((Double) -> Void)? = nil
    ) throws -> (report: Data, bodies: [UInt16], nodes: [Float]) {
        let trace = Trace.begin("Structural study")
        defer { trace.end() }
        var error: UnsafeMutablePointer<CChar>?
        var bodies = [UInt16](repeating: 0, count: cells)
        var values = [Float](repeating: .nan, count: nodes * StructuralAnalysis.perNode)
        let pointers: [OpaquePointer?] = solids.map(\.pointer)
        // The kernel calls back with a pointer to what to tell, which
        // lives until it returns.
        let told = StudyTold(progress, handle: handle)
        let result = withExtendedLifetime(told) {
            pointers.withUnsafeBufferPointer { buffer in
                bodies.withUnsafeMutableBufferPointer { labels in
                    values.withUnsafeMutableBufferPointer { out in
                        dm_structural_study(
                            buffer.baseAddress, buffer.count, json, labels.baseAddress, out.baseAddress,
                            told == nil ? nil : { share, context in
                                guard let context else { return true }
                                return Unmanaged<StudyTold>.fromOpaque(context).takeUnretainedValue().say(share)
                            },
                            told.map { Unmanaged.passUnretained($0).toOpaque() }, &error
                        )
                    }
                }
            }
        }
        withExtendedLifetime(solids) {}
        guard let text = take(result) else {
            let message = take(error)
            if handle?.isStopped == true { throw StudyUnsolved.stopped }
            throw KernelError(message ?? "the stresses could not be found")
        }
        return (Data(text.utf8), bodies, values)
    }

    /// How solids ring, take a shock, are shaken or are dropped
    /// (`StructuralAnalysis.Dynamics`): the report as JSON, each cell's
    /// part, and the numbers for each node of the parts. `handle` and
    /// `progress` are as `structuralStudy`'s.
    static func dynamicStudy(
        _ solids: [KernelSolid], json: String, cells: Int, handle: StudyHandle? = nil, progress: ((Double) -> Void)? = nil
    ) throws -> (report: Data, bodies: [UInt16], values: [Float]) {
        let trace = Trace.begin("Dynamic study")
        defer { trace.end() }
        var error: UnsafeMutablePointer<CChar>?
        var bodies = [UInt16](repeating: 0, count: cells)
        var values: UnsafeMutablePointer<Float>?
        var length = 0
        let pointers: [OpaquePointer?] = solids.map(\.pointer)
        let told = StudyTold(progress, handle: handle)
        let result = withExtendedLifetime(told) {
            pointers.withUnsafeBufferPointer { buffer in
                bodies.withUnsafeMutableBufferPointer { labels in
                    dm_dynamic_study(
                        buffer.baseAddress, buffer.count, json, labels.baseAddress, &values, &length,
                        told == nil ? nil : { share, context in
                            guard let context else { return true }
                            return Unmanaged<StudyTold>.fromOpaque(context).takeUnretainedValue().say(share)
                        },
                        told.map { Unmanaged.passUnretained($0).toOpaque() }, &error
                    )
                }
            }
        }
        withExtendedLifetime(solids) {}
        defer { dm_values_free(values, length) }
        guard let text = take(result) else {
            let message = take(error)
            if handle?.isStopped == true { throw StudyUnsolved.stopped }
            throw KernelError(message ?? "the study could not be worked out")
        }
        let numbers = values.map { Array(UnsafeBufferPointer(start: $0, count: length)) } ?? []
        return (Data(text.utf8), bodies, numbers)
    }

    /// What the kernel calls back as a study goes, with a pointer to it
    /// that lives until the study returns: it tells at every step of its
    /// solving, far more often than is worth passing on, so only each
    /// hundredth further, and the end, is passed on; and at each it is told
    /// whether to go on, and the thread is made as urgent as asked.
    private final class StudyTold {
        let pass: ((Double) -> Void)?
        let handle: StudyHandle?
        var last = -1.0

        /// None, where there is nothing to tell and nothing to ask.
        init?(_ pass: ((Double) -> Void)?, handle: StudyHandle?) {
            guard pass != nil || handle != nil else { return nil }
            self.pass = pass
            self.handle = handle
        }

        func say(_ share: Double) -> Bool {
            if let handle, !handle.carriesOn() { return false }
            guard let pass, share >= last + 0.01 || (share >= 1 && last < 1) else { return true }
            last = share
            pass(share)
            return true
        }
    }

    /// The operation as text. Keys are sorted, so the same operation is always
    /// the same string — which is what a cache of results is keyed on.
    public static func encode(_ operation: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: operation, options: [.sortedKeys]),
              let text = String(data: data, encoding: .utf8)
        else { return "{}" }
        return text
    }

    /// The box round `solid`, its counts and what its import said, read now,
    /// with the rest to be measured when it is asked for (`SolidInfo`).
    public static func info(_ solid: KernelSolid) throws -> SolidInfo {
        var error: UnsafeMutablePointer<CChar>?
        guard let text = take(dm_solid_info(solid.pointer, &error)) else {
            throw KernelError(take(error) ?? "the kernel could not measure the solid")
        }
        struct Read: Decodable {
            var min: SIMD3<Double>
            var max: SIMD3<Double>
            var solids: Int
            var faces: Int
            var notes: [String]
            var color: SIMD3<Float>?
        }
        // A solid of nothing has no bounds, and would not decode.
        struct Count: Decodable { var faces: Int }
        let data = Data(text.utf8)
        do {
            let read = try JSONDecoder().decode(Read.self, from: data)
            return SolidInfo(
                min: read.min, max: read.max, solids: read.solids, faces: read.faces, notes: read.notes,
                color: read.color, solid: solid
            )
        } catch {
            if (try? JSONDecoder().decode(Count.self, from: data))?.faces == 0 { throw KernelError.nothingLeft }
            throw error
        }
    }

    /// The area, volume, center and inertia of `solid`: measured the first
    /// time they are asked for and kept with the solid, which never
    /// changes. Whoever asks first waits for the kernel, from a part of a
    /// millisecond for a block to about ten for a solid of thousands of
    /// faces; anyone asking meanwhile waits for the same answer.
    public static func mass(_ solid: KernelSolid) -> SolidMass {
        solid.mass.withLock { kept in
            if let kept { return kept }
            let trace = Trace.begin("Measure solid")
            defer { trace.end() }
            let read = take(dm_solid_mass(solid.pointer, nil))
                .flatMap { try? JSONDecoder().decode(SolidMass.self, from: Data($0.utf8)) } ?? .none
            kept = read
            return read
        }
    }

    /// Whether `solid` has been measured (`mass`), without measuring it.
    static func isMeasured(_ solid: KernelSolid) -> Bool {
        solid.mass.withLock { $0 != nil }
    }

    /// The plane of the flat face of `solid` named `face` (`Pad.end`): a
    /// point of it, and the way the face looks, out of the solid. Throws
    /// when no face carries the name or the face is not flat.
    public static func facePlane(
        _ solid: KernelSolid, face: String
    ) throws -> (origin: SIMD3<Double>, normal: SIMD3<Double>) {
        struct Plane: Decodable {
            var origin: SIMD3<Double>
            var normal: SIMD3<Double>
        }
        var error: UnsafeMutablePointer<CChar>?
        guard let text = take(dm_solid_face_plane(solid.pointer, face, &error)) else {
            throw KernelError(take(error) ?? "the kernel could not find the face")
        }
        let plane = try JSONDecoder().decode(Plane.self, from: Data(text.utf8))
        return (plane.origin, plane.normal)
    }

    /// The plane of the flat faces of `solid` numbered `faces`, as its
    /// topology's `id`s number them: what `called` means there. Throws when
    /// they are not flat or lie in more than one plane.
    public static func facePlane(
        _ solid: KernelSolid, faces: [Int], called: String
    ) throws -> (origin: SIMD3<Double>, normal: SIMD3<Double>) {
        struct Plane: Decodable {
            var origin: SIMD3<Double>
            var normal: SIMD3<Double>
        }
        var error: UnsafeMutablePointer<CChar>?
        guard let text = take(dm_solid_faces_plane(solid.pointer, encode(["faces": faces, "name": called]), &error)) else {
            throw KernelError(take(error) ?? "the kernel could not find the face")
        }
        let plane = try JSONDecoder().decode(Plane.self, from: Data(text.utf8))
        return (plane.origin, plane.normal)
    }

    /// The faces of `solid` and which of them meet, without drawing it:
    /// what a reference to a face of it is resolved against. The edges are
    /// those between two faces; they are not numbered as a drawing's are.
    public static func topology(_ solid: KernelSolid) throws -> SolidTopology {
        try solid.faces.withLock { kept in
            if let kept { return kept }
            var error: UnsafeMutablePointer<CChar>?
            guard let text = take(dm_solid_topology(solid.pointer, &error)) else {
                throw KernelError(take(error) ?? "the kernel could not list the faces")
            }
            let read = try JSONDecoder().decode(SolidTopology.self, from: Data(text.utf8))
            kept = read
            return read
        }
    }

    /// A flat face of a solid: the names it carries, a point of it and the
    /// way it looks, out of the solid.
    public struct FlatFace: Decodable, Sendable {
        public var names: [String]
        public var origin: SIMD3<Double>
        public var normal: SIMD3<Double>
    }

    /// Every named flat face of `solid`.
    public static func flatFaces(_ solid: KernelSolid) throws -> [FlatFace] {
        var error: UnsafeMutablePointer<CChar>?
        guard let text = take(dm_solid_flat_faces(solid.pointer, &error)) else {
            throw KernelError(take(error) ?? "the kernel could not list the faces")
        }
        return try JSONDecoder().decode([FlatFace].self, from: Data(text.utf8))
    }

    /// A bent sheet laid flat, as an unfold of it from `face` at `kFactor`
    /// would lay it: the plane it lies in and each of its bends, found from
    /// the bent sheet where it crosses from one face to the next
    /// (Kernel/src/sheet.rs).
    public struct FlatBends: Decodable, Sendable {
        public struct Bend: Decodable, Sendable {
            /// The feature that made it, by the name on its faces.
            public var feature: String
            /// Its two tangent lines, in the plane of `x` and `y`: where it
            /// leaves the face it was come to from and where it meets the
            /// next, each from the same end.
            public var near: [[Double]]
            public var far: [[Double]]
            /// Radians.
            public var angle: Double
            public var radius: Double
            /// The wall rises toward the side the kept face looks out on.
            public var up: Bool
        }

        public var origin: SIMD3<Double>
        public var x: SIMD3<Double>
        public var y: SIMD3<Double>
        /// Out of the kept face; the sheet lies behind it.
        public var z: SIMD3<Double>
        public var thickness: Double
        public var bends: [Bend]

        /// A point of the flat plane, as the model has it.
        public func place(_ point: [Double]) -> SIMD3<Double> {
            origin + x * (point.first ?? 0) + y * (point.count > 1 ? point[1] : 0)
        }
    }

    /// The bends of `solid`, a bent sheet, laid flat from its face numbered
    /// `face` (as `topology` numbers them) at `kFactor`.
    public static func flatBends(_ solid: KernelSolid, face: Int, kFactor: Double) throws -> FlatBends {
        var error: UnsafeMutablePointer<CChar>?
        let asked = encode(["face": face, "k": kFactor])
        guard let text = take(dm_solid_flat_bends(solid.pointer, asked, &error)) else {
            throw KernelError(take(error) ?? "the kernel could not lay the sheet flat")
        }
        return try JSONDecoder().decode(FlatBends.self, from: Data(text.utf8))
    }

    /// Solves a sketch. Takes and returns the JSON `Problem` and `Solution`
    /// in Kernel/src/solve.rs describe.
    public static func solveSketch(json: String) throws -> Data {
        let trace = Trace.begin("Solve sketch")
        defer { trace.end() }
        var error: UnsafeMutablePointer<CChar>?
        guard let text = take(dm_sketch_solve(json, &error)) else {
            throw KernelError(take(error) ?? "the solver gave no result")
        }
        return Data(text.utf8)
    }

    /// Reads the equation a sketch curve is to follow, `y = a*x^2 + c`:
    /// how it holds the curve ("graph", "sideways", "implicit" or
    /// "parametric") and its
    /// parameters' names in the order written (Kernel/src/equation.rs).
    public static func checkEquation(_ text: String) throws -> (form: String, parameters: [String]) {
        struct Checked: Decodable {
            var form: String
            var params: [String]
        }
        var error: UnsafeMutablePointer<CChar>?
        guard let answer = take(dm_equation_check(text, &error)) else {
            throw KernelError(take(error) ?? "That is not an equation a curve can follow.")
        }
        let checked = try JSONDecoder().decode(Checked.self, from: Data(answer.utf8))
        return (checked.form, checked.params)
    }

    /// Reads named values and works out the formulas that mention them.
    /// Takes and returns the JSON Kernel/src/values.rs describes.
    public static func values(json: String) throws -> Data {
        var error: UnsafeMutablePointer<CChar>?
        guard let text = take(dm_values(json, &error)) else {
            throw KernelError(take(error) ?? "the values could not be worked out")
        }
        return Data(text.utf8)
    }

    /// Points along the spline through `points`, close enough together to
    /// draw: the same curve a profile is cut from. Too few points to make a
    /// curve are given back as they are.
    public static func splinePolyline(
        through points: [SIMD2<Double>], closed: Bool, perSpan: Int = 16
    ) -> [SIMD2<Double>] {
        guard points.count >= (closed ? 3 : 2) else { return points }
        let ask: [String: Any] = ["p": points.map { [$0.x, $0.y] }, "closed": closed, "per": perSpan]
        guard let json = try? JSONSerialization.data(withJSONObject: ask),
              let text = take(dm_spline_points(String(decoding: json, as: UTF8.self), nil)),
              let rows = try? JSONDecoder().decode([[Double]].self, from: Data(text.utf8))
        else { return closed ? points + [points[0]] : points }
        return rows.compactMap { $0.count == 2 ? SIMD2($0[0], $0[1]) : nil }
    }

    /// The solids of an OpenCascade BREP file, the form FreeCAD stores each
    /// object's shape in, as STEP text a `.step` feature carries. `placed`
    /// says whether they go where the file places the shape as a whole or
    /// stay where they were made.
    public static func step(fromBrep brep: String, name: String, placed: Bool) throws -> String {
        var error: UnsafeMutablePointer<CChar>?
        guard let text = take(dm_brep_to_step(brep, name, placed, &error)) else {
            throw KernelError(take(error) ?? "the shape could not be read")
        }
        return text
    }

    /// The edges of `solid` that lie where the edges numbered `numbers` of
    /// the OpenCascade shape `brep` do, as FreeCAD counts them from 1
    /// (`Edge17`): for each number, the places of those edges in
    /// `topology(solid).edges`, from 1, and none where the edge is not found
    /// whole. What an import says a fillet's edges by: the numbers count
    /// OpenCascade's edges, and the edge is in the same place on both.
    public static func storedEdges(_ numbers: [Int], ofBrep brep: String, on solid: KernelSolid) throws -> [[Int]] {
        var error: UnsafeMutablePointer<CChar>?
        let asked = "[" + numbers.map { String(max($0, 0)) }.joined(separator: ",") + "]"
        guard let text = take(dm_solid_stored_edges(solid.pointer, brep, asked, &error)) else {
            throw KernelError(take(error) ?? "the shape could not be read")
        }
        return try JSONDecoder().decode([[Int]].self, from: Data(text.utf8))
    }

    /// What an edge of a solid is, in the solid's own coordinates: what a
    /// sketch projects onto its plane when it takes the edge.
    public enum EdgeCurve: Equatable, Sendable {
        case line(start: SIMD3<Double>, end: SIMD3<Double>)
        /// A circle or a piece of one, counter-clockwise about `axis` from
        /// `start` to `end`, which are the same for a whole one.
        case circle(center: SIMD3<Double>, axis: SIMD3<Double>, radius: Double, start: SIMD3<Double>, end: SIMD3<Double>)
        /// Anything else, as points along it.
        case other([SIMD3<Double>])
    }

    /// What the edges `numbers` of `solid` are, by their places in
    /// `topology(solid).edges`, from 1: nil for a number that is no edge.
    public static func edgeCurves(_ numbers: [Int], of solid: KernelSolid) throws -> [EdgeCurve?] {
        struct Described: Decodable {
            var kind: String
            var start: [Double]
            var end: [Double]
            var center: [Double]?
            var axis: [Double]?
            var radius: Double?
            var points: [[Double]]?
        }
        var error: UnsafeMutablePointer<CChar>?
        let asked = "[" + numbers.map { String(max($0, 0)) }.joined(separator: ",") + "]"
        guard let text = take(dm_solid_edge_curves(solid.pointer, asked, &error)) else {
            throw KernelError(take(error) ?? "the edges could not be read")
        }
        func point(_ row: [Double]?) -> SIMD3<Double>? {
            guard let row, row.count == 3 else { return nil }
            return SIMD3(row[0], row[1], row[2])
        }
        return try JSONDecoder().decode([Described?].self, from: Data(text.utf8)).map { described in
            guard let described, let start = point(described.start), let end = point(described.end) else { return nil }
            switch described.kind {
            case "line":
                return .line(start: start, end: end)
            case "circle":
                guard let center = point(described.center), let axis = point(described.axis),
                      let radius = described.radius else { return nil }
                return .circle(center: center, axis: axis, radius: radius, start: start, end: end)
            default:
                return .other((described.points ?? []).compactMap(point))
            }
        }
    }

    /// The faces each edge of the OpenCascade shape `brep` bounds, as
    /// FreeCAD counts both from 1: at index 3, for "Edge4", the numbers of
    /// the faces it lies on, lowest first. OpenCascade's first face of an
    /// edge, which FreeCAD measures a chamfer's first distance on, is the
    /// lowest.
    public static func brepEdgeFaces(_ brep: String) throws -> [[Int]] {
        var error: UnsafeMutablePointer<CChar>?
        guard let text = take(dm_brep_edge_faces(brep, &error)) else {
            throw KernelError(take(error) ?? "the shape could not be read")
        }
        return try JSONDecoder().decode([[Int]].self, from: Data(text.utf8))
    }

    /// Where the part of a BREP file that FreeCAD calls `element` ("Edge4",
    /// "Face81", "Vertex2") is: an edge's two ends, from the one it starts
    /// at, every corner of a face, or the corner itself. `placed` is as for `step(fromBrep:)`.
    public static func brepElement(_ brep: String, _ element: String, placed: Bool) throws -> [SIMD3<Double>] {
        var error: UnsafeMutablePointer<CChar>?
        guard let text = take(dm_brep_element(brep, element, placed, &error)) else {
            throw KernelError(take(error) ?? "the shape could not be read")
        }
        let rows = try JSONDecoder().decode([[Double]].self, from: Data(text.utf8))
        return rows.compactMap { $0.count == 3 ? SIMD3($0[0], $0[1], $0[2]) : nil }
    }

    /// What the faces of STEP `text`, imported as the feature `name`, were
    /// called when an import's faces were counted in the order of the file
    /// (`name.face_3`), or kept the names the file gave them (`Pad.e1`), each
    /// with what it is called now, in the file's order. A document saved
    /// then is brought up to date by this: see `followImportedFaceNames`.
    public static func stepFaceNames(_ text: String, name: String) throws -> [(old: String, new: String)] {
        var error: UnsafeMutablePointer<CChar>?
        guard let json = take(dm_step_face_names(text, name, &error)) else {
            throw KernelError(take(error) ?? "the STEP file could not be read")
        }
        return try JSONDecoder().decode([[String]].self, from: Data(json.utf8))
            .compactMap { $0.count == 2 ? ($0[0], $0[1]) : nil }
    }

    /// The solids of STEP `text` imported as the feature `name`, or with
    /// `piece` the one of them it names (see `stepPieces`).
    public static func step(text: String, name: String, piece: String? = nil) throws -> KernelSolid {
        let trace = Trace.begin("Read STEP")
        defer { trace.end() }
        var error: UnsafeMutablePointer<CChar>?
        let result = if let piece {
            dm_step_read(text, name, piece, &error)
        } else {
            dm_step_read(text, name, nil, &error)
        }
        guard let result else { throw KernelError(take(error) ?? "the STEP file could not be read") }
        return KernelSolid(result)
    }

    /// The solid of flat faces a file of triangles makes (MeshImport.swift),
    /// named `name`: its faces are `name.f1`, `name.f2`… in the order given.
    public static func meshSolid(_ mesh: MeshFaces, name: String) throws -> KernelSolid {
        let trace = Trace.begin("Sew mesh")
        defer { trace.end() }
        var points = [Double]()
        points.reserveCapacity(mesh.points.count * 3)
        for p in mesh.points { points += [p.x, p.y, p.z] }
        var corners = [UInt32](), loopSizes = [UInt32](), faceLoops = [UInt32]()
        faceLoops.reserveCapacity(mesh.faces.count)
        for face in mesh.faces {
            faceLoops.append(UInt32(face.count))
            for loop in face {
                loopSizes.append(UInt32(loop.count))
                corners += loop
            }
        }
        var error: UnsafeMutablePointer<CChar>?
        // Sewing and joining shells stop with the build, as `run` does.
        let stop = BuildStop.current
        let result = dm_mesh_solid(
            points, mesh.points.count, corners, corners.count, loopSizes, loopSizes.count, faceLoops, faceLoops.count,
            name, stop?.pointer, &error
        )
        withExtendedLifetime(stop) {}
        guard let result else { throw KernelError(take(error) ?? "the mesh could not be made a solid") }
        return KernelSolid(result)
    }

    /// A solid of a STEP file, which a feature of its own can import alone.
    public struct StepPiece: Decodable, Equatable, Sendable {
        /// What tells it from the file's other solids, as `StepImport.piece`.
        public var piece: String
        /// The name of the product whose shape holds it, where the file names one.
        public var name: String?
        /// The names of the uses that place it, from the root of the file down.
        public var instance: [String]
        /// The color that covers most of it, where the file gives one.
        public var color: SIMD3<Float>?

        /// What the user calls it: the use that places it, else its product.
        public var label: String? { instance.last ?? name }
    }

    /// Each solid of STEP `text`, in the order the file places them.
    public static func stepPieces(_ text: String) throws -> [StepPiece] {
        let trace = Trace.begin("Read STEP")
        defer { trace.end() }
        var error: UnsafeMutablePointer<CChar>?
        guard let json = take(dm_step_pieces(text, &error)) else {
            throw KernelError(take(error) ?? "the STEP file could not be read")
        }
        return try JSONDecoder().decode([StepPiece].self, from: Data(json.utf8))
    }

    /// Lets go of the STEP files the kernel keeps while their pieces are
    /// built: for when a build is done.
    public static func forgetStepReads() {
        dm_step_forget()
    }

    public static func step(_ solid: KernelSolid, name: String) throws -> String {
        let trace = Trace.begin("Write STEP")
        defer { trace.end() }
        var error: UnsafeMutablePointer<CChar>?
        guard let text = take(dm_solid_step(solid.pointer, name, &error)) else {
            throw KernelError(take(error) ?? "the kernel could not write STEP")
        }
        return text
    }

    /// The solids of `pieces`, each moved by its placement, as one shape in
    /// OpenCascade's BREP text, the form FreeCAD stores a shape in: every
    /// surface and curve as it is, nothing faceted. `location` is written as
    /// where the shape stands, over and above where its geometry puts it.
    /// Throws, saying what with, for a solid that text has no form for.
    public static func brep(_ pieces: [(solid: KernelSolid, placement: Placement)], at location: Placement = .identity) throws -> String {
        let trace = Trace.begin("Write BREP")
        defer { trace.end() }
        // A placement as the rows of its rotation, each with its shift.
        func rows(_ placement: Placement) -> [Double] {
            let turn = simd_double3x3(simd_normalize(placement.rotation))
            return (0..<3).flatMap { row in (0..<3).map { turn[$0][row] } + [placement.position[row]] }
        }
        let solids: [OpaquePointer?] = pieces.map { $0.solid.pointer }
        let placements = pieces.flatMap { rows($0.placement) }
        var error: UnsafeMutablePointer<CChar>?
        let text = location.isIdentity
            ? dm_solids_brep(solids, placements, solids.count, nil, &error)
            : dm_solids_brep(solids, placements, solids.count, rows(location), &error)
        guard let text = take(text) else {
            throw KernelError(take(error) ?? "the kernel could not write the shape")
        }
        return text
    }

    /// Tessellates for display, faces within `linear` mm of their surfaces;
    /// zero takes the kernel's own default.
    public static func mesh(
        _ solid: KernelSolid, linear: Double = 0, color: SIMD3<Float> = SIMD3(repeating: 0.8)
    ) throws -> (mesh: DimensionalMesh, topology: SolidTopology) {
        let trace = Trace.begin("Tessellate")
        defer { trace.end() }
        var error: UnsafeMutablePointer<CChar>?
        guard let mesh = dm_solid_mesh(solid.pointer, linear, &error) else {
            throw KernelError(take(error) ?? "the kernel could not tessellate the solid")
        }
        defer { dm_mesh_free(mesh) }

        let vertexCount = dm_mesh_vertex_count(mesh)
        let positions = UnsafeBufferPointer(start: dm_mesh_positions(mesh), count: vertexCount * 3)
        let normals = UnsafeBufferPointer(start: dm_mesh_normals(mesh), count: vertexCount * 3)
        let faces = UnsafeBufferPointer(start: dm_mesh_vertex_faces(mesh), count: vertexCount)
        let segmentCount = dm_mesh_segment_count(mesh)
        let segments = UnsafeBufferPointer(start: dm_mesh_segment_positions(mesh), count: segmentCount * 6)
        let segmentEdges = UnsafeBufferPointer(start: dm_mesh_segment_edges(mesh), count: segmentCount)

        var vertices = [DimensionalVertex]()
        vertices.reserveCapacity(vertexCount + segmentCount * 2)
        for i in 0..<vertexCount {
            vertices.append(DimensionalVertex(
                position: SIMD3(positions[i * 3], positions[i * 3 + 1], positions[i * 3 + 2]),
                normal: SIMD3(normals[i * 3], normals[i * 3 + 1], normals[i * 3 + 2]),
                color: color,
                faceID: faces[i]
            ))
        }
        let indices = Array(UnsafeBufferPointer(start: dm_mesh_indices(mesh), count: dm_mesh_index_count(mesh)))

        // The edges' own points follow the faces': on no face, so face 0.
        var edgeIndices = [UInt32]()
        edgeIndices.reserveCapacity(segmentCount * 2)
        for i in 0..<(segmentCount * 2) {
            edgeIndices.append(UInt32(vertices.count))
            vertices.append(DimensionalVertex(
                position: SIMD3(segments[i * 3], segments[i * 3 + 1], segments[i * 3 + 2]),
                normal: .zero, color: color, faceID: 0
            ))
        }

        let topology = dm_mesh_topology(mesh)
            .flatMap { try? JSONDecoder().decode(SolidTopology.self, from: Data(String(cString: $0).utf8)) }
            ?? SolidTopology()
        return (
            DimensionalMesh(vertices: vertices, indices: indices, edgeIndices: edgeIndices, edgeIDs: Array(segmentEdges)),
            topology
        )
    }

    private static func take(_ string: UnsafeMutablePointer<CChar>?) -> String? {
        guard let string else { return nil }
        defer { dm_string_free(string) }
        return String(cString: string)
    }
}

extension Kernel {
    /// The holes in `solid`, found from its faces alone (Kernel/src/holes.rs).
    public static func holes(_ solid: KernelSolid) throws -> [HoleStack] {
        try solid.holes.withLock { kept in
            if let kept { return kept }
            var error: UnsafeMutablePointer<CChar>?
            guard let text = take(dm_solid_holes(solid.pointer, &error)) else {
                throw KernelError(take(error) ?? "the kernel could not find the holes")
            }
            let read = try JSONDecoder().decode([HoleStack].self, from: Data(text.utf8))
            kept = read
            return read
        }
    }
}

// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import CryptoKit
import Foundation
import os
import simd

/// What building a document's history came to.
public struct Evaluation: Sendable {
    public struct State: Sendable {
        /// Why the feature did not build, when it did not.
        public var error: String?
        /// Measured where it stands in the document.
        public var info: SolidInfo?
        /// For a feature of a body that stands somewhere of its own: measured
        /// in the body's coordinates, as though the body stood at its part's
        /// origin, which is how FreeCAD measures a body's features.
        public var bodyInfo: SolidInfo?
        /// Measured in the body's coordinates where it is in a body that
        /// stands somewhere, and otherwise where it stands.
        public var infoInBody: SolidInfo? { bodyInfo ?? info }
        /// What its solid is made of, whether or not it is drawn: what it
        /// says, or what the solid it was built onto was.
        public var material: PartMaterial?
        /// The names behind the numbered faces and edges of its drawn solid.
        public var topology: SolidTopology?
        /// Something later is built from it, so it is not drawn itself.
        public var isConsumed = false
        /// The number the canvas knows its part by.
        public var partID: Int
        /// For a sketch attached to a face: the plane the face gives it, in
        /// its part's coordinates. Nil when the face could not be found;
        /// the sketch then has an error and is not drawn. For an extrusion
        /// that starts at a face or a plane of its own: that plane.
        public var plane: Placement?
        /// For a datum: where it was found, in its part's coordinates.
        public var datum: DatumGeometry?
        /// For a datum: the ways its references allow it to be made, the
        /// one it is made by first unless it says another.
        public var datumMethods: [Feature.Datum.Method] = []
        /// For a sketch that projects something of the model: the sketch
        /// with what it projects put where the model now has it, and solved
        /// round that. What is built from it is built from this.
        public var sketch: Feature.Sketch?
        /// How each face or edge it refers to stood on the solid it was
        /// looked for on, by the reference's title: found, lost, or no
        /// longer one.
        public var references: [String: ReferenceStatus] = [:]
        /// What is not as it was meant though it built: a face or an edge
        /// it refers to that is now several.
        public var warning: String?
        /// For a mate whose two ends were found: how it stands with the
        /// others where the things are.
        public var mate: MateStanding?
        /// For a polar pattern: the line it turned about, in its part's
        /// coordinates, the way it turned.
        public var patternAxis: AxisLine?
        /// For a thread: the face it is on, as it was found.
        public var threadFace: ThreadFace?
    }

    public var model: DimensionalModel
    public var states: [UUID: State] = [:]
    /// Each mate's two ends as built: what `DocumentContents.settle` puts
    /// held things by, wherever they are moved to before the next build.
    /// And, under the id of its first sketch, the face a body was begun
    /// on, which holds the body's origin in its plane as a mate would.
    public var mates: MateGeometry = [:]
    /// What each held thing can still do, its mates met.
    public var freedom: [Thing: PlacementFreedom] = [:]
    /// Features by the canvas's part numbers.
    public var featureIDs: [Int: UUID] = [:]
    /// The part numbers of what each instance shows: one for each solid,
    /// each time it is shown.
    public var shownParts: [UUID: [Int]] = [:]
    /// For each copy a pattern of bodies places, by its part number: the
    /// move, in the document, from what it is a copy of to the copy
    /// (`Occurrence.moved`). What it is a copy of dragged, the copy goes
    /// as that does, seen through this.
    public var copyMoves: [Int: Placement] = [:]
    /// How many features were rebuilt, rather than taken as they were.
    public var rebuilt = 0
    /// Light followed through the model, where the document has a light source.
    public var optics: OpticalAnalysis?
    /// The temperatures the model settles to, where the document has a
    /// thermal study.
    public var thermal: ThermalAnalysis?
    /// Each solid drawn, by its part number: what it is the solid of and
    /// where that stands. What measuring a part asks of.
    public var partSources: [Int: PartSource] = [:]
    /// How far the parts bend and how hard they are stressed, where the
    /// document has a structural study.
    public var structural: StructuralAnalysis?
    /// The studies this build had no results for, left to be solved apart
    /// from it where it was asked to (`StudySolving.apart`): none where
    /// every study's results are of the parts as they are.
    public var studyWork: [StudyWork] = []
    /// The build was told to stop before it was done (`BuildStop`), and
    /// this is as far as it had got: not the model, and to be shown as
    /// nothing. No feature failed by it, and what it had built is kept for
    /// the next build to go on from.
    public var isStopped = false

    public init(model: DimensionalModel = DimensionalModel(fileName: "", mesh: DimensionalMesh(vertices: [], indices: []), bounds: DimensionalBounds())) {
        self.model = model
    }

    public func partID(of feature: UUID) -> Int? { states[feature]?.partID }

    /// Where a sketch's plane is in its part: for one attached to a face
    /// or lying on a datum, where that has it as the history was built.
    public func plane(of sketch: Feature.Sketch, id: UUID) -> Placement {
        guard sketch.attachment != nil || sketch.datum != nil else { return sketch.plane }
        return states[id]?.plane ?? sketch.plane
    }
    /// Every part drawn for a feature: its own, and for an instance those
    /// of what it shows.
    public func partIDs(of feature: UUID) -> [Int] {
        (states[feature].map { [$0.partID] } ?? []) + (shownParts[feature] ?? [])
    }
    public var failures: Int { states.values.count { $0.error != nil } }
}

/// A solid's landmarks where it was built, and what the kernel measured of
/// that solid: the same as a `PartSource` has while it is the same solid.
public struct BuiltLandmarks: Sendable {
    public var landmarks: SolidLandmarks
    public var info: SolidInfo?
}

/// Where a part on the canvas comes from: the feature whose solid it is,
/// where it stands in the document when not where it was built, what the
/// kernel measured of the solid where it was built, and the numbers of its
/// drawn faces, edges and corners against the kernel's own.
public struct PartSource: Sendable {
    public var feature: UUID
    public var placement: Placement?
    public var info: SolidInfo?
    public var topology: SolidTopology?
}

/// A flat cut through the model, for looking inside it. It belongs to the
/// view, not the document: the solids are whole, and only what is drawn of
/// them stops at the plane. Faces and edges keep their numbers and names.
///
/// The plane may face any way: the section bar's is square to an axis, and
/// a sketch being drawn cuts the model at its own plane, which is square to
/// nothing in particular.
public struct SectionPlane: Hashable, Sendable {
    public enum Axis: String, CaseIterable, Identifiable, Sendable {
        case x, y, z

        public var id: String { rawValue }
        /// The model's axis, as the text names it: `along = X`.
        public var title: String { rawValue.uppercased() }
        public var index: Int {
            switch self {
            case .x: 0
            case .y: 1
            case .z: 2
            }
        }

        /// The model's plane square to it, as the text names it:
        /// `plane = YZ` is square to x.
        public var plane: String {
            switch self {
            case .x: "YZ"
            case .y: "XZ"
            case .z: "XY"
            }
        }

        public static let planes = allCases.map(\.plane)
        public static let titles = allCases.map(\.title)

        public init?(plane: String) {
            guard let found = Self.allCases.first(where: { $0.plane == plane }) else { return nil }
            self = found
        }

        public init?(title: String) {
            guard let found = Self.allCases.first(where: { $0.title == title }) else { return nil }
            self = found
        }
    }

    /// A point the plane goes through.
    public private(set) var origin: SIMD3<Double>
    /// The way the plane faces, of unit length. What is in front of it, on
    /// the side this points to, is cut away; what is drawn is what is
    /// behind, and the cut face looks this way.
    public private(set) var normal: SIMD3<Double>

    /// Square to `axis` at `position` along it, drawing what lies below the
    /// plane, or with `isFlipped` what lies above.
    public init(axis: Axis = .x, position: Double = 0, isFlipped: Bool = false) {
        var unit = SIMD3<Double>.zero
        unit[axis.index] = 1
        origin = unit * position
        normal = isFlipped ? -unit : unit
    }

    /// Through `origin`, cutting away what is on the side `normal` points
    /// to. A normal within a hair of an axis is taken as that axis, so that
    /// a plane that is meant to be square to one is cut as exactly as the
    /// section bar's.
    public init(origin: SIMD3<Double>, normal: SIMD3<Double>) {
        let length = simd_length(normal)
        var normal = length > 0 ? normal / length : SIMD3(1, 0, 0)
        if let axis = (0..<3).first(where: { abs(normal[$0]) > 1 - 1e-12 }) {
            let sign: Double = normal[axis] < 0 ? -1 : 1
            normal = .zero
            normal[axis] = sign
        }
        self.origin = origin
        self.normal = normal
    }

    /// The axis the plane is square to, when it is square to one.
    public var squareAxis: Axis? {
        Axis.allCases.first { abs(normal[$0.index]) == 1 }
    }

    /// The axis the plane is square to, or failing that the one it is
    /// nearest square to.
    public var axis: Axis {
        squareAxis ?? Axis.allCases.max { abs(normal[$0.index]) < abs(normal[$1.index]) } ?? .x
    }

    /// Where the plane crosses its axis.
    public var position: Double {
        simd_dot(origin, normal) / normal[axis.index]
    }

    /// Whether what is drawn is above the plane along its axis rather than
    /// below.
    public var isFlipped: Bool { normal[axis.index] < 0 }

    /// The same plane, drawing the other side.
    public var flipped: SectionPlane {
        var flipped = self
        flipped.normal = -normal
        return flipped
    }

    /// How far a point is in front of the plane: positive where it is cut
    /// away, negative where it is drawn.
    public func distance(to point: SIMD3<Double>) -> Double {
        simd_dot(point - origin, normal)
    }

    /// The same plane moved `distance` along its normal, toward what it
    /// cuts away.
    public func moved(by distance: Double) -> SectionPlane {
        var moved = self
        moved.origin += normal * distance
        return moved
    }

    /// How far behind and in front of the plane a box reaches: the least
    /// and the most of `distance(to:)` over its corners.
    public func reach(low: SIMD3<Double>, high: SIMD3<Double>) -> (behind: Double, ahead: Double) {
        var behind = Double.greatestFiniteMagnitude, ahead = -Double.greatestFiniteMagnitude
        for corner in 0..<8 {
            let point = SIMD3(
                corner & 1 == 0 ? low.x : high.x, corner & 2 == 0 ? low.y : high.y, corner & 4 == 0 ? low.z : high.z
            )
            let distance = distance(to: point)
            behind = Swift.min(behind, distance)
            ahead = Swift.max(ahead, distance)
        }
        return (behind, ahead)
    }

    /// The color under the hatching of a cut face on a solid of `color`:
    /// the solid's own, lightened, so that the lines stand out on it and two
    /// solids cut by the same plane can still be told apart.
    public static func capColor(for color: SIMD3<Float>) -> SIMD3<Float> {
        simd_mix(color, SIMD3(repeating: 1), SIMD3(repeating: 0.35))
    }
}

extension SectionPlane {
    /// The plane a sketch is drawn on, cutting away what is in front of it
    /// — on the side its normal points to, which is where the editor looks
    /// at it from — so that the sketch lies on the cut face, as FreeCAD's
    /// Sketcher shows its section view.
    public init(sketch plane: SketchPlane) {
        self.init(origin: SIMD3<Double>(plane.origin), normal: SIMD3<Double>(plane.normal))
    }

    /// The cut that is turned to an eye looking at the model from the way
    /// `toEye` points, through `point`: square to the axis the eye looks
    /// most nearly along, and drawing what is behind the plane as the eye
    /// sees it, so that the cut face is the one turned to the eye. It is
    /// what a model is first cut open at.
    ///
    /// Where two axes are as near, within a tenth of a degree or so — all
    /// three are in an isometric view — it is Y before X, and X before Z:
    /// the front of the model before its side, and its side before its top.
    public init(facing toEye: SIMD3<Double>, through point: SIMD3<Double>) {
        let margin = simd_length(toEye) * 1e-3
        var axis = Axis.y
        for other in [Axis.x, .z] where abs(toEye[other.index]) > abs(toEye[axis.index]) + margin {
            axis = other
        }
        // Drawing what is below the plane leaves the cut face looking up
        // the axis, and flipped, down it.
        self.init(axis: axis, position: point[axis.index], isFlipped: toEye[axis.index] <= 0)
    }

    /// What a model whose box is `bounds` is drawn cut at: the plane of the
    /// sketch being drawn, while one is open and `cutsAtSketch`, and
    /// otherwise the section `chosen` with the section bar. Nothing is kept
    /// of the sketch's: the chosen section is never changed by it, and is
    /// what the view goes back to however the sketch closes.
    ///
    /// A sketch's plane with all of the model in front of it would cut all
    /// of it away and leave nothing to see. That is the plane a solid was
    /// padded from, where the next sketch is often begun; there the model is
    /// left as it was. So is an empty one, with nothing to cut.
    public static func shown(
        chosen: SectionPlane?, sketch: SketchPlane?, cutsAtSketch: Bool, model bounds: DimensionalBounds
    ) -> SectionPlane? {
        guard let sketch, cutsAtSketch, !bounds.isEmpty else { return chosen }
        let plane = SectionPlane(sketch: sketch)
        let low = SIMD3<Double>(bounds.min), high = SIMD3<Double>(bounds.max)
        // As far behind as the hair the cut is moved by (see `Evaluator.cut`).
        let hair = Swift.max(1e-6, simd_length(high - low) * 2e-5)
        guard plane.reach(low: low, high: high).behind < -hair else { return chosen }
        return plane
    }
}

/// One part of a build under way, as soon as the evaluator has it: what a
/// window can draw of it before the whole model is in (see
/// `Evaluator.evaluate`'s `arrivals`). A picture only, never the model: the
/// model is what the build returns, whole, at the end.
public struct BuildArrival: Sendable {
    public var feature: UUID
    /// The number the finished model draws it under.
    public var partID: Int
    public var label: String
    public var color: SIMD3<Float>
    /// The box it fills where it stands.
    public var low: SIMD3<Float>
    public var high: SIMD3<Float>
    /// Its mesh as it was built, once it is drawn; nil while it is only
    /// built, when its box is all there is to show.
    public var mesh: DimensionalMesh?
    /// The revision of its solid, which the finished model draws the mesh
    /// under too unless it does something with the mesh where it stands.
    public var revision: UInt64
    /// Where the parts it is in put the mesh: nil where that is where it
    /// was built. The mesh is not moved by it here, as the finished model's
    /// is not (`DimensionalPart.placement`): what draws both under the one
    /// revision keeps the mesh it has and only stands it by this.
    public var placement: simd_float4x4?
}

extension DimensionalModel {
    /// A picture of a build under way from what it has told of so far: each
    /// drawn solid's mesh, and a box for each that is only built
    /// (`DimensionalPart.isPlaceholder`). A box has a revision no solid has,
    /// so that whatever draws it takes the mesh that comes after it as new.
    public init(interim arrivals: [BuildArrival], fileName: String = "") {
        var parts = [DimensionalPart]()
        var bounds = DimensionalBounds()
        for arrival in arrivals.sorted(by: { $0.partID < $1.partID }) where arrival.low.x <= arrival.high.x {
            bounds.expand(to: arrival.low)
            bounds.expand(to: arrival.high)
            let object = DimensionalObject(name: arrival.label, label: arrival.label, color: arrival.color)
            if let mesh = arrival.mesh {
                var part = DimensionalPart(id: arrival.partID, object: object, mesh: mesh, revision: arrival.revision)
                part.place(by: arrival.placement)
                parts.append(part)
            } else {
                var part = DimensionalPart(
                    id: arrival.partID, object: object,
                    mesh: .box(low: arrival.low, high: arrival.high, color: arrival.color),
                    revision: UInt64.max - UInt64(arrival.partID)
                )
                part.isPlaceholder = true
                parts.append(part)
            }
        }
        self.init(
            fileName: fileName, mesh: DimensionalMesh(vertices: [], indices: []), bounds: bounds,
            objects: parts.map(\.object), parts: parts
        )
    }
}

/// Builds a document's history through the kernel, keeping what it built.
///
/// Each feature's result is kept with the exact operation that made it and
/// the revisions of the solids it was made from. On the next build a feature
/// whose operation and inputs are unchanged is not run again: an edit rebuilds
/// the edited feature and what is downstream of it, and nothing else. Solids
/// are immutable, so kept results are shared freely.
public actor Evaluator {
    private struct Entry {
        var key: String
        var revision: UInt64
        var solid: KernelSolid?
        var info: SolidInfo?
        var mesh: DimensionalMesh?
        var topology: SolidTopology?
        var error: String?
        /// Why the solid could not be drawn, when it could not. Kept, so
        /// that it is not tried again at every edit to something else:
        /// failing takes far longer than drawing does.
        var undrawn: String?
        /// For a pad, a pocket, a revolution or a groove: the swept solid
        /// itself, before it was joined to or cut from anything. What a
        /// later feature repeats.
        var tool: Tool?
        /// For a Mirrored or a pattern: each solid it joined or cut, the
        /// originals and every copy, and how. What a pattern of it repeats.
        var steps: [Step] = []
    }

    /// A solid a feature joined to or cut from the solid it built on, and
    /// the kernel's name for which.
    private struct Step {
        var tool: Tool
        var operation: String
    }

    /// What a feature joins to a solid or cuts from it, in the parts the
    /// kernel takes it in: one, but for a hole with a modeled thread, its
    /// bore and then its thread's grooves. Those are never made one solid to
    /// cut with. springrep moves a tool's bore a hair onto the axis of a
    /// cylinder it is cut from, and loses count of the turns of the thread's
    /// edges round the bore past sixteen: the cut then fails, or comes out
    /// inside out.
    private struct Tool {
        var parts: [KernelSolid]

        init(_ parts: KernelSolid...) { self.parts = parts }
        init(parts: [KernelSolid]) { self.parts = parts }

        /// `target` with it joined, cut away or met, by the kernel's name
        /// for which.
        func combined(_ operation: String, with target: KernelSolid) throws -> KernelSolid {
            try Kernel.run(["op": operation], inputs: [target] + parts)
        }

        /// Each part put through `move`.
        func mapped(_ move: (KernelSolid) throws -> KernelSolid) rethrows -> Tool {
            Tool(parts: try parts.map(move))
        }

        /// It as one solid, to be measured or stand for itself.
        func whole() throws -> KernelSolid {
            parts.count == 1 ? parts[0] : try Kernel.run(["op": "union"], inputs: parts)
        }
    }

    /// What is kept of one thing drawn: a solid where its part puts it,
    /// and what the last section plane left of it there.
    private struct Shown {
        /// The mesh where it stands, when that is not where it was built.
        var placed: Placed?
        var cut: Cut?
        /// The number its cut face is drawn under.
        var capID: Int?

        struct Placed {
            /// The solid's revision and the frame, which together decide it.
            var key: String
            var revision: UInt64
            /// Nil where only the box it fills there was wanted.
            var mesh: DimensionalMesh?
            var low: SIMD3<Float>
            var high: SIMD3<Float>

            var isEmpty: Bool { low.x > high.x }
        }
    }

    /// A solid taken somewhere other than where it was built: into the
    /// coordinates of a feature in another part that is built from it, or
    /// into the document's for what works on the model as a whole. The
    /// kernel moves a solid; it does not build it again.
    private struct Taken {
        /// The revision of the solid it was taken from.
        var from: UInt64
        var entry: Entry
    }

    /// What a section plane leaves of one solid to draw.
    private struct Cut {
        /// The plane and the solid's revision, which together decide it.
        var key: String
        var revision: UInt64
        var outcome: Outcome

        enum Outcome {
            /// The plane misses the solid on the side that is cut away.
            case whole
            /// The plane misses it on the side that is kept.
            case nothing
            case cut(mesh: DimensionalMesh, cap: DimensionalMesh?)
        }
    }

    /// What building one feature gives: its solid, for a sweep the swept
    /// solid on its own, and for a pattern what it joined and cut.
    private struct Built {
        var solid: KernelSolid?
        var tool: Tool?
        var steps: [Step] = []
    }

    /// In a debug build, `evaluate` and `plan` have frames of hundreds of
    /// kilobytes between them, and a task's thread has half a megabyte: a
    /// screw put in a hole ran out of it, looking up its thread. So this
    /// runs on threads with stack to spare.
    #if !os(WASI)
    private let executor = DeepStackExecutor()
    public nonisolated var unownedExecutor: UnownedSerialExecutor { executor.asUnownedSerialExecutor() }
    #endif

    private var entries: [UUID: Entry] = [:]
    private var partIDs: [UUID: Int] = [:]
    /// What is drawn, by the feature whose solid it is, after the
    /// instances it is shown through when it is.
    private var shown: [[UUID]: Shown] = [:]
    /// Part numbers for what instances show, by the same.
    private var shownIDs: [[UUID]: Int] = [:]
    /// Solids taken elsewhere, by the feature and where to, and which of
    /// them the build under way has asked for.
    private var taken: [String: Taken] = [:]
    private var takenNow = Set<String>()
    /// Where each feature's coordinates stood in the document as last built.
    private var frames: [UUID: Placement] = [:]
    /// Where each sketch attached to a face lay as last built, and each
    /// sketch that projects the model as it was solved round it: what a
    /// drawing reads the sketches' dimensions from.
    private var sketchPlanes: [UUID: Placement] = [:]
    private var solvedSketches: [UUID: Feature.Sketch] = [:]
    /// Where each datum was found as last built, in its own part's
    /// coordinates: what a drawing reads a pattern's axis from.
    private var foundDatums: [UUID: DatumGeometry] = [:]
    /// What each instance showed as last built.
    private var instanced: [UUID: [Occurrence]] = [:]
    /// The face each Thread was on when it was last built, in its body's
    /// coordinates: what a drawing shows its thread on.
    private var threadFaces: [UUID: ThreadFace] = [:]
    private var nextRevision: UInt64 = 1
    private var nextPartID = 1
    /// The last light followed, what it was followed through, and the
    /// revision its rays are drawn under.
    private var light: (key: String, analysis: OpticalAnalysis, revision: UInt64)?
    /// The last temperatures found, what they were found for, and the
    /// revision they are drawn under.
    private var warmth: (key: String, analysis: ThermalAnalysis, revision: UInt64)?
    private var slicePartIDs: [UUID: Int] = [:]
    /// The parts that draw a light source's rays at its second wavelength
    /// and on, by source and wavelength.
    private var rayPartIDs: [String: Int] = [:]
    /// The slice last drawn through them, and its revision.
    private var slice: (key: String, revision: UInt64)?
    /// The last stresses found and what they were found for; and as last
    /// shown, by what they were shown as, with the revision the parts
    /// colored and moved by them are drawn under.
    private var strain: (key: String, analysis: StructuralAnalysis, glyphs: [StructuralGlyph])? {
        // Another study's, or none: what was found is kept a while.
        willSet { if let strain, strain.key != newValue?.key { keep(strain) } }
    }
    /// Stresses found for other studies than the one solved now, or for
    /// the parts as they were, the last first: a study opened again is
    /// drawn by the build that opens it, with no wait for its answer to be
    /// looked for apart. As many as come to `strainsKept` numbers.
    private var strainsFound: [(key: String, analysis: StructuralAnalysis, glyphs: [StructuralGlyph])] = []
    /// About 100 MB: a drop's moments, at its finest, are some tens.
    private static let strainsKept = 24 << 20
    /// What the stress study was last set up as apart from the build
    /// (`take`), what for, and what its conditions were on: open, its
    /// fixtures and loads are drawn from it until it is solved, while what
    /// they are on is as it was.
    private var strainSetUp: (key: String, placed: String, setUp: StructuralSetUp, revision: UInt64)?
    private var strainShown: (key: String, analysis: StructuralAnalysis, revision: UInt64)?
    /// What was solved apart, readied there to be shown as the study it
    /// was solved for shows it: taken up by the build that first shows it.
    private var strainPresented: (key: String, study: Feature.StructuralStudy, analysis: StructuralAnalysis)?
    /// What of the parts a stress study shows solid inside them, moved as
    /// they are, with each vertex's shade (`StructuralAnalysis.volume`):
    /// for the look, the section and the parts' meshes it was worked out
    /// for, and new with each, for the canvas to draw it again.
    private var strainVolume: (key: String, volume: (mesh: DimensionalMesh, shades: [Float])?, revision: UInt64)?
    private var glyphPartIDs: [String: Int] = [:]
    /// The part each face a section cuts is cut through, by the cut face's
    /// own part.
    private var capSolids: [Int: Int] = [:]
    /// The parts a study is shown on, in triangles as fine as its cells: by
    /// part, for the mesh of that revision. Made once, and kept while the
    /// parts are as they were.
    private var strainMeshes: [Int: (revision: UInt64, edge: Float, mesh: DimensionalMesh)] = [:]
    /// What each of those parts is drawn with for the look shown, by part,
    /// and what for: kept while the part, its mesh and the look are as
    /// they were, for a build that changes none of them to take no time.
    private var strainDrawings: [Int: (key: String, drawing: PartDrawing)] = [:]
    /// How each part drawn by a study of how the parts move moves while it
    /// plays, for the look and the part's revision it was made for.
    private var strainMotions: [Int: (key: String, motion: PartMotion?)] = [:]

    /// Where the kernel's answers to studies are kept between one launch
    /// and the next, if anywhere (`StudyCache`).
    private let studies: StudyCache?

    public init(studies: StudyCache? = nil) {
        self.studies = studies
    }

    /// Whether the kernel's answers to studies are kept, to be looked for
    /// again (`StudyCache`).
    public nonisolated var keepsStudies: Bool { studies != nil }

    /// Keeps `found`, the stresses solved last, while another study is.
    private func keep(_ found: (key: String, analysis: StructuralAnalysis, glyphs: [StructuralGlyph])) {
        guard found.analysis.problem == nil, found.analysis.isSolved else { return }
        strainsFound.removeAll { $0.key == found.key }
        strainsFound.insert(found, at: 0)
        var numbers = 0
        strainsFound = Array(strainsFound.prefix { found in
            let analysis = found.analysis
            numbers += analysis.nodes.count + analysis.extras.count + analysis.cellBodies.count / 2
                + (analysis.dynamics?.values.count ?? 0)
            return numbers <= Self.strainsKept
        })
    }

    /// What was found for `key` before, while another study was solved,
    /// taken up again.
    private func takeFound(_ key: String) {
        guard strain?.key != key, let index = strainsFound.firstIndex(where: { $0.key == key }) else { return }
        strain = strainsFound.remove(at: index)
    }

    /// Takes what solving a study apart from the build found
    /// (`StudyWork.solve`): the next build that asks for the same draws it.
    public func take(_ answer: StudyAnswer) {
        switch answer.found {
        case let .stress(analysis, glyphs, shown):
            strain = (answer.key, analysis, glyphs)
            strainPresented = (answer.key, shown.0, shown.1)
        case let .heat(analysis):
            warmth = (answer.key, analysis, nextRevision)
            nextRevision += 1
        case let .setUp(setUp, placed):
            strainSetUp = (answer.key, placed, setUp, nextRevision)
            nextRevision += 1
        }
    }

    /// The solid a feature last built to, where it stands in the
    /// document, for an export.
    /// Where `projection` lies on the sketch `id`, on `plane` (its plane
    /// in its part), as the history last built has the model: in the
    /// sketch's own coordinates. Nil where it is not found on what the
    /// features before the sketch made, which is so of anything named
    /// after a feature that comes later, or where it lays flat into
    /// nothing a sketch can hold.
    public func placing(_ projection: SketchProjection, inSketch id: UUID, on plane: Placement, of document: DocumentContents) -> SketchGeometry? {
        let features = document.features
        guard let index = features.firstIndex(where: { $0.id == id }) else { return nil }
        let byID = Dictionary(features.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        func resolved(_ id: UUID) -> UUID? {
            var current = id
            while let feature = byID[current], feature.isSuppressed {
                guard let target = feature.target else { return nil }
                current = target
            }
            return byID[current] == nil ? nil : current
        }
        var solids = [UUID: (solid: KernelSolid, topology: SolidTopology)?]()
        return placing(projection, into: id, on: plane, at: index, of: features, resolved: resolved, solids: &solids).made
    }

    /// Looks for `projection` on what the features before the sketch `id`,
    /// at `index` among `features`, have made of the solid it is named
    /// after, and lays it flat onto `plane`. `solids` keeps the solids
    /// looked at, and what their faces are called, between calls.
    private func placing(
        _ projection: SketchProjection, into id: UUID, on plane: Placement, at index: Int, of features: [Feature],
        resolved: (UUID) -> UUID?, solids: inout [UUID: (solid: KernelSolid, topology: SolidTopology)?]
    ) -> (made: SketchGeometry?, status: ReferenceStatus) {
        var tip = features[..<index].first { $0.name == projection.source && !$0.isSketch }?.id
        for later in features[..<index] where tip != nil && !later.isSuppressed
            && entries[later.id]?.solid != nil && entries[later.id]?.error == nil
            && later.inputs.contains(where: { resolved($0) == tip }) {
            tip = later.id
        }
        guard let source = tip.flatMap(resolved), let entry = entries[source], entry.error == nil,
              let solid = entry.solid
        else { return (nil, .lost) }
        if solids[source] == nil { solids[source] = (try? Kernel.topology(solid)).map { (solid, $0) } }
        guard let (solid, topology) = solids[source] ?? nil else { return (nil, .lost) }
        // The sketch's plane as the solid's own coordinates have it, which
        // may be another part's.
        let across = (frames[id]?.inverse ?? .identity).then(frames[source] ?? .identity)
        let seen = across.inverse.then(plane)
        switch projection {
        case let .edge(edge):
            let resolution = topology.resolve(edge)
            guard case let .one(number) = resolution,
                  let curve = (try? Kernel.edgeCurves([number], of: solid))?.first ?? nil
            else { return (nil, ReferenceStatus(resolution)) }
            return (SketchGeometry.projecting(curve, onto: seen), ReferenceStatus(resolution))
        case let .vertex(corner):
            let resolution = topology.resolve(corner)
            guard case let .one(number) = resolution, let at = topology.place(ofVertex: number) else {
                return (nil, ReferenceStatus(resolution))
            }
            return (SketchGeometry.projecting(at, onto: seen), ReferenceStatus(resolution))
        }
    }

    /// The solid `feature` built, where it was built: what a
    /// `PartSource` stands where its placement puts it.
    public func builtSolid(of feature: UUID) -> KernelSolid? {
        entries[feature]?.solid
    }

    /// What each solid among `features` can be lined up with, where it was
    /// built, and what the kernel measured of it, to tell it by: what a
    /// drag on the canvas snaps to (Landmarks.swift). None for a feature
    /// that built no solid.
    public func landmarks(of features: Set<UUID>) -> [UUID: BuiltLandmarks] {
        var found = [UUID: BuiltLandmarks]()
        for feature in features {
            guard let entry = entries[feature], let solid = entry.solid,
                  let landmarks = try? Kernel.landmarks(solid) else { continue }
            found[feature] = BuiltLandmarks(landmarks: landmarks, info: entry.info)
        }
        return found
    }

    /// The solids an instance, or a pattern that places copies, showed
    /// when it was last built, and where each stands; nil for one that was
    /// not drawn, hidden or taken by a boolean, and for anything else.
    public func occurrences(of feature: UUID) -> [Occurrence]? {
        instanced[feature]
    }

    public func solid(of feature: UUID) -> KernelSolid? {
        guard let entry = entries[feature] else { return nil }
        if let shown = instanced[feature] {
            // An instance of one solid is that solid where it is shown.
            // One that shows several has no one solid to give.
            guard shown.count == 1, let source = entries[shown[0].solid] else { return nil }
            return shown[0].frame.isIdentity ? source.solid : take(shown[0].solid, source, by: shown[0].frame).solid
        }
        guard let frame = frames[feature] else { return entry.solid }
        return take(feature, entry, by: frame).solid
    }

    /// The color `feature` is drawn in where the document gives it none:
    /// the one its STEP file gives most of its shape (see
    /// `SolidInfo.color`), and for a move of such a shape with no color
    /// of its own, what the shape moved is drawn in. The document's own
    /// color wins wherever it has one, so a FreeCAD import's colors
    /// stand as they were.
    private func fileColor(of feature: Feature, in document: DocumentContents) -> SIMD3<Float>? {
        var shape = feature
        var seen = Set<UUID>()
        while case let .move(move) = shape.kind, seen.insert(shape.id).inserted,
              let moved = document.feature(move.target), moved.color == nil {
            shape = moved
        }
        guard case .step = shape.kind else { return nil }
        return entries[shape.id]?.info?.color
    }

    /// `entry`, the solid of `feature`, where `placement` puts it. Kept
    /// until the solid changes or a build goes by without asking for it.
    ///
    /// `called`, a feature, has its faces named after that one, for a solid
    /// a boolean uses through an instance: a face it leaves is then looked
    /// for on what the instance went into, not on the original.
    private func take(
        _ feature: UUID, _ entry: Entry, by placement: Placement, called: String? = nil, tags: [String] = []
    ) -> Entry {
        let key = "\(feature)|\(placement.key)" + (called.map { "|" + $0 } ?? "") + tags.map { "|+" + $0 }.joined()
        takenNow.insert(key)
        if let kept = taken[key], kept.from == entry.revision { return kept.entry }
        var moved = Entry(key: key, revision: nextRevision)
        nextRevision += 1
        do {
            moved.solid = try entry.solid.map { solid in
                // Each of `tags` is a name more on every face: the kernel
                // takes one with a move, and the rest with no move at all.
                var taken = try Self.transform(solid, by: placement, called: called, tag: tags.first)
                for tag in tags.dropFirst() { taken = try Self.transform(taken, by: .identity, tag: tag) }
                return taken
            }
            moved.tool = try entry.tool?.mapped { try Self.transform($0, by: placement) }
            moved.steps = try entry.steps.map { step in
                Step(tool: try step.tool.mapped { try Self.transform($0, by: placement) }, operation: step.operation)
            }
            moved.info = try moved.solid.map { try Kernel.info($0) }
        } catch {
            moved.error = error.localizedDescription
        }
        taken[key] = Taken(from: entry.revision, entry: moved)
        return moved
    }

    /// A kernel's message as a sentence of its own.
    private static func sentence(_ message: String) -> String {
        guard let first = message.first else { return message }
        return first.uppercased() + message.dropFirst() + (message.hasSuffix(".") ? "" : ".")
    }

    private static func transform(
        _ solid: KernelSolid, by placement: Placement, called: String? = nil, tag: String? = nil
    ) throws -> KernelSolid {
        let rotation = simd_double3x3(placement.rotation)
        // The kernel takes rows; simd holds columns.
        let rows = (0..<3).map { row in (0..<3).map { rotation[$0][row] } }
        var operation: [String: Any] = ["op": "transform", "rows": rows, "t": placement.position.array]
        if let called { operation["called"] = called }
        if let tag { operation["tag"] = tag }
        return try Kernel.run(operation, inputs: [solid])
    }

    /// The mesh of `path`'s solid where `frame` puts it, kept until the
    /// solid or the frame changes, and with a revision that changes when
    /// either does.
    private func placed(_ path: [UUID], _ mesh: DimensionalMesh, revision: UInt64, by frame: Placement) -> Shown.Placed {
        let key = "\(revision)|\(frame.key)"
        if let kept = shown[path]?.placed, kept.key == key, kept.mesh != nil { return kept }
        let made = mesh.placed(by: frame.matrix)
        let placed = Shown.Placed(key: key, revision: nextRevision, mesh: made.mesh, low: made.low, high: made.high)
        nextRevision += 1
        shown[path, default: Shown()].placed = placed
        return placed
    }

    /// Whether the meshes of what stands elsewhere than it was built are
    /// moved there, rather than drawn by a placement: under a section,
    /// which cuts them where they stand, and with a study open, which
    /// colors them there.
    private static func movesMeshes(_ features: [Feature], section: SectionPlane?) -> Bool {
        section != nil || Feature.openStudy(in: features) != nil
    }

    /// The box the mesh of `path`'s solid fills where `frame` puts it, kept
    /// as `placed` keeps the mesh, which it does not make.
    private func placedBox(_ path: [UUID], _ mesh: DimensionalMesh, revision: UInt64, by frame: Placement) -> Shown.Placed {
        let key = "\(revision)|\(frame.key)"
        if let kept = shown[path]?.placed, kept.key == key { return kept }
        let made = mesh.box(placedBy: frame.matrix)
        let placed = Shown.Placed(key: key, revision: revision, mesh: nil, low: made.low, high: made.high)
        shown[path, default: Shown()].placed = placed
        return placed
    }

    /// The solids of `features` as they were last built, tessellated, for a
    /// drawing of them. Whole, whatever plane the window has them cut at,
    /// and there whether or not the window shows them: a drawing is of the
    /// model, not of the view. One that did not build is left out.
    public func drawingSources(_ features: [UUID], in document: DocumentContents) -> [DrawingSource] {
        // Asked for again of what was built last, as every drawing's sheet
        // and picture is after each build, they are as they were.
        if let kept = keptSources[features], kept.document.format == document.format,
           kept.document.values == document.values, kept.document.materials == document.materials,
           kept.document.features == document.features {
            return kept.sources
        }
        let sources = madeDrawingSources(features, in: document)
        keptSources[features] = (document, sources)
        return sources
    }

    /// The drawing sources last worked out, by the features they were
    /// asked for: of what was last built, and of the document as it was,
    /// whose drawings, exports and layout they are not drawn from. A build
    /// forgets them.
    private var keptSources: [[UUID]: (document: DocumentContents, sources: [DrawingSource])] = [:]

    private func madeDrawingSources(_ features: [UUID], in document: DocumentContents) -> [DrawingSource] {
        // As it was built: with what its instances change written out.
        let document = document.withVariants()
        var sources = [DrawingSource]()
        let frames = document.frames
        // The decals, by the feature at the end of the body each is on.
        var decals = [UUID: [(id: UUID, decal: Feature.Decal)]]()
        if document.features.contains(where: { $0.isDecal && !$0.isSuppressed }) {
            var tipOf = [UUID: UUID]()
            for body in document.bodies {
                for id in body.features { tipOf[id] = body.tip }
            }
            for feature in document.features where !feature.isSuppressed {
                guard case let .decal(decal) = feature.kind else { continue }
                decals[tipOf[decal.on] ?? decal.on, default: []].append((feature.id, decal))
            }
        }
        let instances = document.features.contains(where: \.showsAgain) ? Instances(document) : nil
        // What each body is made of: what the last of its features to
        // name a material says, as the build has it.
        var materials = [UUID: PartMaterial]()
        for body in document.bodies {
            let said = body.features.compactMap { document.feature($0)?.material }.last
                ?? (body.features.contains { document.feature($0)?.isLens == true } ? PartMaterial.glass : nil)
            if let said { for id in body.features { materials[id] = said } }
        }
        // And how each is drawn: as its body says.
        let looks = document.bodyLooks
        // The solid of `feature` as it was built, tessellated if it had
        // not been.
        func built(_ id: UUID, _ feature: Feature) -> Entry? {
            guard var entry = entries[id], entry.error == nil else { return nil }
            if entry.mesh == nil, entry.undrawn == nil, let solid = entry.solid {
                do {
                    let drawn = try Kernel.mesh(
                        solid, linear: Self.deflection(entry.info),
                        color: (looks[feature.id]?.color ?? feature.color) ?? fileColor(of: feature, in: document)
                            ?? Self.defaultColor
                    )
                    entry.mesh = drawn.mesh
                    entry.topology = drawn.topology
                } catch {
                    entry.undrawn = error.localizedDescription
                }
                entries[id] = entry
            }
            return entry
        }
        for id in features {
            guard let feature = document.feature(id), var entry = entries[id], entry.error == nil else { continue }
            if feature.showsAgain {
                // Each solid it shows, where it shows it: drawn and counted
                // like any other, under a name of its own; a pattern's
                // copies as the build placed them, by what it found of the
                // model.
                let copies = feature.placesCopies ? instanced[feature.id] : nil
                for occurrence in copies ?? instances?.occurrences(of: feature).shown ?? [] {
                    guard let source = document.feature(occurrence.solid), let entry = built(occurrence.solid, source),
                          let mesh = entry.mesh, entry.solid != nil
                    else { continue }
                    let stood = occurrence.frame.isIdentity
                        ? nil : placed(occurrence.path, mesh, revision: entry.revision, by: occurrence.frame)
                    var drawn = DrawingSource(
                        feature: occurrence.id, label: feature.label, mesh: stood?.mesh ?? mesh,
                        topology: entry.topology ?? SolidTopology(), revision: stood?.revision ?? entry.revision
                    )
                    if stood != nil { drawn.placement = occurrence.frame }
                    drawn.material = materials[occurrence.solid] ?? source.material
                    drawn.volume = entry.info?.volume ?? 0
                    if let solid = entry.solid {
                        drawn.holes = document.holeSpecs(
                            of: occurrence.solid, found: (try? Kernel.holes(solid)) ?? [],
                            placement: stood != nil ? occurrence.frame : nil, threads: threadFaces, planes: sketchPlanes
                        )
                        drawn.threads = document.shaftThreads(
                            of: occurrence.solid, found: threadFaces, placement: stood != nil ? occurrence.frame : nil
                        )
                        // As it was built, then put where it is shown.
                        drawn.boltCircles = document.boltCircles(
                            of: occurrence.solid, planes: sketchPlanes, sketches: solvedSketches, frames: [:],
                            datums: foundDatums
                        ).map { stood != nil ? $0.placed(by: occurrence.frame) : $0 }
                    }
                    sources.append(drawn)
                }
                continue
            }
            if entry.mesh == nil, entry.undrawn == nil, let solid = entry.solid {
                do {
                    let drawn = try Kernel.mesh(
                        solid, linear: Self.deflection(entry.info),
                        color: (looks[feature.id]?.color ?? feature.color) ?? fileColor(of: feature, in: document)
                            ?? Self.defaultColor
                    )
                    entry.mesh = drawn.mesh
                    entry.topology = drawn.topology
                } catch {
                    entry.undrawn = error.localizedDescription
                }
                entries[id] = entry
            }
            guard let built = entry.mesh, entry.solid != nil else { continue }
            // Where its part puts it: a drawing is of the model as it stands.
            let frame = frames[id]
            let stood = frame.map { placed([id], built, revision: entry.revision, by: $0) }
            let mesh = stood?.mesh ?? built
            var source = DrawingSource(
                feature: id, label: feature.bodyName ?? feature.label, mesh: mesh,
                topology: entry.topology ?? SolidTopology(), revision: stood?.revision ?? entry.revision
            )
            source.placement = frame
            source.members = Set(document.body(containing: id)?.features ?? [])
            source.origin = document.drawnOrigin(of: id, planes: sketchPlanes, frames: frames)
            source.material = materials[id] ?? feature.material
            source.volume = entry.info?.volume ?? 0
            source.drivers = document.drawingDrivers(of: id, planes: sketchPlanes, sketches: solvedSketches, frames: frames)
            if let solid = entry.solid {
                source.holes = document.holeSpecs(
                    of: id, found: (try? Kernel.holes(solid)) ?? [], placement: frame, threads: threadFaces,
                    planes: sketchPlanes
                )
                source.threads = document.shaftThreads(of: id, found: threadFaces, placement: frame)
                source.boltCircles = document.boltCircles(
                    of: id, planes: sketchPlanes, sketches: solvedSketches, frames: frames, datums: foundDatums
                )
                // And what lays it flat, where it is sheet metal.
                source.sheetMetal = document.sheetMetalStock(of: id, solid: solid)
            }
            // Its decals, cut from the whole solid as the canvas cuts them
            // from what it draws. One that cannot be is left out here and
            // says why in the history.
            for (decalID, decal) in decals[id] ?? [] {
                let faces = Set(source.topology.resolve(decal.face).numbers)
                guard !faces.isEmpty, let face = try? DecalFrame(of: built, faces: faces),
                      var patch = try? DecalPatch(
                          decal, id: decalID, frame: frame.map { face.placed(by: $0) } ?? face, on: mesh, faces: faces,
                          lift: Float(Swift.max(0.002, (entry.info?.diagonal ?? 100) * 2e-4))
                      ), !patch.indices.isEmpty
                else { continue }
                var hasher = Hasher()
                hasher.combine(decal)
                patch.revision = hasher.finalize()
                source.decals.append(patch)
            }
            sources.append(source)
        }
        return sources
    }

    /// `progress` is told how far the slow part of the build has got, from
    /// zero to one, from whichever thread got it there.
    ///
    /// `studyProgress` is told how far the solving of a structural study
    /// has got, likewise: it comes after the build, and only when what
    /// the study is of has changed since it was last solved. That is with
    /// `solving` in the build; apart, nothing is solved here, and what is
    /// left to solve is in the evaluation (`Evaluation.studyWork`).
    ///
    /// `upTo` are features to show their solids as of: each is drawn as it
    /// left it, and nothing that was built from it since is drawn at all.
    /// The history is built whole regardless; this is only what is looked at.
    ///
    /// `arrivals` is told of each solid that looks to be drawn as it comes:
    /// its box as soon as it is built, and its mesh as soon as it is drawn,
    /// from whichever thread did it. It is for a first build, which has
    /// nothing to show until it is done: given it, a solid built from
    /// nothing is drawn as soon as it is built rather than once all of them
    /// are. Whether a solid is drawn in the end is known only then, so it is
    /// guessed: one that nothing is built from, and that is not hidden.
    ///
    /// `stop` is what whoever asked can stop the build by, from any thread.
    /// It is looked at before each feature is built and each solid drawn,
    /// and by the kernel as it builds a feature (`BuildStop`). A build that
    /// was stopped hands back an evaluation that says so and is otherwise
    /// to be thrown away (`Evaluation.isStopped`). What it had built by
    /// then is kept, as after any build, so the next build of the same
    /// features builds only what this one had not got to; a feature it was
    /// in the middle of is not kept, whatever the kernel made of it.
    public func evaluate(
        _ document: DocumentContents, fileName: String = "", section: SectionPlane? = nil,
        upTo: Set<UUID> = [], progress: (@Sendable (Double) -> Void)? = nil,
        studyProgress: (@Sendable (Double) -> Void)? = nil,
        solving: StudySolving = .inBuild,
        arrivals: (@Sendable (BuildArrival) -> Void)? = nil,
        stop: BuildStop? = nil
    ) -> Evaluation {
        let trace = Trace.begin("Build history")
        defer { trace.end() }
        /// Whether the build has been told to stop.
        func isStopped() -> Bool { stop?.isStopped == true }
        /// What a build that was stopped hands back.
        func stopped() -> Evaluation {
            var evaluation = Evaluation()
            evaluation.isStopped = true
            return evaluation
        }
        // What drawings are drawn from is of what was built.
        keptSources = [:]
        // The pieces of a STEP file read it once between them while they
        // are built; after, it is not held.
        defer { Kernel.forgetStepReads() }
        var evaluation = Evaluation()
        // An instance that changes values shows a copy built with them
        // (see `DocumentContents.variants`); the rest is as it ever was.
        let written = document.hasVariants ? document.variants() : nil
        let document = written?.contents ?? document
        // Features that each need another of them have no order to be
        // built in. One that fails says that, rather than what it found
        // missing: looked for when the first of them fails.
        var unbuildable: [UUID: String]?
        // An attached sketch is taken here with the plane its face gives it:
        // what is built from it and what is drawn of it are of that one.
        var features = document.features
        // What comes after a feature the view is rolled back to.
        var later = Set<UUID>()
        if !upTo.isEmpty {
            for feature in features where feature.inputs.contains(where: { upTo.contains($0) || later.contains($0) })
                || feature.repeatedBody.map({ upTo.contains($0) || later.contains($0) }) == true {
                later.insert(feature.id)
            }
        }
        // What is used up by features that are looked at.
        var spent = Set<UUID>()
        let byID = Dictionary(features.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        // The attached sketches, each with the plane its face gave it.
        var attached = [UUID: Feature]()
        // And the face each is on: the solid it is of, and its plane where
        // that solid was built. What a body begun on it stands on.
        var seats = [UUID: (on: UUID, origin: SIMD3<Double>, normal: SIMD3<Double>)]()
        let order = Dictionary(features.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        entries = entries.filter { byID[$0.key] != nil }
        // What is kept by the path it is shown through, while the path is
        // still there: a copy a pattern of bodies places is in it by name.
        let marks = Set(features.lazy.filter { !$0.isSuppressed }.flatMap(\.copyMarks))
        shown = shown.filter { $0.key.allSatisfy { byID[$0] != nil || marks.contains($0) } }
        shownIDs = shownIDs.filter { $0.key.allSatisfy { byID[$0] != nil || marks.contains($0) } }
        takenNow = []
        // Where the parts put what is in them. Nothing is built there:
        // each solid is built in its part's own coordinates and only drawn,
        // measured and handed on where the part stands, so a part that is
        // moved builds nothing again.
        let frames = document.frames
        self.frames = frames
        // And for what is in a body that stands somewhere, the frame of its
        // part alone, to measure it in the body's coordinates by.
        var bodyFrames = [UUID: Placement]()
        if document.features.contains(where: { $0.bodyPlacement.map { !$0.isIdentity } ?? false }) {
            let partOnly = document.frames(withBodies: false)
            for (id, base) in document.bodyMembership
            where document.feature(base)?.bodyPlacement.map({ !$0.isIdentity }) == true {
                bodyFrames[id] = partOnly[id] ?? .identity
            }
        }
        instanced = [:]
        // Every feature's part number, in their order, which is the order
        // they are given in below: known now, so that a solid can be
        // announced under it as soon as it is built.
        for feature in features where partIDs[feature.id] == nil {
            partIDs[feature.id] = nextPartID
            nextPartID += 1
        }
        // A hidden part hides what is in it.
        let veiled = document.hiddenByPart
        // How each solid is drawn, as the body it is in says, whichever of
        // the body's features is drawn.
        let looks = document.bodyLooks
        // What looks to be drawn, for `arrivals`: what nothing is built from.
        var builtFrom = Set<UUID>()
        if arrivals != nil {
            for feature in features where !feature.isSuppressed && !feature.isBinder {
                builtFrom.formUnion(feature.inputs)
            }
        }
        func announces(_ feature: Feature) -> Bool {
            arrivals != nil && !feature.isSuppressed && !feature.isHidden && !feature.isSketch && !feature.isBinder
                && !feature.showsAgain && !veiled.contains(feature.id) && !later.contains(feature.id)
                && !builtFrom.contains(feature.id)
        }
        let partIDs = self.partIDs

        // What is built from nothing depends on nothing else here — every
        // part of an import is one — so those that need building are built
        // at once, a core each, and the history below finds them made.
        var plans = [UUID: (key: String, work: () throws -> Built)]()
        var alone = [(feature: UUID, key: String, work: () throws -> Built, shown: Feature?)]()
        for feature in features where !feature.isSuppressed && feature.inputs.isEmpty && feature.faceSource == nil
            && feature.attachment == nil && !feature.isDatum && feature.repeatedBody == nil {
            guard let plan = try? Self.plan(feature, inputs: [], byID: byID) else { continue }
            let key = plan.key + "|"
            plans[feature.id] = (key, plan.work)
            if entries[feature.id]?.key != key {
                alone.append((feature.id, key, plan.work, announces(feature) ? feature : nil))
            }
        }
        // Building takes rather longer than drawing, which is the rest:
        // four fifths of the whole, shared among the features by their
        // number, those built here at once and those built in their turn.
        let buildShare = 0.8
        let aloneShare = alone.count > 1 ? buildShare * Double(alone.count) / Double(max(features.count, 1)) : 0
        if alone.count > 1 {
            let done = OSAllocatedUnfairLock(initialState: 0)
            let firstRevision = nextRevision
            nextRevision += UInt64(alone.count)
            let made = Self.together(alone.count) { index -> Entry? in
                if stop?.isStopped == true { return nil }
                var entry = Entry(key: alone[index].key, revision: firstRevision + UInt64(index))
                do {
                    let built = try Kernel.stopped(by: stop, alone[index].work)
                    entry.solid = built.solid
                    entry.tool = built.tool
                    entry.steps = built.steps
                    if let solid = entry.solid {
                        entry.info = try Kernel.info(solid)
                    }
                } catch {
                    entry.error = error.localizedDescription
                }
                // What the kernel made of it while it was being stopped is
                // not what it would have made, and is not kept.
                if stop?.isStopped == true { return nil }
                // Drawn at once, where it looks to be wanted and someone
                // is waiting to see it, rather than after everything is
                // built. It is drawn just as it would be below, which then
                // finds it drawn.
                if let arrivals, let feature = alone[index].shown, let solid = entry.solid, let info = entry.info {
                    var stored: SIMD3<Float>?
                    if case .step = feature.kind { stored = info.color }
                    let color = (looks[feature.id]?.color ?? feature.color) ?? stored ?? feature.material?.color
                        ?? Self.defaultColor
                    do {
                        let drawn = try Kernel.mesh(solid, linear: Self.deflection(info), color: color)
                        entry.mesh = drawn.mesh
                        entry.topology = drawn.topology
                        arrivals(Self.arrival(
                            of: feature, partID: partIDs[feature.id] ?? 0, color: color, info: info,
                            mesh: drawn.mesh, frame: frames[feature.id], revision: entry.revision
                        ))
                    } catch {
                        entry.undrawn = error.localizedDescription
                    }
                }
                let count = done.withLock { $0 += 1; return $0 }
                progress?(aloneShare * Double(count) / Double(alone.count))
                return entry
            }
            for (index, entry) in made.enumerated() {
                guard let entry else { continue }
                evaluation.rebuilt += 1
                entries[alone[index].feature] = entry
            }
            if isStopped() { return stopped() }
        }

        /// The feature whose solid stands for `id`: itself, or, for a
        /// suppressed one, whatever it would have changed.
        func resolved(_ id: UUID) -> UUID? {
            var current = id
            while let feature = byID[current], feature.isSuppressed {
                guard let target = feature.target else { return nil }
                current = target
            }
            return byID[current] == nil ? nil : current
        }

        /// The solid a face named after `source` is looked for on by a
        /// feature at `index`: what the features before it have made of the
        /// solid of the feature called that, followed through each later
        /// one built from it that built a solid.
        func tip(of source: String, before index: Int) -> UUID? {
            var tip = features[..<index].first { $0.name == source && !$0.isSketch && !$0.isDatum && !$0.isMate }?.id
            for later in features[..<index] where tip != nil && !later.isSuppressed
                && entries[later.id]?.solid != nil && entries[later.id]?.error == nil
                && later.inputs.contains(where: { resolved($0) == tip }) {
                tip = later.id
            }
            return tip
        }
        // `tip`, where something else goes by that name.
        let solidTip = tip(of:before:)
        // The history read for what the instances booleans use show, where
        // one does; and the body each feature is in, by its features.
        var shownAgain: (instances: Instances, bodies: [UUID: [UUID]])?
        /// The solids `tool`, which shows bodies again, hands the boolean
        /// at `index`: each body it shows as that has got to by then, where
        /// `tool` shows it, in the boolean's coordinates.
        func shownSolids(_ tool: Feature, at index: Int) -> (found: [Entry], problem: String?) {
            if let wrong = written?.problems[tool.id] { return ([], "\(tool.label): \(wrong)") }
            // A pattern's copies go by the axis the build has found for it.
            if shownAgain == nil || tool.placesCopies {
                var bodies = [UUID: [UUID]]()
                for body in document.bodies { for id in body.features { bodies[id] = body.features } }
                shownAgain = (Instances(document, built: features), bodies)
            }
            guard let shownAgain else { return ([], nil) }
            let (occurrences, wrong) = shownAgain.instances.occurrences(of: tool)
            if let wrong { return ([], "\(tool.label): \(wrong)") }
            guard !occurrences.isEmpty else { return ([], "\(tool.label) shows no solid to use.") }
            return takenSolids(occurrences, shownBy: tool, at: index, history: shownAgain, called: tool.name)
        }
        /// Each of `occurrences`, which `shower` shows, as its body has got
        /// to by the feature at `index`, where it is shown, in that
        /// feature's coordinates. The faces of a copy a pattern of bodies
        /// places carry the pattern's name for the copy as well, `Row.copy2`
        /// (`Instances.copyNames`), as a copy made in a body does.
        func takenSolids(
            _ occurrences: [Occurrence], shownBy shower: Feature, at index: Int,
            history: (instances: Instances, bodies: [UUID: [UUID]]), called: String?
        ) -> (found: [Entry], problem: String?) {
            let bodies = history.bodies
            let home = frames[features[index].id]?.inverse ?? .identity
            var found = [Entry]()
            for occurrence in occurrences {
                let label = byID[occurrence.solid]?.label ?? "a solid"
                guard let standing = (bodies[occurrence.solid] ?? [occurrence.solid])
                    .last(where: { (order[$0] ?? .max) < index }).flatMap(resolved)
                else { return ([], "\(shower.label) shows \(label), which is made after this.") }
                guard let entry = entries[standing], entry.error == nil else {
                    return ([], "\(shower.label) shows \(label), which did not build: fix that first.")
                }
                guard entry.solid != nil else { return ([], "\(shower.label) shows \(label), which is no solid.") }
                let taken = take(
                    standing, entry, by: home.then(occurrence.frame), called: called,
                    tags: history.instances.copyNames(of: occurrence)
                )
                if let error = taken.error { return ([], error) }
                found.append(taken)
            }
            return (found, nil)
        }
        /// The solid a mirror or a scaled pattern of bodies at `index` is
        /// built from, where what it repeats has no one solid of its own:
        /// an instance, a part, or a pattern that places copies. Each
        /// solid that shows, as it has got to by then and where it is
        /// shown, in the pattern's coordinates; and where there are
        /// several, all of them as one solid, which is kept until one of
        /// them changes. With it, the first of the solids it is made of.
        func repeatedSolid(_ pattern: Feature, of source: Feature, at index: Int) -> (entry: Entry?, of: UUID?, problem: String?) {
            // The copies of a pattern among them go by the axis the build
            // has found for it.
            var bodies = [UUID: [UUID]]()
            for body in document.bodies { for id in body.features { bodies[id] = body.features } }
            let history = (instances: Instances(document, built: features), bodies: bodies)
            shownAgain = history
            let (occurrences, wrong) = history.instances.originals(of: pattern)
            if let wrong { return (nil, nil, wrong) }
            let (found, problem) = takenSolids(occurrences, shownBy: source, at: index, history: history, called: nil)
            if let problem { return (nil, nil, problem) }
            guard found.count > 1 else { return (found.first, occurrences.first?.solid, nil) }
            let key = "\(pattern.id)|joined|" + found.map { String($0.revision) }.joined(separator: ",")
            takenNow.insert(key)
            if let kept = taken[key] { return (kept.entry, occurrences.first?.solid, nil) }
            var joined = Entry(key: key, revision: nextRevision)
            nextRevision += 1
            do {
                let solid = try Tool(parts: found.compactMap(\.solid)).whole()
                joined.solid = solid
                joined.info = try Kernel.info(solid)
            } catch {
                joined.error = error.localizedDescription
            }
            taken[key] = Taken(from: 0, entry: joined)
            if let error = joined.error { return (nil, nil, "\(source.label): \(Self.sentence(error))") }
            return (joined, occurrences.first?.solid, nil)
        }
        // Where each datum was found, in its own part's coordinates.
        var datums = [UUID: DatumGeometry]()

        var consumed = Set<UUID>()
        // A solid is made of what the feature it was built onto was, unless
        // the feature says otherwise.
        var materials = [UUID: PartMaterial]()
        // And radiates as it did.
        var emissivities = [UUID: Double]()
        // And loses heat to the air as it did.
        var films = [UUID: Double]()
        // And finished as it was, with what this feature says laid over it.
        var finishes = [UUID: [Feature.Surface]]()
        // The first feature built in its turn rather than taken as it was:
        // how far the build has got is counted from there.
        var firstRebuilt: Int?
        for (index, stored) in features.enumerated() {
            if isStopped() { return stopped() }
            var feature = stored
            // A lens is of N-BK7 until it says otherwise.
            materials[feature.id] = feature.material
                ?? feature.target.flatMap(resolved).flatMap { materials[$0] }
                ?? (feature.isLens ? .glass : nil)
            emissivities[feature.id] = feature.emissivity
                ?? feature.target.flatMap(resolved).flatMap { emissivities[$0] }
            films[feature.id] = feature.film ?? feature.target.flatMap(resolved).flatMap { films[$0] }
            var rules = feature.target.flatMap(resolved).flatMap { finishes[$0] } ?? []
            if case let .surface(surface) = feature.kind, !feature.isSuppressed { rules.append(surface) }
            finishes[feature.id] = rules
            let partID = partIDs[feature.id] ?? 0
            evaluation.featureIDs[partID] = feature.id
            var state = Evaluation.State(partID: partID)
            defer {
                state.material = materials[feature.id]
                evaluation.states[feature.id] = state
            }
            if feature.isSuppressed {
                entries[feature.id] = nil
                continue
            }

            // What it is built from, each of which has to come earlier and
            // have built.
            var inputs = [(id: UUID, entry: Entry)]()
            // Those of them that show solids again, which are handed over
            // where this sees them.
            var showing = Set<UUID>()
            var problem: String?
            // A stored shape that stands in for a feature is the shape,
            // whatever became of the solid it is in place of.
            var needed = feature.inputs
            if case .step = feature.kind {
                needed = needed.filter { input in
                    guard let id = resolved(input), let position = order[id], position < index else { return false }
                    return entries[id]?.error == nil
                }
            }
            for input in needed {
                guard let id = resolved(input), let source = byID[id] else {
                    problem = "It is built from a feature that is missing or suppressed."
                    break
                }
                guard let position = order[id], position < index else {
                    problem = "\(source.label) comes after it in the history."
                    break
                }
                guard let entry = entries[id], entry.error == nil else {
                    problem = "It is built on \(source.label), which did not build: fix that first."
                    break
                }
                if let refusal = source.whyNotBase, feature.target.flatMap(resolved) == id {
                    problem = refusal
                    break
                }
                if source.showsAgain, case .boolean = feature.kind {
                    let (found, wrong) = shownSolids(features[position], at: index)
                    if let wrong {
                        problem = wrong
                        break
                    }
                    showing.insert(id)
                    inputs += found.map { (id, $0) }
                    continue
                }
                inputs.append((id, entry))
            }
            // What it builds on is used up by it. A solid it only measures
            // to is handed to it after those, and stays in the model, and
            // so does what a binder refers to.
            // A sketch only some of whose regions it uses is left for the
            // others, drawn and free to be swept again; nor is a datum it
            // uses consumed: that is drawn however many use it.
            let partly = feature.profile.flatMap { $0.regions.isEmpty ? nil : $0.sketch }
            let datumInputs = Set(feature.datumInputs)
            // A binder, and the slab some faces sweep, leave what they are
            // made from as it is.
            let keepsInputs: Bool = if case .thicken = feature.kind { true } else { feature.isBinder }
            let consumedInputs = keepsInputs
                ? [] : inputs.map(\.id).filter { $0 != partly && !datumInputs.contains($0) }
            if problem == nil, let name = feature.faceSource {
                // The face is wherever its solid has got to by now: on what
                // the features since have made of the one it is named after.
                var tip = features[..<index].first { $0.name == name }?.id
                for later in features[..<index] where tip != nil && later.target == tip { tip = later.id }
                // A face an instance left is on what used the instance.
                if let shown = tip, byID[shown]?.showsAgain == true { tip = solidTip(name, index) }
                if let id = tip.flatMap(resolved), let entry = entries[id], entry.error == nil, entry.solid != nil || byID[id]?.showsAgain != true {
                    inputs.append((id, entry))
                } else {
                    problem = "There is no solid built by a feature named \(Feature.shortName(name)) before it."
                }
            }
            // A pattern of bodies is handed the body as it has ended up,
            // first, where what a pattern builds onto goes; it stays in the
            // model, as it was (PatternBodies.swift).
            if problem == nil, let body = feature.repeatedBody, let source = byID[body], !source.isSuppressed,
               source.showsAgain || source.isPart || source.whyNotRepeated != nil {
                // What has no one solid of its own to hand over: an
                // instance, a part, or a pattern that places copies. A
                // pattern that places copies of it builds nothing, and the
                // history read for what it shows says what is wrong with
                // it (`Instances`); a mirror or a scaled pattern is built
                // from the solids that shows, each where it is shown.
                if let refusal = source.whyNotRepeated {
                    problem = refusal
                } else if !feature.placesCopies {
                    let found = repeatedSolid(feature, of: source, at: index)
                    if let entry = found.entry {
                        inputs.insert((body, entry), at: 0)
                        showing.insert(body)
                        let made = found.of
                        materials[feature.id] = feature.material ?? made.flatMap { materials[$0] }
                        emissivities[feature.id] = feature.emissivity ?? made.flatMap { emissivities[$0] }
                        films[feature.id] = feature.film ?? made.flatMap { films[$0] }
                        finishes[feature.id] = made.flatMap { finishes[$0] } ?? []
                    } else {
                        problem = found.problem ?? "\(source.label) shows no solid to repeat."
                    }
                }
            } else if problem == nil, let body = feature.repeatedBody {
                if let id = features.standing(of: body, before: index).flatMap(resolved), let entry = entries[id],
                   entry.error == nil {
                    inputs.insert((id, entry), at: 0)
                    materials[feature.id] = feature.material ?? materials[id]
                    emissivities[feature.id] = feature.emissivity ?? emissivities[id]
                    films[feature.id] = feature.film ?? films[id]
                    finishes[feature.id] = finishes[id] ?? []
                } else if let source = byID[body] {
                    problem = source.isSuppressed
                        ? "It repeats \(source.label), which is suppressed."
                        : "It repeats \(source.label), which did not build: fix that first."
                } else {
                    problem = "The body it repeats is missing."
                }
            }

            // A datum is found from its references, each where the model has
            // it by now; what uses a datum takes from it where it was found,
            // brought into its own part's coordinates.
            if problem == nil, case var .datum(datum) = feature.kind {
                do {
                    let (primitives, scale) = try datumPrimitives(
                        datum, of: feature, at: index, tip: tip(of:before:), datums: datums, frames: frames, state: &state
                    )
                    state.datumMethods = Feature.Datum.methods(datum.kind, for: primitives)
                    let found = try datum.geometry(from: primitives, scale: scale)
                    datum.found = found
                    feature.kind = .datum(datum)
                    features[index] = feature
                    datums[feature.id] = found
                    state.datum = found
                } catch {
                    problem = Self.sentence(error.localizedDescription)
                }
            } else if problem == nil, !datumInputs.isEmpty {
                var seen = [UUID: DatumGeometry]()
                for id in datumInputs {
                    guard let found = datums[resolved(id) ?? id] else { continue }
                    let across = (frames[feature.id]?.inverse ?? .identity).then(frames[id] ?? .identity)
                    seen[id] = across.isIdentity ? found : found.placed(by: across)
                }
                do {
                    feature = try feature.takingDatums(seen) { byID[$0]?.label ?? "A datum" }
                    features[index] = feature
                    if case let .sketch(sketch) = feature.kind {
                        attached[feature.id] = feature
                        state.plane = sketch.plane
                    }
                } catch {
                    problem = Self.sentence(error.localizedDescription)
                }
            }

            // A polar pattern turned about something of the model turns
            // about it wherever that is by now: a face or an edge on what
            // the features before it have made of the solid it is named
            // after, a piece of a sketch where the sketch now lies.
            if problem == nil, case var .polarPattern(pattern) = feature.kind {
                if let reference = pattern.axisReference {
                    let title = reference.title { byID[$0]?.label ?? "A sketch" }
                    do {
                        let found: AxisLine
                        let from: UUID
                        if case let .sketch(id, piece) = reference {
                            guard features[..<index].contains(where: { $0.id == id }),
                                  case let .sketch(drawn)? = (attached[id] ?? byID[id])?.kind else {
                                state.references[title] = .lost
                                throw KernelError("The sketch \(title) is a piece of is not before it.")
                            }
                            do {
                                found = try Feature.PolarPattern.AxisReference.line(ofPiece: piece, in: drawn, called: title)
                            } catch {
                                state.references[title] = .lost
                                throw error
                            }
                            state.references[title] = .found
                            from = id
                        } else if let id = resolved(pattern.target), let solid = entries[id]?.solid,
                                  let made = try? reference.line(on: solid, called: title) {
                            // On the solid it adds to, where that has what it
                            // names, as it is just before the pattern: not as
                            // it is after a move of the whole that the pattern
                            // is made under.
                            state.references[title] = made.status
                            found = made.line
                            from = id
                        } else {
                            let source = reference.source ?? ""
                            guard let id = tip(of: source, before: index).flatMap(resolved), let entry = entries[id],
                                  entry.error == nil, let solid = entry.solid else {
                                state.references[title] = .lost
                                throw KernelError("There is no solid built by a feature named \(source) before it.")
                            }
                            do {
                                let made = try reference.line(on: solid, called: title)
                                state.references[title] = made.status
                                found = made.line
                            } catch {
                                state.references[title] = .lost
                                throw error
                            }
                            from = id
                        }
                        // Found where its solid or sketch was built, and
                        // wanted where the pattern is, which may be another part.
                        let across = (frames[feature.id]?.inverse ?? .identity).then(frames[from] ?? .identity)
                        pattern.take(found.placed(by: across))
                        feature.kind = .polarPattern(pattern)
                        features[index] = feature
                    } catch {
                        problem = Self.sentence(error.localizedDescription)
                    }
                }
                state.patternAxis = pattern.line
            }

            // A sketch on a face lies wherever the face is by now: on what
            // the features before the sketch have made of the solid the face
            // is named after. The solid is looked at and left as it is.
            if problem == nil, case var .sketch(sketch) = feature.kind, let attachment = sketch.attachment {
                if let id = tip(of: attachment.source, before: index).flatMap(resolved), let entry = entries[id], entry.error == nil, let solid = entry.solid {
                    do {
                        let topology = try Kernel.topology(solid)
                        let faces = topology.resolve(attachment.face).numbers.compactMap(topology.kernelID(ofFace:))
                        guard !faces.isEmpty else {
                            state.references[attachment.face.title] = .lost
                            throw KernelError("the solid has no face named \(attachment.face.title)")
                        }
                        let found = try Kernel.facePlane(solid, faces: faces, called: attachment.face.title)
                        state.references[attachment.face.title] = .found
                        seats[feature.id] = (id, found.origin, found.normal)
                        // Given where the solid was built, and wanted where
                        // the sketch is, which may be another part.
                        let across = (frames[feature.id]?.inverse ?? .identity).then(frames[id] ?? .identity)
                        sketch.plane = Placement.sketchPlane(
                            through: across.place(found.origin), normal: across.rotation.act(found.normal)
                        ).then(attachment.within)
                        feature.kind = .sketch(sketch)
                        features[index] = feature
                        attached[feature.id] = feature
                        state.plane = sketch.plane
                    } catch {
                        problem = Self.sentence(error.localizedDescription)
                    }
                } else {
                    problem = "There is no solid built by a feature named \(attachment.source) before it."
                }
            }

            // What a sketch projects of the model lies wherever that is by
            // now: each edge or corner is looked for on what the features
            // before the sketch have made of the solid it is named after,
            // laid flat onto the sketch's plane, and the sketch solved again
            // round it. One that is not found stays where it was last, and
            // the sketch says so, but is built.
            if problem == nil, case var .sketch(sketch) = feature.kind, sketch.projects {
                var found = [Int: SketchGeometry]()
                var missing = [String]()
                var solids = [UUID: (solid: KernelSolid, topology: SolidTopology)?]()
                for (position, piece) in sketch.geometry.enumerated() {
                    guard let projection = piece.projection else { continue }
                    let title = projection.title
                    let (made, status) = placing(
                        projection, into: feature.id, on: sketch.plane, at: index, of: features,
                        resolved: resolved, solids: &solids
                    )
                    state.references[title] = status
                    if let made { found[position] = made } else { missing.append(title) }
                }
                let (changed, holds) = sketch.reproject(found)
                var notes = [String]()
                if !missing.isEmpty {
                    notes.append(
                        "\(missing.count == 1 ? "What it projects of" : "\(missing.count) of what it projects:") "
                            + missing.joined(separator: ", ") + " \(missing.count == 1 ? "is" : "are") not found, "
                            + "so \(missing.count == 1 ? "it stays" : "they stay") where \(missing.count == 1 ? "it was" : "they were")."
                    )
                }
                for position in changed {
                    let title = sketch.geometry[position].projection?.title ?? sketch.geometry[position].name
                    notes.append("\(title) no longer projects as a \(sketch.geometry[position].kind.rawValue), so it stays where it was.")
                }
                if !holds { notes.append("Its constraints no longer hold where the model now puts what it projects.") }
                if !notes.isEmpty { state.warning = ([state.warning].compactMap { $0 } + notes).joined(separator: " ") }
                feature.kind = .sketch(sketch)
                features[index] = feature
                attached[feature.id] = feature
                state.sketch = sketch
            }

            // A solid or a sketch from another part is given in that part's
            // coordinates, and this feature works in its own: what it is
            // built from is brought across first, so that it is built from
            // what is seen. Such a feature is built again when either part
            // moves; one whose inputs are all in its own part is not.
            var reframed = [UUID: Placement]()
            if problem == nil, !frames.isEmpty {
                let home = frames[feature.id]
                for place in inputs.indices where !showing.contains(inputs[place].id) {
                    let from = frames[inputs[place].id]
                    guard from != home else { continue }
                    let across = (home?.inverse ?? .identity).then(from ?? .identity)
                    guard !across.isIdentity else { continue }
                    if Feature.Binder.sketch(inputs[place].id, lookup: { attached[$0] ?? byID[$0] }) != nil {
                        reframed[inputs[place].id] = across
                    } else {
                        let moved = take(inputs[place].id, inputs[place].entry, by: across)
                        if let error = moved.error {
                            problem = error
                            break
                        }
                        inputs[place].entry = moved
                    }
                }
                // A fastener in a Hole's holes finds them on that hole's
                // sketch, which is no input of its: where the sketch is in
                // a body that stands somewhere of its own, or in another
                // part, the holes are where the fastener sees them.
                if problem == nil, case let .fastener(fastener) = feature.kind, let name = fastener.holes?.hole,
                   let drilled = byID.values.first(where: { if case .hole = $0.kind { $0.name == name } else { false } }),
                   case let .hole(hole) = drilled.kind {
                    let across = (home?.inverse ?? .identity).then(frames[hole.sketch] ?? .identity)
                    if !across.isIdentity { reframed[hole.sketch] = across }
                }
            }

            // A binder of a sketch is the sketch where the binder puts it,
            // which is what a feature that sweeps the binder is handed: the
            // sketch brought across from its part first, if it is in
            // another, and then moved.
            if problem == nil, case let .binder(binder) = feature.kind, let source = inputs.first?.id,
               var sketch = Feature.Binder.sketch(source, lookup: { attached[$0] ?? byID[$0] }) {
                sketch.plane = binder.placement.then((reframed[source] ?? .identity).then(sketch.plane))
                sketch.attachment = nil
                var standing = feature
                standing.kind = .sketch(sketch)
                attached[feature.id] = standing
                state.plane = sketch.plane
            }

            // How what it refers to stands on the solid it is looked for on:
            // the one built on, or for an extrusion up to a face the one
            // the face is on, which is handed to it last.
            if problem == nil, feature.attachment == nil, !feature.isDecal,
               !(feature.faceReferenceList.isEmpty && feature.edgeReferenceList.isEmpty),
               let solid = (feature.isMeasuredToFace ? inputs.last : inputs.first)?.entry.solid,
               let topology = try? Kernel.topology(solid) {
                state.references = feature.referenceStatuses(on: topology)
                state.warning = feature.widened(state.references)
            }

            // An extrusion that starts at a face starts wherever the face
            // is by now, as a sketch on a face lies: on what the features
            // before it have made of the solid the face is named after.
            // The solid is looked at and left as it is.
            if problem == nil, case var .extrude(extrude) = feature.kind, let face = extrude.startFace {
                if let id = tip(of: face.source, before: index).flatMap(resolved), let entry = entries[id], entry.error == nil, let solid = entry.solid {
                    do {
                        let topology = try Kernel.topology(solid)
                        let faces = topology.resolve(face).numbers.compactMap(topology.kernelID(ofFace:))
                        guard !faces.isEmpty else {
                            state.references[face.title] = .lost
                            throw KernelError("the solid has no face named \(face.title) for it to start at")
                        }
                        let found = try Kernel.facePlane(solid, faces: faces, called: face.title)
                        state.references[face.title] = .found
                        // Given where the solid was built, and wanted where
                        // the extrusion is, which may be another part.
                        let across = (frames[feature.id]?.inverse ?? .identity).then(frames[id] ?? .identity)
                        extrude.startPlane = Feature.Extrude.StartPlane(
                            origin: across.place(found.origin), normal: across.rotation.act(found.normal)
                        )
                        feature.kind = .extrude(extrude)
                        features[index] = feature
                    } catch {
                        problem = Self.sentence(error.localizedDescription)
                    }
                } else {
                    problem = "There is no solid built by a feature named \(face.source) before it."
                }
            }
            // The face its second side goes up to is found the same way.
            if problem == nil, case var .extrude(extrude) = feature.kind, !extrude.isSymmetric,
               case let .toFace(face)? = extrude.extentBehind {
                if let id = tip(of: face.source, before: index).flatMap(resolved), let entry = entries[id], entry.error == nil, let solid = entry.solid {
                    do {
                        let topology = try Kernel.topology(solid)
                        let faces = topology.resolve(face).numbers.compactMap(topology.kernelID(ofFace:))
                        guard !faces.isEmpty else {
                            state.references[face.title] = .lost
                            throw KernelError("the solid has no face named \(face.title) for its second side to go up to")
                        }
                        let found = try Kernel.facePlane(solid, faces: faces, called: face.title)
                        state.references[face.title] = .found
                        let across = (frames[feature.id]?.inverse ?? .identity).then(frames[id] ?? .identity)
                        extrude.behindPlane = Feature.Extrude.StartPlane(
                            origin: across.place(found.origin), normal: across.rotation.act(found.normal)
                        )
                        feature.kind = .extrude(extrude)
                        features[index] = feature
                    } catch {
                        problem = Self.sentence(error.localizedDescription)
                    }
                } else {
                    problem = "There is no solid built by a feature named \(face.source) before it."
                }
            }
            // A thread's face, looked for on the solid it is on: which way it
            // runs, how wide, and whether it is a shaft's or a bore's.
            if problem == nil, case var .thread(thread) = feature.kind {
                threadFaces[feature.id] = nil
                if let solid = inputs.first?.entry.solid {
                    do {
                        let found = try Kernel.threadFace(solid, face: thread.face, reversed: thread.isReversed)
                        thread.found = found
                        feature.kind = .thread(thread)
                        features[index] = feature
                        state.threadFace = found
                        threadFaces[feature.id] = found
                        if let note = thread.note(on: found) {
                            state.warning = ([state.warning].compactMap { $0 } + [note]).joined(separator: " ")
                        }
                    } catch {
                        problem = Self.sentence(error.localizedDescription)
                    }
                }
            }
            // Where it starts is kept for a drawing, as a sketch's plane is.
            if problem == nil, case let .extrude(extrude) = feature.kind, let start = extrude.startPlane,
               simd_length(start.normal) > 1e-12 {
                state.plane = Placement.sketchPlane(through: start.origin, normal: start.normal)
            }

            let key: String
            let work: () throws -> Built
            if let problem {
                key = "problem:" + problem
                work = { throw KernelError(problem) }
            } else {
                do {
                    let plan = try plans[feature.id].map { (key: String($0.key.dropLast()), work: $0.work) }
                        ?? Self.plan(
                            feature, inputs: inputs.map { ($0.id, $0.entry) }, byID: byID, reframed: reframed,
                            attached: attached
                        )
                    key = plan.key + "|" + inputs.map { String($0.entry.revision) }.joined(separator: ",")
                    work = plan.work
                } catch {
                    let message = error.localizedDescription
                    key = "problem:" + message
                    work = { throw KernelError(message) }
                }
            }

            var entry: Entry
            if let kept = entries[feature.id], kept.key == key {
                entry = kept
            } else {
                entry = Entry(key: key, revision: nextRevision)
                nextRevision += 1
                evaluation.rebuilt += 1
                let first = firstRebuilt ?? index
                firstRebuilt = first
                progress?(aloneShare + (buildShare - aloneShare) * Double(index - first) / Double(features.count - first))
                do {
                    let built = try Kernel.stopped(by: stop, work)
                    entry.solid = built.solid
                    entry.tool = built.tool
                    entry.steps = built.steps
                    if let solid = entry.solid {
                        entry.info = try Kernel.info(solid)
                    }
                } catch {
                    entry.error = Self.reason(error, feature)
                }
                // Stopped in the middle of it: what the kernel made of it,
                // a failure or a solid, is not what it would have made.
                // What was kept of the feature before stays, for a build
                // of it as it was then.
                if isStopped() { return stopped() }
                entries[feature.id] = entry
                if let arrivals, announces(feature), let info = entry.info {
                    arrivals(Self.arrival(
                        of: feature, partID: partID,
                        color: (looks[feature.id]?.color ?? feature.color) ?? fileColor(of: feature, in: document)
                            ?? materials[feature.id]?.color
                            ?? Self.defaultColor,
                        info: info, mesh: nil, frame: frames[feature.id], revision: entry.revision
                    ))
                }
            }
            state.error = entry.error.map { problem in
                if unbuildable == nil { unbuildable = document.unbuildable }
                return unbuildable?[feature.id] ?? BuildProblem.explained(problem, for: feature)
            }
            // Measured where it stands. The box is the one about the box it
            // was built in, until it is drawn and its own is known.
            state.info = frames[feature.id].flatMap { entry.info?.placed(by: $0) } ?? entry.info
            if let body = bodyFrames[feature.id] {
                state.bodyInfo = body.isIdentity ? entry.info : entry.info?.placed(by: body)
            }
            // A feature that failed leaves what it was built from in the
            // model, so a broken edit shows the part as it was before it.
            if entry.error == nil {
                consumed.formUnion(consumedInputs)
                if !later.contains(feature.id) { spent.formUnion(consumedInputs) }
            }
        }

        if isStopped() { return stopped() }
        // What takes long to measure of a solid is measured here of those
        // this build leaves to be looked at, at once: the window reads
        // their volumes as soon as it has them, and would otherwise wait
        // for each on the main thread. A solid the next feature was built
        // on is measured if something ever asks (`SolidInfo`).
        let unmeasured = features.compactMap { feature -> KernelSolid? in
            guard !feature.isSuppressed, !spent.contains(feature.id), let entry = entries[feature.id],
                  entry.error == nil, let solid = entry.solid, !Kernel.isMeasured(solid) else { return nil }
            return solid
        }
        if unmeasured.count > 1 {
            _ = Self.together(unmeasured.count) { Kernel.mass(unmeasured[$0]) }
        } else if let solid = unmeasured.first {
            _ = Kernel.mass(solid)
        }

        // Drawing a solid is as slow as building it and as separate, so
        // what has not been drawn is drawn at once as well.
        let undrawn = features.compactMap { feature -> (feature: UUID, solid: KernelSolid, linear: Double, color: SIMD3<Float>)? in
            guard !feature.isSuppressed, !spent.contains(feature.id), !later.contains(feature.id),
                  !feature.isHidden, !feature.isSketch, !feature.isBinder, !veiled.contains(feature.id),
                  let entry = entries[feature.id], entry.error == nil, entry.mesh == nil, entry.undrawn == nil,
                  let solid = entry.solid
            else { return nil }
            let color = (looks[feature.id]?.color ?? feature.color) ?? fileColor(of: feature, in: document)
                ?? materials[feature.id]?.color ?? Self.defaultColor
            return (feature.id, solid, Self.deflection(entry.info), color)
        }
        // Of those, what is told of as it is drawn.
        var announced = [UUID: (feature: Feature, info: SolidInfo, revision: UInt64)]()
        if arrivals != nil {
            for item in undrawn {
                guard let feature = byID[item.feature], announces(feature), let entry = entries[item.feature],
                      let info = entry.info
                else { continue }
                announced[item.feature] = (feature, info, entry.revision)
            }
        }
        // One alone is drawn below as it is put in the model, unless it is
        // to be told of as it is drawn.
        if isStopped() { return stopped() }
        // What the building came to, of the whole: none of it where
        // nothing was built, and the drawing is all there is to wait for.
        let drawBase = firstRebuilt != nil || alone.count > 1 ? buildShare : 0
        if undrawn.count > 1 || !announced.isEmpty {
            let done = OSAllocatedUnfairLock(initialState: 0)
            let drawn = Self.together(undrawn.count) { index -> Result<(mesh: DimensionalMesh, topology: SolidTopology), Error>? in
                // The kernel draws a solid whole or not at all: one not
                // begun when the build is stopped is left for the next.
                if stop?.isStopped == true { return nil }
                let result = Result {
                    try Kernel.mesh(undrawn[index].solid, linear: undrawn[index].linear, color: undrawn[index].color)
                }
                if let arrivals, case let .success(drawn) = result, let told = announced[undrawn[index].feature] {
                    arrivals(Self.arrival(
                        of: told.feature, partID: partIDs[told.feature.id] ?? 0, color: undrawn[index].color,
                        info: told.info, mesh: drawn.mesh, frame: frames[told.feature.id], revision: told.revision
                    ))
                }
                let count = done.withLock { $0 += 1; return $0 }
                progress?(drawBase + (1 - drawBase) * Double(count) / Double(undrawn.count))
                return result
            }
            for (index, result) in drawn.enumerated() {
                switch result {
                case let .success(drawn)?:
                    entries[undrawn[index].feature]?.mesh = drawn.mesh
                    entries[undrawn[index].feature]?.topology = drawn.topology
                case let .failure(error)?:
                    entries[undrawn[index].feature]?.undrawn = error.localizedDescription
                case nil:
                    break
                }
            }
            if isStopped() { return stopped() }
        }

        // What is left over is the model.
        var parts = [DimensionalPart]()
        var bounds = DimensionalBounds()
        var warnings = [String]()
        // Each solid drawn, by its part number: the feature it is the
        // solid of, where it was put, and its revision before any section
        // cut it.
        var standing = [Int: (feature: UUID, frame: Placement?, uncut: UInt64)]()
        // Where the meshes are drawn moved by a placement rather than
        // moved: the parts drawn so, by what to make the mesh moved from
        // where something needs it moved after all.
        let bakesPlacements = Self.movesMeshes(features, section: section)
        var unplaced = [Int: (path: [UUID], mesh: DimensionalMesh, revision: UInt64, frame: Placement)]()

        /// Adds the solid of `feature` to the model as the part numbered
        /// `partID`, standing where `frame` puts it and cut where the
        /// section cuts it there. `path` is what it is kept under: the
        /// feature alone, for a solid drawn where its own part has it.
        /// `owner` is the feature the part is known by.
        func draw(
            _ feature: Feature, _ entry: Entry, mesh: DimensionalMesh, path: [UUID], frame: Placement?,
            partID: Int, owner: Feature
        ) {
            let material = materials[feature.id]
            let opacity = (looks[feature.id]?.opacity ?? feature.opacity).map(Float.init)
            let color = (looks[feature.id]?.color ?? feature.color) ?? (feature.isDatum ? Self.datumColor : nil)
                ?? fileColor(of: feature, in: document) ?? material?.color ?? Self.defaultColor
            var whole = mesh
            var revision = entry.revision
            var low = entry.info?.min ?? .zero, high = entry.info?.max ?? .zero
            // Drawn where it was built and stood where its part is, unless
            // what is done with the mesh is done where it stands: a section
            // cuts it, a study colors it.
            var placement: simd_float4x4?
            if let frame, !bakesPlacements {
                placement = frame.matrix
                unplaced[partID] = (path, mesh, entry.revision, frame)
                // Turned by quarter turns, the box its solid was measured
                // with goes with it, exactly; otherwise its mesh says.
                if frame.isSquare, let info = entry.info {
                    let box = info.placed(by: frame)
                    (low, high) = (box.min, box.max)
                } else {
                    let stood = placedBox(path, mesh, revision: entry.revision, by: frame)
                    (low, high) = (SIMD3<Double>(stood.low), SIMD3<Double>(stood.high))
                }
                if !whole.vertices.isEmpty {
                    bounds.expand(to: SIMD3<Float>(low))
                    bounds.expand(to: SIMD3<Float>(high))
                }
            } else if let frame {
                let stood = placed(path, mesh, revision: entry.revision, by: frame)
                whole = stood.mesh ?? mesh
                revision = stood.revision
                (low, high) = (SIMD3<Double>(stood.low), SIMD3<Double>(stood.high))
                // The camera frames the whole model, cut or not, so that
                // moving the plane does not move the view.
                if !whole.vertices.isEmpty {
                    bounds.expand(to: stood.low)
                    bounds.expand(to: stood.high)
                }
            } else {
                for vertex in mesh.vertices { bounds.expand(to: vertex.position) }
            }
            standing[partID] = (feature.id, frame, revision)

            var drawn = whole
            if let section, entry.solid != nil, entry.info != nil {
                let key = "\(section.origin)|\(section.normal)|\(revision)|\(color)"
                var kept = shown[path] ?? Shown()
                if kept.cut?.key != key {
                    kept.cut = Cut(
                        key: key, revision: nextRevision,
                        outcome: Self.cut(whole, low: low, high: high, by: section, color: color)
                    )
                    nextRevision += 1
                }
                switch kept.cut?.outcome {
                case .whole, nil:
                    shown[path] = kept
                case .nothing:
                    shown[path] = kept
                    return
                case let .cut(cutMesh, cap):
                    drawn = cutMesh
                    revision = kept.cut?.revision ?? revision
                    if let cap {
                        let capID = kept.capID ?? {
                            defer { nextPartID += 1 }
                            return nextPartID
                        }()
                        kept.capID = capID
                        capSolids[capID] = partID
                        evaluation.featureIDs[capID] = owner.id
                        var part = DimensionalPart(
                            id: capID,
                            object: DimensionalObject(
                                name: owner.name, label: owner.label, color: SectionPlane.capColor(for: color),
                                // Seen through as far as what it cuts is.
                                material: material, opacity: opacity
                            ),
                            mesh: cap,
                            revision: revision
                        )
                        part.isSectionCap = true
                        parts.append(part)
                    }
                    shown[path] = kept
                }
            }
            var part = DimensionalPart(
                id: partID,
                object: DimensionalObject(
                    name: owner.name, label: owner.label, color: color, material: material,
                    opacity: opacity
                ),
                mesh: drawn,
                revision: revision
            )
            part.place(by: placement)
            part.solidRevision = entry.revision
            part.standing = frame?.matrix
            // A datum is drawn as a sketch is: light, and in front.
            part.isSketch = feature.isSketch || feature.isDatum
            if let rules = finishes[feature.id], !rules.isEmpty, let topology = entry.topology {
                // Each face takes the last finish that names it, or that
                // names none and so means them all.
                for rule in rules {
                    let faces = rule.faces.isEmpty
                        ? Array(topology.faces.indices.map { $0 + 1 })
                        : rule.faces.flatMap { topology.resolve($0).numbers }
                    for number in faces { part.finishes[number] = rule.finish }
                }
            }
            parts.append(part)
        }

        /// Moves the mesh of `parts[index]` where its placement puts it,
        /// for what is done with the mesh where it stands.
        func meshPlaced(_ index: Int) {
            guard let moved = unplaced.removeValue(forKey: parts[index].id) else { return }
            let stood = placed(moved.path, moved.mesh, revision: moved.revision, by: moved.frame)
            parts[index].mesh = stood.mesh ?? moved.mesh
            parts[index].revision = stood.revision
            standing[parts[index].id]?.uncut = stood.revision
        }

        /// What `feature` built, drawn if it had not been yet.
        func meshed(_ feature: Feature) -> Entry? {
            guard var entry = entries[feature.id], entry.error == nil else { return nil }
            if entry.mesh == nil, entry.undrawn == nil {
                let color = (looks[feature.id]?.color ?? feature.color) ?? fileColor(of: feature, in: document)
                    ?? materials[feature.id]?.color ?? Self.defaultColor
                if case let .sketch(sketch) = feature.kind {
                    entry.mesh = Self.wire(sketch)
                } else if case let .datum(datum) = feature.kind {
                    if let found = datum.found { entry.mesh = Self.wire(found) }
                } else if let solid = entry.solid {
                    do {
                        let drawn = try Kernel.mesh(solid, linear: Self.deflection(entry.info), color: color)
                        entry.mesh = drawn.mesh
                        entry.topology = drawn.topology
                    } catch {
                        entry.undrawn = error.localizedDescription
                    }
                }
                entries[feature.id] = entry
            }
            return entry
        }

        // What the instances show: read from the history once.
        let instances = features.contains(where: \.showsAgain) ? Instances(document, built: features) : nil

        for feature in features {
            // Each is drawn, and cut where a section cuts it, in its turn.
            if isStopped() { return stopped() }
            guard var state = evaluation.states[feature.id] else { continue }
            state.isConsumed = consumed.contains(feature.id)
            defer { evaluation.states[feature.id] = state }
            // A binder is what something else made, and is drawn there. A
            // sketch kept shown is drawn though something is built from it.
            guard !feature.isSuppressed, !later.contains(feature.id),
                  feature.isDrawn(used: spent.contains(feature.id)), !feature.isBinder, !veiled.contains(feature.id),
                  let entry = meshed(feature)
            else { continue }

            if feature.showsAgain, let instances {
                // The solids it shows are drawn again where it puts them:
                // the meshes they already have, placed, and nothing built.
                let (found, problem) = instances.occurrences(of: feature)
                state.error = problem ?? written?.problems[feature.id]
                // What it shows built with its own values, and may not have.
                if state.error == nil, let failed = found.lazy.compactMap({ occurrence in
                    self.entries[occurrence.solid]?.error.map { "\(byID[occurrence.solid]?.label ?? "It"): \($0)" }
                }).first {
                    state.error = failed
                }
                instanced[feature.id] = found
                // A pattern's copies are of solids. Where nothing it
                // repeats was built into one, it places nothing, and says
                // so.
                if state.error == nil, feature.placesCopies, found.allSatisfy({ occurrence in
                    self.entries[occurrence.solid].map { $0.solid == nil && $0.error == nil } ?? false
                }) {
                    let named = feature.repeatedBody.flatMap { byID[$0]?.label } ?? "What it repeats"
                    state.error = "\(named) has no solid to repeat."
                }
                for occurrence in found {
                    guard let source = byID[occurrence.solid], let built = meshed(source),
                          let mesh = built.mesh, built.solid != nil
                    else { continue }
                    let partID = shownIDs[occurrence.path] ?? {
                        defer { nextPartID += 1 }
                        shownIDs[occurrence.path] = nextPartID
                        return nextPartID
                    }()
                    evaluation.featureIDs[partID] = feature.id
                    evaluation.shownParts[feature.id, default: []].append(partID)
                    if feature.placesCopies { evaluation.copyMoves[partID] = occurrence.moved }
                    draw(
                        source, built, mesh: mesh, path: occurrence.path,
                        frame: occurrence.frame.isIdentity ? nil : occurrence.frame, partID: partID, owner: feature
                    )
                    // One solid shown is measured, and its faces named, as
                    // that solid.
                    if found.count == 1 {
                        state.topology = built.topology
                        state.info = built.info?.placed(by: occurrence.frame)
                        if !occurrence.frame.isSquare, let stood = shown[occurrence.path]?.placed,
                           !stood.isEmpty {
                            state.info?.min = SIMD3<Double>(stood.low)
                            state.info?.max = SIMD3<Double>(stood.high)
                        }
                    }
                }
                continue
            }
            if let undrawn = entry.undrawn {
                warnings.append("\(feature.label) could not be drawn: \(undrawn)")
            }
            state.topology = entry.topology
            guard let mesh = entry.mesh else { continue }
            let frame = frames[feature.id]
            draw(feature, entry, mesh: mesh, path: [feature.id], frame: frame, partID: state.partID, owner: feature)
            // The box it fills where it stands, now that it is known. A part
            // turned by quarter turns keeps the box it was measured with,
            // which is exact; turned otherwise, the box of what is drawn
            // is the nearer one.
            if let frame, !frame.isSquare, let stood = shown[[feature.id]]?.placed, !stood.isEmpty {
                state.info?.min = SIMD3<Double>(stood.low)
                state.info?.max = SIMD3<Double>(stood.high)
            }
        }

        // Decals, each on whatever its solid has become and is drawn as:
        // cut where a section cuts the solid, since it is the drawn face
        // that the patch is cut from.
        for feature in features where !feature.isSuppressed {
            guard case let .decal(decal) = feature.kind else { continue }
            guard let base = byID[decal.on] else {
                evaluation.states[feature.id]?.error = "The solid it is on is missing."
                continue
            }
            // The solid as it is looked at: the last of what was built onto
            // it, or joined it to something else, that is drawn.
            var tip = resolved(decal.on) ?? decal.on
            var drawn = parts.firstIndex { $0.id == partIDs[tip] && !$0.isSectionCap }
            for next in features where !next.isSuppressed && next.id != tip && entries[next.id]?.error == nil
                && entries[next.id]?.solid != nil && next.inputs.contains(where: { resolved($0) == tip }) {
                tip = next.id
                drawn = parts.firstIndex { $0.id == partIDs[tip] && !$0.isSectionCap } ?? drawn
            }
            guard let drawn, let shownID = evaluation.featureIDs[parts[drawn].id],
                  let entry = entries[shownID], let topology = entry.topology
            else { continue }
            let resolution = topology.resolve(decal.face)
            evaluation.states[feature.id]?.references = [decal.face.title: ReferenceStatus(resolution)]
            evaluation.states[feature.id]?.warning = feature.widened([decal.face.title: ReferenceStatus(resolution)])
            let faces = Set(resolution.numbers)
            guard !faces.isEmpty else {
                evaluation.states[feature.id]?.error = "\(decal.face.title) is no longer a face of \(base.label)."
                continue
            }
            // A picture is laid on the face where it stands.
            meshPlaced(drawn)
            do {
                // Which way is up on the face is settled where the solid was
                // built, so that the decal turns with its part.
                var face = try DecalFrame(of: entry.mesh ?? parts[drawn].mesh, faces: faces)
                if entry.mesh != nil, let frame = standing[parts[drawn].id]?.frame { face = face.placed(by: frame) }
                var patch = try DecalPatch(
                    decal, id: feature.id, frame: face,
                    on: parts[drawn].mesh, faces: faces,
                    lift: Float(Swift.max(0.002, (entry.info?.diagonal ?? 100) * 2e-4))
                )
                // All of it cut away by a section is nothing wrong with it.
                if patch.indices.isEmpty, parts[drawn].revision == standing[parts[drawn].id]?.uncut ?? entry.revision {
                    evaluation.states[feature.id]?.error = "It is off the edge of its face."
                    // Kept, with nothing to draw, so that the canvas knows
                    // where it is and it can be dragged back on.
                    if !feature.isHidden, !veiled.contains(feature.id) { parts[drawn].decals.append(patch) }
                    continue
                }
                var hasher = Hasher()
                hasher.combine(decal)
                hasher.combine(parts[drawn].revision)
                patch.revision = hasher.finalize()
                if !feature.isHidden, !veiled.contains(feature.id) { parts[drawn].decals.append(patch) }
            } catch {
                evaluation.states[feature.id]?.error = error.localizedDescription
            }
        }

        // A study solved in the build is solved whole: stopped before one,
        // or not until after.
        if isStopped() { return stopped() }
        // What the heat study that is solved found for the parts as they
        // are now, for a stress study warmed by it.
        var heatFound: (key: String, analysis: ThermalAnalysis, id: UUID, label: String, ambient: Double)?

        // Heat, through every part there is: one that is hidden is only
        // not looked at, and carries heat as it did.
        // The heat study that is open, or else the first; with the heat
        // that is its own.
        // What a study calls a solid: the body it is the end of, by the
        // body's own name, which is what the sidebar calls it; one that
        // is in no body, by its feature.
        var studyNames: [UUID: String]?
        func studyName(_ id: UUID) -> String {
            if studyNames == nil {
                var names = [UUID: String]()
                for body in document.bodies {
                    for member in body.features where names[member] == nil { names[member] = body.label }
                }
                studyNames = names
            }
            return studyNames?[id] ?? byID[id]?.label ?? "A solid"
        }
        /// An instance's solid: by the instance, and by what it shows where
        /// that is called something else.
        func studyName(_ instance: Feature, showing id: UUID) -> String {
            let shown = studyName(id)
            return instance.label == shown ? shown : "\(instance.label): \(shown)"
        }
        /// What a study of `chosen` leaves out: nothing where it chooses
        /// nothing, and is of every part. A body chosen is all that is
        /// built on its solid, and whatever that has been joined into; a
        /// part, all that is in it; an instance, all it shows.
        func studied(_ chosen: [UUID]) -> ((UUID) -> Bool)? {
            guard !chosen.isEmpty else { return nil }
            var kept = Set(chosen)
            let chains = document.bodies
            for id in chosen {
                if byID[id]?.isPart == true {
                    kept.formUnion(document.members(of: id))
                } else if let chain = chains.first(where: { $0.features.contains(id) }) {
                    kept.formUnion(chain.features)
                }
                var tip = id
                for later in features where !later.isSuppressed && later.id != tip && entries[later.id]?.error == nil
                    && entries[later.id]?.solid != nil && later.inputs.contains(tip) {
                    tip = later.id
                }
                kept.insert(tip)
            }
            // A body in a part that is chosen is built of features the
            // part holds, each of which is then among them.
            return { kept.contains($0) }
        }
        /// The bodies of a study that the part a fixture, a load or heat
        /// names is, by their places in it: whatever the named feature's
        /// solid has become, or what an instance of it shows. Or why none.
        func studied(
            _ part: UUID, places: [UUID: Int], shownBy: [UUID: [Int]], leftOut: Set<UUID>
        ) -> (places: [Int], problem: String?) {
            var tip = part
            for later in features where !later.isSuppressed && later.id != tip && entries[later.id]?.error == nil
                && entries[later.id]?.solid != nil && later.inputs.contains(tip) {
                tip = later.id
            }
            if let place = places[tip] { return ([place], nil) }
            if let shown = shownBy[part], !shown.isEmpty { return (shown, nil) }
            guard let named = byID[part] else { return ([], "A part it is on is missing.") }
            // A part: every body in it, and what the instances in it show.
            if named.isPart {
                let held = document.members(of: part)
                var found = [Int]()
                for feature in features where held.contains(feature.id) {
                    for place in (places[feature.id].map { [$0] } ?? []) + (shownBy[feature.id] ?? []) where !found.contains(place) {
                        found.append(place)
                    }
                }
                return found.isEmpty ? ([], "\(named.label) has no part of its own in the study.") : (found, nil)
            }
            if leftOut.contains(tip) || leftOut.contains(part) {
                return ([], "\(named.showsAgain ? named.label : studyName(tip)) is not one of the parts the study is of.")
            }
            return ([], "\(named.label) is not a part of the model as it ends up.")
        }
        /// Draws faint what a study that is open leaves out, and says which
        /// parts of the model those are.
        func veilLeftOut(_ leftOut: Set<UUID>, shown: Set<Int>, isOpen: Bool) -> Set<Int> {
            guard !leftOut.isEmpty || !shown.isEmpty else { return [] }
            var out = Set<Int>()
            for index in parts.indices where !parts[index].isSketch && !parts[index].isThermalSlice && !parts[index].isStudyGlyph {
                let solid = parts[index].isSectionCap ? capSolids[parts[index].id] ?? parts[index].id : parts[index].id
                guard shown.contains(solid) || evaluation.featureIDs[solid].map(leftOut.contains) == true else { continue }
                out.insert(parts[index].id)
                if isOpen {
                    parts[index].object.opacity = min(parts[index].object.opacity ?? 1, 0.12)
                }
            }
            return out
        }
        if let studyFeature = Feature.heatStudy(in: features), case let .thermal(study) = studyFeature.kind {
            var bodies = [ThermalBody]()
            var places = [UUID: Int]()
            // What the study is of, where it is not of every part.
            let isStudied = studied(study.parts)
            var leftOut = Set<UUID>()
            var leftOutShown = Set<Int>()
            // For what an instance shows: what its solid was last built as
            // and where it was taken.
            var stamps = [UUID: String]()
            for feature in features where !feature.isSuppressed && !consumed.contains(feature.id) {
                guard var entry = entries[feature.id], entry.error == nil else { continue }
                // Where it stands: heat goes between parts as they are placed.
                if let frame = frames[feature.id] { entry = take(feature.id, entry, by: frame) }
                guard let solid = entry.solid, let info = entry.info else { continue }
                if let isStudied, !isStudied(feature.id) {
                    leftOut.insert(feature.id)
                    continue
                }
                places[feature.id] = bodies.count
                bodies.append(ThermalBody(
                    feature: feature.id, label: studyName(feature.id), solid: solid, info: info, material: materials[feature.id],
                    emissivity: emissivities[feature.id], film: films[feature.id]
                ))
            }
            // And what the instances show, each a body of its own where it
            // stands. Heat is put into a body by its own feature, or into
            // all an instance shows by the instance's (`shownBy`).
            var shownPlaces = [Int: Int]()
            var shownBy = [UUID: [Int]]()
            if let instances {
                for feature in features where feature.showsAgain && !feature.isSuppressed && !consumed.contains(feature.id) {
                    for occurrence in instances.occurrences(of: feature).shown {
                        guard let source = byID[occurrence.solid], var entry = entries[occurrence.solid], entry.error == nil
                        else { continue }
                        if !occurrence.frame.isIdentity { entry = take(occurrence.solid, entry, by: occurrence.frame) }
                        guard let solid = entry.solid, let info = entry.info else { continue }
                        if let isStudied, !isStudied(feature.id) {
                            leftOut.insert(feature.id)
                            if let partID = shownIDs[occurrence.path] { leftOutShown.insert(partID) }
                            continue
                        }
                        if let partID = shownIDs[occurrence.path] { shownPlaces[partID] = bodies.count }
                        places[occurrence.id] = bodies.count
                        shownBy[feature.id, default: []].append(bodies.count)
                        bodies.append(ThermalBody(
                            feature: occurrence.id, label: studyName(feature, showing: source.id),
                            solid: solid, info: info, material: materials[occurrence.solid],
                            emissivity: emissivities[occurrence.solid], film: films[occurrence.solid]
                        ))
                        stamps[occurrence.id] = "\(entry.revision)"
                    }
                }
            }
            var key = "\(study.medium)|\(study.ambient)|\(study.boundary)|\(study.h)|\(study.margin)|\(study.resolution)|\(study.contact)|\(study.radiation)"
            for feature in features where !feature.isSuppressed {
                guard case let .heat(heat) = feature.kind, feature.inStudy == nil || feature.inStudy == studyFeature.id
                else { continue }
                // Each thing it is on: a part whole, or some of its faces.
                // The part is whatever the named feature's solid has
                // become: what was built onto it, or what it was joined to.
                var wholes = [Int]()
                var faced = [(place: Int, faces: [Int])]()
                var statuses = [String: ReferenceStatus]()
                var failed: String?
                for loaded in heat.on {
                    let (targets, problem) = studied(loaded.part, places: places, shownBy: shownBy, leftOut: leftOut)
                    guard problem == nil else {
                        failed = failed ?? problem
                        continue
                    }
                    if loaded.isWhole {
                        for place in targets where !wholes.contains(place) { wholes.append(place) }
                        continue
                    }
                    // On some of its faces: the faces as they are now, by
                    // the kernel's numbers. Of an instance's bodies, those
                    // the faces are not of are left out.
                    var found = false
                    for place in targets {
                        guard let topology = (targets.count == 1 ? entries[bodies[place].feature]?.topology : nil)
                            ?? (try? Kernel.topology(bodies[place].solid))
                        else {
                            failed = failed ?? "The faces of \(bodies[place].label) could not be read."
                            continue
                        }
                        var faces = [Int]()
                        for reference in loaded.faces {
                            let resolution = topology.resolve(reference)
                            if targets.count == 1 || !resolution.numbers.isEmpty { statuses[reference.title] = ReferenceStatus(resolution) }
                            for id in resolution.numbers.compactMap(topology.kernelID(ofFace:)) where !faces.contains(id) {
                                faces.append(id)
                            }
                        }
                        guard !faces.isEmpty else { continue }
                        found = true
                        if let at = faced.firstIndex(where: { $0.place == place }) {
                            for id in faces where !faced[at].faces.contains(id) { faced[at].faces.append(id) }
                        } else {
                            faced.append((place, faces))
                        }
                    }
                    if !found, failed == nil {
                        let named = loaded.faces.map(\.title).joined(separator: ", ") + " \(loaded.faces.count == 1 ? "is" : "are")"
                        failed = targets.count == 1
                            ? "\(named) no longer a face of \(bodies[targets[0]].label)."
                            : "\(named) not a face of what \(byID[loaded.part]?.label ?? "the instance") shows."
                    }
                }
                if !statuses.isEmpty {
                    evaluation.states[feature.id]?.references = statuses
                    evaluation.states[feature.id]?.warning = feature.widened(statuses)
                }
                if heat.on.isEmpty { failed = "It is on nothing: pick a part, or faces of one." }
                if let failed { evaluation.states[feature.id]?.error = failed }
                // A power is the total: shared among the parts it is in
                // whole by their volume, and evenly among those it is on
                // faces of. A temperature or a film is each one's.
                let count = wholes.count + faced.count
                let volumes = wholes.map { max(bodies[$0].info.volume, 0) }
                let totalVolume = volumes.reduce(0, +)
                for (index, place) in wholes.enumerated() {
                    var load = heat.load
                    if count > 1, case let .power(watts) = load {
                        let share = watts * Double(wholes.count) / Double(count)
                        load = .power(totalVolume > 0 ? share * volumes[index] / totalVolume : share / Double(wholes.count))
                    }
                    switch (bodies[place].load, load) {
                    case let (_, .film(h)): bodies[place].film = h
                    case let (.power(a)?, .power(b)): bodies[place].load = .power(a + b)
                    case (.temperature?, .power): break
                    default: bodies[place].load = load
                    }
                }
                for (place, faces) in faced {
                    var load = heat.load
                    if count > 1, case let .power(watts) = load { load = .power(watts / Double(count)) }
                    bodies[place].faceLoads.append(ThermalFaceLoad(
                        feature: feature.id, label: feature.label, faces: faces, load: load
                    ))
                }
            }
            for body in bodies {
                let stamp = stamps[body.feature] ?? "\(entries[body.feature]?.revision ?? 0)@\(frames[body.feature]?.key ?? "")"
                key += "|\(stamp):\(body.material?.stamp ?? ""):\(String(describing: body.load))"
                    + ":\(body.emissivity ?? -1):\(body.film ?? -1)"
                    + body.faceLoads.map { ":\($0.feature)\($0.faces)\($0.load)\($0.label)" }.joined()
            }
            if warmth?.key != key {
                switch solving {
                case .inBuild:
                    warmth = (key, Thermal.solve(study: study, id: studyFeature.id, bodies: bodies, cache: studies), nextRevision)
                    nextRevision += 1
                case .apart:
                    evaluation.studyWork.append(StudyWork(
                        heat: study, id: studyFeature.id, key: key,
                        isOpen: Feature.openStudy(in: features)?.id == studyFeature.id, bodies: bodies, cache: studies
                    ))
                }
            }
            if let (found, analysis, drawn) = warmth, found == key {
                heatFound = (key, analysis, studyFeature.id, studyFeature.label, study.ambient)
                var shown = analysis
                shown.drawn = drawn
                shown.partBodies = studyBodies(
                    of: parts, places: places, shown: shownPlaces, featureIDs: evaluation.featureIDs, caps: false
                )
                evaluation.thermal = shown
                if let problem = analysis.problem {
                    evaluation.states[studyFeature.id]?.error = problem
                    warnings.append("The temperatures could not be found: \(problem)")
                } else if Feature.openStudy(in: features)?.id == studyFeature.id {
                    // Each part in the colors of its temperatures, while
                    // the study is the one open.
                    for index in parts.indices where !parts[index].isSectionCap && !parts[index].isSketch {
                        guard let place = shownPlaces[parts[index].id]
                            ?? evaluation.featureIDs[parts[index].id].flatMap({ places[$0] })
                        else { continue }
                        parts[index].warmth = analysis.shades(of: parts[index].mesh, body: place + 1)
                        parts[index].revision = drawn << 32 | parts[index].revision & 0xffff_ffff
                    }
                    if let axis = study.slice, let sheet = analysis.slice(axis: axis, at: study.slicePosition) {
                        let sliceID = slicePartIDs[studyFeature.id] ?? {
                            defer { nextPartID += 1 }
                            slicePartIDs[studyFeature.id] = nextPartID
                            return nextPartID
                        }()
                        evaluation.featureIDs[sliceID] = studyFeature.id
                        let cut = "\(drawn)|\(axis.rawValue)|\(study.slicePosition)"
                        if slice?.key != cut {
                            slice = (cut, nextRevision)
                            nextRevision += 1
                        }
                        var part = DimensionalPart(
                            id: sliceID,
                            object: DimensionalObject(name: studyFeature.name, label: studyFeature.label),
                            mesh: sheet.mesh,
                            revision: slice?.revision ?? 0
                        )
                        part.warmth = sheet.shades
                        part.isThermalSlice = true
                        parts.append(part)
                    }
                }
            } else {
                // Not found for the parts as they are now, and being found
                // apart: the parts are in their own colors meanwhile.
                var unsolved = ThermalAnalysis(id: studyFeature.id, settings: study)
                unsolved.isSolved = false
                evaluation.thermal = unsolved
            }
            // What it leaves out is faint while it is the study open.
            let veiled = veilLeftOut(
                leftOut, shown: leftOutShown, isOpen: Feature.openStudy(in: features)?.id == studyFeature.id
            )
            evaluation.thermal?.leftOut = veiled
        } else {
            warmth = nil
        }

        if isStopped() { return stopped() }
        // Stress, through every part there is, as heat is: by the study
        // that is open, or with none open by the first there is.
        if let studyFeature = Feature.stressStudy(in: features),
           case let .structural(.study(study)) = studyFeature.kind {
            var bodies = [StructuralBody]()
            var places = [UUID: Int]()
            var stamps = [UUID: String]()
            // What the study is of, where it is not of every part.
            let isStudied = studied(study.parts)
            var leftOut = Set<UUID>()
            var leftOutShown = Set<Int>()
            for feature in features where !feature.isSuppressed && !consumed.contains(feature.id) {
                guard var entry = entries[feature.id], entry.error == nil else { continue }
                // One left out is not even placed.
                guard entry.solid != nil, entry.info != nil else { continue }
                if let isStudied, !isStudied(feature.id) {
                    leftOut.insert(feature.id)
                    continue
                }
                if let frame = frames[feature.id] { entry = take(feature.id, entry, by: frame) }
                guard let solid = entry.solid, let info = entry.info else { continue }
                places[feature.id] = bodies.count
                bodies.append(StructuralBody(
                    feature: feature.id, label: studyName(feature.id), solid: solid, info: info, material: materials[feature.id]
                ))
            }
            var shownPlaces = [Int: Int]()
            // What each instance shows, by the instance: a fixture or a
            // load on the instance is on those of them its faces are of.
            var shownBy = [UUID: [Int]]()
            if let instances {
                for feature in features where feature.showsAgain && !feature.isSuppressed && !consumed.contains(feature.id) {
                    for occurrence in instances.occurrences(of: feature).shown {
                        guard let source = byID[occurrence.solid], var entry = entries[occurrence.solid], entry.error == nil
                        else { continue }
                        if !occurrence.frame.isIdentity { entry = take(occurrence.solid, entry, by: occurrence.frame) }
                        guard let solid = entry.solid, let info = entry.info else { continue }
                        if let isStudied, !isStudied(feature.id) {
                            leftOut.insert(feature.id)
                            if let partID = shownIDs[occurrence.path] { leftOutShown.insert(partID) }
                            continue
                        }
                        if let partID = shownIDs[occurrence.path] { shownPlaces[partID] = bodies.count }
                        places[occurrence.id] = bodies.count
                        shownBy[feature.id, default: []].append(bodies.count)
                        bodies.append(StructuralBody(
                            feature: occurrence.id,
                            label: studyName(feature, showing: source.id),
                            solid: solid, info: info, material: materials[occurrence.solid]
                        ))
                        stamps[occurrence.id] = "\(entry.revision)"
                    }
                }
            }
            var conditions = [StructuralCondition]()
            // Whether any of `faces` is a face of `solid`.
            func hasFaces(_ solid: KernelSolid, _ faces: [FaceReference]) -> Bool {
                guard let topology = try? Kernel.topology(solid) else { return false }
                return faces.contains { !topology.resolve($0).numbers.isEmpty }
            }
            for feature in features where !feature.isSuppressed {
                guard case let .structural(structural) = feature.kind, structural.isOnParts,
                      feature.inStudy == nil || feature.inStudy == studyFeature.id else { continue }
                // Between two parts, each pair of the bodies they are.
                if case let .contact(contact) = structural {
                    guard contact.parts.count == 2 else {
                        evaluation.states[feature.id]?.error = "A contact is between two parts."
                        continue
                    }
                    let (a, b) = (
                        studied(contact.parts[0], places: places, shownBy: shownBy, leftOut: leftOut),
                        studied(contact.parts[1], places: places, shownBy: shownBy, leftOut: leftOut)
                    )
                    guard a.problem == nil, b.problem == nil else {
                        evaluation.states[feature.id]?.error = a.problem ?? b.problem
                        continue
                    }
                    guard Set(a.places) != Set(b.places) else {
                        evaluation.states[feature.id]?.error = "A contact is between two different parts."
                        continue
                    }
                    for one in a.places {
                        for other in b.places where other != one {
                            conditions.append(StructuralCondition(
                                feature: feature.id, label: feature.label, body: one, structural: structural, other: other
                            ))
                        }
                    }
                    continue
                }
                // Each thing it is on: a part whole, or some of its faces,
                // on whatever the named feature's solid has become.
                var failed: String?
                for loaded in structural.on {
                    let (found, problem) = studied(loaded.part, places: places, shownBy: shownBy, leftOut: leftOut)
                    guard problem == nil else {
                        failed = failed ?? problem
                        continue
                    }
                    // On an instance: on what it shows that has the faces.
                    let on = found.count == 1 || loaded.isWhole ? found : found.filter { hasFaces(bodies[$0].solid, loaded.faces) }
                    guard !on.isEmpty else {
                        failed = failed ?? loaded.faces.map(\.title).joined(separator: ", ")
                            + " \(loaded.faces.count == 1 ? "is" : "are") not a face of what \(byID[loaded.part]?.label ?? "the instance") shows."
                        continue
                    }
                    for place in on {
                        conditions.append(StructuralCondition(
                            feature: feature.id, label: feature.label, body: place, structural: structural, faces: loaded.faces
                        ))
                    }
                }
                if structural.on.isEmpty { failed = "It is on nothing: pick a part, or faces of one." }
                if let failed { evaluation.states[feature.id]?.error = failed }
            }
            var key = study.solveKey
            for body in bodies {
                let stamp = stamps[body.feature] ?? "\(entries[body.feature]?.revision ?? 0)@\(frames[body.feature]?.key ?? "")"
                key += "|\(stamp):\(body.material?.stamp ?? "")"
            }
            for condition in conditions {
                key += "|\(condition.feature):\(condition.body):\(condition.other ?? -1):\(condition.structural.hashValue)"
                    + ":\(condition.faces.hashValue)"
            }
            // Warmed by a heat study: by what it found, which is solved
            // first, the stress study waiting on it meanwhile.
            var heated: StructuralWarmth?
            var heatProblem: String?
            var waitsForHeat = false
            if study.analysis == .stress, let heat = study.heat {
                if let found = heatFound, found.id == heat {
                    if let problem = found.analysis.problem {
                        heatProblem = "The temperatures of \(found.label) could not be found: \(problem)"
                    } else if !found.analysis.isSolved {
                        waitsForHeat = true
                    } else {
                        let free = study.stressFreeAt ?? found.ambient
                        heated = StructuralWarmth(analysis: found.analysis, free: free, label: found.label)
                        key += "|heat:\(found.key)|\(free)"
                    }
                } else if let feature = byID[heat], feature.isHeatStudy {
                    if feature.isSuppressed {
                        heatProblem = "\(feature.label), the heat study it takes its temperatures from, is suppressed."
                    } else if Feature.heatStudy(in: features)?.id != heat {
                        heatProblem = "\(feature.label) is not solved while another heat study is open: open this study, or that one."
                    } else {
                        waitsForHeat = true
                    }
                } else {
                    heatProblem = "The heat study it takes its temperatures from is gone."
                }
                if let heatProblem {
                    key += "|heat:\(heatProblem)"
                    if strain?.key != key {
                        var failed = StructuralAnalysis(study: studyFeature.id)
                        failed.kind = study.analysis
                        failed.problem = heatProblem
                        strain = (key, failed, [])
                    }
                }
            }
            // What its fixtures and loads are on, in a word: they stand
            // where they did while that is as it was, whatever else moves.
            var placed = study.solveKey
            for condition in conditions {
                let body = bodies[condition.body].feature
                let stamp = stamps[body] ?? "\(entries[body]?.revision ?? 0)@\(frames[body]?.key ?? "")"
                placed += "|\(condition.feature):\(stamp):\(condition.structural.hashValue):\(condition.faces.hashValue)"
            }
            // On the parts while it is the study that is open.
            let isOpen = Feature.openStudy(in: features)?.id == studyFeature.id
            if !waitsForHeat { takeFound(key) }
            if strain?.key != key, !waitsForHeat {
                switch solving {
                case .inBuild:
                    let (analysis, glyphs) = Structural.solve(
                        study: study, id: studyFeature.id, bodies: bodies, conditions: conditions, warmth: heated,
                        cache: studies, progress: studyProgress
                    )
                    strain = (key, analysis, glyphs)
                case .apart:
                    // Set up apart too, which takes a while where the cells
                    // are fine; from what it was set up as for these
                    // parts, if it was.
                    evaluation.studyWork.append(StudyWork(
                        stress: study, id: studyFeature.id, key: key, isOpen: isOpen, bodies: bodies, conditions: conditions,
                        warmth: heated, placed: placed, setUp: strainSetUp.flatMap { $0.key == key ? $0.setUp : nil },
                        cache: studies
                    ))
                }
            }
            if let (found, solved, glyphs) = strain, found == key {
                // As the study shows it: colored by what, and moved how far.
                let look = "\(key)|\(study.quantity)|\(study.exaggeration ?? -1)|\(study.deformed)|\(study.marksYield)|\(study.safetyFactor)"
                    + "|\(study.ghost)|\(study.isosurface)|\(study.highest)|\(study.mode)|\(study.time ?? -1)|\(study.animates)|\(study.damping)"
                if strainShown?.key != look {
                    var shown = solved
                    if let presented = strainPresented, presented.key == key, presented.study == study {
                        shown = presented.analysis
                    } else {
                        shown.present(study)
                    }
                    strainPresented = nil
                    strainShown = (look, shown, nextRevision)
                    nextRevision += 1
                }
                var (_, analysis, drawn) = strainShown!
                // Solved once for studies that ask the same thing, and
                // this one's all the same.
                analysis.study = studyFeature.id
                analysis.isShown = isOpen && analysis.problem == nil
                analysis.drawn = drawn
                analysis.partBodies = studyBodies(
                    of: parts, places: places, shown: shownPlaces, featureIDs: evaluation.featureIDs, caps: true
                )
                evaluation.structural = analysis
                if let problem = analysis.problem {
                    evaluation.states[studyFeature.id]?.error = problem
                    warnings.append("The stresses could not be found: \(problem)")
                }
                if isOpen {
                    // The parts as they were, to be drawn faint behind
                    // the parts as the loads moved them.
                    var ghosts = [(id: Int, mesh: DimensionalMesh)]()
                    // And each part's own faces, with what they are colored
                    // by, for what is solid inside them to be cut from.
                    var skins = [(mesh: DimensionalMesh, shades: [Float])]()
                    var skinRevisions = [UInt64]()
                    if analysis.problem == nil {
                        // Drawn in triangles as fine as the study's cells
                        // are, or its colors would be those at a flat
                        // face's corners and nothing of what lies between.
                        let fine = Float(analysis.grid.spacing * 2)
                        var kept = [Int: (revision: UInt64, edge: Float, mesh: DimensionalMesh)]()
                        var drawings = [Int: (key: String, drawing: PartDrawing)]()
                        var motions = [Int: (key: String, motion: PartMotion?)]()
                        var marked = false
                        // A mode swinging, a shock or a drop played over
                        // and over, on the parts drawn as they were; or,
                        // asked not to play, held where it rests. Asked of
                        // functions of their own, as is how a part moves:
                        // in a Debug build every name in this function
                        // takes room on the build's stack.
                        let playable = analysis.plays(study)
                        let plays = study.animates && playable
                        let showsGhost = study.ghost && !study.isosurface && (analysis.exaggeration ?? 0) > 0
                        for index in parts.indices where !parts[index].isSketch && !parts[index].isThermalSlice {
                            let part = parts[index]
                            // A solid's own part, and the face a section
                            // cuts through it, which shows the stress inside
                            // and is of the solid it is cut through.
                            let solid = part.isSectionCap ? capSolids[part.id] ?? part.id : part.id
                            guard let place = shownPlaces[solid] ?? evaluation.featureIDs[solid].flatMap({ places[$0] })
                            else { continue }
                            let mesh: DimensionalMesh
                            if let made = strainMeshes[part.id], made.revision == part.revision, made.edge == fine {
                                mesh = made.mesh
                            } else {
                                mesh = part.mesh.refined(toEdge: fine)
                            }
                            kept[part.id] = (part.revision, fine, mesh)
                            let made = "\(drawn)|\(part.revision)|\(fine)|\(place)"
                            let drawing = strainDrawings[part.id].flatMap { $0.key == made ? $0.drawing : nil }
                                ?? analysis.drawing(of: mesh, body: place + 1, marksYield: study.marksYield)
                            drawings[part.id] = (made, drawing)
                            if study.isosurface {
                                // See-through and its own color, for what
                                // is solid inside it to be seen; and what of
                                // its faces that is, cut from them.
                                skins.append((mesh, drawing.shades))
                                skinRevisions.append(part.revision)
                                parts[index].object.opacity = 0.14
                                parts[index].mesh = analysis.deformed(part.mesh)
                                parts[index].revision = drawn << 32 | parts[index].revision & 0xffff_ffff
                                continue
                            }
                            if showsGhost, !part.isSectionCap { ghosts.append((part.id, part.mesh)) }
                            parts[index].warmth = drawing.shades
                            parts[index].yielding = drawing.yielding
                            parts[index].highest = drawing.highest
                            if parts[index].yielding.contains(where: { $0 > 1 }) { marked = true }
                            if plays, !part.isSectionCap {
                                let made = analysis.motionKey(key, study: study, fine: fine, revision: part.revision)
                                let motion = strainMotions[part.id]?.key == made
                                    ? strainMotions[part.id]?.motion : analysis.motion(of: mesh, study: study)
                                motions[part.id] = (made, motion)
                                parts[index].motion = analysis.resting(motion, study: study)
                            } else if playable, !part.isSectionCap {
                                parts[index].holdsMotion = true
                            }
                            parts[index].mesh = parts[index].motion == nil ? drawing.mesh : mesh
                            parts[index].revision = drawn << 32 | parts[index].revision & 0xffff_ffff
                        }
                        strainMeshes = kept
                        strainDrawings = drawings
                        // Held still, the parts keep how they moved, to play
                        // again at once.
                        strainMotions = plays ? motions : Self.keeping(strainMotions, of: kept)
                        evaluation.structural?.isMarked = marked
                    }
                    // The fixtures and loads, and where the largest is when
                    // it is not a stress: the most stressed tenth of the
                    // parts is ringed instead.
                    let size = bodies.isEmpty ? 1 : simd_length(analysis.grid.size)
                    func glyph(_ name: String, feature: UUID, color: SIMD3<Float>, mesh: DimensionalMesh) {
                        let id = glyphPartIDs[name] ?? {
                            defer { nextPartID += 1 }
                            glyphPartIDs[name] = nextPartID
                            return nextPartID
                        }()
                        evaluation.featureIDs[id] = feature
                        var part = DimensionalPart(
                            id: id, object: DimensionalObject(name: name, label: name, color: color), mesh: mesh, revision: drawn
                        )
                        part.isStudyGlyph = true
                        parts.append(part)
                    }
                    if analysis.problem == nil {
                        // The parts as they were before they moved, faint.
                        for ghost in ghosts {
                            glyph("\(studyFeature.name).ghost.\(ghost.id)", feature: studyFeature.id, color: SIMD3(0.55, 0.57, 0.6), mesh: ghost.mesh)
                            parts[parts.count - 1].object.opacity = 0.16
                            parts[parts.count - 1].isUnpicked = true
                        }
                        // What of the parts is at their worst end, solid
                        // inside them in its colors: worked out once for a
                        // look, a section and the parts' meshes.
                        if study.isosurface {
                            let cut = section.map { "\($0.origin)|\($0.normal)" } ?? "whole"
                            let made = "\(look)|\(cut)|" + skinRevisions.map { String($0) }.joined(separator: ",")
                            if strainVolume?.key != made {
                                // The side of the section kept is behind it.
                                let keeps = section.map { plane -> (SIMD3<Float>) -> Float in
                                    let normal = SIMD3<Float>(plane.normal), offset = Float(simd_dot(plane.origin, plane.normal))
                                    return { offset - simd_dot($0, normal) }
                                }
                                strainVolume = (
                                    made, analysis.volume(skins: skins, keeps: keeps).map { (analysis.deformed($0.mesh), $0.shades) },
                                    nextRevision
                                )
                                nextRevision += 1
                            }
                            if let volume = strainVolume?.volume, let revision = strainVolume?.revision {
                                glyph("\(studyFeature.name).volume", feature: studyFeature.id, color: SIMD3(0.5, 0.5, 0.5), mesh: volume.mesh)
                                parts[parts.count - 1].warmth = volume.shades
                                parts[parts.count - 1].revision = revision
                                parts[parts.count - 1].isUnpicked = true
                            }
                        } else {
                            strainVolume = nil
                        }
                    }
                    // Where the parts play, they are drawn as they were
                    // between their moments, and so is what is on them.
                    let still = parts.contains { $0.motion != nil }
                    let moved: (SIMD3<Double>) -> SIMD3<Double> = { analysis.problem == nil && !still ? analysis.drawn($0) : $0 }
                    for item in glyphs {
                        guard let feature = byID[item.feature], !feature.isHidden else { continue }
                        glyph(
                            "\(feature.name).glyph", feature: item.feature,
                            color: item.isLoad ? SIMD3(0.85, 0.15, 0.55) : SIMD3(0.1, 0.55, 0.35),
                            mesh: item.mesh(size: size, moved: moved)
                        )
                    }
                    if analysis.problem == nil {
                        // Not of a mode, whose shape is of no size.
                        let markers: [(String, SIMD3<Double>?, SIMD3<Float>)] = analysis.quantity.isDisplacement
                            ? analysis.kind == .modes ? [] : [("max", analysis.maxDisplacementAt, SIMD3(0.75, 0.08, 0.08))]
                            : analysis.quantity == .acceleration
                            ? [("max", analysis.dynamics?.maxAccelerationAt, SIMD3(0.75, 0.08, 0.08))]
                            : []
                        for (name, at, color) in markers {
                            guard let at else { continue }
                            glyph(
                                "\(studyFeature.name).\(name)", feature: studyFeature.id, color: color,
                                mesh: StructuralGlyph.marker(at: moved(at), radius: size * 0.008)
                            )
                        }
                    }
                }
            } else {
                // Not solved for the parts as they are now, and being
                // solved apart: the parts are in their own colors
                // meanwhile, and in the study that is open its fixtures and
                // loads are drawn as last set up, while what they are on is
                // as it was then.
                let setUp = isOpen ? strainSetUp.flatMap { $0.key == key || $0.placed == placed ? $0 : nil } : nil
                var unsolved = (setUp?.key == key ? setUp?.setUp.analysis : nil) ?? StructuralAnalysis(study: studyFeature.id)
                unsolved.study = studyFeature.id
                unsolved.kind = study.analysis
                unsolved.quantity = study.analysis.shows(study.quantity)
                unsolved.isSolved = false
                if waitsForHeat, let heat = study.heat {
                    unsolved.notes.append("It waits for the temperatures of \(byID[heat]?.label ?? "its heat study").")
                }
                evaluation.structural = unsolved
                strainDrawings = [:]
                if let setUp {
                    let size = bodies.isEmpty ? 1 : simd_length(setUp.setUp.analysis.grid.size)
                    for item in setUp.setUp.glyphs {
                        guard let feature = byID[item.feature], !feature.isHidden else { continue }
                        let name = "\(feature.name).glyph"
                        let id = glyphPartIDs[name] ?? {
                            defer { nextPartID += 1 }
                            glyphPartIDs[name] = nextPartID
                            return nextPartID
                        }()
                        evaluation.featureIDs[id] = item.feature
                        var part = DimensionalPart(
                            id: id,
                            object: DimensionalObject(
                                name: name, label: name, color: item.isLoad ? SIMD3(0.85, 0.15, 0.55) : SIMD3(0.1, 0.55, 0.35)
                            ),
                            mesh: item.mesh(size: size, moved: { $0 }), revision: setUp.revision
                        )
                        part.isStudyGlyph = true
                        parts.append(part)
                    }
                }
            }
            // What it leaves out is faint while it is the study open.
            let veiled = veilLeftOut(leftOut, shown: leftOutShown, isOpen: isOpen)
            evaluation.structural?.leftOut = veiled
        } else {
            strain = nil
            strainShown = nil
            strainSetUp = nil
            strainPresented = nil
            strainMotions = [:]
            strainDrawings = [:]
        }

        // Light, followed through whatever is drawn: a hidden part is out
        // of the way of it.
        let lit = features.filter {
            !$0.isSuppressed && !$0.isHidden && !veiled.contains($0.id) && entries[$0.id]?.error == nil
        }
        // A source or a detector in a part is where the part puts it.
        let sources = lit.compactMap { feature -> (id: UUID, source: Feature.LightSource)? in
            guard case var .source(source) = feature.kind else { return nil }
            if let frame = frames[feature.id] { source.placement = frame.then(source.placement) }
            return (feature.id, source)
        }
        let detector = lit.lazy.compactMap { feature -> (id: UUID, detector: Feature.Detector)? in
            guard case var .detector(detector) = feature.kind else { return nil }
            if let frame = frames[feature.id] { detector.placement = frame.then(detector.placement) }
            return (feature.id, detector)
        }.first
        // The lenses, where they stand: what first-order optics is worked
        // out from. One a later feature has cut or joined is not a lens.
        let lenses = lit.compactMap { feature -> Optics.PlacedLens? in
            guard case var .lens(lens) = feature.kind, evaluation.states[feature.id]?.isConsumed != true else { return nil }
            if let frame = frames[feature.id] { lens.placement = frame.then(lens.placement) }
            return Optics.PlacedLens(lens: lens, material: materials[feature.id] ?? .glass)
        }
        // And the cylinder lenses, which first-order optics does not know.
        let cylinders = lit.compactMap { feature -> Feature.CylinderLens? in
            guard case var .cylinderLens(lens) = feature.kind, evaluation.states[feature.id]?.isConsumed != true else { return nil }
            if let frame = frames[feature.id] { lens.placement = frame.then(lens.placement) }
            return lens
        }
        if !sources.isEmpty {
            var bodies = [OpticalBody]()
            var key = "\(sources.map(\.source).hashValue)|\(detector?.detector.hashValue ?? 0)"
                + "|\(lenses.map { "\($0.lens.hashValue):\($0.material.stamp)" })|\(cylinders.hashValue)"
            for part in parts where !part.isSectionCap && !part.isSketch {
                guard let stood = standing[part.id], var entry = entries[stood.feature] else { continue }
                if let frame = stood.frame { entry = take(stood.feature, entry, by: frame) }
                guard let solid = entry.solid else { continue }
                bodies.append(OpticalBody(solid: solid, material: part.object.material, finishes: part.finishes))
                key += "|\(entry.revision):\(part.object.material?.stamp ?? ""):\(part.finishes.hashValue)"
            }
            let reach = bounds.isEmpty ? 100 : Double(bounds.radius) * 1.5
            if light?.key != key {
                var analysis: OpticalAnalysis
                do {
                    analysis = try Optics.analyze(
                        sources: sources, detector: detector, bodies: bodies, lenses: lenses, cylinders: cylinders,
                        // One a later feature has cut has its faces still.
                        aspheres: lit.flatMap { $0.aspheres(in: frames[$0.id]) }, reach: reach
                    )
                } catch {
                    analysis = OpticalAnalysis(detector: detector?.id, problem: error.localizedDescription)
                    warnings.append("The light could not be followed: \(error.localizedDescription)")
                }
                light = (key, analysis, nextRevision)
                nextRevision += 1
            }
            evaluation.optics = light?.analysis
        } else {
            light = nil
        }
        for feature in lit where feature.isOptical {
            guard let state = evaluation.states[feature.id] else { continue }
            var revision = entries[feature.id]?.revision ?? 0
            let object = { (color: SIMD3<Float>) in
                DimensionalObject(name: feature.name, label: feature.label, color: feature.color ?? color)
            }
            switch feature.kind {
            case .source:
                guard let source = sources.first(where: { $0.id == feature.id })?.source else { continue }
                let rays = evaluation.optics?.rays.filter { $0.source == feature.id } ?? []
                revision = light?.revision ?? revision
                bounds.expand(to: SIMD3<Float>(source.placement.position))
                // Each wavelength's rays a part of their own, in their color.
                for (index, wavelength) in source.wavelengths.enumerated() {
                    let mesh = Optics.wire(
                        rays.filter { $0.wavelength == wavelength }, at: source,
                        mark: index > 0 ? nil : bounds.isEmpty ? 2 : Double(bounds.radius) * 0.03
                    )
                    var id = state.partID
                    if index > 0 {
                        let name = "\(feature.id)|\(index)"
                        id = rayPartIDs[name] ?? {
                            defer { nextPartID += 1 }
                            rayPartIDs[name] = nextPartID
                            return nextPartID
                        }()
                        evaluation.featureIDs[id] = feature.id
                    }
                    parts.append(DimensionalPart(
                        id: id, object: object(Feature.LightSource.color(of: wavelength)), mesh: mesh, revision: revision
                    ))
                }
            case var .detector(detector):
                if let frame = frames[feature.id] { detector.placement = frame.then(detector.placement) }
                // Where it moved itself to, if it follows focus.
                if evaluation.optics?.detector == feature.id, let placed = evaluation.optics?.detectorPlacement {
                    detector.placement = placed
                    revision = light?.revision ?? revision
                }
                let mesh = Optics.wire(detector)
                for vertex in mesh.vertices { bounds.expand(to: vertex.position) }
                parts.append(DimensionalPart(
                    id: state.partID, object: object(SIMD3(0.95, 0.95, 0.95)), mesh: mesh, revision: revision
                ))
            default:
                continue
            }
        }

        // The mates: what each end of each is, on the model as it now is,
        // and how each stands with the others where the things now are.
        let mated = features.contains(where: { $0.isMate && !$0.isSuppressed })
        if mated || !seats.isEmpty {
            let context = MateContext(
                document: document, known: document.things, partOf: document.partOf, bodyOf: document.bodyMembership,
                instances: instances, frames: frames
            )
            // A body begun on a face of something else stands on that face:
            // its origin is kept in the face's plane, as a mate would keep
            // it (`MateEnds`, under the sketch's own id; `Seats`). What it
            // is built from is on the face wherever the body's origin is,
            // so this moves nothing that is seen: it says where the body is.
            for body in document.bodies where !seats.isEmpty {
                let thing = Thing.body(body.base)
                guard let base = byID[body.base], !base.isSuppressed, !later.contains(body.base),
                      let first = base.inputs.first, let seat = seats[first], context.bodyOf[first] == body.base,
                      context.known.thing(of: body.base) == thing, !context.known.movesByOwnPlacement(thing)
                else { continue }
                let scope = context.known.scope(of: thing)
                let target = context.known.thing(holding: seat.on, in: scope)
                guard target != thing else { continue }
                let stands = frames[seat.on] ?? .identity
                let across = (target.map { context.known.standing(of: $0) } ?? context.known.interior(of: scope)).inverse
                    .then(stands)
                // The body's origin dropped onto the face, in the body's
                // own coordinates: where it has to come to.
                let own = context.known.standing(of: thing).inverse.then(stands)
                let normal = simd_normalize(own.rotation.act(seat.normal))
                evaluation.mates[first] = MateEnds(
                    held: thing, target: target, own: .point(normal * simd_dot(own.place(seat.origin), normal)),
                    onto: .plane(origin: across.place(seat.origin), normal: across.rotation.act(seat.normal)),
                    size: entries[body.tip]?.info?.diagonal ?? 0
                )
            }
            for feature in features where mated && !feature.isSuppressed && !later.contains(feature.id) {
                guard case let .mate(mate) = feature.kind, var state = evaluation.states[feature.id], state.error == nil
                else { continue }
                do {
                    evaluation.mates[feature.id] = try mateEnds(
                        mate, of: feature, tip: tip(of:before:), datums: datums, context: context, state: &state
                    )
                } catch {
                    state.error = Self.sentence(error.localizedDescription)
                }
                evaluation.states[feature.id] = state
            }
            let settled = document.settling(with: evaluation.mates)
            evaluation.freedom = settled.freedom
            for (id, standing) in settled.standings {
                evaluation.states[id]?.mate = standing
                if let problem = standing.problem { evaluation.states[id]?.error = problem }
            }
        }

        taken = taken.filter { takenNow.contains($0.key) }
        // What each solid drawn is, for measuring it: see `PartSource`.
        for (partID, stood) in standing {
            guard let entry = entries[stood.feature], entry.solid != nil else { continue }
            evaluation.partSources[partID] = PartSource(
                feature: stood.feature, placement: stood.frame, info: entry.info, topology: entry.topology
            )
        }
        sketchPlanes = evaluation.states.compactMapValues(\.plane)
        solvedSketches = evaluation.states.compactMapValues(\.sketch)
        foundDatums = evaluation.states.compactMapValues(\.datum)
        evaluation.model = DimensionalModel(
            fileName: fileName,
            mesh: DimensionalMesh(vertices: [], indices: []),
            bounds: bounds,
            objects: parts.map(\.object),
            parts: parts,
            warnings: warnings
        )
        return evaluation
    }

    static let defaultColor = SIMD3<Float>(0.72, 0.76, 0.82)

    /// Which of a study's bodies each part is, numbered from one as the
    /// study's `shades(of:body:)` takes them, as the study is drawn on the
    /// parts when it is open: a part shown by an instance is the instance's
    /// body, and a section's face, where `caps` says, its solid's.
    private func studyBodies(
        of parts: [DimensionalPart], places: [UUID: Int], shown: [Int: Int], featureIDs: [Int: UUID], caps: Bool
    ) -> [Int: Int] {
        var found = [Int: Int]()
        for part in parts where !part.isSketch && !part.isThermalSlice && (caps || !part.isSectionCap) {
            let solid = part.isSectionCap ? capSolids[part.id] ?? part.id : part.id
            if let place = shown[solid] ?? featureIDs[solid].flatMap({ places[$0] }) { found[part.id] = place + 1 }
        }
        return found
    }

    /// What `arrivals` is told of a solid: its box where `frame` puts it,
    /// and its mesh once drawn, as built, with `frame` as its placement.
    /// The mesh is not moved: the finished model draws it as built under
    /// the same revision and stands it by its placement, and a mesh that
    /// came already moved would be kept by what drew it and moved again.
    private static func arrival(
        of feature: Feature, partID: Int, color: SIMD3<Float>, info: SolidInfo, mesh: DimensionalMesh?,
        frame: Placement?, revision: UInt64
    ) -> BuildArrival {
        let box = frame.map { info.placed(by: $0) } ?? info
        var arrival = BuildArrival(
            feature: feature.id, partID: partID, label: feature.label, color: color,
            low: SIMD3<Float>(box.min), high: SIMD3<Float>(box.max), mesh: mesh, revision: revision
        )
        if let mesh, let frame, !frame.isIdentity {
            arrival.placement = frame.matrix
            if !mesh.vertices.isEmpty { (arrival.low, arrival.high) = mesh.box(placedBy: frame.matrix) }
        }
        return arrival
    }

    /// Does `work` for each of `count` things at once, on as many threads
    /// as there are cores, and gives back what each made, in their order.
    private static func together<T>(_ count: Int, _ work: (Int) -> T) -> [T] {
        [T](unsafeUninitializedCapacity: count) { buffer, initialized in
            // Each thread writes a place of its own and reads what the
            // caller made safe to read from several, which is for the
            // caller to see to: the compiler is told so.
            let made = Unchecked(value: buffer.baseAddress)
            withoutActuallyEscaping(work) { work in
                let work = Unchecked(value: work)
                DispatchQueue.concurrentPerform(iterations: count) { index in
                    made.value?.advanced(by: index).initialize(to: work.value(index))
                }
            }
            initialized = count
        }
    }

    private struct Unchecked<Value>: @unchecked Sendable {
        let value: Value
    }

    /// Why `feature` did not build, in its own terms where a boolean left
    /// nothing: most often a cut with its base and its tool the wrong way
    /// round.
    private static func reason(_ error: Error, _ feature: Feature) -> String {
        guard error as? KernelError == .nothingLeft, case let .boolean(boolean) = feature.kind else {
            return error.localizedDescription
        }
        return switch boolean.operation {
        case .cut where boolean.tools.count > 1: "Nothing is left: the tools take away all of the base. One of them may be meant as the base: swap them."
        case .cut: "Nothing is left: the tool takes away all of the base. If it is meant the other way round, swap them."
        case .intersect: "Nothing is left: the solids do not overlap."
        case .union: error.localizedDescription
        }
    }

    /// How finely a solid is tessellated. Finer on a small part than on a
    /// large one: a fixed deflection is either wasted on a house or visible
    /// on a watch screw.
    private static func deflection(_ info: SolidInfo?) -> Double {
        Swift.max(0.005, Swift.min(0.5, (info?.diagonal ?? 100) * 2e-4))
    }

    /// What `section` leaves of a drawn solid. The mesh is cut, not the
    /// solid: see `MeshSection`.
    private static func cut(
        _ mesh: DimensionalMesh, low: SIMD3<Double>, high: SIMD3<Double>, by section: SectionPlane,
        color: SIMD3<Float>
    ) -> Cut.Outcome {
        // A plane exactly on a face of the solid — at a round number, where
        // faces tend to be, or a sketch's plane on the face it was started
        // on — would leave that face and the cut fighting over the same
        // place. So the plane sits a hair to the side that is cut away, and
        // the face is whole on the side that is kept.
        let hair = Swift.max(1e-6, simd_length(high - low) * 2e-5)
        let plane = section.moved(by: hair)
        let reach = plane.reach(low: low, high: high)
        if reach.ahead <= 0 { return .whole }
        if reach.behind >= 0 { return .nothing }
        let result = MeshSection.cut(
            mesh, normal: SIMD3<Float>(plane.normal), offset: Float(simd_dot(plane.origin, plane.normal)),
            capColor: SectionPlane.capColor(for: color)
        )
        return .cut(mesh: result.mesh, cap: result.cap)
    }

    /// How many originals a pattern repeats with each transformation: one
    /// for the whole solid, else the features it repeats — or, where it
    /// repeats one pattern, as a MultiTransform's transformations each
    /// repeat the one before, that pattern's originals. Nil for what is no
    /// pattern.
    static func originalCount(of id: UUID, _ byID: [UUID: Feature]) -> Int? {
        let repeating: (sources: [UUID], whole: Bool)
        switch byID[id]?.kind {
        case let .mirrored(p): repeating = (p.sources, p.isWholeSolid)
        case let .linearPattern(p): repeating = (p.sources, p.isWholeSolid)
        case let .polarPattern(p): repeating = (p.sources, p.isWholeSolid)
        case let .scaledPattern(p): repeating = (p.sources, p.isWholeSolid)
        default: return nil
        }
        if repeating.whole { return 1 }
        if repeating.sources.count == 1, byID[repeating.sources[0]]?.isPattern == true {
            return originalCount(of: repeating.sources[0], byID)
        }
        return repeating.sources.count
    }

    /// What building one feature means: the text that stands for it in the
    /// cache, and the kernel calls themselves.
    private static func plan(
        _ feature: Feature, inputs: [(UUID, Entry)], byID: [UUID: Feature], reframed: [UUID: Placement] = [:],
        attached: [UUID: Feature] = [:]
    ) throws -> (key: String, work: () throws -> Built) {
        func solid(_ index: Int) throws -> KernelSolid {
            guard inputs.indices.contains(index), let solid = inputs[index].1.solid else {
                throw KernelError("It needs a solid to work on.")
            }
            return solid
        }
        func single(_ operation: [String: Any], _ solids: [KernelSolid] = []) -> (String, () throws -> Built) {
            let json = Kernel.encode(operation)
            return (json, { Built(solid: try Kernel.run(json: json, inputs: solids)) })
        }
        /// A swept solid, then joined to, cut from or met with the target.
        func swept(
            _ operation: [String: Any], _ combine: SolidOperation, target: KernelSolid?,
            measuring: [KernelSolid] = []
        ) throws -> (String, () throws -> Built) {
            let json = Kernel.encode(operation)
            guard let name = combine.kernelName else {
                return (json, {
                    let solid = try Kernel.run(json: json, inputs: measuring)
                    return Built(solid: solid, tool: Tool(solid))
                })
            }
            guard let target else { throw KernelError("\(combine.title) needs a solid to work on.") }
            return (json + "+" + name, {
                let tool = Tool(try Kernel.run(json: json, inputs: measuring))
                return Built(solid: try tool.combined(name, with: target), tool: tool)
            })
        }
        /// Each feature after the first input done again: what it swept,
        /// taken through each of `moves` in turn, and joined to or cut from
        /// the solid the way the original was. Of a Mirrored or a pattern,
        /// what it repeated and every copy it made are done again, so that
        /// one pattern of another repeats the copies too, as FreeCAD's
        /// MultiTransform does.
        ///
        /// Each copy's faces carry a name of this feature's as well as
        /// their own, `Pattern.copy2`, which is what tells a copy of a
        /// face from the face and from the other copies of it.
        /// With `whole`, what is repeated is the whole solid: each copy is
        /// joined to it.
        /// What a pattern repeats, as what each does to the solid: the
        /// whole solid it is on, or each feature it repeats, or every
        /// original and copy of a pattern it repeats.
        func originals(whole: Bool) throws -> [Step] {
            let target = try solid(0)
            var steps = whole ? [Step(tool: Tool(target), operation: "union")] : []
            // A datum it turns about, runs along or mirrors in is among
            // its inputs, and is not repeated.
            for (id, entry) in inputs.dropFirst() where !whole && byID[id]?.isDatum != true {
                let source = byID[id]
                switch source?.kind {
                case .mirrored, .linearPattern, .polarPattern, .scaledPattern:
                    guard !entry.steps.isEmpty else {
                        throw KernelError("\(source?.label ?? "A pattern") made nothing to repeat.")
                    }
                    steps += entry.steps
                    continue
                default:
                    break
                }
                let operation: SolidOperation? = switch source?.kind {
                case let .extrude(extrude): extrude.operation
                case let .revolve(revolve): revolve.operation
                case let .helix(helix): helix.operation
                case .hole: .cut
                case let .sweep(sweep): sweep.operation
                case let .loft(loft): loft.operation
                default: nil
                }
                guard let operation, let tool = entry.tool else {
                    throw KernelError("\(source?.label ?? "A feature") is not a pad, pocket, revolution, groove, helix, hole, sweep, loft or pattern, so there is nothing of it to repeat.")
                }
                steps.append(Step(tool: tool, operation: operation.kernelName ?? "union"))
            }
            guard !steps.isEmpty else { throw KernelError("It has no feature to repeat.") }
            return steps
        }
        func repeated(_ moves: [[String: Any]], whole: Bool = false) throws -> (String, () throws -> Built) {
            let target = try solid(0)
            let steps = try originals(whole: whole)
            guard !moves.isEmpty else { throw KernelError("It makes no copies.") }
            let key = moves.map(Kernel.encode).joined(separator: ";") + "+"
                + steps.map(\.operation).joined(separator: ",")
            return (key, {
                var result = target
                var made = steps
                // Copies joined or cut the same way, one after another, go
                // to the kernel together: it cuts those that stand apart in
                // one operation (springrep's `difference_all`), where each
                // on its own is cut from a solid with every hole before it
                // already in it, and a grid of holes takes the square of
                // their number to build. A run ends where the next copy is
                // done another way, so the order is as it was wherever it
                // matters: a pattern of a pocket and a boss alternates, and
                // is built a copy at a time as before.
                var run: (operation: String, parts: [KernelSolid])?
                func combineRun() throws {
                    guard let waiting = run else { return }
                    result = try Kernel.run(["op": waiting.operation], inputs: [result] + waiting.parts)
                    run = nil
                }
                for move in moves {
                    for step in steps {
                        let copy = try step.tool.mapped { try Kernel.run(move, inputs: [$0]) }
                        if run?.operation != step.operation {
                            try combineRun()
                            run = (step.operation, [])
                        }
                        run?.parts += copy.parts
                        made.append(Step(tool: copy, operation: step.operation))
                    }
                }
                try combineRun()
                return Built(solid: result, steps: made)
            })
        }
        /// The numbers the kernel takes the faces `references` mean on
        /// `solid` by. One that means none is an error.
        func faces(_ references: [FaceReference], on solid: KernelSolid) throws -> [Int] {
            let topology = try Kernel.topology(solid)
            var ids = [Int]()
            for reference in references {
                let found = topology.resolve(reference).numbers.compactMap(topology.kernelID(ofFace:))
                guard !found.isEmpty else {
                    throw KernelError("the solid has no face named \(reference.title)")
                }
                for id in found where !ids.contains(id) { ids.append(id) }
            }
            return ids
        }
        /// A blend as it is built on `solid`: the faces it takes whole said
        /// as the edges round them there. What is of edges counted out —
        /// each its own size, a size that runs along one, a corner set
        /// back — is not of whole faces, whose edges are however many the
        /// face then has.
        func whole(_ blend: Feature.Blend, on solid: KernelSolid) throws -> Feature.Blend {
            guard !blend.faces.isEmpty else { return blend }
            if blend.sizes != nil {
                throw KernelError("A size for each edge is of edges listed one by one, not of whole faces.")
            }
            if blend.endSize != nil {
                throw KernelError("A size that runs along its edge is of one edge, not of a whole face.")
            }
            if blend.setback != nil {
                throw KernelError("A set-back fillet rounds the three edges at one corner, not a whole face.")
            }
            let topology = try Kernel.topology(solid)
            for face in blend.faces where topology.resolve(face).isLost {
                throw KernelError("the solid has no face named \(face.title)")
            }
            let built = blend.resolved(on: topology)
            guard !built.edges.isEmpty else {
                throw KernelError(blend.faces.count == 1
                    ? "\(blend.faces[0].title) has no edge with a face beside it."
                    : "Its faces have no edge with a face beside them.")
            }
            return built
        }
        /// The edges of a blend as the kernel takes them: by their two
        /// names where every one of them is two names and no more, which
        /// the kernel finds itself, and otherwise each by the faces that
        /// meet there.
        ///
        /// Each says what the face put along it is to be called, which is
        /// by the faces it lies between and not by its place in the list.
        func edges(_ blend: Feature.Blend, on solid: KernelSolid) throws -> [[String: Any]] {
            let keys = blend.faceKeys
            if blend.edges.allSatisfy(\.isPlain) {
                return zip(blend.edges, keys).map { edge, key in
                    var spec = edge.kernel
                    spec["as"] = key
                    return spec
                }
            }
            let topology = try Kernel.topology(solid)
            return try zip(blend.edges, keys).map { edge, key in
                let between = topology.meetings(of: edge).compactMap { meeting -> [Int]? in
                    guard let a = topology.kernelID(ofFace: meeting.a), let b = topology.kernelID(ofFace: meeting.b)
                    else { return nil }
                    return [a, b]
                }
                guard !between.isEmpty else {
                    throw KernelError("the solid has no edge where \(edge.a.title) meets \(edge.b.title)")
                }
                var spec = edge.kernel
                spec["between"] = between
                spec["as"] = key
                return spec
            }
        }
        /// The sketch `id`, where this feature sees it; with something to
        /// sweep in it, unless `swept` is false.
        func sketch(_ id: UUID, swept: Bool = true) throws -> Feature.Sketch {
            // A binder of a sketch is the sketch, where the binder puts it.
            guard let sketch = Feature.Binder.sketch(id, lookup: { attached[$0] ?? byID[$0] }) else {
                throw KernelError("Its profile is not a sketch.")
            }
            guard !swept || !sketch.segments.isEmpty else { throw KernelError("Its sketch is empty.") }
            // One drawn in another part, where this feature sees it.
            if let across = reframed[id] {
                var sketch = sketch
                sketch.plane = across.then(sketch.plane)
                return sketch
            }
            return sketch
        }

        switch feature.kind {
        case let .box(box):
            return single([
                "op": "block", "frame": box.corner.frame,
                "size": [box.length, box.width, box.height], "name": feature.name,
            ])
        case let .cylinder(cylinder):
            return single([
                "op": "cylinder", "frame": cylinder.base.frame,
                "radius": cylinder.radius, "height": cylinder.height, "name": feature.name,
            ])
        case let .sphere(sphere):
            return single([
                "op": "sphere", "frame": sphere.placement.frame, "radius": sphere.radius, "name": feature.name,
            ])
        case let .cone(cone):
            return single([
                "op": "cone", "frame": cone.base.frame, "bottom": cone.bottomRadius,
                "top": cone.topRadius, "height": cone.height, "name": feature.name,
            ])
        case let .torus(torus):
            return single([
                "op": "torus", "frame": torus.placement.frame, "major": torus.majorRadius,
                "minor": torus.minorRadius, "name": feature.name,
            ])
        case let .wedge(wedge):
            return single([
                "op": "wedge", "frame": wedge.placement.frame,
                "min": [wedge.xMin, wedge.yMin, wedge.zMin], "max": [wedge.xMax, wedge.yMax, wedge.zMax],
                "top_min": [wedge.x2Min, wedge.z2Min], "top_max": [wedge.x2Max, wedge.z2Max], "name": feature.name,
            ])
        case let .ellipsoid(ellipsoid):
            return single([
                "op": "ellipsoid", "frame": ellipsoid.placement.frame,
                "radii": [ellipsoid.xRadius, ellipsoid.yRadius, ellipsoid.zRadius], "name": feature.name,
            ])
        case let .polyhedron(solid):
            guard solid.edge > 1e-9 else { throw KernelError("Its edge has to be longer than nothing.") }
            return single([
                "op": "polyhedron", "frame": solid.placement.frame, "points": solid.corners.map(\.array),
                "faces": solid.faces, "name": feature.name,
            ])
        case let .fastener(fastener) where fastener.holes != nil:
            // In every hole a Hole feature drilled, sized by it, on the solid
            // it drilled as that is by now, handed to it last.
            guard let name = fastener.holes?.hole,
                  let drilled = byID.values.first(where: { if case .hole = $0.kind { $0.name == name } else { false } }),
                  case let .hole(hole) = drilled.kind
            else { throw KernelError("There is no Hole feature named \(Feature.shortName(fastener.holes?.hole ?? "")) for it to go in.") }
            let drawn = try sketch(hole.sketch, swept: false)
            let mouths = Feature.Hole.centers(in: drawn).map { drawn.plane.place(SIMD3($0.x, $0.y, 0)) }
            guard !mouths.isEmpty else { throw KernelError("\(name) drills no holes.") }
            let into = (hole.isReversed ? 1.0 : -1.0) * drawn.plane.zAxis
            // Where the holes come out matters only to a nut not told its depth.
            let solid = inputs.last?.1.solid
            let needsExit = fastener.holes?.nut != nil && fastener.holes?.nut?.depth == nil
            _ = try fastener.stack(in: hole, exit: needsExit ? 0 : nil)
            let key = "fasten:" + Kernel.encode([
                "fastener": String(describing: fastener), "hole": String(describing: hole),
                "mouths": mouths.map(\.array), "into": into.array, "name": feature.name,
            ])
            return (key, {
                var exits = [Double?](repeating: nil, count: mouths.count)
                var mouths = mouths
                if needsExit || hole.startsAtEntry, let solid {
                    let (mesh, topology) = try Kernel.mesh(solid)
                    let own = Set(Set(mesh.vertices.map(\.faceID)).filter { topology.reference(toFace: Int($0))?.source == name })
                    if hole.startsAtEntry {
                        mouths = hole.mouths(under: mouths, into: into, mesh: mesh, isOwn: own.contains)
                    }
                    if needsExit { exits = hole.exits(mouths: mouths, into: into, mesh: mesh, isOwn: own.contains) }
                }
                var made: KernelSolid?
                for (index, mouth) in mouths.enumerated() {
                    for item in try fastener.stack(in: hole, exit: exits[index]) {
                        let facing = item.facesIn ? into : -into
                        let turned = EdgeCircle(center: mouth, normal: facing, radius: 1).seat.rotation
                        let at = Placement(position: mouth + into * item.depth, rotation: turned)
                        let piece = try Feature.Fastener.solid(of: try item.fastener.operations(name: feature.name, placement: at))
                        made = try made.map { try Kernel.run(["op": "union"], inputs: [$0, piece]) } ?? piece
                    }
                }
                guard let made else { throw KernelError("It puts nothing in \(name)'s holes.") }
                return Built(solid: made)
            })
        case let .fastener(fastener):
            // Seated, it stands where its edge is on the solid handed to it
            // last, which is found when it is built: the key says what it
            // is and what it sits on, and the solid's revision follows.
            let steps = try fastener.operations(name: feature.name, placement: fastener.placement)
            var key = "fastener:" + steps.map { ($0.combine ?? "") + Kernel.encode($0.operation) }.joined(separator: "|")
            if let seat = fastener.seat {
                key += "|seat:\(seat.solid):\(seat.edge.title):\(seat.offset):\(seat.isFlipped):\(seat.angle)"
            }
            let on = fastener.seat == nil ? nil : inputs.last?.1.solid
            return (key, { Built(solid: try fastener.build(name: feature.name, on: on)) })
        case let .lens(lens):
            let key = Kernel.encode([
                "op": "lens", "frame": lens.placement.frame, "front": lens.front.key, "back": lens.back.key,
                "thickness": lens.thickness, "diameter": lens.diameter, "name": feature.name,
            ])
            return (key, { Built(solid: try lens.build(name: feature.name)) })
        case let .cylinderLens(lens):
            let key = Kernel.encode([
                "op": "cylinderLens", "frame": lens.placement.frame, "front": lens.front.key, "back": lens.back.key,
                "thickness": lens.thickness, "height": lens.height, "length": lens.length, "along": lens.along.rawValue,
                "name": feature.name,
            ])
            return (key, { Built(solid: try lens.build(name: feature.name)) })
        case .source, .detector:
            // Nothing to build: what they do is done once the model is.
            return ("optical:\(feature.kind.hashValue)", { Built() })
        case .thermal, .heat, .structural:
            return ("thermal:\(feature.kind.hashValue)", { Built() })
        case .part:
            // Holds things; builds nothing.
            return ("part", { Built() })
        case .emptyBody:
            // Nothing is made in it yet.
            return ("emptyBody", { Built() })
        case .instance:
            // Shows what is built already, once the model is put together.
            return ("instance", { Built() })
        case .decal:
            // Nothing to build: it is laid on its solid once that is drawn.
            return ("decal", { Built() })
        case .note:
            // Text: nothing to build.
            return ("note", { Built() })
        case .mate:
            // Builds nothing: its ends are found once everything is built.
            return ("mate", { Built() })
        case let .datum(datum):
            // Nothing for the kernel to do: it was found from its
            // references before this, and is keyed on where, so that what
            // is built on it is built again when it moves.
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            let key = (try? encoder.encode(datum.found)).map { String(decoding: $0, as: UTF8.self) } ?? ""
            return ("datum:" + key, { Built() })
        case let .sketch(sketch):
            // Nothing for the kernel to do: a sketch is the input of a sweep.
            // Its keys in one order always: left to the encoder they come
            // in whatever order its tables happen to hold them, and a sketch
            // that looked changed had everything swept from it built again.
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            let key = (try? encoder.encode(sketch)).map { String(decoding: $0, as: UTF8.self) } ?? ""
            return ("sketch:" + key, { Built() })

        case let .extrude(extrude):
            let profile = try sketch(extrude.sketch)
            let target = extrude.operation == .new ? nil : try solid(1)
            // A way of its own: lengths stay heights above the sketch plane,
            // the way taken to the side the normal points to, and lengths
            // along it made heights.
            var reversed = extrude.isReversed
            var slant: SIMD3<Double>?
            var scale = 1.0
            if let direction = extrude.direction {
                let size = simd_length(direction)
                guard size > 1e-12 else { throw KernelError("Its direction has no length.") }
                let along = simd_dot(direction / size, profile.plane.zAxis)
                guard abs(along) > 1e-6 else { throw KernelError("Its direction lies in the sketch's plane.") }
                if along < 0 { reversed.toggle() }
                if abs(along) < 1 - 1e-12 { slant = direction / size * (along < 0 ? -1 : 1) }
                if extrude.isLengthAlongDirection { scale = abs(along) }
            }
            var base: [String: Any] = [
                "op": "extrude", "segments": try profile.kernelSegments(regions: extrude.regions), "frame": profile.plane.frame,
                "name": feature.name,
            ]
            if let slant { base["slant"] = slant.array }
            // Up to a face it may run along a way of its own, which the
            // kernel follows to the face; its sides do not lean.
            if extrude.extent.isUpTo, extrude.taper != 0 || extrude.taperBehind != 0 {
                throw KernelError("Up to a face, it has straight sides: take off its taper.")
            }
            // Its second side: the length behind, or an extent of its own.
            let second = extrude.isSymmetric ? nil : extrude.extentBehind
            if second?.isUpTo == true, extrude.taper != 0 || extrude.taperBehind != 0 {
                throw KernelError("Its second side up to a face, it has straight sides: take off its taper.")
            }
            // Where it starts: its sketch's plane, or a face or a plane in
            // its place, and its offset on from there the way it runs. One
            // parallel to the sketch is a height the sketch is moved to,
            // along the way the sweep takes; one tilted to it the kernel
            // cuts both ends of the sweep to.
            let normal = profile.plane.zAxis
            let ahead = (reversed ? -1 : 1) * extrude.startOffset * scale
            var height = ahead
            // A start tilted to the sketch: a point of it, its normal, and
            // how squarely that faces the sketch's.
            var tilted: (origin: SIMD3<Double>, normal: SIMD3<Double>, facing: Double)?
            if extrude.startPlane == nil, extrude.startFace != nil || extrude.startDatum != nil {
                throw KernelError("The \(extrude.startFace == nil ? "plane" : "face") it starts at was not found.")
            }
            if let start = extrude.startPlane {
                let size = simd_length(start.normal)
                guard size > 1e-12 else { throw KernelError("The plane it starts at has no normal.") }
                let facing = simd_dot(start.normal / size, normal)
                guard abs(facing) > 1e-6 else {
                    throw KernelError("What it starts at is square to its sketch's plane, so the sketch never reaches it.")
                }
                let above = simd_dot(start.origin - profile.plane.position, start.normal / size) / facing
                if abs(facing) > 1 - 1e-9 {
                    height += above
                } else {
                    guard slant == nil, extrude.taper == 0, extrude.taperBehind == 0 else {
                        throw KernelError("Starting at a face or a plane tilted to its sketch, it runs square to the sketch with straight sides: take off its taper and its direction.")
                    }
                    height = 0
                    tilted = (start.origin + normal * ahead, start.normal / size, facing)
                    base["start"] = ["o": (start.origin + normal * ahead).array, "n": (start.normal / size).array]
                }
            }
            var startsAt = profile.plane
            if height != 0 {
                startsAt.position += (slant.map { $0 / simd_dot($0, normal) } ?? normal) * height
                base["frame"] = startsAt.frame
            }
            // How far the second side goes, the other way from there: its
            // length, or past the far side of the solid, or to a face, which
            // the kernel is told of: one named is a plane found already, one
            // to find is looked for on the solid built on.
            var behind = extrude.lengthBehind * scale
            var secondOn: KernelSolid?
            switch second {
            case nil, .length:
                break
            case .toShape:
                throw KernelError("Its second side goes a length, through all or up to a face.")
            case .throughAll:
                guard let info = inputs.last?.1.info, extrude.operation != .new else {
                    throw KernelError("Through All needs a solid to pass through.")
                }
                behind = simd_length((info.min + info.max) / 2 - startsAt.position) + info.diagonal + 1
            case .toFirst, .toLast:
                guard let target else {
                    throw KernelError("Up to the \(second == .toFirst ? "first" : "last") face needs a solid to go up to.")
                }
                base["behind_up_to"] = second == .toFirst ? "first" : "last"
                base["behind_offset"] = extrude.offsetBehind
                base["reversed"] = reversed
                secondOn = target
            case .toFace:
                guard let plane = extrude.behindPlane else {
                    throw KernelError("The face its second side goes up to was not found.")
                }
                let size = simd_length(plane.normal)
                guard size > 1e-12 else { throw KernelError("The face its second side goes up to has no normal.") }
                // Beneath the face, into the solid it bounds.
                base["behind"] = [
                    "o": (plane.origin - plane.normal / size * extrude.offsetBehind).array, "n": (plane.normal / size).array,
                ]
                base["reversed"] = reversed
            case .toPlane:
                guard let plane = extrude.behindPlane else {
                    throw KernelError("The plane its second side goes up to was not found.")
                }
                let size = simd_length(plane.normal)
                guard size > 1e-12 else { throw KernelError("The plane its second side goes up to has no normal.") }
                // Its offset is on past the plane, which the kernel works
                // out the way of.
                base["behind"] = ["o": plane.origin.array, "n": (plane.normal / size).array]
                base["behind_offset"] = extrude.offsetBehind
                base["reversed"] = reversed
            }
            let length: Double
            switch extrude.extent {
            case let .length(value):
                length = value * scale
            case .throughAll:
                // Past the far side of the solid from wherever it starts.
                guard let info = inputs.last?.1.info, extrude.operation != .new else {
                    throw KernelError("Through All needs a solid to pass through.")
                }
                let center = (info.min + info.max) / 2
                if let tilted {
                    // From the tilted start, over as much of the sketch as
                    // lies under the solid, to past the solid's far side.
                    let over = simd_dot(center - profile.plane.position, normal)
                    let begun = simd_dot(tilted.origin - (center - normal * over), tilted.normal) / tilted.facing
                    let slope = (1 - tilted.facing * tilted.facing).squareRoot() / abs(tilted.facing)
                    length = abs(over - begun) + info.diagonal * (1 + slope) + 1
                } else {
                    length = simd_length(center - startsAt.position) + info.diagonal + 1
                }
            case let .toFace(face):
                // The kernel finds the face and how far away it is. The
                // solid it is on is the last input: the one built on, or
                // for a solid of its own the one the face is named after.
                guard inputs.count > 1, let on = inputs.last?.1.solid else {
                    throw KernelError("Up to a face needs the solid the face is on.")
                }
                base["from"] = extrude.isSymmetric ? 0 : -Swift.max(behind, 0)
                base["to"] = 0
                base["until"] = try faces([face], on: on)[0]
                base["offset"] = extrude.offset
                // Symmetric, it goes as far the other way: to the face
                // mirrored in where it starts, as FreeCAD's does.
                if extrude.isSymmetric { base["mirrored"] = true }
                // A second side's face is looked for on the solid built on,
                // which is not always the one the first side's face is on.
                if secondOn != nil { base["behind_on"] = 1 }
                return try swept(base, extrude.operation, target: target, measuring: [on] + (secondOn.map { [$0] } ?? []))
            case .toFirst, .toLast:
                // The face is the kernel's to find, on the solid built on.
                guard let target else {
                    throw KernelError("Up to the \(extrude.extent == .toFirst ? "first" : "last") face needs a solid to go up to.")
                }
                base["from"] = extrude.isSymmetric ? 0 : -Swift.max(behind, 0)
                base["to"] = 0
                base["up_to"] = extrude.extent == .toFirst ? "first" : "last"
                base["reversed"] = reversed
                base["offset"] = extrude.offset
                if extrude.isSymmetric { base["mirrored"] = true }
                return try swept(base, extrude.operation, target: target, measuring: [target])
            case .toPlane:
                // Up to a plane that is no face: the kernel cuts the sweep
                // off at it, whichever side of the sketch it lies.
                guard let plane = extrude.endPlane else { throw KernelError("The plane it goes up to was not found.") }
                let size = simd_length(plane.normal)
                guard size > 1e-12 else { throw KernelError("The plane it goes up to has no normal.") }
                base["from"] = extrude.isSymmetric ? 0 : -Swift.max(behind, 0)
                base["to"] = 0
                base["end"] = ["o": plane.origin.array, "n": (plane.normal / size).array]
                base["offset"] = extrude.offset
                if extrude.isSymmetric { base["mirrored"] = true }
                return try swept(base, extrude.operation, target: target, measuring: secondOn.map { [$0] } ?? [])
            case .toShape:
                // Up to the solid itself, whatever faces it has there: the
                // kernel sweeps until it first crosses the solid's boundary,
                // into it to be joined, out of its material to be cut.
                guard let target else { throw KernelError("Up to the shape needs a solid to go up to.") }
                guard second == nil, !extrude.isSymmetric else {
                    throw KernelError("Up to the shape, it goes one way, with at most a length the other way: make its sides one-sided, or its second side a length.")
                }
                base["from"] = -Swift.max(behind, 0)
                base["to"] = 0
                base["up_to_solid"] = true
                base["out_of"] = extrude.operation == .cut
                base["reversed"] = reversed
                return try swept(base, extrude.operation, target: target, measuring: [target])
            }
            var range: (from: Double, to: Double)
            // Behind the plane and ahead of it, in radians.
            var taper = (from: extrude.taperBehind, to: extrude.taper)
            if extrude.isSymmetric {
                range = extrude.extent == .throughAll ? (-length, length) : (-length / 2, length / 2)
                taper.from = extrude.taper
            } else {
                range = (-behind, length)
            }
            if reversed {
                range = (-range.to, -range.from)
                taper = (taper.to, taper.from)
            }
            // A second side up to a face has a length the kernel finds.
            guard second?.isUpTo == true || range.to - range.from > 1e-9 else { throw KernelError("Its length is zero.") }
            base["from"] = range.from
            base["to"] = range.to
            if taper.from != 0 || taper.to != 0 {
                // Along a way of its own the sides lean by the taper for each
                // unit run along that way, as FreeCAD's do. The kernel drafts
                // the square sweep and then slants it, so it is told the lean
                // for each unit of height.
                func drafted(_ degrees: Double) -> Double {
                    let angle = degrees * .pi / 180
                    guard let slant else { return angle }
                    return atan(tan(angle) / abs(simd_dot(slant, normal)))
                }
                base["taper"] = [drafted(taper.from), drafted(taper.to)]
            }
            return try swept(base, extrude.operation, target: target, measuring: secondOn.map { [$0] } ?? [])

        case let .revolve(revolve):
            let profile = try sketch(revolve.sketch)
            let target = revolve.operation == .new ? nil : try solid(1)
            var origin = profile.plane.position
            var direction: SIMD3<Double>
            switch revolve.axis {
            case .sketchX: direction = profile.plane.xAxis
            case .sketchY: direction = profile.plane.yAxis
            case let .line(lineOrigin, lineDirection):
                origin = lineOrigin
                direction = lineDirection
            case .datum:
                // Taken from the datum before this, where it built.
                throw KernelError("Its axis is a datum that did not build.")
            }
            if revolve.isReversed { direction = -direction }
            if let upTo = revolve.upTo {
                guard !revolve.isSymmetric, revolve.angleBehind == 0 else {
                    throw KernelError("Up to a face, it turns one way from its sketch: take off Symmetric and its angle behind.")
                }
                var base: [String: Any] = [
                    "op": "revolve", "segments": try profile.kernelSegments(regions: revolve.regions), "frame": profile.plane.frame,
                    "origin": origin.array, "dir": direction.array, "name": feature.name,
                ]
                switch upTo {
                case let .face(face):
                    // The kernel finds the face and the angle to it, on the
                    // solid handed last: the one built on, or for a solid of
                    // its own the one the face is named after.
                    guard inputs.count > 1, let on = inputs.last?.1.solid else {
                        throw KernelError("Up to a face needs the solid the face is on.")
                    }
                    base["until"] = try faces([face], on: on)[0]
                    return try swept(base, revolve.operation, target: target, measuring: [on])
                case .first, .last:
                    guard let target else {
                        throw KernelError("Up to the \(upTo == .first ? "first" : "last") face needs a solid to go up to.")
                    }
                    base["up_to"] = upTo == .first ? "first" : "last"
                    base["out_of"] = revolve.operation == .cut
                    return try swept(base, revolve.operation, target: target, measuring: [target])
                }
            }
            let angle = Swift.min(abs(revolve.angle), 360) * .pi / 180
            guard angle > 1e-9 else { throw KernelError("Its angle is zero.") }
            // Back from the sketch, in radians: half the angle symmetric, or
            // the angle behind; the whole turn is swept from there.
            var behind = revolve.isSymmetric ? angle / 2 : abs(revolve.angleBehind) * .pi / 180
            if revolve.isSymmetric, revolve.angle >= 360 { behind = 0 }
            let total = Swift.min(revolve.isSymmetric ? angle : angle + behind, 2 * .pi)
            var plane = profile.plane
            if behind > 1e-12, total < 2 * .pi - 1e-9 {
                // Turn the sketch plane back about the axis, then sweep the
                // whole of it from there.
                let back = simd_quatd(angle: -behind, axis: simd_normalize(direction))
                plane = Placement(
                    position: origin + back.act(plane.position - origin),
                    rotation: back * plane.rotation
                )
            }
            return try swept([
                "op": "revolve", "segments": try profile.kernelSegments(regions: revolve.regions), "frame": plane.frame,
                "origin": origin.array, "dir": direction.array, "angle": total, "name": feature.name,
            ], revolve.operation, target: target)

        case let .helix(helix):
            let profile = try sketch(helix.sketch)
            let target = helix.operation == .new ? nil : try solid(1)
            var origin = profile.plane.position
            var direction: SIMD3<Double>
            switch helix.axis {
            case .sketchX: direction = profile.plane.xAxis
            case .sketchY: direction = profile.plane.yAxis
            case let .line(lineOrigin, lineDirection):
                origin = lineOrigin
                direction = lineDirection
            case .datum:
                // Taken from the datum before this, where it built.
                throw KernelError("Its axis is a datum that did not build.")
            }
            guard simd_length(direction) > 1e-12 else { throw KernelError("Its axis has no direction.") }
            guard helix.turns > 1e-9 else { throw KernelError("It makes no turns.") }
            guard helix.pitch >= 0 else { throw KernelError("Its pitch is less than nothing.") }
            // Reversed, it rises the other way and turns the same way about
            // the way it rises.
            if helix.isReversed { direction = -direction }
            return try swept([
                "op": "helix", "segments": try profile.kernelSegments(regions: helix.regions), "frame": profile.plane.frame,
                "origin": origin.array, "dir": direction.array, "pitch": helix.pitch, "turns": helix.turns,
                "left": helix.isLeftHanded, "growth": helix.growth, "name": feature.name,
            ], helix.operation, target: target)

        case let .hole(hole):
            let drawn = try sketch(hole.sketch, swept: false)
            let target = try solid(1)
            // Where to drill: the centers of its circles and arcs, and its
            // points.
            let centers = Feature.Hole.centers(in: drawn)
            guard !centers.isEmpty else { throw KernelError("Its sketch marks nowhere to drill: it has no circle, arc or point.") }
            // Right through: past the far side of the solid from wherever
            // the sketch is.
            var through = 0.0
            if hole.depth == nil {
                guard let info = inputs.last?.1.info else { throw KernelError("Through All needs a solid to pass through.") }
                through = simd_length((info.min + info.max) / 2 - drawn.plane.position) + info.diagonal + 1
            }
            let section = try hole.section(through: through)
            let info = inputs.last?.1.info
            /// What is cut away for the holes at `centers` of `plane`, and a
            /// modeled thread's grooves, cut after them.
            func cuts(_ centers: [SIMD2<Double>], on plane: Placement, _ section: [SIMD2<Double>]) -> [[String: Any]] {
                // Right through, the thread need go no further than the
                // solid does.
                var reach = 0.0
                if let info {
                    let into = (hole.isReversed ? 1.0 : -1.0) * plane.zAxis
                    for center in centers {
                        let at = plane.place(SIMD3(center.x, center.y, 0))
                        for corner in 0..<8 {
                            let point = SIMD3(
                                corner & 1 == 0 ? info.min.x : info.max.x, corner & 2 == 0 ? info.min.y : info.max.y,
                                corner & 4 == 0 ? info.min.z : info.max.z
                            )
                            reach = Swift.max(reach, simd_dot(point - at, into) + 1)
                        }
                    }
                }
                return [[
                    "op": "holes", "frame": plane.frame, "centers": centers.map(\.array),
                    "section": section.map(\.array), "reversed": hole.isReversed, "name": feature.name,
                ]] + hole.threadGrooves(at: centers, on: plane, reach: reach, name: feature.name)
            }
            let fromSketch = cuts(centers, on: drawn.plane, section)
            if hole.startsAtEntry {
                // Where each goes in is found on the solid when it is built:
                // the key says that it is, and the solid's revision follows.
                let key = (fromSketch.map(Kernel.encode) + ["entry", "difference"]).joined(separator: "+")
                return (key, {
                    let entries = try hole.entries(at: centers, on: drawn.plane, of: target)
                    // Those that go in at one depth are cut as one.
                    var groups = [(entry: Feature.Hole.Entry, centers: [SIMD2<Double>])]()
                    for (center, entry) in zip(centers, entries) {
                        guard let entry else { continue }
                        if let at = groups.firstIndex(where: { $0.entry.isAlike(entry) }) {
                            groups[at].centers.append(center)
                        } else {
                            groups.append((entry, [center]))
                        }
                    }
                    guard !groups.isEmpty else { throw KernelError("None of its holes goes into this body.") }
                    let way = (hole.isReversed ? 1.0 : -1.0) * drawn.plane.zAxis
                    let operations = groups.flatMap { group in
                        var plane = drawn.plane
                        plane.position += way * group.entry.depth
                        // Open above its mouth, where the face is not square to it.
                        let open = section.map { $0.y == 0 ? SIMD2($0.x, -group.entry.clear) : $0 }
                        return cuts(group.centers, on: plane, open)
                    }
                    let tool = Tool(parts: try operations.map { try Kernel.run($0, inputs: []) })
                    return Built(solid: try tool.combined("difference", with: target), tool: tool)
                })
            }
            guard fromSketch.count > 1 else { return try swept(fromSketch[0], .cut, target: target) }
            let parts = fromSketch.map(Kernel.encode)
            return ((parts + ["difference"]).joined(separator: "+"), {
                let tool = Tool(parts: try parts.map { try Kernel.run(json: $0, inputs: []) })
                return Built(solid: try tool.combined("difference", with: target), tool: tool)
            })

        case let .sweep(sweep):
            let profile = try sketch(sweep.profile)
            let path = try sketch(sweep.path)
            let target = sweep.operation == .new ? nil : try solid(2)
            return try swept([
                "op": "sweep", "segments": try profile.kernelSegments(regions: sweep.regions), "frame": profile.plane.frame,
                "path": path.segments.map(\.kernel), "path_frame": path.plane.frame, "name": feature.name,
                "twist": sweep.twist * .pi / 180,
            ], sweep.operation, target: target)

        case let .loft(loft):
            guard loft.sections.count >= 2 else { throw KernelError("A loft needs two or more sketches.") }
            let sections = try loft.sections.map { id -> [String: Any] in
                let section = try sketch(id)
                return ["segments": section.segments.map(\.kernel), "frame": section.plane.frame]
            }
            let target = loft.operation == .new ? nil : try solid(loft.sections.count)
            var op: [String: Any] = ["op": "loft", "sections": sections, "ruled": loft.isRuled, "name": feature.name]
            if loft.isDevelopable {
                guard loft.sections.count == 2 else { throw KernelError("A developable loft joins two sketches.") }
                guard loft.apex == nil else { throw KernelError("A developable loft runs on to no point.") }
                op["developable"] = true
            }
            if let apex = loft.apex { op["apex"] = apex.array }
            return try swept(op, loft.operation, target: target)

        case let .boolean(boolean):
            let solids = try inputs.indices.map(solid)
            guard solids.count >= 2 else { throw KernelError("\(boolean.operation.title) needs two solids.") }
            return single(["op": boolean.operation.kernelName], solids)

        case let .fillet(listed):
            let blend = try whole(listed, on: try solid(0))
            guard !blend.edges.isEmpty else { throw KernelError("No edges are picked.") }
            var op: [String: Any] = [
                "op": "fillet", "edges": try edges(blend, on: try solid(0)), "radius": blend.size,
                "name": feature.name,
            ]
            if let sizes = blend.sizes {
                guard sizes.count == blend.edges.count else { throw KernelError("It has a radius for \(sizes.count) edges of \(blend.edges.count).") }
                guard sizes.allSatisfy({ $0 > 1e-9 }) else { throw KernelError("A radius is not more than nothing.") }
                op["radii"] = sizes
            }
            if let end = blend.endSize {
                guard blend.edges.count == 1 else { throw KernelError("A radius that runs along its edge is of one edge.") }
                guard end >= 0 else { throw KernelError("Its radius at the end is less than nothing.") }
                op["radius_to"] = end
            }
            if let rho = blend.rho { op["rho"] = rho }
            if let middle = blend.middleRadius {
                guard middle > 1e-9 else { throw KernelError("Its middle radius is not more than nothing.") }
                op["middle"] = middle
            }
            if let setback = blend.setback {
                guard blend.edges.count == 3 else { throw KernelError("A set-back fillet rounds the three edges at one corner.") }
                guard setback > blend.size else { throw KernelError("Its setback is not more than its radius.") }
                op["setback"] = setback
            }
            return single(op, [try solid(0)])
        case let .chamfer(listed):
            let blend = try whole(listed, on: try solid(0))
            guard !blend.edges.isEmpty else { throw KernelError("No edges are picked.") }
            var op: [String: Any] = [
                "op": "chamfer", "edges": try edges(blend, on: try solid(0)), "distance": blend.size,
                "name": feature.name,
            ]
            if let angle = blend.angle {
                guard angle > 1e-9, angle < 180 - 1e-9 else { throw KernelError("Its angle is not between 0° and 180°.") }
                op["angle"] = angle * .pi / 180
            } else if let second = blend.secondSize {
                guard second > 1e-9 || blend.endSecondSize != nil else { throw KernelError("Its second distance is not more than nothing.") }
                op["second"] = second
            }
            if let sizes = blend.sizes {
                guard sizes.count == blend.edges.count else { throw KernelError("It has a distance for \(sizes.count) edges of \(blend.edges.count).") }
                guard sizes.allSatisfy({ $0 > 1e-9 }) else { throw KernelError("A distance is not more than nothing.") }
                op["distances"] = sizes
            }
            if let end = blend.endSize {
                guard blend.edges.count == 1 else { throw KernelError("A distance that runs along its edge is of one edge.") }
                op["distance_to"] = end
                if let second = blend.endSecondSize { op["second_to"] = second }
            }
            return single(op, [try solid(0)])

        case let .shell(shell):
            guard shell.thickness > 1e-9 else { throw KernelError("Its wall has no thickness.") }
            return single([
                "op": "shell", "faces": try faces(shell.faces, on: try solid(0)), "thickness": shell.thickness,
                "outward": shell.isOutward, "rounded": shell.isRounded, "name": feature.name,
            ], [try solid(0)])

        case let .defeature(defeature):
            guard !defeature.faces.isEmpty else { throw KernelError("It takes off no faces.") }
            return single(["op": "defeature", "faces": try faces(defeature.faces, on: try solid(0))], [try solid(0)])

        case let .offset(offset):
            guard abs(offset.distance) > 1e-9 else { throw KernelError("It is offset by nothing.") }
            return single(["op": "offset", "distance": offset.distance, "name": feature.name], [try solid(0)])

        case let .thicken(thicken):
            guard !thicken.faces.isEmpty else { throw KernelError("No faces are picked.") }
            guard abs(thicken.thickness) > 1e-9 else { throw KernelError("It has no thickness.") }
            return single([
                "op": "thicken", "faces": try faces(thicken.faces, on: try solid(0)), "thickness": thicken.thickness,
            ], [try solid(0)])

        case let .moveFaces(moveFaces):
            guard !moveFaces.faces.isEmpty else { throw KernelError("No faces are picked.") }
            return single([
                "op": "move_faces", "faces": try faces(moveFaces.faces, on: try solid(0)), "distance": moveFaces.distance,
            ], [try solid(0)])

        case let .fullRound(fullRound):
            let picked = try faces(fullRound.faces, on: try solid(0))
            guard picked.count == 3 else {
                throw KernelError("A full round takes three faces, the middle one and one either side; it has \(picked.count).")
            }
            return single([
                "op": "full_round", "faces": picked, "name": feature.name,
            ], [try solid(0)])

        case .surface:
            // The solid goes through untouched; what the feature says is
            // read when the part is drawn.
            let through = try solid(0)
            return ("surface", { Built(solid: through) })

        case let .thread(thread):
            let target = try solid(0)
            guard let face = thread.found else { throw KernelError("Its face was not found.") }
            // Cosmetic, the solid goes through untouched: a drawing says it.
            let steps = try thread.steps(on: face, name: feature.name)
            guard !steps.isEmpty else { return ("thread", { Built(solid: target) }) }
            let key = steps.map { step in step.operation + ":" + step.parts.map(Kernel.encode).joined(separator: "-") }
            return (key.joined(separator: "+"), {
                var solid = target
                for step in steps {
                    var tool = try Kernel.run(step.parts[0], inputs: [])
                    for part in step.parts.dropFirst() {
                        tool = try Kernel.run(["op": "difference"], inputs: [tool, try Kernel.run(part, inputs: [])])
                    }
                    solid = try Kernel.run(["op": step.operation], inputs: [solid, tool])
                }
                return Built(solid: solid)
            })

        case let .draft(draft):
            guard !draft.faces.isEmpty else { throw KernelError("No faces are picked.") }
            guard abs(draft.angle) > 1e-9 else { throw KernelError("Its angle is zero.") }
            guard abs(draft.angle) < 90 else { throw KernelError("Its angle is a right angle or more.") }
            return single([
                "op": "draft", "faces": try faces(draft.faces, on: try solid(0)), "origin": draft.origin.array,
                "pull": draft.pull.array,
                "angle": draft.angle * .pi / 180, "parted": draft.isParted,
            ], [try solid(0)])

        case let .move(move):
            let rotation = simd_double3x3(move.placement.rotation)
            // The kernel takes rows; simd holds columns.
            let rows = (0..<3).map { row in (0..<3).map { rotation[$0][row] } }
            return single(["op": "transform", "rows": rows, "t": move.placement.position.array], [try solid(0)])

        case let .binder(binder):
            // Of a sketch, nothing for the kernel to do: the sketch, where
            // it is put, is what sweeps it are handed (see `sketch`).
            if let placed = Feature.Binder.sketch(feature.id, lookup: { attached[$0] ?? byID[$0] }) {
                let encoder = JSONEncoder()
                encoder.outputFormatting = .sortedKeys
                let key = (try? encoder.encode(placed)).map { String(decoding: $0, as: UTF8.self) } ?? ""
                return ("binder:" + key, { Built() })
            }
            // Of a solid, the solid moved, each face called after the binder
            // as well, which is how a face of it is told to be looked for
            // on it.
            guard inputs.first?.1.solid != nil else {
                throw KernelError("What it refers to is neither a sketch nor a solid.")
            }
            let rotation = simd_double3x3(binder.placement.rotation)
            let rows = (0..<3).map { row in (0..<3).map { rotation[$0][row] } }
            return single([
                "op": "transform", "rows": rows, "t": binder.placement.position.array,
                "tag": "\(feature.name).\(Feature.Binder.face)",
            ], [try solid(0)])

        case let .mirror(mirror):
            return single(
                ["op": "mirror", "origin": mirror.origin.array, "normal": mirror.normal.array], [try solid(0)]
            )

        case let .mirrored(mirrored):
            return try repeated([[
                "op": "mirror", "origin": mirrored.origin.array, "normal": mirrored.normal.array,
                "tag": "\(feature.name).copy1",
            ]], whole: mirrored.isWholeSolid)

        case .linearPattern, .polarPattern:
            let (whole, apart) = switch feature.kind {
            case let .linearPattern(pattern): (pattern.isWholeSolid, pattern.isApart)
            case let .polarPattern(pattern): (pattern.isWholeSolid, pattern.isApart)
            default: (false, false)
            }
            let placed = try feature.copyMoves()
            guard !placed.isEmpty else { throw KernelError("It makes no copies.") }
            // A pattern of bodies builds nothing: its copies are the body
            // shown again where these put it (see `Instances`).
            if apart { return ("copies", { Built() }) }
            let moves = placed.map { copy -> [String: Any] in
                let rotation = simd_double3x3(copy.move.rotation)
                // The kernel takes rows; simd holds columns. A copy is called
                // by its place, so that making the pattern longer leaves the
                // copies there were called what they were.
                let rows = (0..<3).map { row in (0..<3).map { rotation[$0][row] } }
                return [
                    "op": "transform", "rows": rows, "t": copy.move.position.array,
                    "tag": "\(feature.name).copy\(copy.tag)",
                ]
            }
            return try repeated(moves, whole: whole)

        case let .scaledPattern(pattern):
            let target = try solid(0)
            guard pattern.count > 1 else { throw KernelError("It makes no copies.") }
            guard pattern.factor > 1e-9 else { throw KernelError("Its copies would have no size.") }
            // What it grows, a run of steps at a time, each with how much.
            var runs = [(steps: [Step], scale: Double)]()
            if !pattern.isWholeSolid, pattern.sources.count == 1, let source = byID[pattern.sources[0]],
               source.isPattern, let made = inputs.last?.1.steps {
                // A pattern's originals and copies, each original with its
                // copies by one transformation, shared in order into runs
                // of as many transformations as there are factors.
                guard let group = Self.originalCount(of: source.id, byID), group > 0,
                      !made.isEmpty, made.count % group == 0
                else { throw KernelError("\(source.label) made nothing to repeat.") }
                let transformations = made.count / group
                guard transformations % pattern.count == 0 else {
                    throw KernelError(
                        "\(source.label) makes \(transformations), counting the original, which do not share evenly into \(pattern.count) sizes."
                    )
                }
                let run = transformations / pattern.count
                for index in 0..<transformations {
                    runs.append((Array(made[(index * group)..<((index + 1) * group)]), pattern.scale(index / run)))
                }
            } else {
                let steps = try originals(whole: pattern.isWholeSolid)
                runs = (0..<pattern.count).map { (steps, pattern.scale($0)) }
            }
            let key = (pattern.isApart ? "apart+" : "") + "scale \(pattern.factor) \(pattern.count) \(runs.count)+"
                + runs[0].steps.map(\.operation).joined(separator: ",")
            return (key, { [runs] in
                // The originals are in the solid already; of a pattern of
                // bodies they are the body, left as it is, and the solid is
                // the copies alone.
                var result: KernelSolid? = pattern.isApart ? nil : target
                var made = runs[0].steps
                for (index, run) in runs.enumerated().dropFirst() {
                    // About the center of mass of the first in the run: of
                    // the original, where it is now.
                    let center = abs(run.scale - 1) < 1e-12 ? nil : try Kernel.info(run.steps[0].tool.whole()).center
                    for step in run.steps {
                        let copy = try center.map { center in
                            try step.tool.mapped {
                                try Kernel.run([
                                    "op": "scale", "origin": center.array, "factor": run.scale,
                                    "tag": "\(feature.name).copy\(index)",
                                ], inputs: [$0])
                            }
                        } ?? step.tool
                        result = try result.map { try copy.combined(step.operation, with: $0) } ?? copy.whole()
                        made.append(Step(tool: copy, operation: step.operation))
                    }
                }
                return Built(solid: result, steps: made)
            })

        case let .sheet(sheet):
            // A plate: the sketch's outlines swept through the thickness.
            let profile = try sketch(sheet.sketch)
            guard sheet.thickness > 1e-9 else { throw KernelError("The sheet has no thickness.") }
            var range = sheet.isSymmetric ? (-sheet.thickness / 2, sheet.thickness / 2) : (0, sheet.thickness)
            if sheet.isReversed { range = (-range.1, -range.0) }
            return single([
                "op": "extrude", "segments": profile.segments.map(\.kernel), "frame": profile.plane.frame,
                "from": range.0, "to": range.1, "name": feature.name,
            ])

        case let .bend(bend):
            let sheet = try solid(0)
            guard bend.radius >= 0 else { throw KernelError("A bend's radius is not negative.") }
            var edge = bend.edge.kernel
            if !bend.edge.isPlain {
                let topology = try Kernel.topology(sheet)
                let between = topology.meetings(of: bend.edge).compactMap { meeting -> [Int]? in
                    guard let a = topology.kernelID(ofFace: meeting.a), let b = topology.kernelID(ofFace: meeting.b)
                    else { return nil }
                    return [a, b]
                }
                guard !between.isEmpty else {
                    throw KernelError("the solid has no edge where \(bend.edge.a.title) meets \(bend.edge.b.title)")
                }
                edge["between"] = between
            }
            // How far the wall is set back or out, what its length takes in
            // of the bend, and a relief sized by a factor are the kernel's to
            // work out: each goes by the thickness, which it measures at the
            // edge.
            var relief: [String: Any] = [
                "shape": bend.reliefShape.rawValue, "width": bend.reliefWidth, "depth": bend.reliefDepth,
                "least_gap": bend.reliefLeastGap,
            ]
            if let factor = bend.reliefFactor { relief["factor"] = factor }
            return single([
                "op": "bend", "edge": edge, "angle": bend.angle * .pi / 180, "radius": bend.radius,
                "length": Swift.max(bend.length, 0), "length_to": bend.lengthTo.kernel,
                "position": bend.position.kernel, "offset": bend.position == .offset ? bend.offset : 0,
                "gap": [bend.gapStart, bend.gapEnd], "extend": [bend.extendStart, bend.extendEnd],
                "relief": relief, "miter": [bend.miterStart * .pi / 180, bend.miterEnd * .pi / 180],
                "name": feature.name,
            ], [sheet])

        case let .unfold(unfold):
            // The sheet is the solid the face is on, handed in last and
            // left as it is.
            guard let sheet = inputs.last?.1.solid else {
                throw KernelError("Laying flat needs the face of a sheet to start from.")
            }
            let kept = try faces([unfold.face], on: sheet)
            guard kept.count == 1 else {
                throw KernelError("\(unfold.face.title) is \(kept.count) faces: a sheet is laid flat from one.")
            }
            return single(["op": "unfold", "face": kept[0], "k": unfold.kFactor, "name": feature.name], [sheet])

        case let .step(step):
            // The text itself is the operation, so the key is its digest
            // rather than megabytes of it. It goes to the kernel as it is,
            // not in JSON, and only when it has to be read, which for
            // megabytes of an import is on most builds not at all.
            let name = feature.name
            let piece = step.piece
            return ("step:\(step.text.utf8.count):\(Self.digest(of: step.text)):\(name):\(piece ?? "")", {
                Built(solid: try Kernel.step(text: step.text, name: name, piece: piece))
            })

        case let .mesh(mesh):
            // Read, its flat faces found and sewn only when it has to be
            // built, and kept under a digest of the file.
            let name = feature.name
            let digest = SHA256.hash(data: mesh.data).map { String(format: "%02x", $0) }.joined()
            return ("mesh:\(mesh.format.rawValue):\(digest):\(mesh.unit?.rawValue ?? ""):\(name)", {
                let triangles = try MeshTriangles.read(mesh.data, as: mesh.format)
                let faces = try MeshFaces(triangles, scale: mesh.millimeters ?? triangles.unit ?? 1)
                return Built(solid: try Kernel.meshSolid(faces, name: name))
            })
        }
    }

    /// The digests of the STEP texts lately built, the last first. The
    /// pieces of one file are features of their own that share its text,
    /// and are planned at every build: each finds the text here, which for
    /// a text shared is one comparison of where it is kept, rather than
    /// hashing megabytes again for every piece.
    private static let digests = OSAllocatedUnfairLock<[(text: String, digest: Int)]>(initialState: [])

    static func digest(of text: String) -> Int {
        if let known = digests.withLock({ $0.first { $0.text == text }?.digest }) { return known }
        let digest = text.hashValue
        digests.withLock { kept in
            kept.insert((text, digest), at: 0)
            if kept.count > 4 { kept.removeLast() }
        }
        return digest
    }

    /// For each sketch of `sketches`, the solid a face it is attached to
    /// would be looked for on: what the feature of the name given has
    /// become by the time the sketch comes in the history. An import asks,
    /// to find which face a sketch was drawn on.
    ///
    /// The history up to the last of them is built plainly and nothing of
    /// it is kept. A sketch whose solid is in another part gets none.
    static func hosts(of sketches: [UUID: String], in document: DocumentContents) -> [UUID: KernelSolid] {
        let features = document.features
        guard let last = features.lastIndex(where: { sketches[$0.id] != nil }) else { return [:] }
        let byID = Dictionary(features.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let frames = document.frames
        var entries = [UUID: Entry]()
        var found = [UUID: KernelSolid]()
        func resolved(_ id: UUID) -> UUID? {
            var current = id
            while let feature = byID[current], feature.isSuppressed {
                guard let target = feature.target else { return nil }
                current = target
            }
            return byID[current] == nil ? nil : current
        }
        for (index, feature) in features[...last].enumerated() {
            if let name = sketches[feature.id] {
                var tip = features[..<index].first { $0.name == name && !$0.isSketch }?.id
                for later in features[..<index] where tip != nil && !later.isSuppressed
                    && entries[later.id]?.solid != nil && later.inputs.contains(where: { resolved($0) == tip }) {
                    tip = later.id
                }
                if let id = tip.flatMap(resolved), let solid = entries[id]?.solid, frames[id] == frames[feature.id] {
                    found[feature.id] = solid
                }
            }
            guard !feature.isSuppressed else { continue }
            var inputs = [(UUID, Entry)]()
            var complete = true
            for input in feature.inputs {
                guard let id = resolved(input), let entry = entries[id] else {
                    complete = false
                    break
                }
                inputs.append((id, entry))
            }
            if complete, let name = feature.faceSource {
                var tip = features[..<index].first { $0.name == name }?.id
                for later in features[..<index] where tip != nil && later.target == tip { tip = later.id }
                if let id = tip.flatMap(resolved), let entry = entries[id] {
                    inputs.append((id, entry))
                } else {
                    complete = false
                }
            }
            if complete, let body = feature.repeatedBody {
                if let id = features.standing(of: body, before: index).flatMap(resolved), let entry = entries[id] {
                    inputs.insert((id, entry), at: 0)
                } else {
                    complete = false
                }
            }
            guard complete, let plan = try? plan(feature, inputs: inputs, byID: byID),
                  let built = try? plan.work() else { continue }
            var entry = Entry(key: "", revision: 0)
            entry.solid = built.solid
            entry.tool = built.tool
            entry.steps = built.steps
            entry.info = built.solid.flatMap { try? Kernel.info($0) }
            entries[feature.id] = entry
        }
        return found
    }

    /// A history built a feature at a time as it is being put together,
    /// each solid kept: what an import asks of, to look at the solid a
    /// feature it is translating works on. Only what the feature asked for
    /// is made of is built. A feature is taken to be what it was when it
    /// was first built.
    struct Bench {
        private var entries = [UUID: Entry]()
        private var failures = [UUID: KernelError]()

        /// The solid `id` comes to among `features`.
        mutating func solid(of id: UUID, in features: [Feature]) throws -> KernelSolid {
            let byID = Dictionary(features.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            guard let solid = try entry(id, byID, features).solid else { throw KernelError("It makes no solid.") }
            return solid
        }

        /// How much the solid `id` comes to holds.
        mutating func volume(of id: UUID, in features: [Feature]) throws -> Double {
            try info(of: id, in: features).volume
        }

        /// What the solid `id` comes to measures.
        mutating func info(of id: UUID, in features: [Feature]) throws -> SolidInfo {
            _ = try solid(of: id, in: features)
            guard let info = entries[id]?.info else { throw KernelError("Its solid could not be measured.") }
            return info
        }

        /// What `id` swept, turned or put through its sections on its own,
        /// before it was joined to or cut from anything.
        mutating func tool(of id: UUID, in features: [Feature]) throws -> KernelSolid {
            _ = try solid(of: id, in: features)
            guard let tool = entries[id]?.tool else { throw KernelError("It sweeps nothing of its own.") }
            return try tool.whole()
        }

        private mutating func entry(_ id: UUID, _ byID: [UUID: Feature], _ features: [Feature]) throws -> Entry {
            if let kept = entries[id] { return kept }
            if let failure = failures[id] { throw failure }
            do {
                guard let feature = byID[id], !feature.isSuppressed else {
                    throw KernelError("It is not built while the history is put together.")
                }
                var inputs = [(UUID, Entry)]()
                for input in feature.inputs { inputs.append((input, try entry(input, byID, features))) }
                // The solid a face it goes up to is on, where that is not the
                // one it builds on: what the feature the face is named after
                // has become by then.
                if let name = feature.faceSource {
                    guard let index = features.firstIndex(where: { $0.id == id }) else {
                        throw KernelError("It is not built while the history is put together.")
                    }
                    var tip = features[..<index].first { $0.name == name }?.id
                    for later in features[..<index] where tip != nil && later.target == tip { tip = later.id }
                    guard let tip else { throw KernelError("There is no solid built by a feature named \(Feature.shortName(name)) before it.") }
                    inputs.append((tip, try entry(tip, byID, features)))
                }
                if let body = feature.repeatedBody {
                    guard let index = features.firstIndex(where: { $0.id == id }),
                          let tip = features.standing(of: body, before: index)
                    else { throw KernelError("The body it repeats is missing.") }
                    inputs.insert((tip, try entry(tip, byID, features)), at: 0)
                }
                // An extrusion that starts at a face, or whose second side
                // goes up to one, is told the face's plane as the solid the
                // face is named after has it by then, as an evaluation
                // tells it.
                var made = feature
                if case var .extrude(extrude) = feature.kind {
                    func plane(of face: FaceReference) throws -> Feature.Extrude.StartPlane {
                        guard let index = features.firstIndex(where: { $0.id == id }) else {
                            throw KernelError("It is not built while the history is put together.")
                        }
                        var tip = features[..<index].first { $0.name == face.source }?.id
                        for later in features[..<index] where tip != nil && later.target == tip { tip = later.id }
                        guard let tip, let solid = try self.entry(tip, byID, features).solid else {
                            throw KernelError("There is no solid built by a feature named \(face.source) before it.")
                        }
                        let topology = try Kernel.topology(solid)
                        let numbers = topology.resolve(face).numbers.compactMap(topology.kernelID(ofFace:))
                        guard !numbers.isEmpty else { throw KernelError("The solid has no face named \(face.title).") }
                        let found = try Kernel.facePlane(solid, faces: numbers, called: face.title)
                        return Feature.Extrude.StartPlane(origin: found.origin, normal: found.normal)
                    }
                    if let face = extrude.startFace { extrude.startPlane = try plane(of: face) }
                    if !extrude.isSymmetric, case let .toFace(face)? = extrude.extentBehind {
                        extrude.behindPlane = try plane(of: face)
                    }
                    made.kind = .extrude(extrude)
                }
                let built = try Evaluator.plan(made, inputs: inputs, byID: byID).work()
                var entry = Entry(key: "", revision: 0)
                entry.solid = built.solid
                entry.tool = built.tool
                entry.steps = built.steps
                entry.info = built.solid.flatMap { try? Kernel.info($0) }
                entries[id] = entry
                return entry
            } catch {
                let failure = error as? KernelError ?? KernelError(error.localizedDescription)
                failures[id] = failure
                throw failure
            }
        }
    }

    /// Builds features one at a time, each when it is asked for and what
    /// it is built from before it, and keeps what it built. An import
    /// uses one to look at a solid as it will be built here before it
    /// decides what the next feature is to say: which edge a bend is
    /// along is only to be found on the sheet as built.
    ///
    /// Nothing is drawn and no part is moved: every feature is built where
    /// its own numbers put it.
    struct Workshop {
        private var entries = [UUID: Entry]()

        /// The solid `id` builds to among `features`, or why there is none.
        mutating func solid(of id: UUID, in features: [Feature]) throws -> KernelSolid {
            let byID = Dictionary(features.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let entry = try build(id, features, byID, depth: 0)
            guard let solid = entry.solid else { throw KernelError("It makes no solid.") }
            return solid
        }

        /// What was built for `id`, measured.
        func info(of id: UUID) -> SolidInfo? { entries[id]?.info }

        /// Has `id` built again when it is next asked for: it has changed.
        mutating func forget(_ id: UUID) { entries[id] = nil }

        private mutating func build(
            _ asked: UUID, _ features: [Feature], _ byID: [UUID: Feature], depth: Int
        ) throws -> Entry {
            guard depth < 256 else { throw KernelError("Its history runs in a circle.") }
            // A suppressed feature passes on the solid it would have changed.
            var id = asked
            while let feature = byID[id], feature.isSuppressed {
                guard let target = feature.target else { throw KernelError("\(feature.label) is suppressed.") }
                id = target
            }
            guard let feature = byID[id] else { throw KernelError("It is built from a feature that is missing.") }
            if let known = entries[id] {
                if let error = known.error { throw KernelError(error) }
                return known
            }
            var entry = Entry(key: "", revision: 0)
            do {
                var inputs = [(UUID, Entry)]()
                for input in feature.inputs {
                    inputs.append((input, try build(input, features, byID, depth: depth + 1)))
                }
                if let name = feature.faceSource, let index = features.firstIndex(where: { $0.id == id }) {
                    var tip = features[..<index].first { $0.name == name }?.id
                    for later in features[..<index] where tip != nil && later.target == tip { tip = later.id }
                    guard let tip else { throw KernelError("There is no solid built by a feature named \(Feature.shortName(name)) before it.") }
                    inputs.append((tip, try build(tip, features, byID, depth: depth + 1)))
                }
                if let body = feature.repeatedBody {
                    guard let index = features.firstIndex(where: { $0.id == id }),
                          let tip = features.standing(of: body, before: index)
                    else { throw KernelError("The body it repeats is missing.") }
                    inputs.insert((tip, try build(tip, features, byID, depth: depth + 1)), at: 0)
                }
                let built = try Evaluator.plan(feature, inputs: inputs, byID: byID).work()
                entry.solid = built.solid
                entry.tool = built.tool
                entry.steps = built.steps
                entry.info = try built.solid.map { try Kernel.info($0) }
            } catch {
                entry.error = error.localizedDescription
            }
            entries[id] = entry
            if let error = entry.error { throw KernelError(error) }
            return entry
        }
    }

    /// A sketch as it is drawn when nothing has swept it yet: its lines,
    /// and what they close filled in, so that there is something to click.
    public static func wire(_ sketch: Feature.Sketch) -> DimensionalMesh {
        var mesh = DimensionalMesh(vertices: [], indices: [])
        func place(_ point: SIMD2<Double>) -> SIMD3<Float> {
            let placed = sketch.plane.place(SIMD3(point.x, point.y, 0))
            return SIMD3(Float(placed.x), Float(placed.y), Float(placed.z))
        }
        var outline = [(SIMD2<Double>, SIMD2<Double>)]()
        for (index, segment) in sketch.segments.enumerated() {
            let points = segment.polyline()
            for (a, b) in zip(points, points.dropFirst()) {
                mesh.edgeIndices.append(UInt32(mesh.vertices.count))
                mesh.edgeIndices.append(UInt32(mesh.vertices.count + 1))
                mesh.vertices.append(DimensionalVertex(position: place(a), normal: .zero))
                mesh.vertices.append(DimensionalVertex(position: place(b), normal: .zero))
                mesh.edgeIDs.append(UInt32(index + 1))
                outline.append((a, b))
            }
        }
        let normal = SIMD3<Float>(sketch.plane.zAxis)
        // Lifted a hair off its plane: a sketch drawn on a face would
        // otherwise share the face's depth and flicker through it.
        var extent = 0.0
        for piece in outline { extent = max(extent, abs(piece.0.x), abs(piece.0.y)) }
        let lift = normal * Float(max(0.004, extent * 4e-4))
        for polygon in MeshSection.fill(closed(outline)) where polygon.count >= 3 {
            let first = UInt32(mesh.vertices.count)
            for point in polygon {
                mesh.vertices.append(DimensionalVertex(position: place(point) + lift, normal: normal))
            }
            for corner in 1..<(polygon.count - 1) {
                mesh.indices += [first, first + UInt32(corner), first + UInt32(corner + 1)]
            }
        }
        return mesh
    }

    /// The pieces of an outline that are part of a closed loop: what is left
    /// when every piece with an end nothing else meets has been taken away,
    /// and then whatever that leaves dangling, until nothing is.
    static func closed(_ outline: [(SIMD2<Double>, SIMD2<Double>)]) -> [(SIMD2<Double>, SIMD2<Double>)] {
        struct Corner: Hashable { var x: Int64, y: Int64 }
        func corner(_ point: SIMD2<Double>) -> Corner {
            Corner(x: Int64((point.x * 1e5).rounded()), y: Int64((point.y * 1e5).rounded()))
        }
        var pieces = outline.filter { corner($0.0) != corner($0.1) }
        while true {
            var meetings = [Corner: Int]()
            for piece in pieces {
                meetings[corner(piece.0), default: 0] += 1
                meetings[corner(piece.1), default: 0] += 1
            }
            let kept = pieces.filter { meetings[corner($0.0)]! > 1 && meetings[corner($0.1)]! > 1 }
            if kept.count == pieces.count { return kept }
            pieces = kept
        }
    }
}

extension Evaluator {
    /// Those of `entries` whose part is among `parts`.
    static func keeping<Entry, Part>(_ entries: [Int: Entry], of parts: [Int: Part]) -> [Int: Entry] {
        entries.filter { parts[$0.key] != nil }
    }
}

extension Evaluator {
    /// What each reference of `datum` (the feature `feature`, at `index` in
    /// the history) comes to where the model has it by now, in the datum's
    /// part's coordinates, and about how large what it refers to is. A face,
    /// an edge or a corner is looked for on the solid `tip` gives for the
    /// feature it is named after, as a sketch's face is; another datum is
    /// where it was found. Each is marked found, lost or several in
    /// `state.references`; one that is lost throws.
    fileprivate func datumPrimitives(
        _ datum: Feature.Datum, of feature: Feature, at index: Int, tip: (String, Int) -> UUID?,
        datums: [UUID: DatumGeometry], frames: [UUID: Placement], state: inout Evaluation.State
    ) throws -> (primitives: [DatumPrimitive], scale: Double) {
        let home = frames[feature.id]?.inverse ?? .identity
        var scale = 0.0
        var primitives = [DatumPrimitive]()
        for reference in datum.references {
            switch reference {
            case let .origin(origin):
                primitives.append(origin.primitive)
            case let .datum(id):
                guard let found = datums[id] else { throw KernelError("A datum it is made from did not build.") }
                let across = home.then(frames[id] ?? .identity)
                primitives.append(DatumPrimitive(across.isIdentity ? found : found.placed(by: across)))
                scale = Swift.max(scale, found.extent / 0.6)
            case .face, .edge, .vertex:
                let title = datum.title(of: reference) { _ in "" }
                let built = try builtPrimitive(reference, title: title, at: index, tip: tip, state: &state)
                let across = home.then(frames[built.on] ?? .identity)
                scale = Swift.max(scale, built.diagonal)
                primitives.append(across.isIdentity ? built.primitive : built.primitive.placed(by: across))
            }
        }
        if scale == 0 {
            // Only the origin: as large as the model built so far.
            scale = entries.values.compactMap { $0.info?.diagonal }.max() ?? 0
        }
        return (primitives, scale)
    }

    /// What a face, an edge or a corner comes to on the solid `tip` gives
    /// for the feature it is named after, where that solid was built: the
    /// feature whose solid it is on, and how big that solid is. Marked
    /// found, lost or several in `state.references` under `title`; one that
    /// is lost throws.
    fileprivate func builtPrimitive(
        _ reference: Feature.Datum.Reference, title: String, at index: Int, tip: (String, Int) -> UUID?,
        forMate: Bool = false, state: inout Evaluation.State
    ) throws -> (primitive: DatumPrimitive, on: UUID, diagonal: Double) {
        let source = reference.source ?? ""
        guard let id = tip(source, index), let entry = entries[id], entry.error == nil, let solid = entry.solid else {
            state.references[title] = .lost
            throw KernelError("There is no solid built by a feature named \(source) before it.")
        }
        let topology = try Kernel.topology(solid)
        func lost() -> KernelError {
            state.references[title] = .lost
            return KernelError("\(title) is no longer on \(source).")
        }
        let primitive: DatumPrimitive
        switch reference {
        case let .face(face):
            let resolution = topology.resolve(face)
            guard !resolution.isLost else { throw lost() }
            state.references[title] = ReferenceStatus(resolution)
            // A mate holds a ball by its center and a ring by its axis, as
            // a pick of one is taken (`MatePick.face`); a datum has no use
            // for either.
            let landmark = forMate ? resolution.numbers.first.flatMap { number in
                (try? Kernel.landmarks(solid)).flatMap { $0.faces.indices.contains(number - 1) ? $0.faces[number - 1] : nil }
            } : nil
            switch landmark {
            case let .sphere(at, _, _)?:
                primitive = .point(at)
            case let .torus(at, axis)? where simd_length(axis) > 1e-12:
                primitive = .line(origin: at, direction: simd_normalize(axis), ends: nil)
            default:
                primitive = try Self.facePrimitive(solid, topology: topology, faces: resolution.numbers, title: title)
            }
        case let .edge(edge):
            let resolution = topology.resolve(edge)
            guard let number = resolution.numbers.first else { throw lost() }
            state.references[title] = ReferenceStatus(resolution)
            if case let .many(numbers) = resolution {
                state.warning = [state.warning, "\(title) now matches \(numbers.count) edges; the first is used."]
                    .compactMap { $0 }.joined(separator: " ")
            }
            guard let curve = try Kernel.edgeCurves([number], of: solid).first ?? nil else { throw lost() }
            primitive = DatumPrimitive(curve)
        case let .vertex(vertex):
            let resolution = topology.resolve(vertex)
            guard let number = resolution.numbers.first, let at = topology.place(ofVertex: number) else { throw lost() }
            state.references[title] = ReferenceStatus(resolution)
            primitive = .point(at)
        case .datum, .origin:
            throw KernelError("\(title) is not of a solid.")
        }
        return (primitive, id, entry.info?.diagonal ?? 0)
    }

    /// What `MateEnds` needs of the document to say which thing each end of
    /// a mate is of: read once for all the mates of a build.
    fileprivate struct MateContext {
        var document: DocumentContents
        var known: Things
        var partOf: [UUID: UUID]
        var bodyOf: [UUID: UUID]
        var instances: Instances?
        var frames: [UUID: Placement]

        func label(_ id: UUID) -> String { document.feature(id)?.label ?? "Something" }
    }

    /// One end of a mate in the part `scope`: the thing it is of, nil for
    /// the part's own origin or a datum of it, and what it is, in the
    /// coordinates that thing's place is a move of.
    fileprivate func mateEnd(
        _ reference: Feature.Mate.Reference, scope: UUID?, tip: (String, Int) -> UUID?, datums: [UUID: DatumGeometry],
        context: MateContext, state: inout Evaluation.State
    ) throws -> (thing: Thing?, primitive: DatumPrimitive, size: Double) {
        let known = context.known
        switch reference.what {
        case let .origin(origin):
            guard let of = reference.of else { return (nil, origin.primitive, 0) }
            guard let thing = known.thing(of: of), thing.id == of, known.scope(of: thing) == scope else {
                throw KernelError("\(context.label(of)) is not a thing directly in the part this mate is in.")
            }
            return (thing, origin.primitive, 0)
        case let .datum(id):
            guard let found = datums[id] else { throw KernelError("\(context.label(id)) did not build.") }
            guard context.partOf[id] == scope else { throw KernelError("\(context.label(id)) is in another part.") }
            return (nil, DatumPrimitive(found), found.extent / 0.6)
        case .face, .edge, .vertex:
            let title = reference.title(label: context.label)
            // On the model as it ends up, whatever was done to the solid
            // after the mate was made.
            let built = try builtPrimitive(
                reference.what, title: title, at: context.document.features.count, tip: tip, forMate: true, state: &state
            )
            // Where that solid stands in the document: as itself, or as
            // the instance shows it.
            // The thing is the one that solid is of now: a face a cut
            // left is the cut body's, whatever tool it is named after.
            var standing = context.frames[built.on] ?? .identity
            var owner = built.on
            if let outer = reference.through.first {
                guard let instance = context.document.feature(outer), case let .instance(shown) = instance.kind else {
                    throw KernelError("\(context.label(outer)) is not an instance.")
                }
                guard shown.overrides.isEmpty else {
                    throw KernelError("A mate on what \(instance.label) shows is not kept while it changes values.")
                }
                let body = context.bodyOf[built.on]
                guard let occurrence = context.instances?.occurrences(of: instance).shown.first(where: { occurrence in
                    (occurrence.solid == built.on || (body != nil && context.bodyOf[occurrence.solid] == body))
                        && reference.through.dropFirst().allSatisfy(occurrence.path.contains)
                }) else {
                    state.references[title] = .lost
                    throw KernelError("\(instance.label) does not show \(title).")
                }
                standing = occurrence.frame
                owner = outer
            }
            guard let thing = known.thing(holding: owner, in: scope) else {
                throw KernelError("\(title) is not on a thing in the part this mate is in.")
            }
            let across = known.standing(of: thing).inverse.then(standing)
            return (thing, across.isIdentity ? built.primitive : built.primitive.placed(by: across), built.diagonal)
        }
    }

    /// A mate's two ends: see `MateEnds`. Throws, saying why, where one is
    /// lost or the two are not a thing and something beside it.
    fileprivate func mateEnds(
        _ mate: Feature.Mate, of feature: Feature, tip: (String, Int) -> UUID?, datums: [UUID: DatumGeometry],
        context: MateContext, state: inout Evaluation.State
    ) throws -> MateEnds {
        let scope = context.partOf[feature.id]
        let held = try mateEnd(mate.held, scope: scope, tip: tip, datums: datums, context: context, state: &state)
        let target = try mateEnd(mate.target, scope: scope, tip: tip, datums: datums, context: context, state: &state)
        guard let thing = held.thing else {
            throw KernelError("The first of the two is what is held, and has to be of a thing: a body, a part or an instance.")
        }
        guard target.thing != thing else {
            throw KernelError("Both are of \(context.known.label(of: thing)): a mate holds one thing to another.")
        }
        var ends = MateEnds(
            held: thing, target: target.thing, own: held.primitive, onto: target.primitive,
            size: held.size > 0 ? held.size : target.size
        )
        func end(_ reference: Feature.Mate.Reference) throws -> (thing: Thing?, primitive: DatumPrimitive, size: Double) {
            try mateEnd(reference, scope: scope, tip: tip, datums: datums, context: context, state: &state)
        }
        switch mate.kind {
        case .width:
            // Each end by the plane midway between its two faces; what is
            // held may be one thing by itself, a pin or a ball.
            guard let second = mate.targetPair else {
                throw KernelError("Width holds between two faces: [what is held, [one face, the other]].")
            }
            let other = try end(second)
            guard other.thing == target.thing else {
                throw KernelError("The two faces a width holds between have to be of one thing.")
            }
            ends.onto = try Feature.Mate.midway(target.primitive, other.primitive)
            if let second = mate.heldPair {
                let side = try end(second)
                guard side.thing == thing else { throw KernelError("The two faces a width holds have to be of one thing.") }
                ends.own = try Feature.Mate.midway(held.primitive, side.primitive)
            } else if Feature.Mate.plane(of: held.primitive) != nil {
                throw KernelError("One flat face has no middle to hold between two: a width holds two faces, a round face or a center.")
            }
        case .symmetric:
            guard let reference = mate.about else {
                throw KernelError("Symmetric takes the plane the two are mirrored in: about = a flat face or a plane.")
            }
            let mirror = try end(reference)
            guard Feature.Mate.plane(of: mirror.primitive) != nil else {
                throw KernelError("Symmetric is about a flat face or a plane.")
            }
            guard mirror.thing != thing else {
                throw KernelError("The plane is of \(context.known.label(of: thing)), which is what is held: it has to be of something else.")
            }
            ends.about = mirror.primitive
            ends.aboutThing = mirror.thing
        case .locked:
            guard mate.held.isOrigin, mate.target.isOrigin, target.thing != nil else {
                throw KernelError("Locked is between two things, by their names.")
            }
        default:
            break
        }
        return ends
    }

    /// A face as a datum takes it: its plane where it is flat, and where it
    /// is round, the cylinder the circles at its ends lie on.
    private static func facePrimitive(
        _ solid: KernelSolid, topology: SolidTopology, faces: [Int], title: String
    ) throws -> DatumPrimitive {
        let ids = faces.compactMap(topology.kernelID(ofFace:))
        if let plane = try? Kernel.facePlane(solid, faces: ids, called: title) {
            return .plane(origin: topology.faces[faces[0] - 1].at ?? plane.origin, normal: plane.normal)
        }
        let bounding = topology.edges.indices.filter { topology.edges[$0].faces.contains(faces[0]) }.map { $0 + 1 }
        var circles = [(center: SIMD3<Double>, axis: SIMD3<Double>, radius: Double)]()
        for curve in try Kernel.edgeCurves(bounding, of: solid) {
            if case let .circle(center, axis, radius, _, _)? = curve { circles.append((center, simd_normalize(axis), radius)) }
        }
        guard let first = circles.first else {
            throw KernelError("\(title) is neither flat nor round, so no plane or axis is found from it.")
        }
        let along = circles.map { simd_dot($0.center - first.center, first.axis) }
        let span = (along.max() ?? 0) - (along.min() ?? 0) > 1e-9 ? (along.min() ?? 0)...(along.max() ?? 0) : nil
        return .cylinder(origin: first.center, axis: first.axis, radius: first.radius, span: span)
    }

    /// A datum drawn as a sketch is: a plane as a square, its outline and a
    /// handle at each corner, filled; an axis as a line with a tick at each
    /// end; a point as a small diamond.
    static func wire(_ datum: DatumGeometry) -> DimensionalMesh {
        var mesh = DimensionalMesh(vertices: [], indices: [])
        func f(_ point: SIMD3<Double>) -> SIMD3<Float> { SIMD3<Float>(point) }
        func line(_ a: SIMD3<Double>, _ b: SIMD3<Double>, id: Int = 1) {
            mesh.edgeIndices += [UInt32(mesh.vertices.count), UInt32(mesh.vertices.count + 1)]
            mesh.vertices.append(DimensionalVertex(position: f(a), normal: .zero))
            mesh.vertices.append(DimensionalVertex(position: f(b), normal: .zero))
            mesh.edgeIDs.append(UInt32(id))
        }
        func quad(_ corners: [SIMD3<Double>], normal: SIMD3<Double>) {
            let first = UInt32(mesh.vertices.count)
            for corner in corners { mesh.vertices.append(DimensionalVertex(position: f(corner), normal: SIMD3<Float>(normal))) }
            mesh.indices += [first, first + 1, first + 2, first, first + 2, first + 3]
        }
        let frame = datum.frame
        let (x, y, z) = (frame.xAxis, frame.yAxis, frame.zAxis)
        let r = datum.extent
        switch datum.kind {
        case .plane:
            let c = datum.center
            let corners = [c - x * r - y * r, c + x * r - y * r, c + x * r + y * r, c - x * r + y * r]
            for index in 0..<4 { line(corners[index], corners[(index + 1) % 4]) }
            quad(corners, normal: z)
            // A handle at each corner, and a short stalk along the normal
            // from the center, which says which way it faces.
            let h = r * 0.05
            for corner in corners {
                let square = [corner - x * h - y * h, corner + x * h - y * h, corner + x * h + y * h, corner - x * h + y * h]
                for index in 0..<4 { line(square[index], square[(index + 1) % 4], id: 2) }
            }
            line(c, c + z * r * 0.25, id: 3)
        case .axis:
            let c = datum.center
            line(c - z * r, c + z * r)
            let t = r * 0.04
            for end in [c - z * r, c + z * r] {
                line(end - x * t, end + x * t, id: 2)
                line(end - y * t, end + y * t, id: 2)
            }
        case .point:
            let p = frame.position
            let s = Swift.max(r, 1e-3)
            let tips = [p + x * s, p + y * s, p - x * s, p - y * s, p + z * s, p - z * s]
            for (a, b) in [(0, 1), (1, 2), (2, 3), (3, 0), (0, 4), (1, 4), (2, 4), (3, 4), (0, 5), (1, 5), (2, 5), (3, 5)] {
                line(tips[a], tips[b])
            }
            for (a, b, c) in [(0, 1, 4), (1, 2, 4), (2, 3, 4), (3, 0, 4), (1, 0, 5), (2, 1, 5), (3, 2, 5), (0, 3, 5)] {
                let first = UInt32(mesh.vertices.count)
                let normal = SIMD3<Float>(simd_normalize(simd_cross(tips[b] - tips[a], tips[c] - tips[a])))
                for corner in [tips[a], tips[b], tips[c]] { mesh.vertices.append(DimensionalVertex(position: f(corner), normal: normal)) }
                mesh.indices += [first, first + 1, first + 2]
            }
        }
        return mesh
    }

    /// What a datum is drawn in where it has no color of its own.
    static let datumColor = SIMD3<Float>(0.96, 0.62, 0.16)
}

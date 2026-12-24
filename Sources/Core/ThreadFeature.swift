// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

// A screw thread on a cylindrical face of a solid: outside it on a shaft
// or a boss, or inside a bore that no Hole feature drilled. Fusion 360's
// Thread, Onshape's Cosmetic Thread.
//
// It says the same as a hole's thread (`HoleThread`): a size from the
// table, a class, a hand, how long, and whether it is cut in the model or
// only said. Said only, the solid is as it was, and a drawing calls it
// out and draws it with thin lines; modeled, its helical form is cut into
// the face, and where the face is well short of it (a shaft turned to the
// thread's minor diameter, a bore opened to its major) the ridges are added
// as well, so that it comes out the thread's full form either way.
//
// The face's diameter is what its size is matched to: a shaft's to the
// thread's major diameter, a bore's to its tap drill. Where none matches,
// it still builds and says so.
//
// It runs from one end of the face, `offset` along it, for `length` or to
// the other end. Which end is worked out from the solid: the end that is
// open, a shaft's tip or a bore's mouth, not the one against a shoulder
// or a bottom; `isReversed` starts it at the other.

extension Feature {
    /// A thread on a cylindrical face. See the top of ThreadFeature.swift.
    public struct Thread: Codable, Hashable, Sendable {
        public var target: UUID
        /// The cylindrical face it is on.
        public var face: FaceReference
        /// What thread: its size, class, hand and whether it is modeled.
        /// Its `depth` is how long it is; nil for the whole face. It is
        /// never tapped: that is of a hole's depth.
        public var thread: HoleThread
        /// How far along the face from the end it starts at it begins.
        public var offset = 0.0
        /// It starts at the other end of the face.
        public var isReversed = false
        /// What `face` was when it was last built. Not kept.
        public var found: ThreadFace?

        public init(target: UUID, face: FaceReference, thread: HoleThread) {
            self.target = target
            self.face = face
            self.thread = thread
        }

        /// How long it is; nil for the length of the face.
        public var length: Double? {
            get { thread.depth }
            set { thread.depth = newValue }
        }

        /// What a drawing calls it, its class the usual one for a thread
        /// of its kind where it says none.
        public func designation(isInner: Bool) -> String {
            var said = thread
            if said.tolerance.isEmpty, let size = said.standard { said.tolerance = size.usualClass(isInner: isInner) }
            return said.designation
        }
    }
}

/// A cylindrical face as a thread on it is built: where it starts, which
/// way it runs, how wide and how long, and whether the material is outside
/// it (a bore) or inside (a shaft).
public struct ThreadFace: Codable, Hashable, Sendable {
    /// On the axis, level with the end the thread starts at.
    public var start: SIMD3<Double>
    /// Unit, along the axis from `start` over the face.
    public var axis: SIMD3<Double>
    public var radius: Double
    public var length: Double
    /// A bore's wall, the material outside it; not a shaft's side.
    public var isInner: Bool
    /// Whether nothing is past each end, a shaft's tip or a bore's mouth,
    /// rather than a shoulder or a bottom: what a thread may run out over.
    public var isStartOpen: Bool
    public var isEndOpen: Bool

    public init(
        start: SIMD3<Double>, axis: SIMD3<Double>, radius: Double, length: Double, isInner: Bool,
        isStartOpen: Bool = true, isEndOpen: Bool = false
    ) {
        self.start = start
        self.axis = axis
        self.radius = radius
        self.length = length
        self.isInner = isInner
        self.isStartOpen = isStartOpen
        self.isEndOpen = isEndOpen
    }

    public var diameter: Double { 2 * radius }

    /// The same face from the other end.
    public var reversed: ThreadFace {
        ThreadFace(
            start: start + axis * length, axis: -axis, radius: radius, length: length, isInner: isInner,
            isStartOpen: isEndOpen, isEndOpen: isStartOpen
        )
    }

    /// The same where `placement` stands the solid.
    public func placed(by placement: Placement) -> ThreadFace {
        var out = self
        out.start = placement.place(start)
        out.axis = placement.rotation.act(axis)
        return out
    }
}

extension ThreadSize {
    /// ISO 68-1's basic minor diameter: 5H/8 in from the major each side,
    /// which is 1.0825P across.
    public var minorDiameter: Double { diameter - 1.25 * 0.8660254037844386 * pitch }

    /// The diameter a face is made at to be threaded this size: a shaft at
    /// the major diameter, a bore at the tap drill.
    public func faceDiameter(isInner: Bool) -> Double { isInner ? tapDrill : diameter }

    /// The class a thread of it usually has: 6g or 6H for ISO metric, 2A
    /// or 2B for Unified.
    public func usualClass(isInner: Bool) -> String {
        isInch ? (isInner ? "2B" : "2A") : (isInner ? "6H" : "6g")
    }

    /// How far a face may be from `faceDiameter` and still be taken for it.
    func slack() -> Double { Swift.max(0.05, 0.1 * pitch) }

    /// The sizes a face `diameter` across fits, among `sizes`: a shaft's
    /// at their major diameter, a bore's at their tap drill. Coarse first,
    /// then finer, metric before Unified.
    public static func matching(diameter: Double, isInner: Bool, among sizes: [ThreadSize] = all) -> [ThreadSize] {
        sizes.filter { abs($0.faceDiameter(isInner: isInner) - diameter) <= $0.slack() }
    }

    /// The size nearest to fitting a face `diameter` across, among `sizes`:
    /// one that fits where one does, the coarse first.
    public static func nearest(diameter: Double, isInner: Bool, among sizes: [ThreadSize] = all) -> ThreadSize? {
        if let fit = matching(diameter: diameter, isInner: isInner, among: sizes).first { return fit }
        return sizes.min { abs($0.faceDiameter(isInner: isInner) - diameter) < abs($1.faceDiameter(isInner: isInner) - diameter) }
    }
}

extension Feature.Thread {
    /// Whether it fits the face it is on, and what to say where it does not.
    public func note(on face: ThreadFace) -> String? {
        guard let size = thread.standard else { return nil }
        let wanted = size.faceDiameter(isInner: face.isInner)
        guard abs(face.diameter - wanted) > size.slack() else { return nil }
        let kind = face.isInner ? "tap drill" : "major diameter"
        let named = thread.size.replacingOccurrences(of: "x", with: "×")
        let others = ThreadSize.matching(diameter: face.diameter, isInner: face.isInner).map { $0.name.replacingOccurrences(of: "x", with: "×") }
        let instead = others.isEmpty ? "No standard size fits it." : "It fits " + others.prefix(3).joined(separator: ", ") + "."
        return "The face is ⌀\(ScriptNumber.text(face.diameter)), not \(named)'s \(kind) ⌀\(ScriptNumber.text(wanted)). \(instead)"
    }

    /// Where along the face it runs, from the end it starts at: from
    /// `offset` for its length or to the far end. Nil where that is
    /// nothing.
    public func span(on face: ThreadFace) -> ClosedRange<Double>? {
        let from = Swift.max(0, offset)
        let to = Swift.min(face.length, length.map { from + $0 } ?? face.length)
        return to > from + 1e-9 ? from...to : nil
    }

    /// One kernel step of a modeled thread: a tool made of `parts`, the
    /// first less the rest, then cut from the solid ("difference") or
    /// joined to it ("union").
    struct Step {
        var operation: String
        var parts: [[String: Any]]
    }

    /// The kernel steps that cut, and where the face is short of it add,
    /// its thread on `face`, ISO 68-1's basic form:
    ///
    /// - A shaft at its major diameter, or a bore at its tap drill (most of
    ///   the thread's height already there), has the groove between the
    ///   ridges cut into it, its flanks 60° apart, from the face to the
    ///   minor diameter of a shaft or out to the major of a bore. Wider
    ///   than the major (a shaft), or narrower than the minor (a bore), it
    ///   is turned to that first.
    /// - Well short of it, a shaft turned towards its minor or a bore
    ///   opened towards its major, it is turned to the root and the ridges
    ///   are added on, so that it comes out the full form.
    ///
    /// Where an end of it is open the groove runs on out past it, and a
    /// ridge stops short of it; against a shoulder or a bottom the groove
    /// stops short and a ridge runs into it. Nothing for a cosmetic one.
    func steps(on face: ThreadFace, name: String) throws -> [Step] {
        guard thread.isModeled else { return [] }
        guard let size = thread.standard else { throw KernelError("\(thread.size) is not a thread size this knows, so it cannot be modeled.") }
        guard let span = span(on: face) else { throw KernelError("It has no length on the face.") }
        let pitch = size.pitch, tan30 = tan(Double.pi / 6)
        let height = 1.25 * 0.8660254037844386 * pitch / 2
        let r = face.radius
        // Its crest and root, by its class: a nut thread's major opened by
        // its fundamental deviation, a screw's taken in by its own.
        let major: Double, minor: Double
        if face.isInner {
            major = size.diameter / 2 + thread.allowance(pitch: pitch) / 2
            minor = major - height
        } else {
            major = size.diameter / 2 - Self.screwAllowance(thread.tolerance, pitch: pitch, inch: size.isInch) / 2
            minor = major - height
        }
        // How much of the thread's height is there already.
        let had = face.isInner ? (major - r) / height : (r - minor) / height
        guard had > -0.15 else {
            throw KernelError(face.isInner
                ? "The bore is ⌀\(ScriptNumber.text(face.diameter)), wider than \(thread.size)'s major diameter ⌀\(ScriptNumber.text(2 * major)): there is nothing for a thread to be cut in."
                : "The shaft is ⌀\(ScriptNumber.text(face.diameter)), narrower than \(thread.size)'s minor diameter ⌀\(ScriptNumber.text(2 * minor)): there is nothing for a thread to be cut in.")
        }
        guard r > 1e-6 else { throw KernelError("The face has no width.") }
        let frame = Self.frame(start: face.start, axis: face.axis)
        let startOpen = span.lowerBound < 1e-9 && face.isStartOpen
        let endOpen = span.upperBound > face.length - 1e-9 && face.isEndOpen
        let atStart = span.lowerBound < 1e-9, atEnd = span.upperBound > face.length - 1e-9
        /// A helix of the profile from `low` to `high` out from the axis,
        /// `lowHalf` and `highHalf` either side of its middle there, its
        /// middle screwed from `from` to `to` along the face.
        func helix(_ low: Double, _ lowHalf: Double, _ high: Double, _ highHalf: Double, from: Double, to: Double) -> [String: Any]? {
            guard to - from > 1e-6 else { return nil }
            let profile = [SIMD2(low, from + lowHalf), SIMD2(high, from + highHalf), SIMD2(high, from - highHalf), SIMD2(low, from - lowHalf)]
            let sketch = Placement(position: frame.position, rotation: frame.rotation * simd_quatd(angle: .pi / 2, axis: SIMD3(1, 0, 0)))
            return [
                "op": "helix",
                "segments": profile.indices.map { index in
                    SketchSegment(id: index + 1, shape: .line(from: profile[index], to: profile[(index + 1) % profile.count])).kernel
                },
                "frame": sketch.frame, "origin": frame.position.array, "dir": frame.zAxis.array, "pitch": pitch,
                "turns": (to - from) / pitch, "left": thread.isLeftHanded, "name": name,
            ]
        }
        /// A ring from `inner` to `outer` out from the axis, along the face
        /// from `from` to `to`.
        func ring(_ inner: Double, _ outer: Double, from: Double, to: Double) -> [[String: Any]] {
            let base = Placement(position: frame.place(SIMD3(0, 0, from)), rotation: frame.rotation)
            let outside: [String: Any] = ["op": "cylinder", "frame": base.frame, "radius": outer, "height": to - from, "name": name]
            guard inner > 1e-9 else { return [outside] }
            return [outside, ["op": "cylinder", "frame": base.frame, "radius": inner, "height": to - from, "name": name]]
        }
        // Out past an open end by a pitch, where there is nothing to cut.
        let past = pitch
        var steps = [Step]()
        if had >= 0.75 {
            // Cut: turned to the major (a shaft) or the minor (a bore)
            // first where the face is past it.
            let open = face.isInner ? Swift.max(r, minor) : Swift.min(r, major)
            if abs(open - r) > 1e-9 {
                let (inner, outer) = face.isInner ? (r - 0.1 * pitch, open) : (open, r + 0.1 * pitch)
                steps.append(Step(operation: "difference", parts: ring(
                    inner, outer, from: span.lowerBound - (startOpen ? past : 0), to: span.upperBound + (endOpen ? past : 0)
                )))
            }
            // The groove: its root at the minor of a shaft, P/4 across, or
            // the major of a bore, P/8; its mouth a tenth of a pitch past
            // the face so that it cuts clean.
            let (root, rootHalf) = face.isInner ? (major, pitch / 16) : (minor, pitch / 8)
            let mouth = face.isInner ? open - 0.1 * pitch : open + 0.1 * pitch
            let mouthHalf = rootHalf + abs(mouth - root) * tan30
            guard mouthHalf < 0.4995 * pitch else { throw KernelError("The face is too far from \(thread.size)'s form for its groove to be cut.") }
            // Out past an open end; short of a shoulder or a bottom, which
            // its mouth would cut into; at a place along the face, there.
            let from = startOpen ? span.lowerBound - past : atStart ? span.lowerBound + mouthHalf + 0.02 * pitch : span.lowerBound
            let to = endOpen ? span.upperBound + past : atEnd ? span.upperBound - mouthHalf - 0.02 * pitch : span.upperBound
            let (low, lowHalf, high, highHalf) = face.isInner ? (mouth, mouthHalf, root, rootHalf) : (root, rootHalf, mouth, mouthHalf)
            if let groove = helix(low, lowHalf, high, highHalf, from: from, to: to) {
                steps.append(Step(operation: "difference", parts: [groove]))
            }
        } else {
            // Add: turned to the root where the face is past it, then the
            // ridges joined on, their roots a little into the material.
            let into = 0.08 * pitch
            let (crest, crestHalf, base) = face.isInner
                ? (minor, pitch / 8, major + into) : (major, pitch / 16, minor - into)
            let baseHalf = crestHalf + abs(base - crest) * tan30
            if face.isInner ? r < major : r > minor {
                let (inner, outer) = face.isInner ? (r - 0.1 * pitch, major) : (minor, r + 0.1 * pitch)
                steps.append(Step(operation: "difference", parts: ring(
                    inner, outer, from: span.lowerBound - (startOpen ? past : 0), to: span.upperBound + (endOpen ? past : 0)
                )))
            } else if face.isInner ? r > base - 1e-6 : r < base + 1e-6 {
                throw KernelError(face.isInner
                    ? "The bore is ⌀\(ScriptNumber.text(face.diameter)), wider than \(thread.size)'s major diameter: its ridges would not reach it."
                    : "The shaft is ⌀\(ScriptNumber.text(face.diameter)), narrower than \(thread.size)'s minor diameter: its ridges would not reach it.")
            }
            // Short of an open end, which they would stand out past; into a
            // shoulder or a bottom, which they join.
            let from = startOpen ? span.lowerBound + baseHalf + 0.02 * pitch : span.lowerBound
            let to = endOpen ? span.upperBound - baseHalf - 0.02 * pitch : span.upperBound
            let (low, lowHalf, high, highHalf) = face.isInner ? (crest, crestHalf, base, baseHalf) : (base, baseHalf, crest, crestHalf)
            if let ridge = helix(low, lowHalf, high, highHalf, from: from, to: to) {
                steps.append(Step(operation: "union", parts: [ridge]))
            }
        }
        guard !steps.isEmpty else { throw KernelError("It is too short to cut a turn of \(thread.size).") }
        return steps
    }

    /// How much smaller than its nominal size a screw thread's class makes
    /// its major diameter at most, in millimeters: ISO 965-1's fundamental
    /// deviation for its class's letter (e, f, g; h none), at `pitch`.
    /// Unified's 2A is left at its basic size.
    static func screwAllowance(_ tolerance: String, pitch: Double, inch: Bool) -> Double {
        guard !inch else { return 0 }
        let micrometers: Double = switch tolerance.last {
        case "e": 50 + 11 * pitch
        case "f": 30 + 11 * pitch
        case "g": 15 + 11 * pitch
        default: 0
        }
        return micrometers / 1000
    }

    /// The frame a thread is built in: at `start`, its z along `axis`.
    static func frame(start: SIMD3<Double>, axis: SIMD3<Double>) -> Placement {
        let z = simd_normalize(axis)
        let up = SIMD3<Double>(0, 0, 1)
        let turn = simd_dot(z, up) < -1 + 1e-12
            ? simd_quatd(angle: .pi, axis: SIMD3(1, 0, 0)) : simd_quatd(from: up, to: z)
        return Placement(position: start, rotation: turn)
    }
}

extension Kernel {
    /// The cylindrical face `reference` names on `solid`, as a thread on it
    /// is built (see `ThreadFace`): from its open end, or with both ends
    /// alike the one farther along its axis said with its largest part
    /// positive (the top of an upright one), or the other where `reversed`.
    public static func threadFace(_ solid: KernelSolid, face reference: FaceReference, reversed: Bool = false) throws -> ThreadFace {
        let topology = try topology(solid)
        let numbers = topology.resolve(reference).numbers
        guard !numbers.isEmpty else { throw KernelError("the solid has no face named \(reference.title)") }
        let landmarks = try landmarks(solid)
        // Every piece of it one cylinder: about one axis, one wide.
        var found: (at: SIMD3<Double>, axis: SIMD3<Double>, radius: Double, isInner: Bool)?
        for number in numbers {
            guard landmarks.faces.indices.contains(number - 1),
                  case let .cylinder(at, axis, radius, isInner) = landmarks.faces[number - 1], simd_length(axis) > 1e-12
            else { throw KernelError("\(reference.title) is not a cylindrical face: a thread goes on a shaft's side or a bore's wall.") }
            let way = simd_normalize(axis)
            if let first = found {
                let off = at - first.at
                guard abs(radius - first.radius) < 1e-6, abs(abs(simd_dot(way, first.axis)) - 1) < 1e-9,
                      simd_length(off - first.axis * simd_dot(off, first.axis)) < 1e-6
                else { throw KernelError("\(reference.title) is more than one cylinder.") }
            } else {
                found = (at, way, radius, isInner)
            }
        }
        guard var cylinder = found else { throw KernelError("the solid has no face named \(reference.title)") }
        // Its axis said the same way whatever way the kernel has it: its
        // largest part positive.
        if let biggest = (0..<3).max(by: { abs(cylinder.axis[$0]) < abs(cylinder.axis[$1]) }), cylinder.axis[biggest] < 0 {
            cylinder.axis = -cylinder.axis
        }
        let (at, axis, radius) = (cylinder.at, cylinder.axis, cylinder.radius)
        func along(_ point: SIMD3<Double>) -> Double { simd_dot(point - at, axis) }
        // How far it reaches each way: its edges' ends and circles' middles.
        let own = Set(numbers)
        var low = Double.infinity, high = -Double.infinity
        var bounding = [(edge: Int, other: Int?)]()
        for (index, edge) in topology.edges.enumerated() where !own.isDisjoint(with: edge.faces) {
            guard landmarks.edges.indices.contains(index) else { continue }
            let points: [SIMD3<Double>] = switch landmarks.edges[index] {
            case let .circle(center, _, _, _): [center]
            case let .line(from, to): [from, to]
            case .other: []
            }
            for point in points {
                low = Swift.min(low, along(point))
                high = Swift.max(high, along(point))
            }
            bounding.append((index, edge.faces.first { !own.contains($0) }))
        }
        guard high - low > 1e-6 else { throw KernelError("\(reference.title) has no length along its axis.") }
        // Whether nothing is past an end: the face over its edge there goes
        // in to the axis from a shaft's tip and out from a bore's mouth.
        func isOpen(atHigh: Bool) -> Bool {
            let level = atHigh ? high : low
            let outward = atHigh ? axis : -axis
            var verdicts = [Bool]()
            for (index, other) in bounding {
                guard let other, case let .circle(center, _, _, _) = landmarks.edges[index],
                      abs(along(center) - level) < 1e-6 * Swift.max(1, high - low)
                else { continue }
                if landmarks.faces.indices.contains(other - 1), case let .plane(_, normal) = landmarks.faces[other - 1] {
                    // A flat face across the end: open where it faces on out.
                    verdicts.append(simd_dot(normal, outward) > 1e-6)
                    continue
                }
                guard topology.faces.indices.contains(other - 1), let point = topology.faces[other - 1].at else { continue }
                let off = point - at
                let out = simd_length(off - axis * simd_dot(off, axis))
                if abs(out - radius) < 1e-9 { continue }
                verdicts.append(cylinder.isInner ? out > radius : out < radius)
            }
            return !verdicts.isEmpty && verdicts.allSatisfy { $0 }
        }
        let highOpen = isOpen(atHigh: true), lowOpen = isOpen(atHigh: false)
        // From the open end, or the top where both or neither are.
        let fromHigh = highOpen || !lowOpen
        var face = ThreadFace(
            start: at + axis * (fromHigh ? high : low), axis: fromHigh ? -axis : axis, radius: radius, length: high - low,
            isInner: cylinder.isInner, isStartOpen: fromHigh ? highOpen : lowOpen, isEndOpen: fromHigh ? lowOpen : highOpen
        )
        if reversed { face = face.reversed }
        return face
    }
}

extension DocumentContents {
    /// The threads on the outside of the solid of `id`, a shaft's or a
    /// boss's, as a drawing shows them, where `placement` stands it: the
    /// Thread features of its body up to it, on the faces `found` says
    /// they were on when built. A bore's thread is a hole's (`holeSpecs`).
    public func shaftThreads(of id: UUID, found: [UUID: ThreadFace], placement: Placement?) -> [ShaftThread] {
        guard let body = bodies.first(where: { $0.features.contains(id) }), let last = body.features.firstIndex(of: id) else { return [] }
        var out = [ShaftThread]()
        for featureID in body.features[...last] {
            guard let feature = feature(featureID), !feature.isSuppressed, case let .thread(thread) = feature.kind,
                  let face = found[featureID], !face.isInner, let span = thread.span(on: face)
            else { continue }
            let placed = placement.map { face.placed(by: $0) } ?? face
            let size = thread.thread.standard
            out.append(ShaftThread(
                designation: thread.designation(isInner: false), start: placed.start + placed.axis * span.lowerBound,
                way: placed.axis, length: span.upperBound - span.lowerBound, diameter: placed.diameter,
                minor: size.map { Swift.min(placed.diameter, $0.minorDiameter) } ?? placed.diameter * 0.85,
                isFullLength: thread.length == nil && thread.offset <= 0
            ))
        }
        return out
    }

    /// The thread said of each bore that a Thread feature is on, by the
    /// names of the bore's faces and its diameter: how deep it goes from
    /// the mouth, nil for the whole bore.
    func boreThread(of spec: HoleSpec, found: [UUID: ThreadFace]) -> HoleThread? {
        for feature in features where !feature.isSuppressed {
            guard case let .thread(thread) = feature.kind, let face = found[feature.id], face.isInner,
                  abs(face.diameter - spec.diameter) < 1e-6, !Set(thread.face.names).isDisjoint(with: spec.faces),
                  let span = thread.span(on: face)
            else { continue }
            var said = thread.thread
            if said.tolerance.isEmpty, let size = said.standard { said.tolerance = size.usualClass(isInner: true) }
            // As deep from the mouth as its far end, which is the face's
            // own length along from the end it starts at.
            let fromMouth = face.isStartOpen ? span.upperBound : face.length - span.lowerBound
            said.depth = fromMouth >= face.length - 1e-6 ? nil : fromMouth
            said.isTapped = false
            return said
        }
        return nil
    }
}

/// A thread on the outside of a solid, as a drawing shows it: its
/// designation, from where along which way and how far, and its major and
/// minor diameters.
public struct ShaftThread: Hashable, Sendable {
    public var designation: String
    /// On the axis, where the thread begins, and the unit way it runs.
    public var start: SIMD3<Double>
    public var way: SIMD3<Double>
    public var length: Double
    /// The face's, which is about the thread's major.
    public var diameter: Double
    public var minor: Double
    /// It runs the whole face, so that its length need not be said.
    public var isFullLength: Bool
}

// A shaft's thread on a drawing that dimensions itself: its designation
// said in place of the shaft's diameter, on the dimension that gives it,
// with its length after it where it does not run the whole face; and the
// thin line a thread is drawn with at its minor diameter, ISO 6410's,
// along it from the side and three quarters of a circle looked at end on.
// A bore's thread is a hole's (DrawingHoles.swift).

extension DrawingGeometry {
    /// The shaft thread a diameter dimension measures on `view`: one whose
    /// side is the circle measured, end on, or the two sides measured
    /// across it, from the side.
    func shaftThread(measured measure: DimensionMeasure, on view: Drawing.View) -> ShaftThread? {
        let frame = frame(of: view)
        let size = views[view.id].map { simd_reduce_max($0.high - $0.low) } ?? 1
        let slack = Swift.max(1e-3, size * 1e-4)
        for thread in threads.joined() {
            let at = frame.project(thread.start, from: origin)
            switch measure {
            case let .radial(center, radius, _, _, _, _):
                guard abs(abs(simd_dot(thread.way, frame.toward)) - 1) < 1e-6,
                      simd_distance(SIMD2(at.x, at.y), center) <= slack, abs(radius - thread.diameter / 2) <= slack
                else { continue }
                return thread
            case let .linear(axis, from, to):
                guard abs(simd_dot(thread.way, frame.toward)) < 1e-6 else { continue }
                let way = SIMD2(simd_dot(thread.way, frame.right), simd_dot(thread.way, frame.up))
                let middle = (from.at + to.at) / 2
                guard abs(way[axis]) < 1e-6, abs(middle - SIMD2(at.x, at.y)[axis]) <= slack,
                      abs(abs(to.at - from.at) - thread.diameter) <= slack
                else { continue }
                return thread
            default:
                continue
            }
        }
        return nil
    }
}

extension Drawing {
    /// What a diameter dimension of a threaded shaft says: the thread, and
    /// how long where it does not run the whole face. Nil where it measures
    /// no shaft thread.
    func shaftCallout(of dimension: Dimension, _ measure: DimensionMeasure, on view: View, in geometry: DrawingGeometry) -> [String]? {
        guard dimension.kind == .diameter, let thread = geometry.shaftThread(measured: measure, on: view) else { return nil }
        var line = (dimension.count > 1 ? "\(dimension.count)× " : "") + thread.designation
        if !thread.isFullLength { line += " × " + figures.length(thread.length) }
        return [line]
    }

    /// The thin lines of the shafts' threads: see above. From the side, a
    /// line each side at the minor diameter as far as the thread goes, and
    /// a thick one across where it stops short of the face's end; end on,
    /// three quarters of a circle at the minor diameter, open at the top
    /// right, where the shaft's circle is seen.
    func drawShaftThreads(_ geometry: DrawingGeometry, into out: inout SheetDrawing) {
        let threads = geometry.threads.joined()
        guard !threads.isEmpty else { return }
        for view in views where !view.isIsometric && view.detail == nil && geometry.views[view.id]?.isEmpty == false {
            let frame = geometry.frame(of: view)
            let scale = self.scale(of: view)
            let maps = breakMaps(of: view, in: geometry)
            let size = geometry.views[view.id].map { simd_reduce_max($0.high - $0.low) } ?? 1
            let slack = Swift.max(1e-3, size * 1e-4)
            let circles = (geometry.shapes[view.id] ?? []).filter { $0.isWholeCircle && !$0.isHidden }
            for thread in threads {
                let projected = frame.project(thread.start, from: geometry.origin)
                let at = SIMD2(projected.x, projected.y)
                let facing = simd_dot(thread.way, frame.toward)
                if abs(abs(facing) - 1) < 1e-6 {
                    guard circles.contains(where: { shape in
                        guard case let .circle(center, radius, _, _) = shape.form else { return false }
                        return simd_distance(center, at) <= slack && abs(radius - thread.diameter / 2) <= slack
                    }), let center = maps.forward(at)
                    else { continue }
                    let middle = view.position + center * scale
                    let radius = thread.minor / 2 * scale
                    let steps = 36
                    let arc = (0...steps).map { step in
                        let turn = (0.5 + 1.5 * Double(step) / Double(steps)) * .pi
                        return middle + SIMD2(cos(turn), sin(turn)) * radius
                    }
                    out.strokes.append(.init(points: arc, weight: .thin, view: view.id, layer: .visible))
                } else if abs(facing) < 1e-6 {
                    let way = SIMD2(simd_dot(thread.way, frame.right), simd_dot(thread.way, frame.up))
                    let across = SIMD2(-way.y, way.x)
                    // A section through its axis shows the thread the same;
                    // one in front of it shows nothing of it.
                    if let section = view.section {
                        let plane = section.plane
                        var place = SIMD3<Double>.zero
                        place[plane.axis.index] = plane.position
                        let normal = section.normal(seenThrough: frame)
                        let off = simd_dot(thread.start - place, normal) * (simd_dot(normal, frame.toward) > 0 ? 1 : -1)
                        if off > 1e-6 { continue }
                    }
                    func line(_ from: SIMD2<Double>, _ to: SIMD2<Double>, _ weight: SheetDrawing.Weight) {
                        guard let a = maps.forward(from), let b = maps.forward(to) else { return }
                        out.strokes.append(.init(
                            points: [view.position + a * scale, view.position + b * scale], weight: weight, view: view.id, layer: .visible
                        ))
                    }
                    for side in [-1.0, 1.0] {
                        line(at + across * side * thread.minor / 2, at + across * side * thread.minor / 2 + way * thread.length, .thin)
                    }
                    if !thread.isFullLength {
                        let end = at + way * thread.length
                        line(end - across * thread.diameter / 2, end + across * thread.diameter / 2, .visible)
                    }
                }
            }
        }
    }
}

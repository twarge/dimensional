// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

// A pattern or a mirror being set up from the rail: what it repeats, worked
// out from what is selected, and the numbers it starts with, worked out
// from the size of what it repeats, so that the first preview is already a
// useful one. It ends as one Mirrored, LinearPattern, PolarPattern or
// ScaledPattern feature — or a Mirror, for a mirror image kept apart.
//
// Directions, axes and planes are in the coordinates of the body repeated,
// as the features themselves keep them.

/// What a pattern does with what it repeats.
public enum PatternKind: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case linear, polar, scaled, mirror

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .linear: "Linear"
        case .polar: "Polar"
        case .scaled: "Scaled"
        case .mirror: "Mirror"
        }
    }
}

/// A pattern as it is being set up.
public struct PatternDraft: Hashable, Sendable {
    public var kind: PatternKind
    /// The solid it is built on: the tip of the body repeated.
    public var target: UUID
    /// The features repeated, in the history's order; empty for the whole solid.
    public var sources: [UUID]
    public var isWholeSolid: Bool { sources.isEmpty }
    /// A pattern of bodies (PatternBodies.swift): of the body `target` is
    /// in, made beside it in its part, its solid the copies alone and the
    /// body left as it is. Of the whole solid only.
    public var isApart = false

    /// The middle of what is repeated, and how far it reaches from there
    /// along each axis, in the body's coordinates.
    public var center = SIMD3<Double>.zero
    public var halfSize = SIMD3<Double>(repeating: 5)
    /// The middle of the solid it is on.
    public var solidCenter = SIMD3<Double>.zero

    // Linear
    public var direction = SIMD3<Double>(1, 0, 0)
    public var spacing = 10.0
    public var count = 3
    /// A second run across the first, making a grid; one row is none.
    public var rows = 1
    public var rowDirection = SIMD3<Double>(0, 1, 0)
    public var rowSpacing = 10.0

    // Polar
    public var origin = SIMD3<Double>.zero
    public var axis = SIMD3<Double>(0, 0, 1)
    /// Something of the model the copies turn about, or a datum axis:
    /// `origin` and `axis` are then where it was found, turned the other
    /// way where `isAxisReversed`. Neither, they are the line itself.
    public var axisReference: Feature.PolarPattern.AxisReference?
    public var axisDatum: UUID?
    public var isAxisReversed = false
    /// Degrees the copies are spread over: 360 shares a whole turn evenly.
    public var sweep = 360.0
    public var polarCount = 6

    // Scaled
    public var factor = 1.5
    public var scaledCount = 2

    // Mirror
    public var planeOrigin = SIMD3<Double>.zero
    public var planeNormal = SIMD3<Double>(1, 0, 0)
    /// Of the whole solid: the image joined to it (a Mirrored of the whole
    /// solid) rather than a solid of its own (a Mirror).
    public var joinsMirror = true

    /// The calculations typed for its numbers, by the key the inspector
    /// keeps each under, so that what is made follows the document's values.
    public var formulas: [String: String] = [:]

    public init(kind: PatternKind, target: UUID, sources: [UUID]) {
        self.kind = kind
        self.target = target
        self.sources = sources
    }

    /// Degrees from one copy to the next round the axis: a whole turn
    /// shares out evenly with none on top of the first.
    public var angleBetween: Double {
        Feature.PolarPattern.step(over: sweep, count: polarCount)
    }

    /// How far it reaches along `direction`, end to end.
    public func extent(along direction: SIMD3<Double>) -> Double {
        let unit = simd_length(direction) > 1e-12 ? simd_normalize(direction) : SIMD3(1, 0, 0)
        return 2 * simd_dot(abs(unit), halfSize)
    }

    /// A spacing that leaves room between copies of something `extent`
    /// long: half as much again, rounded up to a number worth reading.
    public static func roomyStep(for extent: Double) -> Double {
        let wanted = max(extent * 1.5, 1)
        let scale = pow(10, floor(log10(wanted)))
        for step in [1.0, 2, 2.5, 5, 10] where step * scale >= wanted - 1e-9 {
            return step * scale
        }
        return 10 * scale
    }

    /// Spacings and axes chosen from the size of what is repeated: copies
    /// side by side with room between them, and round the middle of the
    /// solid they are on, or of the body's origin for a whole solid.
    public mutating func fitDefaults() {
        spacing = Self.roomyStep(for: extent(along: direction))
        rowSpacing = Self.roomyStep(for: extent(along: rowDirection))
        if isWholeSolid {
            origin = .zero
            planeOrigin = .zero
        } else {
            origin = solidCenter
            planeOrigin = solidCenter
        }
    }

    /// Points `direction` the way an edge runs, from an edge's direction:
    /// along it, the way that is mostly positive, so that copies go out
    /// toward +X, +Y or +Z.
    public static func onward(_ direction: SIMD3<Double>) -> SIMD3<Double> {
        guard simd_length(direction) > 1e-12 else { return SIMD3(1, 0, 0) }
        let unit = simd_normalize(direction)
        let largest = [0, 1, 2].max { abs(unit[$0]) < abs(unit[$1]) }!
        let pointed = unit[largest] < 0 ? -unit : unit
        // Square to an axis it is all but on, so that the numbers read cleanly.
        return pointed.rounded(toward: 1e-9)
    }

    /// Where the copies are, after the original: of a linear pattern,
    /// offsets; of the others, nothing (they are turned or grown in place).
    public var offsets: [SIMD3<Double>] {
        guard kind == .linear else { return [] }
        let first = simd_length(direction) > 1e-12 ? simd_normalize(direction) : SIMD3(1, 0, 0)
        let second = simd_length(rowDirection) > 1e-12 ? simd_normalize(rowDirection) : SIMD3(0, 1, 0)
        var found = [SIMD3<Double>]()
        for row in 0..<max(rows, 1) {
            for column in 0..<max(count, 1) where row > 0 || column > 0 {
                found.append(first * spacing * Double(column) + second * rowSpacing * Double(row))
            }
        }
        return found
    }

    /// Where the far end of the run is: the middle of the last copy along
    /// the first direction, which the canvas's arrow pulls.
    public var runEnd: SIMD3<Double> {
        let unit = simd_length(direction) > 1e-12 ? simd_normalize(direction) : SIMD3(1, 0, 0)
        return center + unit * spacing * Double(max(count - 1, 1))
    }

    /// The feature it makes.
    public var kindOfFeature: Feature.Kind {
        switch kind {
        case .linear:
            var pattern = Feature.LinearPattern(target: target, sources: sources)
            pattern.isWholeSolid = isWholeSolid
            pattern.isApart = isApart && isWholeSolid
            pattern.first = Feature.LinearPattern.Run(direction: direction, spacing: spacing, count: max(count, 1))
            if rows > 1 {
                pattern.second = Feature.LinearPattern.Run(direction: rowDirection, spacing: rowSpacing, count: rows)
            }
            return .linearPattern(pattern)
        case .polar:
            var pattern = Feature.PolarPattern(target: target, sources: sources)
            pattern.isWholeSolid = isWholeSolid
            pattern.isApart = isApart && isWholeSolid
            pattern.origin = origin
            pattern.axis = axis
            pattern.axisReference = axisReference
            pattern.axisDatum = axisReference == nil ? axisDatum : nil
            pattern.isReversed = (axisReference != nil || axisDatum != nil) && isAxisReversed
            pattern.count = max(polarCount, 1)
            pattern.angle = sweep
            return .polarPattern(pattern)
        case .scaled:
            var pattern = Feature.ScaledPattern(target: target, sources: sources)
            pattern.isWholeSolid = isWholeSolid
            pattern.isApart = isApart && isWholeSolid
            pattern.factor = factor
            pattern.count = max(scaledCount, 1)
            return .scaledPattern(pattern)
        case .mirror:
            // Of bodies, the image is a body beside the one it is of.
            if isWholeSolid, !joinsMirror || isApart {
                var mirror = Feature.Mirror(target: target)
                mirror.isApart = isApart
                mirror.origin = planeOrigin
                mirror.normal = planeNormal
                return .mirror(mirror)
            }
            var mirrored = Feature.Mirrored(target: target, sources: sources)
            mirrored.isWholeSolid = isWholeSolid
            mirrored.origin = planeOrigin
            mirrored.normal = planeNormal
            return .mirrored(mirrored)
        }
    }

    /// What the feature is named after.
    public var baseName: String {
        switch kind {
        case .linear: "LinearPattern"
        case .polar: "CircularPattern"
        case .scaled: "Scaled"
        case .mirror: isWholeSolid && (!joinsMirror || isApart) ? "Mirror" : "Mirrored"
        }
    }

    /// `base` with the pattern at its end, as `feature` (whose id and name
    /// are kept from one preview to the next).
    public func contents(adding feature: Feature, to base: DocumentContents) -> DocumentContents {
        var made = feature
        made.kind = kindOfFeature
        made.formulas = formulas.filter { made.number($0.key) != nil }
        // A pattern of bodies is in the part the body is in, beside it;
        // one in a body says nothing of where it is.
        made.container = made.isPatternOfBodies ? base.partOf[target] : nil
        var contents = base
        contents.put(made)
        return contents
    }
}

extension DocumentContents {
    /// Puts `feature` where the feature of its id stands, or at the end of
    /// the history when there is none: a tool changing a feature already
    /// made leaves it where it was, and one making a new one adds it.
    public mutating func put(_ feature: Feature) {
        if let index = features.firstIndex(where: { $0.id == feature.id }) {
            features[index] = feature
        } else {
            features.append(feature)
        }
    }
}

extension DocumentContents {
    /// What a pattern of the selected features repeats, and onto which
    /// solid: features that each add to or cut from one body, in the
    /// history's order, built onto its tip; or one solid on its own, which
    /// is repeated whole. A sketch a hole or a pad was made from stands for
    /// what was made from it. With `whole`, the solid the first of them is
    /// on is repeated whole whatever they are. Nil when the selection is
    /// neither.
    public func patternSubject(of selection: Set<UUID>, whole: Bool = false) -> (target: UUID, sources: [UUID])? {
        guard !selection.isEmpty else { return nil }
        // A sketch picked stands for what was swept from it.
        var picked = Set<UUID>()
        for id in selection {
            guard let feature = feature(id) else { continue }
            if feature.isSketch {
                for user in features where Self.repeats(user) && user.inputs.first == id { picked.insert(user.id) }
            } else {
                picked.insert(id)
            }
        }
        guard !picked.isEmpty else { return nil }
        let chosen = features.filter { picked.contains($0.id) }
        // What shows solids again, or holds them, has no solid of its own
        // to build on: it is repeated whole, as bodies (`repeatsShown`).
        if chosen.count == 1, repeatsShown(chosen[0].id) { return (chosen[0].id, []) }
        if whole, let body = body(containing: chosen[0].id) { return (body.tip, []) }
        if chosen.allSatisfy(Self.repeats) {
            let bodies = Set(chosen.compactMap { body(containing: $0.id)?.base })
            guard bodies.count == 1, let body = body(containing: chosen[0].id) else { return nil }
            return (body.tip, chosen.map(\.id))
        }
        // One solid, repeated whole.
        guard chosen.count == 1, let body = body(containing: chosen[0].id), !chosen[0].isPart,
              !chosen[0].isInstance, !chosen[0].isOptical else { return nil }
        return (body.tip, [])
    }

    /// Whether a pattern of `id` can only be one of bodies
    /// (PatternBodies.swift), its copies beside what it repeats: an
    /// instance, a part or a pattern that places copies, which has no
    /// solid of its own for copies to be joined to.
    public func repeatsShown(_ id: UUID) -> Bool {
        feature(id).map { $0.showsAgain || $0.isPart } ?? false
    }

    /// Whether a pattern can repeat a feature by itself: something that
    /// adds to or cuts from a solid already there, or another pattern.
    static func repeats(_ feature: Feature) -> Bool {
        switch feature.kind {
        case let .extrude(extrude): extrude.operation != .new
        case let .revolve(revolve): revolve.operation != .new
        case let .helix(helix): helix.operation != .new
        case let .sweep(sweep): sweep.operation != .new
        case let .loft(loft): loft.operation != .new
        case .hole: true
        default: feature.isPattern
        }
    }

    /// The box round what the features `sources` sweep, from their sketches,
    /// in the coordinates of the body they are in: the drawn outline of each,
    /// put on its plane. `planes` gives a sketch's plane where it is not the
    /// one it keeps (one attached to a face, as last built). Nil when none
    /// of them has a sketch to measure.
    public func sketchBox(
        of sources: [UUID], planes: [UUID: Placement] = [:]
    ) -> (min: SIMD3<Double>, max: SIMD3<Double>)? {
        var low = SIMD3<Double>(repeating: .infinity), high = SIMD3<Double>(repeating: -.infinity)
        func take(_ id: UUID) {
            guard let feature = feature(id) else { return }
            if feature.isPattern {
                for source in feature.inputs.dropFirst() { take(source) }
                return
            }
            guard let sketchID = feature.inputs.first, let sketchFeature = self.feature(sketchID),
                  case let .sketch(sketch) = sketchFeature.kind else { return }
            let plane = planes[sketchID] ?? sketch.plane
            var points = sketch.segments.flatMap { $0.polyline() }
            for piece in sketch.geometry where !piece.isConstruction {
                switch piece.kind {
                case .point: points.append(piece.start)
                case .circle, .arc: points.append(piece.center)
                default: break
                }
            }
            // A hole is as wide as it is drilled, round each of its points.
            var reach = 0.0
            if case let .hole(hole) = feature.kind {
                reach = hole.diameter / 2
                if case let .counterbore(diameter, _) = hole.mouth { reach = diameter / 2 }
                if case let .countersink(diameter, _) = hole.mouth { reach = diameter / 2 }
                if case let .counterdrill(diameter, _, _) = hole.mouth { reach = diameter / 2 }
            }
            for point in points {
                for corner in [SIMD2(-reach, -reach), SIMD2(reach, reach), SIMD2(-reach, reach), SIMD2(reach, -reach)] {
                    let placed = plane.place(SIMD3(point.x + corner.x, point.y + corner.y, 0))
                    low = simd_min(low, placed)
                    high = simd_max(high, placed)
                }
            }
        }
        for source in sources { take(source) }
        return low.x <= high.x ? (low, high) : nil
    }

    /// A pattern of the selected features or solid, set up with numbers
    /// fitted to what it repeats: `solidBox` is the box round the solid it
    /// is on, in the body's coordinates, as last built.
    public func patternDraft(
        _ kind: PatternKind, of selection: Set<UUID>, whole: Bool = false,
        solidBox: (min: SIMD3<Double>, max: SIMD3<Double>)?, planes: [UUID: Placement] = [:]
    ) -> PatternDraft? {
        guard let subject = patternSubject(of: selection, whole: whole) else { return nil }
        var draft = PatternDraft(kind: kind, target: subject.target, sources: subject.sources)
        let box = subject.sources.isEmpty ? solidBox : sketchBox(of: subject.sources, planes: planes) ?? solidBox
        if let box {
            draft.center = (box.min + box.max) / 2
            draft.halfSize = simd_max((box.max - box.min) / 2, SIMD3(repeating: 0.5))
        }
        if let solidBox { draft.solidCenter = (solidBox.min + solidBox.max) / 2 }
        // Round the axis square to the sketch its first feature was drawn
        // on: holes on a top face go round an upright axis.
        if let first = subject.sources.first, let sketchID = feature(first)?.inputs.first,
           case let .sketch(sketch)? = feature(sketchID)?.kind {
            let normal = (planes[sketchID] ?? sketch.plane).zAxis
            draft.axis = PatternDraft.onward(normal)
            // Copies run across the sketch's plane, not out of it.
            let along = (planes[sketchID] ?? sketch.plane).xAxis
            draft.direction = PatternDraft.onward(along)
            draft.rowDirection = PatternDraft.onward(simd_cross(draft.axis, draft.direction))
        }
        draft.fitDefaults()
        return draft
    }
}

extension SIMD3 where Scalar == Double {
    /// With parts smaller than `tolerance` made nothing.
    func rounded(toward tolerance: Double) -> SIMD3<Double> {
        SIMD3(abs(x) < tolerance ? 0 : x, abs(y) < tolerance ? 0 : y, abs(z) < tolerance ? 0 : z)
    }
}

// MARK: Edges as directions

/// A straight edge: a point on it and the way it runs.
public struct EdgeLine: Hashable, Sendable {
    public var point: SIMD3<Double>
    public var direction: SIMD3<Double>
    public var length: Double
}

extension DimensionalMesh {
    /// The straight edge numbered `edge`: through its middle, the way it
    /// runs. Nil when it is not straight, or not there.
    public func line(ofEdge edge: Int) -> EdgeLine? {
        var points = [SIMD3<Double>]()
        for segment in 0..<edgeCount where edgeID(ofSegment: segment) == UInt32(edge) {
            for end in 0..<2 {
                points.append(SIMD3<Double>(vertices[Int(edgeIndices[segment * 2 + end])].position))
            }
        }
        guard let first = points.first else { return nil }
        // Its two ends are the points farthest apart.
        var far = first, farthest = 0.0
        for point in points where simd_length(point - first) > farthest {
            far = point
            farthest = simd_length(point - first)
        }
        var other = far, longest = 0.0
        for point in points where simd_length(point - far) > longest {
            other = point
            longest = simd_length(point - far)
        }
        guard longest > 1e-9 else { return nil }
        let direction = (other - far) / longest
        // Straight: nothing of it off the line between its ends.
        let tolerance = Swift.max(longest * 1e-4, 1e-6)
        for point in points {
            let offset = point - far
            if simd_length(offset - simd_dot(offset, direction) * direction) > tolerance { return nil }
        }
        return EdgeLine(point: (far + other) / 2, direction: direction, length: longest)
    }
}

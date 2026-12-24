// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

// The numbers that drive a body, as a drawing dimensions it.
//
// A drawing that dimensions itself first gives what the designer typed: the
// driving dimensions of the sketches its bodies are swept from, and the
// lengths of the sweeps. Those are read from the history here, as places in
// the model where the body is drawn, with the names of the faces each end
// lies on; the lines alone cannot say which of the sizes they show were
// meant and which merely follow.
//
// Each driver goes once onto the view where it reads true: a sketch's on a
// view that looks square at the sketch's plane, a length on one that has it
// across or up the sheet. It is held by the edges its faces name, so that
// it follows the model, and where nothing named is there, by the place.
//
// What the history does not drive, an imported solid, is still dimensioned
// from its lines (see `Drawing.dimensionAutomatically`).
//
// A sketch's reference dimensions are read with the rest and told apart
// (`isReference`): they measure what the driving ones already hold, and a
// drawing gives one in brackets, after everything that drives, only where
// the finished part has an edge the view sees at each of its ends. One
// between construction lines, or to a corner since cut away, is left off.

/// A number that drives a body, where it is in the model.
public struct DrawingDriver: Hashable, Sendable {
    public enum Measure: Hashable, Sendable {
        /// From the first end to the second, along `along`: a unit way in
        /// the model.
        case length(along: SIMD3<Double>)
        /// Of the circle or arc about the first end, of `radius`, square to
        /// `axis`.
        case radial(axis: SIMD3<Double>, radius: Double, isDiameter: Bool)
        /// Between the lines through the two ends that run the two ways,
        /// in the plane square to `axis`.
        case angle(axis: SIMD3<Double>, ways: [SIMD3<Double>])
        /// A fillet's radius, or an even chamfer's distance back, on the
        /// faces whose names start with the first end's one name: wherever
        /// a view sees them end on, an arc or a slant.
        case blend(size: Double, isChamfer: Bool)
    }

    /// One of the things a driver measures between.
    public struct End: Hashable, Sendable {
        /// Where it is in the model, where the body is drawn.
        public var at: SIMD3<Double>
        /// The faces it lies on, by name (`Pad.e3`): what finds its edge on
        /// a view.
        public var faces: [String]
        /// The sketch's origin or one of its axes, which no edge is.
        public var isOrigin = false

        public init(at: SIMD3<Double>, faces: [String], isOrigin: Bool = false) {
            self.at = at
            self.faces = faces
            self.isOrigin = isOrigin
        }
    }

    /// The same for as long as the history says the same:
    /// `Sketch1/DistanceX(0.1,0.2)` or `Pad/length`.
    public var id: String
    /// The feature whose number it is: the sketch, or the sweep.
    public var feature: UUID
    /// What that feature is called where it is shown.
    public var label: String
    public var measure: Measure
    public var ends: [End]
    /// The normal of the sketch it is a dimension of, when it is one: the
    /// way a view looks to see it as it was drawn. Nil for a sweep's own
    /// length, which is seen from the side.
    public var plane: SIMD3<Double>?
    /// The size as the history has it: millimeters, or degrees.
    public var value: Double
    /// What the designer called it, when it has a name of its own.
    public var name: String?
    /// The calculation it follows, when one drives it (`plate width`).
    public var formula: String?
    /// How far over and under the history says it may be made, in the
    /// unit of `value`: what the drawing writes after the size.
    public var tolerance: SizeTolerance?
    /// How many alike it speaks for: holes, equal circles, copies, or the
    /// steps of a pattern.
    public var count = 1
    /// The number of the history it is, where it is one a drawing can
    /// set: nil where the size is not one number as the history keeps it,
    /// a box that its part has put somewhere else.
    public var source: Source?
    /// A reference dimension of its sketch: it measures, and drives
    /// nothing, so a drawing says it in brackets and it cannot be set.
    public var isReference = false
    /// A size of a body made only of boxes, cylinders and balls, which a
    /// drawing dimensions from its lines: no dimension is made from it,
    /// and it is kept for what a dimension that measures it finds there,
    /// what the model says the size may be out by and the number that
    /// typing over it changes.
    public var isOutline = false

    /// The number of the history a driver gives, and what the size is of
    /// it: `factor` times the number and `offset` more. The factor is 2
    /// for a diameter the history keeps as a radius and −1 for a distance
    /// it keeps below zero; the offset is half a box's size, for how far
    /// its face stands from the origin when the history keeps where its
    /// middle is.
    public struct Source: Hashable, Sendable {
        public var place: ValueReport.Place
        public var factor: Double
        public var offset: Double

        public init(_ place: ValueReport.Place, factor: Double = 1, offset: Double = 0) {
            self.place = place
            self.factor = factor
            self.offset = offset
        }
    }

    /// A named value it is, when its calculation is no more than the name.
    public var valueName: String? {
        guard let formula = formula?.trimmingCharacters(in: .whitespaces), !formula.isEmpty,
              formula.unicodeScalars.allSatisfy({ CharacterSet.letters.contains($0) || $0 == " " || $0 == "_" })
        else { return nil }
        return formula
    }
}

// MARK: Reading the drivers from the history

extension DocumentContents {
    /// The drivers of the body that `id` is the end of, or a feature of:
    /// its sketches' driving dimensions and its sweeps' lengths, as the
    /// history before `id` has them. `planes` are where the sketches
    /// attached to faces are now, `sketches` sketches solved anew round
    /// what they project, and `frames` where each feature's coordinates
    /// stand in the document, as the build left them.
    public func drawingDrivers(
        of id: UUID, planes: [UUID: Placement] = [:], sketches: [UUID: Feature.Sketch] = [:],
        frames: [UUID: Placement]? = nil
    ) -> [DrawingDriver] {
        var visited = Set<UUID>()
        let drivers = drawingDrivers(of: id, planes: planes, sketches: sketches, frames: frames ?? self.frames, visited: &visited)
        // A body made only of boxes, cylinders and balls, rounded or
        // beveled or not, is read from its lines: its outline says those
        // sizes as they are, and says a shaft's steps and a ball's size as
        // a drawing does. Its history drives it once a sketch is in it.
        // Its sizes are still given, marked as ones no dimension is made
        // from: a dimension read from the lines that measures one says
        // what the model says it may be out by, and can be typed over.
        let drawn = drivers.contains { driver in
            // What only measures does not drive it.
            guard !driver.isReference else { return false }
            switch feature(driver.feature)?.kind {
            case .sketch, .extrude, .revolve, .hole, .linearPattern: return true
            default: return false
            }
        }
        guard !drawn else { return drivers }
        return drivers.filter { !$0.isReference }.map { driver in
            var driver = driver
            driver.isOutline = true
            return driver
        }
    }

    /// Where the body `id` is the end of has its origin, in the model: the
    /// origin of the plane of the first sketch it is built from, which is
    /// the point that sketch calls ORIGIN. Nil for a body built from no
    /// sketch, whose origin is where its part puts it.
    public func drawnOrigin(of id: UUID, planes: [UUID: Placement] = [:], frames: [UUID: Placement]? = nil) -> SIMD3<Double>? {
        guard let body = bodies.first(where: { $0.features.contains(id) }), let last = body.features.firstIndex(of: id)
        else { return nil }
        let frames = frames ?? self.frames
        for step in body.features[...last].compactMap({ feature($0) }) where !step.isSuppressed {
            for input in step.inputs {
                guard let drawn = feature(input), case let .sketch(sketch) = drawn.kind else { continue }
                return (frames[input] ?? .identity).then(planes[input] ?? sketch.plane).position
            }
        }
        return nil
    }

    private func drawingDrivers(
        of id: UUID, planes: [UUID: Placement], sketches: [UUID: Feature.Sketch], frames: [UUID: Placement],
        visited: inout Set<UUID>
    ) -> [DrawingDriver] {
        guard let body = bodies.first(where: { $0.features.contains(id) }),
              let last = body.features.firstIndex(of: id), visited.insert(id).inserted
        else { return [] }
        let chain = body.features[...last].compactMap { feature($0) }.filter { !$0.isSuppressed }
        // How many times each feature is made: once, and again for each
        // copy a pattern after it makes.
        var made = [UUID: Int]()
        for feature in chain {
            let sources: [UUID], count: Int
            switch feature.kind {
            case let .linearPattern(pattern) where !pattern.isWholeSolid:
                sources = pattern.sources
                count = Swift.max(pattern.first.count, 1) * Swift.max(pattern.second?.count ?? 1, 1)
            case let .polarPattern(pattern) where !pattern.isWholeSolid:
                sources = pattern.sources
                count = Swift.max(pattern.count, 1)
            default:
                continue
            }
            for source in sources { made[source, default: 1] *= count }
        }
        /// A sketch where the body is drawn: as it was solved, and its plane.
        func drawn(_ id: UUID) -> Drawn? {
            guard let drawn = feature(id), case let .sketch(kept) = drawn.kind else { return nil }
            let sketch = sketches[id] ?? kept
            return Drawn(feature: drawn, sketch: sketch, plane: (frames[id] ?? .identity).then(planes[id] ?? sketch.plane))
        }

        var drivers = [DrawingDriver]()
        var read = Set<UUID>()
        for feature in chain {
            let copies = made[feature.id] ?? 1
            switch feature.kind {
            case let .extrude(extrude):
                guard let profile = drawn(extrude.sketch) else { continue }
                if read.insert(extrude.sketch).inserted {
                    drivers += Self.drivers(
                        of: profile.sketch, called: profile.feature, sweptBy: feature, on: profile.plane, copies: copies
                    )
                }
                drivers += Self.drivers(
                    of: extrude, feature, sketch: profile.sketch, on: profile.plane,
                    start: planes[feature.id].map { (frames[feature.id] ?? .identity).then($0) }
                )
            case let .revolve(revolve):
                guard let profile = drawn(revolve.sketch), read.insert(revolve.sketch).inserted else { continue }
                drivers += Self.drivers(
                    of: profile.sketch, called: profile.feature, sweptBy: feature, on: profile.plane, copies: copies
                )
            case let .hole(hole):
                guard let marks = drawn(hole.sketch) else { continue }
                if read.insert(hole.sketch).inserted {
                    // Where the holes are; how big is the hole's own.
                    drivers += Self.drivers(
                        of: marks.sketch, called: marks.feature, sweptBy: feature, on: marks.plane, copies: copies,
                        sizes: false
                    )
                }
                if let size = Self.driver(of: hole, feature, sketch: marks.sketch, on: marks.plane, copies: copies) {
                    drivers.append(size)
                }
            case let .fillet(blend), let .chamfer(blend):
                guard blend.size > 1e-9 else { continue }
                var isChamfer = false
                if case .chamfer = feature.kind {
                    // Only a chamfer as far back on both faces is one size.
                    guard blend.secondSize == nil, blend.angle == nil else { continue }
                    isChamfer = true
                }
                let key = isChamfer ? "length" : "radius"
                drivers.append(DrawingDriver(
                    id: "\(feature.name)/size", feature: feature.id, label: feature.label,
                    measure: .blend(size: blend.size, isChamfer: isChamfer),
                    ends: [.init(at: .zero, faces: [feature.name + "."])], value: blend.size,
                    formula: feature.formulas[key], tolerance: feature.tolerances[key],
                    source: .init(.number(feature: feature.id, key: key))
                ))
            case let .linearPattern(pattern) where !pattern.isWholeSolid:
                drivers += linearSpacing(of: pattern, feature, frames: frames, drawn: drawn)
            case let .boolean(boolean):
                // What is joined to it or cut from it is driven by its own history.
                for tool in boolean.tools {
                    drivers += drawingDrivers(of: tool, planes: planes, sketches: sketches, frames: frames, visited: &visited)
                }
            case .box, .cylinder, .sphere:
                drivers += Self.drivers(ofPrimitive: feature, frame: frames[feature.id] ?? .identity)
            default:
                continue
            }
        }
        return drivers
    }

    /// A sketch as a body built from it sees it.
    struct Drawn {
        var feature: Feature
        var sketch: Feature.Sketch
        /// Its plane, where the body is drawn.
        var plane: Placement
    }

    /// The spacing of a linear pattern's copies along each of its runs,
    /// from a place on the first feature it repeats to the same place on
    /// the next copy, and how many such steps there are.
    private func linearSpacing(
        of pattern: Feature.LinearPattern, _ feature: Feature, frames: [UUID: Placement], drawn: (UUID) -> Drawn?
    ) -> [DrawingDriver] {
        guard let first = pattern.sources.first.flatMap({ self.feature($0) }) else { return [] }
        let profile: UUID
        switch first.kind {
        case let .extrude(extrude): profile = extrude.sketch
        case let .revolve(revolve): profile = revolve.sketch
        case let .hole(hole): profile = hole.sketch
        default: return []
        }
        guard let marks = drawn(profile) else { return [] }
        // A circle's center where it has one, or where its first line starts.
        let pieces = marks.sketch.geometry.filter { !$0.isConstruction }
        let spot: SIMD2<Double>
        if let round = pieces.first(where: { $0.kind == .circle || $0.kind == .arc || $0.kind == .point }) {
            spot = round.kind == .point ? round.start : round.center
        } else if let line = pieces.first(where: { $0.kind == .line }) {
            spot = line.start
        } else {
            return []
        }
        let at = marks.plane.place(SIMD3(spot.x, spot.y, 0))
        let rotation = (frames[feature.id] ?? .identity).rotation
        var found = [DrawingDriver]()
        for (key, run) in [("first", Optional(pattern.first)), ("second", pattern.second)] {
            guard let run, run.count > 1, simd_length(run.direction) > 1e-12, abs(run.spacing) > 1e-9,
                  (run.spacings ?? []).allSatisfy({ abs($0 - run.spacing) < 1e-9 })
            else { continue }
            let way = simd_normalize(rotation.act(run.direction))
            // The number by its name, which is its argument's.
            let number = key == "first" ? "spacing" : "spacing2"
            var driver = DrawingDriver(
                id: "\(feature.name)/\(key)Spacing", feature: feature.id, label: feature.label, measure: .length(along: way),
                ends: [.init(at: at, faces: []), .init(at: at + way * run.spacing, faces: [])], value: abs(run.spacing),
                formula: feature.formulas[number], tolerance: feature.tolerances[number]
            )
            driver.count = run.count - 1
            driver.source = .init(.number(feature: feature.id, key: number), factor: run.spacing < 0 ? -1 : 1)
            found.append(driver)
        }
        return found
    }

    /// A hole's diameter, about the first of its centers, for every hole it
    /// drills and every copy of them.
    static func driver(
        of hole: Feature.Hole, _ feature: Feature, sketch: Feature.Sketch, on plane: Placement, copies: Int
    ) -> DrawingDriver? {
        var centers = [SIMD2<Double>]()
        for piece in sketch.geometry where !piece.isConstruction {
            let at: SIMD2<Double>
            switch piece.kind {
            case .circle, .arc: at = piece.center
            case .point: at = piece.start
            default: continue
            }
            if !centers.contains(where: { simd_distance($0, at) < 1e-9 }) { centers.append(at) }
        }
        guard let first = centers.first, hole.diameter > 1e-9 else { return nil }
        // Its side is the edge of its section that runs down from beneath
        // whatever is at its mouth (`Feature.Hole.section`).
        let side: Int
        switch hole.mouth {
        case .plain: side = 1
        case .countersink: side = 2
        case .counterbore, .counterdrill: side = 3
        }
        var driver = DrawingDriver(
            id: "\(feature.name)/diameter", feature: feature.id, label: feature.label,
            measure: .radial(axis: plane.zAxis, radius: hole.diameter / 2, isDiameter: true),
            ends: [.init(at: plane.place(SIMD3(first.x, first.y, 0)), faces: ["\(feature.name).e\(side)"])],
            value: hole.diameter, formula: feature.formulas["diameter"], tolerance: feature.tolerances["diameter"],
            source: .init(.number(feature: feature.id, key: "diameter"))
        )
        driver.count = centers.count * copies
        return driver
    }

    /// A box's, a cylinder's or a ball's own sizes, and how far it stands
    /// from the origin along each of the model's axes it is moved along.
    static func drivers(ofPrimitive feature: Feature, frame: Placement) -> [DrawingDriver] {
        let name = feature.name
        func driver(_ key: String, _ measure: DrawingDriver.Measure, _ ends: [DrawingDriver.End], _ value: Double) -> DrawingDriver {
            DrawingDriver(
                id: "\(name)/\(key)", feature: feature.id, label: feature.label, measure: measure, ends: ends,
                value: value, formula: feature.formulas[key], tolerance: feature.tolerances[key],
                source: .init(.number(feature: feature.id, key: key))
            )
        }
        var found = [DrawingDriver]()
        let placement: Placement
        /// The faces at its least along each of the model's axes, and how
        /// far below its middle they are.
        var low: [[String]] = [[], [], []]
        var below = SIMD3<Double>.zero
        switch feature.kind {
        case let .box(box):
            placement = frame.then(box.placement)
            let corner = frame.then(box.corner).position
            let sides = [
                ("length", box.length, placement.xAxis, ["\(name).u_min", "\(name).u_max"]),
                ("width", box.width, placement.yAxis, ["\(name).v_min", "\(name).v_max"]),
                ("height", box.height, placement.zAxis, ["\(name).start", "\(name).end"]),
            ]
            for (key, size, way, names) in sides where size > 1e-9 {
                found.append(driver(key, .length(along: way), [
                    .init(at: corner, faces: [names[0]]), .init(at: corner + way * size, faces: [names[1]]),
                ], size))
                if let axis = (0..<3).first(where: { abs(way[$0]) > 1 - 1e-9 }) {
                    low[axis] = [names[way[axis] > 0 ? 0 : 1]]
                    below[axis] = size / 2
                }
            }
        case let .cylinder(cylinder):
            placement = frame.then(cylinder.placement)
            let base = frame.then(cylinder.base).position, up = placement.zAxis
            var round = driver(
                "radius", .radial(axis: up, radius: cylinder.radius, isDiameter: true),
                [.init(at: base, faces: ["\(name).side"])], cylinder.radius * 2
            )
            round.id = "\(name)/diameter"
            // Shown as a diameter, it may be out by twice what the radius may.
            round.tolerance = round.tolerance?.scaled(by: 2)
            round.source?.factor = 2
            found.append(round)
            found.append(driver("height", .length(along: up), [
                .init(at: base, faces: ["\(name).start"]), .init(at: base + up * cylinder.height, faces: ["\(name).end"]),
            ], cylinder.height))
            for axis in 0..<3 {
                let along = abs(up[axis]) > 1 - 1e-9
                low[axis] = along ? ["\(name).\(up[axis] > 0 ? "start" : "end")"] : ["\(name).side"]
                if along { below[axis] = cylinder.height / 2 }
            }
        case let .sphere(sphere):
            placement = frame.then(sphere.placement)
            var round = driver(
                "radius", .radial(axis: placement.zAxis, radius: sphere.radius, isDiameter: true),
                [.init(at: placement.position, faces: ["\(name).side"])], sphere.radius * 2
            )
            round.id = "\(name)/diameter"
            round.tolerance = round.tolerance?.scaled(by: 2)
            round.source?.factor = 2
            found.append(round)
            low = [["\(name).side"], ["\(name).side"], ["\(name).side"]]
        default:
            return []
        }
        // Where it stands: from the origin, along each axis it is moved,
        // to its face that way, or to its middle where it is round that
        // way. The history keeps where its middle is, so the face is half
        // its size short of the number.
        let middle = placement.position
        let keys = ["placementPositionX", "placementPositionY", "placementPositionZ"]
        for axis in 0..<3 where abs(middle[axis]) > 1e-9 && abs(middle[axis] - below[axis]) > 1e-9 {
            var way = SIMD3<Double>.zero
            way[axis] = 1
            var at = middle
            at[axis] -= below[axis]
            // From the origin, at the rest of its place, so that the end is
            // found on what it is.
            var from = at
            from[axis] = 0
            var stands = driver(keys[axis], .length(along: way), [
                .init(at: from, faces: [], isOrigin: true), .init(at: at, faces: low[axis]),
            ], abs(at[axis]))
            // Where its part has put it, how far it stands is not the
            // number it keeps, which is from the part's own origin.
            let isWhereBuilt = simd_length(frame.position) < 1e-9 && abs(abs(frame.rotation.real) - 1) < 1e-12
            let factor = at[axis] < 0 ? -1.0 : 1.0
            stands.source = isWhereBuilt
                ? stands.source.map { .init($0.place, factor: factor, offset: -factor * below[axis]) } : nil
            found.append(stands)
        }
        return found
    }

    /// The dimensions of a sketch swept by `feature`, on `plane`: the
    /// sketch's plane where the body is drawn. The driving ones, and the
    /// reference ones marked as that.
    static func drivers(
        of sketch: Feature.Sketch, called drawn: Feature, sweptBy feature: Feature, on plane: Placement,
        copies: Int = 1, sizes: Bool = true
    ) -> [DrawingDriver] {
        let geometry = sketch.geometry
        // Pieces made equal are one size, said once for them all.
        var alike = [Int: Int]()
        func root(_ piece: Int) -> Int {
            var piece = piece
            while let up = alike[piece], up != piece { piece = up }
            return piece
        }
        for constraint in sketch.constraints where constraint.type == "Equal" {
            let pieces = constraint.elements.map(\.geometry).filter { $0 >= 0 }
            for piece in pieces.dropFirst() where root(piece) != root(pieces[0]) { alike[root(piece)] = root(pieces[0]) }
        }
        func equals(_ piece: Int) -> Int {
            let mine = root(piece)
            return geometry.indices.filter { !geometry[$0].isConstruction && root($0) == mine }.count
        }
        func model(_ point: SIMD2<Double>) -> SIMD3<Double> { plane.place(SIMD3(point.x, point.y, 0)) }
        func way(_ way: SIMD2<Double>) -> SIMD3<Double> { plane.rotation.act(SIMD3(way.x, way.y, 0)) }
        func face(_ piece: SketchGeometry) -> String { "\(feature.name).\(piece.name)" }
        /// The faces swept from the pieces that meet at a place.
        func faces(at point: SIMD2<Double>) -> [String] {
            geometry.filter { piece in
                !piece.isConstruction && piece.pointPositions.contains { position in
                    piece.location(of: position).map { simd_distance($0, point) < 1e-6 } ?? false
                }
            }.map(face)
        }
        /// An end at a point the constraint names.
        func end(_ element: SketchElement) -> DrawingDriver.End? {
            if element == .origin { return .init(at: model(.zero), faces: [], isOrigin: true) }
            guard let at = geometry.location(of: element) else { return nil }
            return .init(at: model(at), faces: faces(at: at))
        }
        func key(_ element: SketchElement) -> String { "\(element.geometry).\(element.point.rawValue)" }

        var found = [DrawingDriver]()
        for (position, constraint) in sketch.constraints.enumerated() where constraint.isDimensional {
            let elements = constraint.elements
            guard let first = elements.first else { continue }
            var ends = [DrawingDriver.End]()
            var measure: DrawingDriver.Measure
            var count = 1
            switch constraint.type {
            case "Distance" where constraint.isAcrossCenterline:
                // Across a centerline: the diameter of the circle its point
                // is turned round on, about the foot of the point on the
                // axis, where a revolve turns it; across the centerline to
                // the point's mirror, where anything else sweeps it.
                guard elements.count == 2, let at = geometry.location(of: first), let axis = geometry.line(of: elements[1]),
                      let near = end(first), simd_length(axis.end - axis.start) > 1e-12
                else { continue }
                // Square to the centerline, even off the end of it.
                let run = axis.end - axis.start
                let foot = axis.start + run * (simd_dot(at - axis.start, run) / simd_length_squared(run))
                guard simd_distance(foot, at) > 1e-9 else { continue }
                if case .revolve = feature.kind {
                    ends = [.init(at: model(foot), faces: near.faces)]
                    measure = .radial(
                        axis: way(simd_normalize(run)), radius: simd_distance(foot, at), isDiameter: true
                    )
                } else {
                    ends = [near, .init(at: model(2 * foot - at), faces: [])]
                    measure = .length(along: way(simd_normalize(foot - at)))
                }
            case "DistanceX", "DistanceY", "Distance":
                if elements.count == 1, first.isPoint {
                    guard let point = end(first) else { continue }
                    ends = [.init(at: model(.zero), faces: [], isOrigin: true), point]
                } else if elements.count == 1 {
                    guard let line = geometry.line(of: first), let piece = geometry.piece(at: first.geometry) else { continue }
                    ends = [
                        .init(at: model(line.start), faces: faces(at: line.start) + [face(piece)]),
                        .init(at: model(line.end), faces: faces(at: line.end) + [face(piece)]),
                    ]
                } else if let a = end(first), let b = end(elements[1]) {
                    ends = [a, b]
                } else if let a = end(first), let line = geometry.line(of: elements[1]),
                          let at = geometry.location(of: first), let piece = geometry.piece(at: elements[1].geometry) {
                    // From a point square to a line.
                    let foot = SketchGeometry.line(from: line.start, to: line.end).nearestPoint(to: at)
                    ends = [a, .init(at: model(foot), faces: [face(piece)])]
                } else {
                    continue
                }
                switch constraint.type {
                case "DistanceX": measure = .length(along: way(SIMD2(1, 0)))
                case "DistanceY": measure = .length(along: way(SIMD2(0, 1)))
                default:
                    let run = ends[1].at - ends[0].at
                    guard simd_length(run) > 1e-9 else { continue }
                    measure = .length(along: simd_normalize(run))
                }
            case "Radius", "Diameter":
                guard sizes, let piece = geometry.piece(at: first.geometry), piece.kind == .circle || piece.kind == .arc,
                      !piece.isConstruction
                else { continue }
                ends = [.init(at: model(piece.center), faces: [face(piece)])]
                measure = .radial(axis: plane.zAxis, radius: piece.radius, isDiameter: constraint.type == "Diameter")
                count = equals(first.geometry) * copies
            case "Angle":
                guard elements.count == 2, let a = geometry.line(of: first), let b = geometry.line(of: elements[1]),
                      let pa = geometry.piece(at: first.geometry), let pb = geometry.piece(at: elements[1].geometry)
                else { continue }
                ends = [.init(at: model(a.start), faces: [face(pa)]), .init(at: model(b.start), faces: [face(pb)])]
                measure = .angle(axis: plane.zAxis, ways: [way(a.end - a.start), way(b.end - b.start)])
            default:
                continue
            }
            var driver = DrawingDriver(
                id: "\(drawn.name)/\(constraint.type)(\(elements.map(key).joined(separator: ",")))",
                feature: drawn.id, label: drawn.label, measure: measure, ends: ends, plane: plane.zAxis,
                value: abs(constraint.displayValue),
                name: constraint.name.isEmpty ? nil : constraint.name, formula: constraint.formula,
                tolerance: constraint.displayTolerance,
                // A distance to the left of where it counts from, or
                // below it, is kept below zero and shown as a length.
                source: .init(.dimension(sketch: drawn.id, constraint: position), factor: constraint.displayValue < 0 ? -1 : 1)
            )
            driver.count = count
            if !constraint.isDriving {
                // It is no number of the history to set, and may be out by
                // whatever the sizes that drive it may.
                driver.isReference = true
                driver.source = nil
                driver.tolerance = nil
                driver.formula = nil
                // What it measures now, as the sketch was solved: the
                // number it keeps is what it measured when it was put on.
                switch measure {
                case let .length(along) where ends.count == 2:
                    driver.value = abs(simd_dot(ends[1].at - ends[0].at, along))
                case let .radial(_, radius, isDiameter):
                    driver.value = isDiameter ? radius * 2 : radius
                default:
                    break
                }
            }
            found.append(driver)
        }
        return found
    }

    /// An extrusion's own lengths: from where it starts to its end, and
    /// behind there, or the whole of it where it is symmetric; and how far
    /// on it starts from its sketch's plane, or from the face or plane it
    /// starts at, which `start` is where the build found it. Up to a face,
    /// or right through, it has no length of its own, and none of these
    /// where what it starts at is tilted to the sketch or was not found.
    static func drivers(
        of extrude: Feature.Extrude, _ feature: Feature, sketch: Feature.Sketch, on plane: Placement,
        start: Placement? = nil
    ) -> [DrawingDriver] {
        var base = plane.position
        if let start {
            guard abs(simd_dot(start.zAxis, plane.zAxis)) > 1 - 1e-9 else { return [] }
            base += plane.zAxis * simd_dot(start.position - plane.position, plane.zAxis)
        } else if extrude.startFace != nil || extrude.startDatum != nil || extrude.startPlane != nil {
            return []
        }
        let length: Double = if case let .length(length) = extrude.extent, length > 1e-9 { length } else { 0 }
        guard length > 0 || abs(extrude.startOffset) > 1e-9 else { return [] }
        var ahead = plane.zAxis
        if let direction = extrude.direction {
            // Lengths along a slant are not seen true from the side.
            let size = simd_length(direction)
            guard size > 1e-12 else { return [] }
            let along = simd_dot(direction / size, ahead)
            guard abs(along) > 1 - 1e-9 else { return [] }
            if along < 0 { ahead = -ahead }
        }
        if extrude.isReversed { ahead = -ahead }
        let middle = base + ahead * extrude.startOffset
        var faces = ["\(feature.name).start", "\(feature.name).end"]
        if let attached = sketch.attachment?.face { faces += attached.names }
        if let face = extrude.startFace { faces += face.names }
        func driver(_ key: String, from: SIMD3<Double>, to: SIMD3<Double>, value: Double) -> DrawingDriver {
            return DrawingDriver(
                id: "\(feature.name)/\(key)", feature: feature.id, label: feature.label,
                measure: .length(along: plane.zAxis),
                ends: [.init(at: from, faces: faces), .init(at: to, faces: faces)],
                value: abs(value), formula: feature.formulas[key], tolerance: feature.tolerances[key],
                source: .init(.number(feature: feature.id, key: key), factor: value < 0 ? -1 : 1)
            )
        }
        // How far on it starts, from the plane or the face that counts from.
        let offset = abs(extrude.startOffset) > 1e-9
            ? [driver("startOffset", from: base, to: middle, value: extrude.startOffset)] : []
        guard length > 0 else { return offset }
        if extrude.isSymmetric {
            return [driver("length", from: middle - ahead * length / 2, to: middle + ahead * length / 2, value: length)]
                + offset
        }
        var found = [driver("length", from: middle, to: middle + ahead * length, value: length)] + offset
        if extrude.lengthBehind > 1e-9, extrude.extentBehind == nil {
            found.append(driver(
                "lengthBehind", from: middle, to: middle - ahead * extrude.lengthBehind, value: extrude.lengthBehind
            ))
        }
        return found
    }
}

extension DrawingDriver {
    /// The standard views that would show it true, the one square to its
    /// sketch first: what to add for one no view of a drawing shows, the
    /// part turned as `orientation` has it. None for a fillet or chamfer,
    /// which is seen along its edges, or for a chamfer round a circle from
    /// the side: where no view has it so, it is behind the part.
    public func projections(turned orientation: DrawingOrientation = .standard) -> [DrawingProjection] {
        let standard: [DrawingProjection] = [.front, .top, .right, .left, .bottom, .rear]
        func toward(_ projection: DrawingProjection) -> SIMD3<Double> { orientation.apply(projection.frame).toward }
        func faces(_ projection: DrawingProjection, _ axis: SIMD3<Double>) -> Bool {
            abs(simd_dot(toward(projection), simd_normalize(axis))) > 1 - 1e-6
        }
        switch measure {
        case let .length(along):
            let showing = standard.filter { abs(simd_dot(toward($0), along)) < 1e-6 }
            guard let plane else { return showing }
            return showing.filter { faces($0, plane) } + showing.filter { !faces($0, plane) }
        case let .radial(axis, _, _), let .angle(axis, _):
            return standard.filter { faces($0, axis) }
        case .blend:
            return []
        }
    }
}

extension Drawing {
    /// The standard view this drawing has not got that would show
    /// `driver` true, if one would.
    public func viewToAdd(showing driver: DrawingDriver) -> DrawingProjection? {
        driver.projections(turned: orientation).first { view(showing: $0) == nil }
    }
}

// MARK: Putting a driver on a view

extension DrawingGeometry {
    /// Where a driver goes: the view, the kind of dimension, and what it is
    /// between there.
    public struct DriverPlace: Sendable {
        public var view: UUID
        public var kind: Drawing.Dimension.Kind
        public var anchors: [Drawing.Dimension.Anchor]
        /// How many alike it speaks for on the view, where the view finds
        /// them itself: the arcs of one fillet. Nil to go by the driver's.
        public var count: Int?

        public init(view: UUID, kind: Drawing.Dimension.Kind, anchors: [Drawing.Dimension.Anchor], count: Int? = nil) {
            self.view = view
            self.kind = kind
            self.anchors = anchors
            self.count = count
        }
    }

    /// The drivers of every body drawn, each once, in the order of the
    /// bodies and their histories.
    public var allDrivers: [DrawingDriver] { drivers.flatMap { $0 } }

    /// Every number of the history that gives a size a drawing may say:
    /// the drivers, and the sizes of the bodies that are dimensioned from
    /// their lines (`DrawingDriver.isOutline`). What a dimension is
    /// matched against, to find what its size may be out by and the
    /// number typing over it changes.
    public var allSizes: [DrawingDriver] { allDrivers + outlineSizes.flatMap { $0 } }

    /// The reference dimensions of the sketches every body drawn is built
    /// from, in the same order: what a drawing gives in brackets.
    public var allReferences: [DrawingDriver] { references.flatMap { $0 } }

    /// The driver or the reference dimension called `id`.
    public func driver(called id: String) -> DrawingDriver? {
        allDrivers.first { $0.id == id } ?? allReferences.first { $0.id == id }
    }

    /// Whether the body drawn `source`th has drivers, and so is not
    /// dimensioned from its lines.
    func isDriven(_ source: Int) -> Bool { drivers.indices.contains(source) && !drivers[source].isEmpty }

    /// The view of `views` that shows `driver` true, and what it is held by
    /// there; nil where none does.
    ///
    /// A view qualifies when it sees the driver's plane square on, or for a
    /// length has it across or up the sheet. Of those, the one that sees
    /// the sketch's plane square on is first, then one where every end is
    /// an edge that is seen, then the views' own order.
    ///
    /// A reference dimension is held to more: it goes only where the
    /// finished part has an edge the view sees at each of its ends, the
    /// sketch's origin among them, or for one at a slant a corner there.
    public func place(_ driver: DrawingDriver, among views: [Drawing.View]) -> DriverPlace? {
        var best: (place: DriverPlace, score: Int)?
        for (order, view) in views.enumerated() where !view.isIsometric && view.detail == nil
            && (view.section?.tilt ?? 0) == 0 && self.views[view.id]?.isEmpty == false {
            guard let found = fit(driver, on: view) else { continue }
            let score = found.score * 100 - order
            if score > best?.score ?? .min { best = (found.place, score) }
        }
        return best?.place
    }

    /// How `driver` would stand on `view`, and how well: nil where the view
    /// does not show it true.
    private func fit(_ driver: DrawingDriver, on view: Drawing.View) -> (place: DriverPlace, score: Int)? {
        let frame = frame(of: view)
        let shapes = self.shapes[view.id] ?? []
        let size = views[view.id].map { simd_reduce_max($0.high - $0.low) } ?? 1
        let slack = Swift.max(1e-4, size * 1e-5)
        func flat(_ point: SIMD3<Double>) -> SIMD2<Double> {
            let projected = frame.project(point, from: origin)
            return SIMD2(projected.x, projected.y)
        }
        func isSquare(_ axis: SIMD3<Double>) -> Bool { abs(simd_dot(axis, frame.toward)) > 1 - 1e-6 }
        func names(_ shape: ViewShape) -> Set<String> {
            guard topologies.indices.contains(shape.source) else { return [] }
            if shape.face != 0 { return Set(topologies[shape.source].names(ofFace: shape.face)) }
            guard let reference = topologies[shape.source].edgeReference(shape.edge) else { return [] }
            return Set(reference.a.names + reference.b.names)
        }
        func isNamed(_ shape: ViewShape, _ end: DrawingDriver.End) -> Bool {
            !end.faces.isEmpty && !names(shape).isDisjoint(with: end.faces)
        }
        // What only measures is shown between edges of the part that are
        // seen, and not to where nothing of it is.
        let strict = driver.isReference
        /// Whether an edge that is seen ends at a place, or is a circle
        /// about it.
        func isCorner(_ point: SIMD2<Double>) -> Bool {
            shapes.contains { shape in
                guard !shape.isHidden else { return false }
                switch shape.form {
                case let .line(from, to):
                    return simd_distance(from, point) <= slack * 10 || simd_distance(to, point) <= slack * 10
                case let .circle(center, radius, start, sweep):
                    if simd_distance(center, point) <= slack * 10 { return true }
                    return [start, start + sweep].contains { angle in
                        simd_distance(center + radius * SIMD2(cos(angle), sin(angle)), point) <= slack * 10
                    }
                case .other:
                    return false
                }
            }
        }
        var score = 0
        switch driver.measure {
        case let .length(along):
            guard abs(simd_dot(along, frame.toward)) < 1e-6, driver.ends.count == 2 else { return nil }
            let across = abs(simd_dot(along, frame.right)), up = abs(simd_dot(along, frame.up))
            let axis: Int
            if across > 1 - 1e-6 { axis = 0 } else if up > 1 - 1e-6 { axis = 1 } else {
                // At a slant on the sheet: straight from the one to the other.
                if strict, !driver.ends.allSatisfy({ isCorner(flat($0.at)) }) { return nil }
                return (DriverPlace(view: view.id, kind: .distance, anchors: driver.ends.map { .point($0.at) }), 1)
            }
            let other = 1 - axis
            var anchors = [Drawing.Dimension.Anchor]()
            for end in driver.ends {
                let point = flat(end.at)
                if end.isOrigin, !strict {
                    // The object's own origin, where it is that along the
                    // way measured, so that it follows the part.
                    let isObjects = abs(simd_dot(end.at - objectOrigin, along)) < 1e-9
                    anchors.append(isObjects ? .origin : .point(end.at))
                    score += 1
                    continue
                }
                // A line square to the way measured at the end's place, or a
                // circle about it; named, seen and through the place first.
                var chosen: (shape: ViewShape, rank: Int)?
                for shape in shapes where !(strict && shape.isHidden) {
                    var rank = 0
                    switch shape.form {
                    case let .line(from, to):
                        guard abs(from[axis] - to[axis]) <= slack, abs((from[axis] + to[axis]) / 2 - point[axis]) <= slack * 10,
                              abs(from[other] - to[other]) > slack
                        else { continue }
                        let low = Swift.min(from[other], to[other]), high = Swift.max(from[other], to[other])
                        if point[other] >= low - slack * 10, point[other] <= high + slack * 10 { rank += 1 }
                    case let .circle(center, _, _, _):
                        guard simd_distance(center, point) <= slack * 10 else { continue }
                        rank += 1
                    case .other:
                        continue
                    }
                    if isNamed(shape, end) { rank += 4 }
                    if !shape.isHidden { rank += 2 }
                    if rank > chosen?.rank ?? -1 { chosen = (shape, rank) }
                }
                if let chosen {
                    anchors.append(anchor(of: chosen.shape, on: view))
                    if !chosen.shape.isHidden { score += 1 }
                } else if strict {
                    return nil
                } else {
                    anchors.append(.point(end.at))
                }
            }
            if score == 2 { score += 2 }
            // The sketch's own plane, seen square on, is where it was drawn.
            if let plane = driver.plane, isSquare(plane) { score += 8 }
            return (DriverPlace(view: view.id, kind: axis == 0 ? .horizontal : .vertical, anchors: anchors), score)

        case let .radial(axis, radius, isDiameter):
            guard isSquare(axis), let end = driver.ends.first else { return nil }
            let point = flat(end.at)
            var chosen: (shape: ViewShape, rank: Int)?
            for shape in shapes where !(strict && shape.isHidden) {
                guard case let .circle(center, round, _, _) = shape.form, simd_distance(center, point) <= slack * 10,
                      abs(round - radius) <= slack * 10
                else { continue }
                var rank = 0
                if isNamed(shape, end) { rank += 4 }
                if !shape.isHidden { rank += 2 }
                if rank > chosen?.rank ?? -1 { chosen = (shape, rank) }
            }
            guard let chosen else { return nil }
            score = 8 + (chosen.shape.isHidden ? 0 : 4)
            return (DriverPlace(view: view.id, kind: isDiameter ? .diameter : .radius, anchors: [anchor(of: chosen.shape, on: view)]), score)

        case let .angle(axis, ways):
            guard isSquare(axis), ways.count == 2, driver.ends.count == 2 else { return nil }
            var anchors = [Drawing.Dimension.Anchor]()
            for (end, way) in zip(driver.ends, ways) {
                let point = flat(end.at)
                let flatWay = SIMD2(simd_dot(way, frame.right), simd_dot(way, frame.up))
                guard simd_length(flatWay) > 1e-9 else { return nil }
                let unit = simd_normalize(flatWay)
                var chosen: (shape: ViewShape, rank: Int)?
                for shape in shapes where !(strict && shape.isHidden) {
                    guard case let .line(from, to) = shape.form, simd_distance(from, to) > slack else { continue }
                    let run = simd_normalize(to - from)
                    // Along the way, through the line the end is on.
                    guard abs(run.x * unit.y - run.y * unit.x) < 1e-6 else { continue }
                    let offset = point - from
                    guard abs(offset.x * run.y - offset.y * run.x) <= slack * 10 else { continue }
                    var rank = 0
                    if isNamed(shape, end) { rank += 4 }
                    if !shape.isHidden { rank += 2 }
                    if rank > chosen?.rank ?? -1 { chosen = (shape, rank) }
                }
                guard let chosen else { return nil }
                anchors.append(anchor(of: chosen.shape, on: view))
            }
            return (DriverPlace(view: view.id, kind: .angle, anchors: anchors), 12)

        case let .blend(blendSize, isChamfer):
            // Seen end on, along the edges it rounds or bevels: an arc of
            // its radius, or a slant as far across as up. A chamfer round a
            // circle is seen from the side, between the two rims it leaves.
            guard let prefix = driver.ends.first?.faces.first else { return nil }
            func isMine(_ shape: ViewShape) -> Bool { names(shape).contains { $0.hasPrefix(prefix) } }
            let close = Swift.max(slack * 10, blendSize * 1e-4)
            var found = [ViewShape]()
            var places = [SIMD2<Double>]()
            for shape in shapes where isMine(shape) {
                let place: SIMD2<Double>
                switch shape.form {
                case let .circle(center, radius, _, sweep):
                    guard !isChamfer, abs(radius - blendSize) <= close, abs(sweep) < 2 * .pi - 1e-6 else { continue }
                    place = center
                case let .line(from, to):
                    let run = abs(to - from)
                    guard isChamfer, abs(run.x - blendSize) <= close, abs(run.y - blendSize) <= close else { continue }
                    place = (from + to) / 2
                case .other:
                    continue
                }
                // One edge seen end on is one, though drawn twice, seen and hidden.
                if let same = places.firstIndex(where: { simd_distance($0, place) <= close }) {
                    if found[same].isHidden, !shape.isHidden { found[same] = shape }
                    continue
                }
                places.append(place)
                found.append(shape)
            }
            if found.isEmpty, isChamfer {
                // Round an edge that is a circle, seen from the side, it has
                // no edge at a slant: the slant is the outline of a cone.
                // What it bevels from and to are two circles seen edge on,
                // lines side by side about one axis, as far apart as it is
                // back and the one that much shorter at each end. Both are
                // to be seen: one behind the part wants a section.
                let rims = shapes.filter { $0.isRim && !$0.isHidden && isMine($0) }
                var pairs = [(ViewShape, ViewShape)]()
                var middles = [SIMD2<Double>]()
                for (index, first) in rims.enumerated() {
                    guard case let .line(a0, a1) = first.form else { continue }
                    let along = simd_normalize(a1 - a0)
                    for second in rims[(index + 1)...] {
                        guard case let .line(b0, b1) = second.form else { continue }
                        let between = (b0 + b1) / 2 - (a0 + a1) / 2
                        guard abs(simd_dot(simd_normalize(b1 - b0), along)) > 1 - 1e-9,
                              abs(simd_dot(between, along)) <= close, abs(simd_length(between) - blendSize) <= close,
                              abs(abs(simd_distance(a0, a1) - simd_distance(b0, b1)) / 2 - blendSize) <= close
                        else { continue }
                        // A circle in two halves is two rims in one place.
                        let middle = (a0 + a1 + b0 + b1) / 4
                        guard !middles.contains(where: { simd_distance($0, middle) <= close }) else { continue }
                        middles.append(middle)
                        pairs.append((first, second))
                    }
                }
                guard let pair = pairs.first(where: { $0.0.reference != nil && $0.1.reference != nil }) ?? pairs.first,
                      case let .line(from, to) = pair.0.form
                else { return nil }
                let run = abs(to - from)
                let kind: Drawing.Dimension.Kind = run.y <= slack ? .vertical : run.x <= slack ? .horizontal : .distance
                let place = DriverPlace(
                    view: view.id, kind: kind, anchors: [anchor(of: pair.0, on: view), anchor(of: pair.1, on: view)],
                    count: pairs.count
                )
                return (place, 8 + pairs.count)
            }
            guard !found.isEmpty else { return nil }
            let best = found.first { !$0.isHidden && $0.reference != nil } ?? found.first { !$0.isHidden } ?? found[0]
            let seen = found.filter { !$0.isHidden }.count
            let place = DriverPlace(
                view: view.id, kind: isChamfer ? .horizontal : .radius, anchors: anchors(of: best, on: view),
                count: found.count
            )
            return (place, 8 + seen)
        }
    }
}

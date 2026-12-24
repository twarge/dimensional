// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

// A drawing made into what is on its sheet, in two steps.
//
// The first, `DrawingGeometry`, is the slow one: the lines of each view,
// from the model, at the model's own size. It is done again only for a view
// whose solids or direction changed. The second, `Drawing.rendered`, is
// quick enough to do at every step of a drag: it puts those lines on the
// sheet at each view's place and scale and draws what goes round them — the
// frame, the title block, the hatching, the cutting lines. What it makes is
// a plain list of strokes and words in millimeters, which the window, the
// PDF and the SVG each draw in their own way and so cannot disagree about.

/// The lines of a drawing's views, from the model as it was last built.
public struct DrawingGeometry: Sendable {
    /// The point of the model at the middle of every view: the middle of
    /// the box round everything drawn, so that the views line up with one
    /// another however each is placed.
    public var origin = SIMD3<Double>.zero
    /// The box round everything drawn, in the model.
    public var low = SIMD3<Double>.zero
    public var high = SIMD3<Double>.zero
    public var views: [UUID: ProjectedView] = [:]
    /// Each flat view's flat pattern: its bends, and what laid it flat.
    public var flats: [UUID: FlatPattern] = [:]
    /// Why a flat view shows nothing, where it does not.
    public var flatProblems: [UUID: String] = [:]
    /// The edges of each view as what they are, a line or a circle, which
    /// is what a dimension measures between.
    public var shapes: [UUID: [ViewShape]] = [:]
    /// How far the smooth faces of what is drawn reach on each view, which
    /// is known exactly where the view's own lines fall a little short.
    var reach: [UUID: SheetDrawing.Extent] = [:]
    /// The frame each view's model is seen through (`Drawing.frame(of:)`).
    var frames: [UUID: DrawingFrame] = [:]
    /// The features drawn, in the order `ViewShape.source` counts.
    public var features: [UUID] = []
    /// Every feature of the body each of them ends, in the same order.
    var members: [Set<UUID>] = []
    /// The numbers each of them is driven by, in the same order: none for
    /// one with no history, which is dimensioned from its lines instead.
    public var drivers: [[DrawingDriver]] = []
    /// The reference dimensions of the sketches each of them is built
    /// from, in the same order: what measures and does not drive, which a
    /// drawing gives in brackets where the part has it to show.
    public var references: [[DrawingDriver]] = []
    /// The sizes of each of them that is made only of boxes, cylinders
    /// and balls, in the same order: none of the drivers, since such a
    /// body is dimensioned from its lines, and what a dimension that
    /// measures one of them is matched to (`allSizes`).
    public var outlineSizes: [[DrawingDriver]] = []
    /// The holes of each of them, in the same order, where they are drawn.
    public var holes: [[HoleSpec]] = []
    /// The threads on the outside of each of them, in the same order,
    /// where they are drawn.
    public var threads: [[ShaftThread]] = []
    /// The bolt circles of each of them, in the same order: the holes a
    /// circular pattern set round a center, where every one of them was
    /// drilled (see `BoltCircle`).
    public var boltCircles: [[BoltCircle]] = []
    /// What each of them is made of, in the same order, where the
    /// document says.
    public var materials: [PartMaterial?] = []
    /// How much there is of each of them, in mm³, in the same order.
    public var volumes: [Double] = []

    /// The materials named, the heaviest first: by what all that is drawn
    /// of each weighs together.
    public var materialsByMass: [PartMaterial] {
        var mass = [PartMaterial: Double]()
        for (index, material) in materials.enumerated() {
            guard let material else { continue }
            mass[material, default: 0] += (index < volumes.count ? volumes[index] : 0) * material.properties.density
        }
        return mass.keys.sorted { mass[$0]! != mass[$1]! ? mass[$0]! > mass[$1]! : $0.title < $1.title }
    }

    /// What everything drawn is made of, as a title block says it: the
    /// materials, the heaviest first, as many of them as `fits` takes
    /// with "other" after them for the rest, which is said as well where
    /// something drawn is of no material; and nothing where the document
    /// names none. The heaviest is said however little room there is.
    public func material(fitting fits: (String) -> Bool) -> String {
        let names = materialsByMass.map(\.title)
        guard let heaviest = names.first else { return "" }
        let unnamed = materials.contains(nil)
        if !unnamed, names.count == 1 || fits(names.joined(separator: ", ")) { return names.joined(separator: ", ") }
        for count in stride(from: unnamed ? names.count : names.count - 1, through: 1, by: -1) {
            let said = (names.prefix(count) + ["other"]).joined(separator: ", ")
            if fits(said) { return said }
        }
        return heaviest + ", other"
    }

    /// Every material, the heaviest first, with "other" after them where
    /// something drawn is of none: `material(fitting:)` with all the room
    /// there is.
    public var material: String { material { _ in true } }
    /// Where each of them has its origin, in the same order: the point
    /// the sketch it starts from calls ORIGIN, on that sketch's plane and
    /// where its part puts it. A body sketched on the top of another has
    /// its origin there, and not under it where the other's is.
    public var bodyOrigins: [SIMD3<Double>] = []

    /// The origin of what is drawn: one body's or part's own, or the
    /// document's where they stand in different places.
    public var objectOrigin: SIMD3<Double> {
        guard let first = bodyOrigins.first, bodyOrigins.allSatisfy({ simd_distance($0, first) < 1e-9 }) else { return .zero }
        return first
    }
    /// The faces and edges of each of them, which is where what a
    /// dimension refers to by name is looked for.
    var topologies: [SolidTopology] = []
    /// Where each of them stands, when not where it was built: what puts
    /// a place of its topology in the model.
    var placements: [Placement?] = []
    /// What each view's lines were worked out from, so that they are not
    /// worked out again from the same.
    var keys: [UUID: String] = [:]
    /// What each shaded view's picture of the part was made from, likewise.
    var shadingKeys: [UUID: String] = [:]
    /// The solids drawn, by name, in the order `ProjectedLine.source` counts.
    public var labels: [String] = []
    /// What the calculations between braces in the sheet's words come to
    /// (`DocumentContents.sheetValues`), by the calculation as written.
    /// One that comes to nothing is not here.
    public var values: [String: String] = [:]

    public var extents: SIMD3<Double> { high - low }

    public init() {}

    /// The lines of every view of `drawing`. Views are independent of one
    /// another and are worked out at once, a core each. `old` is what was
    /// worked out last time, whose views are kept where nothing they depend
    /// on has changed.
    ///
    /// `watch` is told how far along they are, and may call some off: what
    /// comes back then has the views that were finished and not the rest.
    public static func build(
        _ drawing: Drawing, sources: [DrawingSource], values: [String: String] = [:],
        reusing old: DrawingGeometry? = nil, watch: DrawingWatch? = nil
    ) -> DrawingGeometry {
        let trace = Trace.begin("Project drawing")
        defer { trace.end() }
        var geometry = DrawingGeometry()
        geometry.values = values
        geometry.labels = sources.map(\.label)
        geometry.features = sources.map(\.feature)
        geometry.members = sources.map(\.members)
        geometry.drivers = sources.map { $0.drivers.filter { !$0.isReference && !$0.isOutline } }
        geometry.outlineSizes = sources.map { $0.drivers.filter(\.isOutline) }
        geometry.references = sources.map { $0.drivers.filter(\.isReference) }
        geometry.holes = sources.map(\.holes)
        geometry.threads = sources.map(\.threads)
        // A pattern of bosses is no bolt circle: only where holes are.
        geometry.boltCircles = sources.map { source in source.boltCircles.filter { $0.isDrilled(in: source.holes) } }
        geometry.materials = sources.map(\.material)
        geometry.volumes = sources.map(\.volume)
        geometry.bodyOrigins = sources.map { $0.origin ?? $0.placement?.position ?? .zero }
        for view in drawing.views { geometry.frames[view.id] = drawing.frame(of: view) }
        var low = SIMD3<Float>(repeating: .greatestFiniteMagnitude), high = -low
        for source in sources {
            for vertex in source.mesh.vertices {
                low = simd_min(low, vertex.position)
                high = simd_max(high, vertex.position)
            }
        }
        guard low.x <= high.x else { return geometry }
        geometry.low = SIMD3<Double>(low)
        geometry.high = SIMD3<Double>(high)
        geometry.origin = (geometry.low + geometry.high) / 2

        let depends = keys(of: drawing, sources: sources)
        var changed = [(view: Drawing.View, key: String)]()
        // A detail is drawn from its parent's lines, below, and a flat view
        // from its body laid flat.
        for view in drawing.views where view.detail == nil && view.flat == nil {
            let key = depends[view.id] ?? ""
            if let old, old.keys[view.id] == key, let kept = old.views[view.id] {
                geometry.views[view.id] = kept
                geometry.shapes[view.id] = old.shapes[view.id]
                geometry.reach[view.id] = old.reach[view.id]
                geometry.keys[view.id] = key
            } else {
                changed.append((view, key))
            }
        }
        let wanted = changed
        let origin = geometry.origin
        watch?.begin(wanted.map { ($0.view.id, $0.key) })
        let made = [ProjectedView](unsafeUninitializedCapacity: wanted.count) { buffer, count in
            // Each view writes a place of its own.
            let places = Unchecked(value: buffer.baseAddress)
            DispatchQueue.concurrentPerform(iterations: wanted.count) { index in
                let view = wanted[index].view
                // A sloped section is cut from the model turned to stand
                // its plane square, which is then the cut any section is,
                // and seen through a frame turned on the sheet with its line.
                let turn = drawing.turn(of: view)
                places.value?.advanced(by: index).initialize(to: HiddenLine.project(
                    turn.map { turn in sources.map { $0.turned(by: turn) } } ?? sources,
                    frame: drawing.turnedFrame(of: view),
                    origin: turn?.act(origin) ?? origin, section: view.section?.plane, watch: watch?.view(index)
                ))
            }
            count = wanted.count
        }
        let topologies = sources.map(\.topology)
        geometry.topologies = topologies
        geometry.placements = sources.map(\.placement)
        // What each face and edge is called, worked out once for them all.
        let named = wanted.isEmpty ? [] : topologies.map { $0.references() }
        let unique = ViewShape.uniqueNames(named)
        let rings = wanted.isEmpty ? [] : sources.map { ViewShape.rings(of: $0.mesh) }
        let rounds = wanted.isEmpty ? [] : sources.map { ViewShape.rounds(of: $0.mesh) }
        for (index, item) in wanted.enumerated() where watch?.isCancelled(index) != true {
            geometry.views[item.view.id] = made[index]
            // A section shows what its plane cut, which no decal is on.
            if item.view.section == nil {
                geometry.views[item.view.id]?.decals = DrawingDecals.project(
                    sources, frame: drawing.baseFrame(of: item.view), origin: origin
                )
            }
            // An isometric view shows nothing square on, and is not
            // measured from.
            if !item.view.isIsometric {
                // A section shows what its plane left of a ball or a ring,
                // which is not the whole of one.
                let whole = item.view.section == nil ? rounds : []
                let frame = drawing.baseFrame(of: item.view)
                // A sloped section's lines are of the model turned.
                let turn = drawing.turn(of: item.view)
                geometry.shapes[item.view.id] = ViewShape.shapes(
                    of: made[index], frame: drawing.turnedFrame(of: item.view), origin: turn?.act(origin) ?? origin,
                    named: named,
                    unique: unique,
                    rings: turn.map { turn in sources.map { ViewShape.rings(of: $0.turned(by: turn).mesh) } } ?? rings,
                    rounds: whole
                )
                func widen(_ low: SIMD2<Double>, _ high: SIMD2<Double>) {
                    let before = geometry.reach[item.view.id]
                    geometry.reach[item.view.id] = .init(
                        low: simd_min(before?.low ?? low, low), high: simd_max(before?.high ?? high, high)
                    )
                }
                // A whole ball or ring is known exactly.
                for round in whole.joined() where round.isWhole {
                    let middle = frame.project(round.center, from: origin)
                    let across = abs(frame.right), up = abs(frame.up)
                    let half = SIMD2(simd_dot(across, round.reach), simd_dot(up, round.reach))
                    widen(SIMD2(middle.x, middle.y) - half, SIMD2(middle.x, middle.y) + half)
                }
                // Anything else smooth, a fillet or a spline, by how its
                // surface is turning at the outermost of its corners. A
                // section's plane has cut the solid, and its mesh is not
                // what is drawn.
                if item.view.section == nil {
                    for source in sources {
                        if let crest = ViewShape.crest(of: source.mesh, frame: frame, origin: origin) {
                            widen(crest.low, crest.high)
                        }
                    }
                }
            }
            geometry.keys[item.view.id] = item.key
        }
        layFlat(&geometry, of: drawing, sources: sources, depends: depends, reusing: old)
        shade(&geometry, of: drawing, sources: sources, depends: depends, reusing: old)
        // Each detail: what its parent shows inside the circle, which is
        // quick enough to cut out afresh each time.
        for view in drawing.views {
            guard let detail = view.detail, let parent = drawing.view(detail.parent),
                  let projected = geometry.views[parent.id], !projected.isEmpty
            else { continue }
            geometry.frames[view.id] = geometry.frames[parent.id]
            // Cut out of the parent as its breaks leave it, break lines and
            // all, where it has any.
            geometry.views[view.id] = ProjectedView.detail(
                of: drawing.shown(parent, in: geometry) ?? projected, around: drawing.detailCenter(detail, in: geometry),
                radius: detail.radius
            )
            geometry.keys[view.id] = (depends[parent.id] ?? "") + "|\(detail.center)|\(detail.radius)"
                + drawing.breakKey(of: parent)
        }
        return geometry
    }

    /// The part behind the lines of each view that is shaded, and of each
    /// that a shaded detail is drawn from: made for those whose solids or
    /// direction changed, a core each, and kept for the rest. A view that
    /// is not shaded has none, and costs nothing.
    private static func shade(
        _ geometry: inout DrawingGeometry, of drawing: Drawing, sources: [DrawingSource], depends: [UUID: String],
        reusing old: DrawingGeometry?
    ) {
        let shaded = Set(drawing.views.filter { drawing.showsShading(in: $0) }.map { $0.detail?.parent ?? $0.id })
        // A solid's color may change and leave its shape, and so its
        // lines, as they were.
        let colors = sources.map { source in source.mesh.vertices.first.map { "\($0.color)" } ?? "" }.joined()
        var changed = [(view: Drawing.View, key: String)]()
        for view in drawing.views where view.detail == nil {
            // A flat view is of no solid the sources have.
            guard shaded.contains(view.id), view.flat == nil, geometry.views[view.id]?.isEmpty == false else {
                geometry.views[view.id]?.shading = []
                continue
            }
            let key = (depends[view.id] ?? "") + "|" + colors
            if let old, old.shadingKeys[view.id] == key, let kept = old.views[view.id]?.shading, !kept.isEmpty {
                geometry.views[view.id]?.shading = kept
                geometry.shadingKeys[view.id] = key
            } else {
                changed.append((view, key))
            }
        }
        let wanted = changed
        guard !wanted.isEmpty else { return }
        let trace = Trace.begin("Shade drawing")
        defer { trace.end() }
        let origin = geometry.origin
        let made = [[ProjectedDecal]](unsafeUninitializedCapacity: wanted.count) { buffer, count in
            let places = Unchecked(value: buffer.baseAddress)
            DispatchQueue.concurrentPerform(iterations: wanted.count) { index in
                let view = wanted[index].view
                // As its lines were: a sloped section's model turned to
                // stand its plane square.
                let turn = drawing.turn(of: view)
                places.value?.advanced(by: index).initialize(to: DrawingShading.project(
                    turn.map { turn in sources.map { $0.turned(by: turn) } } ?? sources,
                    frame: drawing.turnedFrame(of: view), origin: turn?.act(origin) ?? origin,
                    section: view.section?.plane
                ))
            }
            count = wanted.count
        }
        for (item, pictures) in zip(wanted, made) {
            geometry.views[item.view.id]?.shading = pictures
            geometry.shadingKeys[item.view.id] = item.key
        }
    }

    /// Each flat view's body laid flat (`layFlat`), made afresh where what
    /// it is of or how it is laid flat changed, and kept for the rest.
    private static func layFlat(
        _ geometry: inout DrawingGeometry, of drawing: Drawing, sources: [DrawingSource], depends: [UUID: String],
        reusing old: DrawingGeometry?
    ) {
        for view in drawing.views {
            guard let flat = view.flat else { continue }
            let key = depends[view.id] ?? ""
            if let old, old.keys[view.id] == key, let kept = old.views[view.id] {
                geometry.views[view.id] = kept
                geometry.flats[view.id] = old.flats[view.id]
                geometry.flatProblems[view.id] = old.flatProblems[view.id]
                geometry.frames[view.id] = old.frames[view.id]
                geometry.shapes[view.id] = old.shapes[view.id]
                geometry.keys[view.id] = key
                continue
            }
            switch layFlat(flat, in: drawing, sources: sources) {
            case let .success(laid):
                geometry.views[view.id] = laid.view
                geometry.flats[view.id] = laid.pattern
                geometry.frames[view.id] = laid.frame
                // What a dimension measures to on it: the blank's sides,
                // which need no shape, and its bends.
                geometry.shapes[view.id] = geometry.bendShapes(of: view.id)
            case let .failure(problem):
                geometry.views[view.id] = ProjectedView()
                geometry.flatProblems[view.id] = problem.message
            }
            geometry.keys[view.id] = key
        }
    }

    /// What each view of `drawing` depends on: its lines are the same for
    /// as long as this is.
    public static func keys(of drawing: Drawing, sources: [DrawingSource]) -> [UUID: String] {
        let solids = sources.map { source in
            // Its decals too: a view shows them.
            "\(source.feature.uuidString):\(source.revision)" + source.decals.map { ":\($0.revision)" }.joined()
        }.joined(separator: ",")
        var keys = [UUID: String]()
        for view in drawing.views {
            let what: String = switch view.kind {
            // A picture of the part is of it from where that picture looks.
            case let .projection(projection): projection.rawValue + (view.pictorial.map { "|\($0.rawValue)" } ?? "")
            case let .section(section):
                // A sloped plane is turned about its parent's line of sight.
                "\(section.axis.rawValue)|\(section.position)|\(section.isFlipped)|\(section.tilt)"
                    + (section.tilt == 0 ? "" : "|\(drawing.view(section.parent).map { drawing.baseFrame(of: $0).toward } ?? .zero)")
            case let .detail(detail): "detail|\(detail.parent)|\(detail.center)|\(detail.radius)"
            case let .flat(flat):
                "flat|\(flat.body?.uuidString ?? "")|\(flat.face?.name ?? "")|\(flat.kFactor ?? -1)|\(flat.showsTangents)"
                    + "|" + sources.compactMap { $0.sheetMetal.map { "\($0.face.name):\($0.kFactor)" } }.joined(separator: ",")
            }
            // Turned, the part shows each view a different side.
            let turn = drawing.orientation.isStandard ? "" : "|\(drawing.orientation.right)\(drawing.orientation.up)"
            keys[view.id] = "\(solids)|\(what)\(turn)"
        }
        return keys
    }

    private struct Unchecked<Value>: @unchecked Sendable {
        let value: Value
    }
}

/// What is on a sheet: strokes, filled shapes and words, in millimeters
/// from the sheet's bottom left corner, up being up.
public struct SheetDrawing: Sendable {
    /// What kind of line a stroke is, which says how heavy it is drawn and
    /// whether in dashes.
    public enum Weight: Sendable, CaseIterable {
        /// The edges and outlines that are seen.
        case visible
        /// Those that are not: thin dashes.
        case hidden
        /// Hatching, the title block's rules, the zone ticks.
        case thin
        /// Dimension, extension and leader lines: the lightest on the
        /// sheet, so that the part's own lines stand out from them.
        case dimension
        /// The sheet's frame.
        case frame
        /// A cutting plane: a thin chain line, long dash and dot.
        case cutting
        /// The heavy ends of a cutting plane's line.
        case cuttingEnd
        /// The lines either side of a break's gap: thin and solid.
        case breakLine
        /// Where a flat pattern is bent: a thin phantom line, a long dash
        /// and two short, unlike a hidden line or a cutting plane.
        case bend
        /// Where a bend of a flat pattern begins and ends: thin and solid,
        /// the lightest of the part's lines.
        case bendTangent

        /// How wide, in millimeters.
        public var width: Double {
            switch self {
            case .visible: 0.35
            case .hidden, .thin, .breakLine, .bend: 0.18
            case .bendTangent: 0.13
            case .dimension: 0.13
            case .frame: 0.5
            case .cutting: 0.25
            case .cuttingEnd: 0.7
            }
        }

        /// Its dashes and the gaps between them, in millimeters; empty for
        /// a solid line.
        public var dashes: [Double] {
            switch self {
            case .hidden: [2, 1]
            case .cutting: [8, 1.5, 0.8, 1.5]
            // Longer than a hidden line's, so that the two are not taken
            // for one another.
            case .breakLine: [4, 1.5]
            case .bend: [6, 1, 0.8, 1, 0.8, 1]
            default: []
            }
        }
    }

    public struct Stroke: Sendable {
        public var points: [SIMD2<Double>]
        public var weight: Weight
        /// The view or the dimension it is part of, when it is part of one.
        public var view: UUID?
        /// The layer a DXF puts it on, where its weight and where it is do
        /// not say (`SheetDrawing.layer(of:)`): hatching and center lines,
        /// thin as the title block's rules are, and the zone marks.
        public var layer: DrawingLayer?
    }

    /// A filled shape: an arrowhead.
    public struct Fill: Sendable {
        public var points: [SIMD2<Double>]
        public var view: UUID?
    }

    public struct Label: Sendable {
        public enum Anchor: Sendable {
            case start, middle, end
        }

        public var text: String
        /// Where its baseline starts, has its middle or ends.
        public var position: SIMD2<Double>
        /// The height of its capitals, in millimeters.
        public var height: Double
        public var anchor = Anchor.start
        public var view: UUID?
        /// How far it is turned counterclockwise about `position`, in radians.
        public var angle = 0.0
        /// The layer a DXF puts it on, where that is not the one its view
        /// makes it (`SheetDrawing.layer(of:)`).
        public var layer: DrawingLayer?
    }

    /// The part of the sheet a view takes up.
    public struct Extent: Sendable {
        public var low: SIMD2<Double>
        public var high: SIMD2<Double>

        public init(low: SIMD2<Double>, high: SIMD2<Double>) {
            self.low = low
            self.high = high
        }

        public func contains(_ point: SIMD2<Double>) -> Bool {
            point.x >= low.x && point.x <= high.x && point.y >= low.y && point.y <= high.y
        }

        public var middle: SIMD2<Double> { (low + high) / 2 }
        public var size: SIMD2<Double> { high - low }
    }

    /// A picture on the sheet: a decal as a view shows it, or the part
    /// itself behind the lines of a view that is shaded.
    public struct Picture: Sendable {
        public var decal: ProjectedDecal
        /// The corners of the sheet it fills.
        public var low: SIMD2<Double>
        public var high: SIMD2<Double>
        public var view: UUID?
        /// The part of the sheet it is shown in, where that is less than
        /// all of it.
        public var clip: Extent?
        /// The circle of the sheet it is shown inside, where a detail
        /// shows it.
        public var round: (center: SIMD2<Double>, radius: Double)?
    }

    public var size: SIMD2<Double>
    /// The part behind the lines of each view that is shaded: drawn first
    /// of all, under the decals and every line.
    public var shading: [Picture] = []
    /// Drawn next, under every line.
    public var pictures: [Picture] = []
    public var strokes: [Stroke] = []
    public var fills: [Fill] = []
    public var labels: [Label] = []
    public var extents: [UUID: Extent] = [:]
    /// The room each dimension's figures take, which is where a press
    /// finds it.
    public var dimensions: [UUID: Extent] = [:]

    /// One of the sizes a hole's callout says, and the room its figures
    /// take.
    public struct Figure: Sendable {
        public var part: DimensionFigure.Part
        public var extent: Extent
    }

    /// The sizes each hole's callout says, which are several: where each
    /// stands, for a press to tell which of them is meant.
    public var figures: [UUID: [Figure]] = [:]

    /// Which of the sizes dimension `id` says is at a point: the one whose
    /// figures are there, or on a line of a callout the nearest along it.
    /// Its size, for a dimension that says one.
    public func figure(of id: UUID, at point: SIMD2<Double>) -> DimensionFigure.Part {
        guard let parts = figures[id], !parts.isEmpty else { return .size }
        if let on = parts.first(where: { $0.extent.contains(point) }) { return on.part }
        let level = parts.filter { point.y >= $0.extent.low.y && point.y <= $0.extent.high.y }
        let near = (level.isEmpty ? parts : level).min { first, second in
            simd_distance(first.extent.middle, point) < simd_distance(second.extent.middle, point)
        }
        return near?.part ?? .size
    }

    /// Where a break is on a view: the band across the view from one of
    /// its lines to the other, a little wider, which is where a press
    /// takes hold of it.
    public struct BreakBand: Sendable {
        public var id: UUID
        public var view: UUID
        /// Across the sheet (0) or up it (1): the way its stretch runs.
        public var axis: Int
        public var extent: Extent
    }

    public var breakBands: [BreakBand] = []

    public func breakBand(at point: SIMD2<Double>) -> BreakBand? {
        breakBands.first { $0.extent.contains(point) }
    }

    public func dimension(at point: SIMD2<Double>) -> UUID? {
        dimensions.first { $0.value.contains(point) }?.key
    }

    /// The view at a point of the sheet: the smallest, where they overlap,
    /// so that one inside another's box can still be picked.
    public func view(at point: SIMD2<Double>) -> UUID? {
        extents.filter { $0.value.contains(point) }
            .min { $0.value.size.x * $0.value.size.y < $1.value.size.x * $1.value.size.y }?.key
    }
}

extension Drawing {
    /// How far apart the lines of a hatching are, on the sheet.
    static let hatchSpacing = 2.5

    /// The sheet: its frame and title block, and each view's lines at the
    /// view's place and scale. A view `geometry` has no lines for yet is
    /// left empty rather than waited for.
    ///
    /// The words of the sheet — its notes, its title, what else the title
    /// block says — are written with the calculations between their braces
    /// worked out, from `geometry.values`.
    public func rendered(_ geometry: DrawingGeometry) -> SheetDrawing {
        filled(with: geometry.values).drawn(geometry)
    }

    private func drawn(_ geometry: DrawingGeometry) -> SheetDrawing {
        // One that dimensions itself is drawn with what it would have, and
        // one that lays itself out where it lays itself out.
        if isAutomatic || arrangesItself {
            var own = resolved(in: geometry)
            own.isAutomatic = false
            own.keepLayout()
            return own.laid(geometry)
        }
        // Its own dimensions say what the model says each may be out by.
        return toleranced(in: geometry).laid(geometry)
    }

    /// The sheet of a drawing whose dimensions and places are settled.
    private func laid(_ geometry: DrawingGeometry) -> SheetDrawing {
        var out = SheetDrawing(size: sheet.extent)
        border(&out)
        titleBlock(&out, material: material(in: geometry))

        for view in views {
            // As its breaks leave it, where it has any.
            guard let projected = shown(view, in: geometry), !projected.isEmpty else { continue }
            let scale = self.scale(of: view)
            let showsHidden = self.showsHidden(in: view)
            func place(_ point: SIMD2<Double>) -> SIMD2<Double> { view.position + point * scale }
            if showsShading(in: view) {
                for picture in projected.shading {
                    out.shading.append(SheetDrawing.Picture(
                        decal: picture, low: place(picture.low), high: place(picture.high), view: view.id,
                        clip: picture.clip.map { SheetDrawing.Extent(low: place($0.low), high: place($0.high)) },
                        round: picture.round.map { (center: place($0.center), radius: $0.radius * scale) }
                    ))
                }
            }
            if showsDecals(in: view) {
                for decal in projected.decals {
                    out.pictures.append(SheetDrawing.Picture(
                        decal: decal, low: place(decal.low), high: place(decal.high), view: view.id,
                        clip: decal.clip.map { SheetDrawing.Extent(low: place($0.low), high: place($0.high)) }
                    ))
                }
            }
            // Hidden lines first, so that a line that is seen lies over one
            // that runs behind it.
            for line in projected.lines where line.isHidden && showsHidden {
                out.strokes.append(SheetDrawing.Stroke(points: line.points.map(place), weight: .hidden, view: view.id))
            }
            for (source, cut) in projected.cuts.enumerated() where !cut.isEmpty {
                // Neighboring solids hatched opposite ways, to tell them apart;
                // and at 45° to the section's own level, so that a sloped
                // section's hatching does not run along its outline.
                // A detail of a section is hatched as the section is, at
                // the same spacing, and cut off at its circle.
                let cutView = view.detail.flatMap { self.view($0.parent) } ?? view
                let turn = cutView.section.flatMap { section in self.view(section.parent).map { turnOnSheet(section, on: $0) } } ?? 0
                let angle = (source % 2 == 0 ? Double.pi / 4 : 3 * Double.pi / 4) + turn
                let pieces = cut.map { ProjectedSegment(from: $0.from * scale, to: $0.to * scale) }
                var hatching = Self.hatch(pieces, angle: angle, spacing: Self.hatchSpacing)
                if let detail = view.detail {
                    hatching = hatching.compactMap { Self.clip($0, to: .zero, radius: detail.radius * scale) }
                }
                for line in hatching {
                    out.strokes.append(SheetDrawing.Stroke(
                        points: [view.position + line.from, view.position + line.to], weight: .thin, view: view.id,
                        layer: .hatch
                    ))
                }
            }
            for line in projected.lines where !line.isHidden {
                let weight: SheetDrawing.Weight = switch line.kind {
                case .breakLine: .breakLine
                case .bend: .bend
                case .bendTangent: .bendTangent
                case .edge, .outline, .cut: .visible
                }
                out.strokes.append(SheetDrawing.Stroke(points: line.points.map(place), weight: weight, view: view.id))
            }
            var extent = SheetDrawing.Extent(low: place(projected.low), high: place(projected.high))
            // Drawn at another scale than the sheet says, a view says its own.
            let ownScale = abs(scale - self.scale) > 1e-9 * self.scale
            if view.projection != nil, ownScale {
                out.labels.append(SheetDrawing.Label(
                    text: "SCALE \(Self.scaleText(scale))",
                    position: SIMD2((extent.low.x + extent.high.x) / 2, extent.low.y - 4 - Drawing.figureHeight),
                    height: Drawing.figureHeight, anchor: .middle, view: view.id
                ))
                extent.low.y -= 5 + Drawing.figureHeight
            }
            if view.section != nil {
                let text = "\(view.name)–\(view.name)" + (ownScale ? "  (\(Self.scaleText(scale)))" : "")
                out.labels.append(SheetDrawing.Label(
                    // Set as the dimensions' figures are, and as near the view.
                    text: text, position: SIMD2((extent.low.x + extent.high.x) / 2, extent.low.y - 4 - Drawing.figureHeight),
                    height: Drawing.figureHeight, anchor: .middle, view: view.id
                ))
                extent.low.y -= 5 + Drawing.figureHeight
            }
            if view.detail != nil { extent = detailFrame(of: view, scale: scale, into: &out) }
            if let pattern = geometry.flats[view.id] {
                drawFlat(view, pattern: pattern, scale: scale, into: &out)
            }
            out.extents[view.id] = extent
            for map in breakMaps(of: view, in: geometry) {
                let other = 1 - map.axis
                let drawnLines = projected.lines.filter { $0.kind == .breakLine }.flatMap(\.points).map { $0[map.axis] }
                for line in map.lines {
                    // As wide as its two lines reach, where they bow.
                    let reach = line.high - line.low
                    let near = drawnLines.filter { $0 >= line.low - reach && $0 <= line.high + reach }
                    var low = SIMD2<Double>.zero, high = SIMD2<Double>.zero
                    low[map.axis] = view.position[map.axis] + Swift.min(line.low, near.min() ?? line.low) * scale - 1.5
                    high[map.axis] = view.position[map.axis] + Swift.max(line.high, near.max() ?? line.high) * scale + 1.5
                    low[other] = place(projected.low)[other] - Self.breakOverrun(of: line.cut.style)
                    high[other] = place(projected.high)[other] + Self.breakOverrun(of: line.cut.style)
                    out.breakBands.append(.init(id: line.cut.id, view: view.id, axis: map.axis, extent: .init(low: low, high: high)))
                }
            }
        }

        // Each section's plane, marked on the view it was cut on.
        for view in views {
            guard let section = view.section, let parent = self.view(section.parent),
                  let projected = shown(parent, in: geometry), !projected.isEmpty
            else { continue }
            cuttingLine(
                of: section, named: view.name, on: parent, showing: projected, broken: breakMaps(of: parent, in: geometry),
                origin: geometry.origin, into: &out
            )
        }

        // Each detail's circle, on the view it is drawn from.
        for view in views where view.detail != nil {
            guard let parent = view.parent, geometry.views[parent]?.isEmpty == false else { continue }
            detailMark(of: view, in: geometry, into: &out)
        }

        drawThreads(geometry, into: &out)
        drawDimensions(geometry, into: &out)
        for view in views {
            if let pattern = geometry.flats[view.id] { drawFlatTitle(view, pattern: pattern, in: geometry, into: &out) }
        }

        for note in notes {
            for (row, line) in note.text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                out.labels.append(SheetDrawing.Label(
                    text: String(line), position: note.position - SIMD2(0, Double(row) * note.height * 1.6),
                    height: note.height
                ))
            }
        }
        return out
    }

    /// The line a section's plane makes on the view it was cut on: a chain
    /// line across the view with a heavy end either side, and at each end
    /// an arrow pointing the way the section looks and the section's letter.
    private func cuttingLine(
        of section: View.Section, named name: String, on parent: View, showing projected: ProjectedView,
        broken maps: [BreakMap] = [], origin: SIMD3<Double>, into out: inout SheetDrawing
    ) {
        // The way the plane faces as the parent sees it: along its sheet,
        // or at the viewer, in which case there is no line to draw.
        guard let across = across(section, on: parent) else { return }
        let scale = self.scale(of: parent)
        let offset = section.position - simd_dot(section.normal(seenThrough: baseFrame(of: parent)), origin)
        let along = SIMD2(-across.y, across.x)
        // Across the whole view, and a little past it either side.
        let corners = [projected.low, projected.high, SIMD2(projected.low.x, projected.high.y), SIMD2(projected.high.x, projected.low.y)]
            .map { simd_dot($0, along) }
        let reach = ((corners.min() ?? 0) * scale - 8, (corners.max() ?? 0) * scale + 8)
        // On a broken view the line goes where its place across the view
        // has been moved to, and nowhere where that was left out.
        var center = across * offset
        if !maps.isEmpty {
            for map in maps where abs(across[map.axis]) > 1e-6 && map.isLeftOut(center[map.axis]) { return }
            center = maps.clamped(center)
            center -= along * simd_dot(center, along)
        }
        func place(_ distance: Double) -> SIMD2<Double> { parent.position + center * scale + along * distance }
        let ends = [place(reach.0), place(reach.1)]
        out.strokes.append(SheetDrawing.Stroke(points: ends, weight: .cutting, view: parent.id))
        // The section looks from above the plane down its axis, or from
        // below it up, and the arrows point the way it looks.
        let look = across * (section.isFlipped ? 1 : -1)
        for (end, outward) in [(ends[0], -along), (ends[1], along)] {
            out.strokes.append(SheetDrawing.Stroke(points: [end, end - outward * 6], weight: .cuttingEnd, view: parent.id))
            let tip = end - outward * 2
            let tail = tip - look * 9
            out.strokes.append(SheetDrawing.Stroke(points: [tail, tip - look * 2.5], weight: .thin, view: parent.id))
            out.fills.append(SheetDrawing.Fill(
                points: [tip, tip - look * 3.2 + outward * 0.9, tip - look * 3.2 - outward * 0.9], view: parent.id
            ))
            let letter = tail - look * 2 - SIMD2(0, Drawing.figureHeight / 2)
            out.labels.append(SheetDrawing.Label(
                text: name, position: letter, height: Drawing.figureHeight, anchor: .middle, view: parent.id
            ))
        }
    }

    /// Lines at `angle` across what `outline` encloses, `spacing` apart.
    ///
    /// The outline comes as loose pieces and may be several loops, some of
    /// them holes. Along any one hatching line the pieces it crosses, taken
    /// in order, are alternately where material begins and where it stops,
    /// which is all that has to be known: nothing is joined into loops.
    static func hatch(_ outline: [ProjectedSegment], angle: Double, spacing: Double) -> [ProjectedSegment] {
        guard !outline.isEmpty, spacing > 0 else { return [] }
        let (sine, cosine) = (sin(angle), cos(angle))
        // Turned so that the hatching runs level.
        func turned(_ point: SIMD2<Double>) -> SIMD2<Double> {
            SIMD2(point.x * cosine + point.y * sine, -point.x * sine + point.y * cosine)
        }
        func back(_ point: SIMD2<Double>) -> SIMD2<Double> {
            SIMD2(point.x * cosine - point.y * sine, point.x * sine + point.y * cosine)
        }
        let pieces = outline.map { (turned($0.from), turned($0.to)) }
        var low = Double.greatestFiniteMagnitude, high = -Double.greatestFiniteMagnitude
        for (from, to) in pieces {
            low = Swift.min(low, from.y, to.y)
            high = Swift.max(high, from.y, to.y)
        }
        // Each piece by the hatching lines it spans, so that a line looks
        // only at the pieces that reach it.
        let first = Int((low / spacing).rounded(.up))
        let last = Int((high / spacing).rounded(.down))
        guard last >= first, last - first < 100_000 else { return [] }
        var crossings = [[Double]](repeating: [], count: last - first + 1)
        for (from, to) in pieces where from.y != to.y {
            let (bottom, top) = from.y < to.y ? (from, to) : (to, from)
            // Half open, so that a line through the corner where two pieces
            // meet crosses the outline once there and not twice.
            var row = Int((bottom.y / spacing).rounded(.up))
            while Double(row) * spacing < top.y {
                if row >= first, row <= last {
                    let height = Double(row) * spacing
                    crossings[row - first].append(bottom.x + (top.x - bottom.x) * (height - bottom.y) / (top.y - bottom.y))
                }
                row += 1
            }
        }
        var lines = [ProjectedSegment]()
        for (row, var found) in crossings.enumerated() where found.count >= 2 {
            found.sort()
            let height = Double(row + first) * spacing
            for pair in stride(from: 0, to: found.count - 1, by: 2) where found[pair + 1] - found[pair] > 1e-9 {
                lines.append(ProjectedSegment(
                    from: back(SIMD2(found[pair], height)), to: back(SIMD2(found[pair + 1], height))
                ))
            }
        }
        return lines
    }

    // MARK: The sheet itself

    /// The frame, with the sheet divided into zones round it: numbered
    /// across and lettered down, so that a place on it can be said aloud.
    private func border(_ out: inout SheetDrawing) {
        let size = sheet.extent
        let margin = DrawingSheet.margin
        let low = SIMD2(repeating: margin), high = size - SIMD2(repeating: margin)
        out.strokes.append(SheetDrawing.Stroke(
            points: [low, SIMD2(high.x, low.y), high, SIMD2(low.x, high.y), low], weight: .frame
        ))
        // Zones about 50 mm across, and an even number of them so that the
        // middle of each side falls between two.
        func zones(_ length: Double) -> Int { Swift.max(2, Int((length / 100).rounded()) * 2) }
        let columns = zones(high.x - low.x), rows = zones(high.y - low.y)
        let tick = 4.0
        for column in 0...columns {
            let x = low.x + (high.x - low.x) * Double(column) / Double(columns)
            if column > 0, column < columns {
                // The middle one reaches into the sheet, to fold or center by.
                let reach = column == columns / 2 ? tick : 0
                out.strokes.append(SheetDrawing.Stroke(points: [SIMD2(x, low.y - tick), SIMD2(x, low.y + reach)], weight: .thin, layer: .border))
                out.strokes.append(SheetDrawing.Stroke(points: [SIMD2(x, high.y + tick), SIMD2(x, high.y - reach)], weight: .thin, layer: .border))
            }
            if column < columns {
                let middle = x + (high.x - low.x) / Double(columns) / 2
                for y in [low.y - tick - 0.6, high.y + 1.4] {
                    out.labels.append(SheetDrawing.Label(
                        text: "\(column + 1)", position: SIMD2(middle, y), height: 2.8, anchor: .middle, layer: .border
                    ))
                }
            }
        }
        let letters = Array("ABCDEFGHJKLMNPQRSTUVWXYZ")
        for row in 0...rows {
            let y = high.y - (high.y - low.y) * Double(row) / Double(rows)
            if row > 0, row < rows {
                let reach = row == rows / 2 ? tick : 0
                out.strokes.append(SheetDrawing.Stroke(points: [SIMD2(low.x - tick, y), SIMD2(low.x + reach, y)], weight: .thin, layer: .border))
                out.strokes.append(SheetDrawing.Stroke(points: [SIMD2(high.x + tick, y), SIMD2(high.x - reach, y)], weight: .thin, layer: .border))
            }
            if row < rows {
                let middle = y - (high.y - low.y) / Double(rows) / 2 - 1.4
                for x in [low.x - tick / 2 - 0.6, high.x + tick / 2 + 0.6] {
                    out.labels.append(SheetDrawing.Label(
                        text: String(letters[row % letters.count]), position: SIMD2(x, middle), height: 2.8, anchor: .middle,
                        layer: .border
                    ))
                }
            }
        }
    }

    /// The width of the title block, in the sheet's bottom right corner.
    public static let titleBlockWidth = 100.0

    /// How high the title block stands: more when there is an author, a
    /// number or a revision to say.
    public var titleBlockHeight: Double {
        let extra = ["author", "number", "revision"].contains { fields[$0]?.isEmpty == false }
        return (extra ? 42 : 32) + (fields["tolerance"]?.isEmpty == false ? 10 : 0)
    }

    /// What the title block gives as the material: what the drawing was
    /// told, or else what everything it draws is made of, as many of the
    /// materials as its cell has room for set as small as can be read.
    public func material(in geometry: DrawingGeometry) -> String {
        if let said = fields["material"], !said.isEmpty { return said }
        let room = Self.titleBlockWidth * Self.materialShare - 3
        return geometry.material { Self.titleWidth(of: $0, capitals: Self.leastTitleText) <= room }
    }

    /// The share of the title block's width the material's cell has.
    static let materialShare = 0.56
    /// How small a title block's words are set to fit their cell, and no
    /// smaller: what can still be read.
    static let leastTitleText = 1.8

    /// How wide the title block takes `text` to be, set with capitals
    /// `height` high.
    static func titleWidth(of text: String, capitals height: Double) -> Double {
        Double(text.count) * SheetDrawing.advance(capitals: height)
    }

    private func titleBlock(_ out: inout SheetDrawing, material: String) {
        let margin = DrawingSheet.margin
        let right = sheet.extent.x - margin, bottom = margin
        let left = right - Self.titleBlockWidth
        let rowHeight = 10.0
        var rows: [[(caption: String, value: String, share: Double)]] = [
            [("TITLE", title, 1)],
            // The material has the room: the units and the angle of
            // projection are a word and a sign. The sheet's size is not
            // said; the sheet itself says it.
            [("MATERIAL", material, Self.materialShare), ("UNITS", units.sheetWord, 0.16), ("PROJ. ANG.", "", 0.28)],
            [("SCALE", Self.scaleText(scale), 0.28), ("DATE", fields["date"] ?? "", 0.44), ("SHEET", "1/1", 0.28)],
        ]
        // What every size without a tolerance of its own may be out by.
        if let general = fields["tolerance"], !general.isEmpty {
            rows.insert([("TOLERANCE UNLESS STATED", general, 1)], at: 1)
        }
        if ["author", "number", "revision"].contains(where: { fields[$0]?.isEmpty == false }) {
            rows.insert([
                ("DRAWN BY", fields["author"] ?? "", 0.44), ("NUMBER", fields["number"] ?? "", 0.36),
                ("REV.", fields["revision"] ?? "", 0.2),
            ], at: 1)
        }
        let top = bottom + titleBlockHeight
        out.strokes.append(SheetDrawing.Stroke(
            points: [SIMD2(left, bottom), SIMD2(left, top), SIMD2(right, top)], weight: .frame, layer: .titleBlock
        ))
        var y = top
        for (index, row) in rows.enumerated() {
            // The title has what room the others leave.
            let height = index == 0 ? titleBlockHeight - rowHeight * Double(rows.count - 1) : rowHeight
            y -= height
            if index < rows.count - 1 {
                out.strokes.append(SheetDrawing.Stroke(points: [SIMD2(left, y), SIMD2(right, y)], weight: .thin))
            }
            var x = left
            for (cell, field) in row.enumerated() {
                let width = Self.titleBlockWidth * field.share
                if cell > 0 {
                    out.strokes.append(SheetDrawing.Stroke(points: [SIMD2(x, y), SIMD2(x, y + height)], weight: .thin))
                }
                out.labels.append(SheetDrawing.Label(text: field.caption, position: SIMD2(x + 1.5, y + height - 3), height: 1.6))
                if field.caption == "PROJ. ANG." {
                    projectionSymbol(at: SIMD2(x + width / 2, y + 3.4), into: &out)
                } else if !field.value.isEmpty {
                    // Set smaller where it would not fit its cell, down to
                    // what can still be read.
                    let full = index == 0 ? 4.2 : 3.2
                    let wide = Self.titleWidth(of: field.value, capitals: full)
                    out.labels.append(SheetDrawing.Label(
                        text: field.value, position: SIMD2(x + 1.5, y + 1.6),
                        height: Swift.max(Self.leastTitleText, Swift.min(full, full * (width - 3) / Swift.max(wide, 1e-9)))
                    ))
                }
                x += width
            }
        }
    }

    /// The sign for the angle of projection: a cone with its point cut off,
    /// seen from the side and from its small end. The end view is on the
    /// side the drawing's views fold out to.
    private func projectionSymbol(at center: SIMD2<Double>, into out: inout SheetDrawing) {
        let cone = center + SIMD2(angle == .first ? -3.6 : 3.6, 0)
        let ends = center + SIMD2(angle == .first ? 3.6 : -3.6, 0)
        out.strokes.append(SheetDrawing.Stroke(points: [
            cone + SIMD2(-2.6, -1.1), cone + SIMD2(2.6, -2.2), cone + SIMD2(2.6, 2.2), cone + SIMD2(-2.6, 1.1),
            cone + SIMD2(-2.6, -1.1),
        ], weight: .thin))
        for radius in [1.1, 2.2] {
            out.strokes.append(SheetDrawing.Stroke(points: (0...32).map { step in
                let turn = Double(step) / 32 * 2 * .pi
                return ends + SIMD2(cos(turn), sin(turn)) * radius
            }, weight: .thin))
        }
    }
}

extension Drawing {
    /// The axes a section of `parent` can be cut square to: those that lie
    /// in its sheet, so that the plane shows on it as a line.
    public func sectionAxes(of parent: UUID?) -> [SectionPlane.Axis] {
        guard let view = view(parent), !view.isIsometric, view.section == nil, view.detail == nil, view.flat == nil else { return [] }
        return SectionPlane.Axis.allCases.filter { abs(baseFrame(of: view).toward[$0.index]) < 0.5 }
    }

    /// Puts each standard view back where it goes by default about Front:
    /// after a change of scale, which moves them apart or together, or of
    /// the angle of projection, which swaps their sides. Sections stay.
    public mutating func rearrange(extents: SIMD3<Double>, inFrame: Bool = true, picture: SheetDrawing.Extent? = nil) {
        for index in views.indices {
            guard let projection = views[index].projection, projection != .front else { continue }
            views[index].position = defaultPosition(of: projection, extents: extents, inFrame: inFrame, picture: picture)
        }
    }

    /// Whether anything of its layout is worked out when it is drawn rather
    /// than said: its scale, or where a standard view or the picture goes.
    public var arrangesItself: Bool {
        scalesToFit || views.contains { !$0.isPlaced && $0.projection != nil }
    }

    /// `arrange` for the model `geometry` draws, once it has drawn any.
    public mutating func arrange(in geometry: DrawingGeometry) {
        guard arrangesItself, simd_reduce_max(geometry.extents) > 0 else { return }
        arrange(extents: geometry.extents, picture: geometry.picture(of: self))
    }

    /// Puts in what the drawing leaves to be worked out, for a model of
    /// `extents`: the scale it fits the sheet at, where it says none, and
    /// the place of each standard view and picture that was not put
    /// anywhere. Those go as in a new drawing (`addDrawing`): Front in the
    /// middle, each other where it goes about Front, and then all of them
    /// together where they fit, a little high; or, where Front was put
    /// somewhere, about Front there. What was put somewhere stays.
    public mutating func arrange(extents: SIMD3<Double>, picture: SheetDrawing.Extent? = nil) {
        if scalesToFit { scale = fittingScale(extents: extents, picture: picture) }
        let loose = Set(views.filter { !$0.isPlaced && $0.projection != nil }.map(\.id))
        guard !loose.isEmpty else { return }
        var laid = self
        if view(showing: .front)?.isPlaced != true {
            // Front first, as a new drawing has it, and one there for the
            // others to go about where the drawing has none.
            let shown = views.filter { $0.projection != nil }
            laid.views = [shown.first { $0.projection == .front } ?? View(name: "", kind: .projection(.front))]
            laid.views += shown.filter { $0.projection != .front }
            laid.views[0].position = sheet.extent / 2
            for index in laid.views.indices.dropFirst() {
                guard let projection = laid.views[index].projection else { continue }
                laid.views[index].position = laid.defaultPosition(
                    of: projection, extents: extents, inFrame: false, picture: picture
                )
            }
            laid.center(extents: extents, picture: picture)
        }
        laid.rearrange(extents: extents, picture: picture)
        for index in views.indices where loose.contains(views[index].id) {
            if let place = laid.view(views[index].id)?.position { views[index].position = place }
        }
    }

    /// Keeps the scale and the places of the views as they are now, as
    /// its own: after one of them is moved by hand, which puts them all
    /// where they are.
    public mutating func keepLayout(as shown: Drawing? = nil) {
        if let shown {
            scale = shown.scale
            for index in views.indices {
                if let place = shown.view(views[index].id)?.position { views[index].position = place }
            }
        }
        scalesToFit = false
        for index in views.indices { views[index].isPlaced = true }
    }

    /// The room a view takes up on the sheet, near enough to place others
    /// clear of it, before its lines are known.
    func room(of view: View, extents: SIMD3<Double>) -> SheetDrawing.Extent {
        if let detail = view.detail {
            let half = SIMD2(repeating: detail.radius * scale(of: view))
            return SheetDrawing.Extent(low: view.position - half, high: view.position + half)
        }
        let projection = view.projection ?? view.section.map { self.projection(of: $0) } ?? .front
        let half = size(of: projection, as: view, extents: shownExtents(of: view, extents: extents)) * scale(of: view) / 2
        return SheetDrawing.Extent(low: view.position - half, high: view.position + half)
    }

    /// Adds a section of `parent` through the middle of what `geometry`
    /// draws, to the right of the views there are, level with its parent,
    /// or below them where the sheet has no room left on the right.
    @discardableResult
    public mutating func addSection(
        of parent: UUID, axis: SectionPlane.Axis, in geometry: DrawingGeometry
    ) -> View? {
        guard let parentView = view(parent) else { return nil }
        let extents = geometry.extents
        guard let added = addSection(of: parent, axis: axis, position: geometry.origin[axis.index]),
              let index = views.firstIndex(where: { $0.id == added.id })
        else { return nil }
        let others = views.dropLast().map { room(of: $0, extents: extents) }
        let own = room(of: added, extents: extents).size
        // Only what is level with the parent is in the way to its right.
        let level = others.filter {
            $0.low.y < parentView.position.y + own.y / 2 && $0.high.y > parentView.position.y - own.y / 2
        }
        let right = (level.map(\.high.x).max() ?? parentView.position.x) + Self.gap + own.x / 2
        if right + own.x / 2 <= sheet.extent.x - DrawingSheet.margin - 5 {
            views[index].position = SIMD2(right, parentView.position.y)
        } else {
            // Its name is written under it, and wants room inside the frame.
            let below = (others.map(\.low.y).min() ?? parentView.position.y) - Self.gap - own.y / 2
            views[index].position = SIMD2(
                parentView.position.x, max(below, DrawingSheet.margin + 18 + own.y / 2)
            )
        }
        return views[index]
    }
}

// MARK: - Values in the sheet's words

extension Drawing {
    /// A stretch of a sheet's words: as written, or a calculation that was
    /// between braces.
    enum Words: Equatable {
        case plain(String)
        case calculation(String)
    }

    /// `text` as what is said and what is to be worked out. `{peg
    /// diameter}` is a calculation; `{{` and `}}` are a brace each, as
    /// written; a brace that is never closed is itself.
    static func words(of text: String) -> [Words] {
        guard text.contains("{") || text.contains("}") else { return [.plain(text)] }
        var found = [Words]()
        var plain = ""
        var rest = Substring(text)
        while let character = rest.first {
            if rest.hasPrefix("{{") || rest.hasPrefix("}}") {
                plain.append(character)
                rest = rest.dropFirst(2)
            } else if character == "{", let close = rest.firstIndex(of: "}"),
                      !rest[rest.index(after: rest.startIndex)..<close].contains("{") {
                if !plain.isEmpty { found.append(.plain(plain)) }
                plain = ""
                found.append(.calculation(rest[rest.index(after: rest.startIndex)..<close].trimmingCharacters(in: .whitespaces)))
                rest = rest[rest.index(after: close)...]
            } else {
                plain.append(character)
                rest = rest.dropFirst()
            }
        }
        if !plain.isEmpty { found.append(.plain(plain)) }
        return found
    }

    /// Every calculation the sheet's words have between braces.
    public var calculations: [String] {
        var found = [String]()
        for text in [title] + fields.sorted(by: { $0.key < $1.key }).map(\.value) + notes.map(\.text) {
            for case let .calculation(asked) in Self.words(of: text) where !found.contains(asked) {
                found.append(asked)
            }
        }
        return found
    }

    /// `text` with each calculation as what it comes to. One that comes
    /// to nothing — a name that is not there — stays in its braces with a
    /// question mark, to be seen and put right.
    static func filled(_ text: String, with values: [String: String]) -> String {
        guard text.contains("{") || text.contains("}") else { return text }
        return words(of: text).map { words in
            switch words {
            case let .plain(text): text
            case let .calculation(asked): values[asked] ?? "{\(asked)?}"
            }
        }.joined()
    }

    /// `text` with each calculation that `changed` has, written as that
    /// instead; the rest as it was.
    static func rewritten(_ text: String, _ changed: [String: String]) -> String {
        let words = words(of: text)
        guard words.contains(where: { if case let .calculation(asked) = $0 { changed[asked] != nil } else { false } })
        else { return text }
        return words.map { words in
            switch words {
            case let .plain(text): text.replacingOccurrences(of: "{", with: "{{").replacingOccurrences(of: "}", with: "}}")
            case let .calculation(asked): "{" + (changed[asked] ?? asked) + "}"
            }
        }.joined()
    }

    /// The drawing with the calculations in its words written as
    /// `changed` has them: a value renamed.
    func rewritten(_ changed: [String: String]) -> Drawing {
        var own = self
        own.title = Self.rewritten(title, changed)
        own.fields = fields.mapValues { Self.rewritten($0, changed) }
        for index in own.notes.indices { own.notes[index].text = Self.rewritten(notes[index].text, changed) }
        return own
    }

    /// The drawing with its words filled in.
    func filled(with values: [String: String]) -> Drawing {
        var own = self
        own.title = Self.filled(title, with: values)
        own.fields = fields.mapValues { Self.filled($0, with: values) }
        for index in own.notes.indices { own.notes[index].text = Self.filled(notes[index].text, with: values) }
        return own
    }
}

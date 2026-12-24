// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

// A flat pattern on a drawing: a sheet-metal body laid flat and seen square
// on, the blank a fabricator cuts before bending it.
//
// The flat is worked out each time the sheet is drawn from the bent body,
// as an `unfold` of it would lay it (Kernel/src/sheet.rs), whether or not
// the document has an `unfold`: what the sheet needs is the body, the face
// that stays where it is, and the K-factor. Where the document does lay the
// body flat, the view takes its face and K-factor from that, so that the
// two agree unless the view says otherwise.
//
// Each bend comes from the bent body, where it crosses from one face to the
// next, and not from the flat outline, which has no edge where a bend was:
// where it lies laid flat, its tangent lines either side, how far it turns,
// its inside radius and which way its wall rises, as seen from the face
// looked at. A bend is drawn as a line of its own kind (`SheetDrawing.Weight
// .bend`) down the middle of the strip it lays flat as, and said either by
// a note on it, "UP 90° R1", or by a number there and a table beside the
// view. Bends are numbered in the order the history makes them.
//
// Under the view it says what it is, and the thickness and K-factor it was
// laid flat with; the title block says the material. A drawing that
// dimensions itself gives the blank's size and where each bend is, from
// the blank's left and bottom.

/// What a body needs to be laid flat by a drawing, where it is sheet
/// metal: the bent solid, and what lays it flat when the view does not
/// say.
public struct SheetMetalStock: Sendable {
    public var solid: KernelSolid
    /// The face kept where it is: an `unfold`'s of the body, or its sheet's end.
    public var face: FaceReference
    /// An `unfold`'s of the body, or the standard one.
    public var kFactor: Double
    /// The bends of the body, by name, in the order the history makes them.
    public var bends: [String]
}

extension DocumentContents {
    /// What the body `id` is in needs to be laid flat, where it began as a
    /// sheet; nil for one that did not. `solid` is the body as built.
    public func sheetMetalStock(of id: UUID, solid: KernelSolid) -> SheetMetalStock? {
        guard let body = body(containing: id) else { return nil }
        let members = body.features.compactMap { feature($0) }.filter { !$0.isSuppressed }
        guard let sheet = members.first(where: { if case .sheet = $0.kind { true } else { false } }) else { return nil }
        let names = Set(members.map(\.name))
        // The document's own unfolding of it, the last there is.
        let unfold = features.last { feature in
            guard !feature.isSuppressed, case let .unfold(unfold) = feature.kind else { return false }
            return names.contains(unfold.face.source)
        }
        var face = FaceReference("\(sheet.name).end")
        var kFactor = Drawing.View.Flat.standardKFactor
        if case let .unfold(said)? = unfold?.kind {
            face = said.face
            kFactor = said.kFactor
        }
        let bends = members.compactMap { feature -> String? in
            if case .bend = feature.kind { feature.name } else { nil }
        }
        return SheetMetalStock(solid: solid, face: face, kFactor: kFactor, bends: bends)
    }

    /// Whether the body `id` is in began as a sheet: what a flat pattern
    /// can be drawn of.
    public func isSheetMetal(_ id: UUID) -> Bool { sheetThickness(of: id) != nil }
}

/// A flat pattern as a view shows it: its bends, in the view's own
/// millimeters about the middle of the blank, and what it was laid flat
/// with.
public struct FlatPattern: Sendable {
    public struct Bend: Sendable {
        /// From 1, in the order the history makes them.
        public var number: Int
        /// The feature that made it.
        public var feature: String
        /// The bend line: down the middle of the strip the bend lays flat
        /// as, end to end.
        public var from: SIMD2<Double>
        public var to: SIMD2<Double>
        /// Its tangent lines, where the bend leaves the flat before it and
        /// meets the one after: each two points, end to end.
        public var tangents: [[SIMD2<Double>]]
        /// Degrees, through which the wall is turned.
        public var angle: Double
        /// Of its inside; none for a sharp bend.
        public var radius: Double
        /// The wall rises toward whoever looks at the view.
        public var isUp: Bool

        /// "UP 90° R1", as `figures` writes lengths.
        public func note(_ figures: Drawing.Figures) -> String {
            "\(isUp ? "UP" : "DOWN") \(figures.angle(angle))° R\(figures.length(radius))"
        }

        /// Whether it runs up the sheet (0: its place is across it) or
        /// across it (1: its place is up it), or neither.
        var axis: Int? {
            let run = to - from
            if abs(run.x) <= 1e-6 * Swift.max(1, abs(run.y)) { return 0 }
            if abs(run.y) <= 1e-6 * Swift.max(1, abs(run.x)) { return 1 }
            return nil
        }
    }

    /// The body laid flat, by the feature at its end.
    public var body: UUID
    public var bends: [Bend] = []
    public var thickness: Double
    public var kFactor: Double
}

extension DrawingGeometry {
    /// The source a flat view lays flat: the one it names, or the first of
    /// the drawing's that is sheet metal.
    static func flatSource(of flat: Drawing.View.Flat, among sources: [DrawingSource]) -> DrawingSource? {
        if let body = flat.body {
            return sources.first { $0.feature == body && $0.sheetMetal != nil }
                ?? sources.first { $0.sheetMetal != nil && $0.members.contains(body) }
        }
        return sources.first { $0.sheetMetal != nil }
    }

    /// A flat view's lines and bends: the body laid flat and looked at
    /// square on from the side of the face kept, through a frame whose
    /// right is the first of the drawing's own right, up and toward that
    /// lies across the face. Its lines are about the middle of the blank,
    /// and line up with no other view. The reason it cannot be, where it
    /// cannot.
    static func layFlat(
        _ flat: Drawing.View.Flat, in drawing: Drawing, sources: [DrawingSource]
    ) -> Result<(view: ProjectedView, pattern: FlatPattern, frame: DrawingFrame, origin: SIMD3<Double>), FlatProblem> {
        guard let source = flatSource(of: flat, among: sources), let stock = source.sheetMetal else {
            return .failure(FlatProblem("Nothing this drawing is of is sheet metal."))
        }
        let k = flat.kFactor ?? stock.kFactor
        let face = flat.face ?? stock.face
        do {
            let topology = try Kernel.topology(stock.solid)
            guard let id = topology.resolve(face).numbers.compactMap(topology.kernelID(ofFace:)).first else {
                return .failure(FlatProblem("The body has no face \(face.title) to lay it flat from."))
            }
            let laid = try Kernel.run(["op": "unfold", "face": id, "k": k, "name": "flat"], inputs: [stock.solid])
            let bends = try Kernel.flatBends(stock.solid, face: id, kFactor: k)
            let info = try Kernel.info(laid)
            let drawn = try Kernel.mesh(laid, linear: Swift.max(0.005, Swift.min(0.5, info.diagonal * 2e-4)))

            // Square on to the face, its right the first way of the
            // drawing's own that lies across it.
            let toward = simd_normalize(bends.z)
            let ways = [drawing.orientation.right, drawing.orientation.up, drawing.orientation.toward]
            let across = ways.map { $0 - toward * simd_dot($0, toward) }
            let best = across.indices.max { simd_length(across[$0]) + 1e-9 * Double($0) < simd_length(across[$1]) } ?? 0
            let right = simd_normalize(across[best])
            let frame = DrawingFrame(right: right, up: simd_cross(toward, right))

            var low = SIMD3<Float>(repeating: .greatestFiniteMagnitude), high = -low
            for vertex in drawn.mesh.vertices {
                low = simd_min(low, vertex.position)
                high = simd_max(high, vertex.position)
            }
            let origin = SIMD3<Double>((low + high) / 2)
            let shown = DrawingSource(
                feature: source.feature, label: source.label, mesh: drawn.mesh, topology: drawn.topology,
                revision: source.revision
            )
            var projected = HiddenLine.project([shown], frame: frame, origin: origin)

            func place(_ point: [Double]) -> SIMD2<Double> {
                let flat = frame.project(bends.place(point), from: origin)
                return SIMD2(flat.x, flat.y)
            }
            // In the order the history makes them, and those it does not
            // name after, by where they are.
            let order = stock.bends
            let found = bends.bends.sorted { a, b in
                let (i, j) = (order.firstIndex(of: a.feature) ?? .max, order.firstIndex(of: b.feature) ?? .max)
                if i != j { return i < j }
                let (p, q) = (place(a.near[0]), place(b.near[0]))
                return p.x != q.x ? p.x < q.x : p.y < q.y
            }
            var pattern = FlatPattern(body: source.feature, thickness: bends.thickness, kFactor: k)
            for (index, bend) in found.enumerated() where bend.near.count == 2 && bend.far.count == 2 {
                let near = bend.near.map(place), far = bend.far.map(place)
                pattern.bends.append(FlatPattern.Bend(
                    number: index + 1, feature: bend.feature, from: (near[0] + far[0]) / 2, to: (near[1] + far[1]) / 2,
                    tangents: [near, far], angle: bend.angle * 180 / .pi, radius: bend.radius, isUp: bend.up
                ))
            }
            // Its bend lines are lines of the view, so that a detail of it
            // has them too.
            for bend in pattern.bends {
                projected.lines.append(ProjectedLine(points: [bend.from, bend.to], kind: .bend, isHidden: false, source: 0, edge: 0))
                guard flat.showsTangents else { continue }
                for tangent in bend.tangents where simd_distance(tangent[0] + tangent[1], bend.from + bend.to) > 1e-6 {
                    projected.lines.append(ProjectedLine(points: tangent, kind: .bendTangent, isHidden: false, source: 0, edge: 0))
                }
            }
            return .success((projected, pattern, frame, origin))
        } catch {
            return .failure(FlatProblem("It cannot be laid flat: \(error.localizedDescription)"))
        }
    }

    /// The bend lines of a flat view, as what a dimension measures to.
    func bendShapes(of view: UUID) -> [ViewShape] {
        (flats[view]?.bends ?? []).map { bend in
            var shape = ViewShape(
                form: .line(bend.from, bend.to), source: -1, edge: 0, isHidden: false,
                low: simd_min(bend.from, bend.to), high: simd_max(bend.from, bend.to)
            )
            shape.bend = bend.number
            return shape
        }
    }
}

/// Why a flat view shows nothing.
public struct FlatProblem: Error, Sendable {
    public var message: String
    init(_ message: String) { self.message = message }
}

// MARK: Drawing what a flat view says

extension Drawing {
    /// The note or the number on each of a flat view's bends.
    func drawFlat(
        _ view: View, pattern: FlatPattern, scale: Double, into out: inout SheetDrawing
    ) {
        guard let flat = view.flat else { return }
        let figures = self.figures
        func place(_ point: SIMD2<Double>) -> SIMD2<Double> { view.position + point * scale }
        let height = Self.bendTextHeight
        for bend in flat.bends == .lines ? [] : pattern.bends {
            let (a, b) = (place(bend.from), place(bend.to))
            guard simd_distance(a, b) > 1e-6 else { continue }
            // Along its line and the right way up, a little to its left as
            // it is read.
            var run = simd_normalize(b - a)
            if run.x < -1e-9 || (abs(run.x) <= 1e-9 && run.y < 0) { run = -run }
            let side = SIMD2(-run.y, run.x)
            if flat.bends == .notes {
                // Within its line, a little from each end, smaller where
                // it would run past them, but none smaller than lettering
                // is drawn (1.8, ISO 3098).
                let note = bend.note(figures)
                let room = simd_distance(a, b) - 2
                let long = SheetDrawing.width(of: note, height: height)
                let fitted = long > room ? max(Self.leastTextHeight, height * room / long) : height
                out.labels.append(SheetDrawing.Label(
                    text: note, position: (a + b) / 2 + side * 1.2, height: fitted, anchor: .middle,
                    view: view.id, angle: atan2(run.y, run.x)
                ))
            } else {
                // A number stands upright, past the end of its line.
                let end = a.y > b.y || (a.y == b.y && a.x > b.x) ? a : b
                let onward = simd_normalize(end - (a + b) / 2)
                out.labels.append(SheetDrawing.Label(
                    text: "\(bend.number)", position: end + onward * (1.5 + height / 2) - SIMD2(0, height / 2), height: height,
                    anchor: .middle, view: view.id
                ))
            }
        }
    }

    /// The bend table: a row for each bend, its number, direction, angle
    /// and radius, from `left` across and `top` down.
    private func drawBendTable(
        _ view: View, pattern: FlatPattern, left: Double, top: Double, into out: inout SheetDrawing
    ) -> SheetDrawing.Extent {
        let figures = self.figures
        let height = Self.bendTextHeight
        let cells = [["BEND", "DIRECTION", "ANGLE", "RADIUS"]] + pattern.bends.map { bend in
            ["\(bend.number)", bend.isUp ? "UP" : "DOWN", figures.angle(bend.angle) + "°", "R" + figures.length(bend.radius)]
        }
        // Each column as wide as its widest words and a little more.
        let columns = (0..<4).map { column in
            (width: (cells.map { SheetDrawing.width(of: $0[column], height: height) }.max() ?? 0) + 4, index: column)
        }
        let row = 6.0
        let width = columns.reduce(0) { $0 + $1.width }
        let rows = pattern.bends.count + 1
        let bottom = top - Double(rows) * row
        for index in 0...rows {
            let y = top - Double(index) * row
            out.strokes.append(SheetDrawing.Stroke(points: [SIMD2(left, y), SIMD2(left + width, y)], weight: .thin, view: view.id))
        }
        var x = left
        for column in columns {
            out.strokes.append(SheetDrawing.Stroke(points: [SIMD2(x, top), SIMD2(x, bottom)], weight: .thin, view: view.id))
            x += column.width
        }
        out.strokes.append(SheetDrawing.Stroke(points: [SIMD2(x, top), SIMD2(x, bottom)], weight: .thin, view: view.id))
        for (index, texts) in cells.enumerated() {
            var x = left
            let y = top - Double(index) * row - row / 2 - height / 2
            for (column, text) in zip(columns, texts) {
                out.labels.append(SheetDrawing.Label(
                    text: text, position: SIMD2(x + column.width / 2, y), height: height, anchor: .middle, view: view.id
                ))
                x += column.width
            }
        }
        return SheetDrawing.Extent(low: SIMD2(left, bottom), high: SIMD2(left + width, top))
    }

    /// What a flat view is and what it was laid flat with, under it and
    /// under the dimensions drawn below it, so that none stands on them.
    func drawFlatTitle(_ view: View, pattern: FlatPattern, in geometry: DrawingGeometry, into out: inout SheetDrawing) {
        guard var extent = out.extents[view.id], let projected = geometry.views[view.id], !projected.isEmpty else { return }
        let scale = self.scale(of: view)
        // The lowest of its dimensions' lines and figures within its width.
        let own = Set(dimensions.filter { $0.view == view.id }.map(\.id))
        var bottom = extent.low.y
        for stroke in out.strokes where stroke.view.map(own.contains) == true {
            for point in stroke.points where point.x >= extent.low.x - 5 && point.x <= extent.high.x + 5 {
                bottom = Swift.min(bottom, point.y)
            }
        }
        for (id, room) in out.dimensions where own.contains(id) && room.high.x >= extent.low.x && room.low.x <= extent.high.x {
            bottom = Swift.min(bottom, room.low.y)
        }
        var lines = ["FLAT PATTERN"]
        if abs(scale - self.scale) > 1e-9 * self.scale { lines[0] += "  (\(Self.scaleText(scale)))" }
        lines.append("THICKNESS \(figures.length(pattern.thickness))  K-FACTOR \(ScriptNumber.text(pattern.kFactor))")
        // Under the blank, which the table beside it is not.
        let middle = view.position.x + (projected.low.x + projected.high.x) / 2 * scale
        for (row, line) in lines.enumerated() {
            out.labels.append(SheetDrawing.Label(
                text: line, position: SIMD2(middle, bottom - 4 - Drawing.figureHeight - Double(row) * 5),
                height: row == 0 ? Drawing.figureHeight : Self.bendTextHeight, anchor: .middle, view: view.id
            ))
        }
        extent.low.y = bottom - 5 - Drawing.figureHeight - 5
        // And the table of its bends, where it has one, beside it and
        // clear of its dimensions on that side, its top level with its own.
        if view.flat?.bends == .table, !pattern.bends.isEmpty {
            var right = extent.high.x
            for stroke in out.strokes where stroke.view.map(own.contains) == true {
                for point in stroke.points where point.y >= extent.low.y && point.y <= extent.high.y { right = Swift.max(right, point.x) }
            }
            for (id, room) in out.dimensions where own.contains(id) { right = Swift.max(right, room.high.x) }
            let top = view.position.y + projected.high.y * scale
            let table = drawBendTable(view, pattern: pattern, left: right + 8, top: top, into: &out)
            extent.high.x = table.high.x
            extent.low.y = Swift.min(extent.low.y, table.low.y)
        }
        out.extents[view.id] = extent
    }

    /// How tall the words on a bend and in the bend table are.
    static let bendTextHeight = 2.5
    /// The smallest a bend note is drawn to fit its line.
    static let leastTextHeight = 1.8
}

// MARK: Dimensioning a flat view

extension Drawing {
    /// Dimensions each flat view of `only` (all, if nil) as a blank is
    /// dimensioned: its size across and up, and where each bend that runs
    /// square to the sheet is, from the blank's left or bottom. Gives how
    /// many it made.
    mutating func dimensionFlats(_ only: Set<UUID>?, in geometry: DrawingGeometry) -> Int {
        var made = 0
        for view in views where view.flat != nil && (only?.contains(view.id) ?? true) {
            guard let pattern = geometry.flats[view.id], geometry.views[view.id]?.isEmpty == false else { continue }
            dimensions.removeAll { $0.view == view.id }
            func add(_ kind: Dimension.Kind, _ base: String, _ anchors: [Dimension.Anchor]) {
                dimensions.append(Dimension(name: freeDimensionName(base), kind: kind, view: view.id, anchors: anchors))
                made += 1
            }
            // Each place once: bends in line are measured to the first.
            var given = Set<String>()
            for axis in [0, 1] {
                let kind: Dimension.Kind = axis == 0 ? .horizontal : .vertical
                let start: Dimension.Side = axis == 0 ? .left : .bottom
                for bend in pattern.bends where bend.axis == axis {
                    let key = "\(axis):\(Int64((bend.from[axis] * 1e3).rounded()))"
                    guard given.insert(key).inserted else { continue }
                    add(kind, "bend\(bend.number)", [.side(start), .bend(bend.number)])
                }
                add(kind, axis == 0 ? "blank width" : "blank height", [.side(start), .side(axis == 0 ? .right : .top)])
            }
            arrangeDimensions(on: view.id, in: geometry)
        }
        return made
    }
}

// MARK: Adding a flat view

extension Drawing {
    /// Adds a flat pattern of `body` (the drawing's first sheet-metal body
    /// where nil) below the views there are, or to their right where the
    /// sheet has no room left below. Its size is not known until it is laid
    /// flat, so it is taken as the model's largest two sizes with two of
    /// its smallest added to each, about what a part with walls on its
    /// sides comes to; it can be moved once it is seen.
    @discardableResult
    public mutating func addFlat(of body: UUID? = nil, extents: SIMD3<Double>) -> View {
        var made = View(name: freeViewName("flat"), kind: .flat(View.Flat(body: body)))
        made.showsHidden = false
        let sizes = [extents.x, extents.y, extents.z].sorted(by: >)
        let own = SIMD2(sizes[0] + 2 * sizes[2], sizes[1] + 2 * sizes[2]) * scale
        let others = views.map { room(of: $0, extents: extents) }
        let inset = DrawingSheet.margin + 5
        let low = others.map(\.low).reduce(sheet.extent / 2) { simd_min($0, $1) }
        let high = others.map(\.high).reduce(sheet.extent / 2) { simd_max($0, $1) }
        // Its words go under it, and the title block takes the bottom right.
        let below = low.y - Self.gap - Self.firstStand - own.y / 2
        if below - own.y / 2 - 12 >= inset {
            made.position = SIMD2(Swift.max(inset + own.x / 2, (low.x + high.x) / 2 - Self.titleBlockWidth / 2), below)
        } else {
            let right = high.x + Self.gap + Self.firstStand + own.x / 2
            made.position = SIMD2(Swift.min(right, sheet.extent.x - inset - own.x / 2), (low.y + high.y) / 2)
        }
        views.append(made)
        return made
    }

    /// The flat views of the drawing.
    public var flatViews: [View] { views.filter { $0.flat != nil } }
}

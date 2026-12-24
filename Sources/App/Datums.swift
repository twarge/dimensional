// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import SwiftUI
import simd

// Making datum planes, axes and points from what is picked, and sketching
// on a datum plane: see docs/design/datums.md. What a datum is made
// by is not asked: it is read off what is picked, and the inspector shows
// it, with the numbers that way takes.

/// A corner of a solid picked for a datum: the solid's feature, the corner
/// said so that it can be found again, and where it is drawn.
struct PickedCorner: Hashable {
    var feature: UUID
    var corner: VertexReference
    var at: SIMD3<Float>
}

extension DocumentSession {
    /// What is picked, as a datum's references, each with a stand-in for
    /// what it is (a plane, a line, a circle…) that says which ways a datum
    /// can be made from them before the history is built: the origin
    /// planes, axes and points picked in the list, the datums selected,
    /// then the faces and edges, then the corners in the order they were
    /// picked. `excluding` is a datum that is not to refer to itself.
    func datumPicks(excluding: UUID? = nil) -> [(reference: Feature.Datum.Reference, stand: DatumPrimitive)] {
        var picks = [(reference: Feature.Datum.Reference, stand: DatumPrimitive)]()
        let contents = current
        for pick in datumOrigins(home: datumHost.map { contents.partOf[$0] }) {
            picks.append((.origin(pick.origin), pick.origin.stand))
        }
        func addDatum(_ id: UUID) {
            guard id != excluding, !picks.contains(where: { $0.reference == .datum(id) }),
                  let datum = contents.feature(id)?.datum else { return }
            let stand: DatumPrimitive = switch datum.kind {
            case .plane: .plane(origin: .zero, normal: SIMD3(0, 0, 1))
            case .axis: .line(origin: .zero, direction: SIMD3(0, 0, 1), ends: nil)
            case .point: .point(.zero)
            }
            picks.append((.datum(id), stand))
        }
        for feature in contents.features where selection.contains(feature.id) && feature.isDatum { addDatum(feature.id) }
        for element in subSelection.sorted(by: { $0.description < $1.description }) {
            guard let id = feature(ofPart: element.objectID) else { continue }
            // A datum's own lines are the datum.
            if contents.feature(id)?.isDatum == true {
                addDatum(id)
                continue
            }
            guard let topology = state(of: id)?.topology,
                  let part = model.parts.first(where: { $0.id == element.objectID }) else { continue }
            switch element.element {
            case let .face(number):
                guard let face = topology.reference(toFace: number) else { continue }
                let flat = isFlat(face: number, of: part.mesh)
                picks.append((
                    .face(face),
                    flat ? .plane(origin: .zero, normal: SIMD3(0, 0, 1)) : .cylinder(origin: .zero, axis: SIMD3(0, 0, 1), radius: 1, span: nil)
                ))
            case let .edge(number):
                guard let edge = topology.edgeReference(number) else { continue }
                let round = part.mesh.circle(ofEdge: number) != nil
                picks.append((
                    .edge(edge),
                    round
                        ? .circle(center: .zero, axis: SIMD3(0, 0, 1), radius: 1, start: SIMD3(1, 0, 0), end: SIMD3(1, 0, 0))
                        : .line(origin: .zero, direction: SIMD3(1, 0, 0), ends: nil)
                ))
            }
        }
        for corner in pickedCorners { picks.append((.vertex(corner.corner), .point(SIMD3<Double>(corner.at)))) }
        return picks
    }

    /// The feature whose part a datum made from what is picked goes into:
    /// the solid it refers to first, or the datum. Nil where only origins
    /// are picked, or nothing.
    var datumHost: UUID? {
        subSelection.sorted(by: { $0.description < $1.description }).first.flatMap { feature(ofPart: $0.objectID) }
            ?? pickedCorners.first?.feature
            ?? current.features.first { selection.contains($0.id) && $0.isDatum }?.id
    }

    /// The references `datumPicks` gives.
    func pickedDatumReferences(excluding: UUID? = nil) -> [Feature.Datum.Reference] {
        datumPicks(excluding: excluding).map(\.reference)
    }

    /// Whether every point of face `number` of `mesh` faces the same way.
    private func isFlat(face number: Int, of mesh: DimensionalMesh) -> Bool {
        let corners = mesh.vertices.filter { $0.faceID == UInt32(number) }
        guard let first = corners.first, simd_length(first.normal) > 0.5 else { return false }
        let normal = simd_normalize(first.normal)
        return corners.allSatisfy { simd_dot($0.normal, normal) > 1 - 1e-4 }
    }

    /// Plane, Axis or Point, from the rail: made at once from what is
    /// picked where that makes one, and otherwise the faces, edges, corners
    /// and datums to make it from are picked next, and Return makes it.
    func addDatum(_ kind: Feature.Datum.Kind) {
        cancelTool()
        let picks = datumPicks()
        if !picks.isEmpty, !Feature.Datum.methods(kind, for: picks.map(\.stand)).isEmpty {
            makeDatum(kind)
            return
        }
        datumTool = kind
        status = picks.isEmpty
            ? "Pick faces, edges, corners or datums to make the \(kind.rawValue) from, then press Return."
            : "A \(kind.rawValue) is not made from just those: pick more, then press Return."
    }

    /// What making a datum of `kind` from what is picked now would make it
    /// by, said for the rail: nil where it would not make one.
    func datumMethod(_ kind: Feature.Datum.Kind) -> Feature.Datum.Method? {
        Feature.Datum.methods(kind, for: datumPicks().map(\.stand)).first
    }

    /// Makes a datum of `kind` from what is picked, or with nothing picked
    /// from the part's origin (XY, Z or the origin itself), selects it and
    /// stops picking.
    func makeDatum(_ kind: Feature.Datum.Kind) {
        let contents = current
        var references = pickedDatumReferences()
        if references.isEmpty {
            references = [.origin(kind == .plane ? .xy : kind == .axis ? .z : .origin)]
        }
        // In the part of the solid it refers to first, or of the origin
        // picked, or the active one.
        let host = subSelection.sorted(by: { $0.description < $1.description }).first.flatMap { feature(ofPart: $0.objectID) }
            ?? pickedCorners.first?.feature
            ?? references.lazy.compactMap { if case let .datum(id) = $0 { id } else { nil } }.first
        let origin: UUID?? = datumOrigins(home: nil).first.map { contents.originHome(of: $0.owner) }
        let home = host.map { contents.partOf[$0] } ?? origin ?? activePart(in: contents)
        let datum = Feature.Datum(kind: kind, references: references)
        var made: Feature?
        adoptsNewFeatures = false
        commit?("Add \(kind.title)") { contents in
            made = contents.add(.datum(datum), named: kind.title)
            contents.features[contents.features.count - 1].container = home
        }
        adoptsNewFeatures = true
        datumTool = nil
        pickedCorners = []
        letGoOfOrigins()
        subSelection = []
        status = nil
        if let made { selection = [made.id] }
    }

    /// Stops picking for a datum, making none.
    func cancelDatum() {
        datumTool = nil
        pickedCorners = []
        status = nil
    }

    /// Picks a corner for a datum, or lets go of it if it is picked.
    func toggleCorner(_ corner: PickedCorner) {
        if let index = pickedCorners.firstIndex(where: { $0.feature == corner.feature && $0.corner == corner.corner }) {
            pickedCorners.remove(at: index)
        } else {
            pickedCorners.append(corner)
        }
    }

    // MARK: Sketching on a datum plane

    /// The one datum plane selected, which a sketch can be started on.
    var pickedDatumPlane: UUID? {
        guard selection.count == 1, subSelection.isEmpty, let id = selection.first,
              current.feature(id)?.datum?.kind == .plane, state(of: id)?.datum != nil else { return nil }
        return id
    }

    /// Makes a sketch on a datum plane and opens it for drawing: it is
    /// attached to the datum, and follows it, as one on a face follows the
    /// face. It goes into the part the datum is in.
    func newSketch(onDatum id: UUID) {
        let contents = current
        guard let geometry = state(of: id)?.datum, geometry.kind == .plane else { return }
        let home = contents.partOf[id]
        let frame = home.flatMap { contents.partFrames[$0] } ?? .identity
        var sketch = Feature.Sketch()
        sketch.datum = Feature.DatumAttachment(datum: id)
        sketch.plane = geometry.frame
        var made: Feature?
        adoptsNewFeatures = false
        let body = bodyForNewSketch(on: id, home: home, in: contents)
        commit?("New Sketch") { contents in
            made = contents.add(.sketch(sketch), named: "Sketch")
            contents.features[contents.features.count - 1].container = home
            contents.putLastSketch(in: body)
        }
        adoptsNewFeatures = true
        guard let made else { return }
        selection = []
        subSelection = []
        beginSketch(made.id, label: made.label, sketch: sketch, frame: frame)
    }

    // MARK: Section by a datum plane

    /// The section the view is cut by, put on a datum plane: through it,
    /// cutting away what is in front of it.
    func sectionPlane(onDatum id: UUID) -> SectionPlane? {
        guard let geometry = state(of: id)?.datum, geometry.kind == .plane else { return nil }
        let stood = built.frame(of: id).then(geometry.frame)
        return SectionPlane(origin: stood.position, normal: stood.zAxis)
    }
}

extension DocumentView {
    /// Plane, Axis and Point on the rail, or while one is being picked
    /// for, what makes it and what stops.
    var datumRailItems: [RailItem] {
        if let kind = session.datumTool {
            let method = session.datumMethod(kind)
            let picked = session.datumPicks().count
            return [
                RailItem(
                    id: "datum.make", title: "Make \(kind.title)", symbol: Feature.Datum(kind: kind, references: []).symbolName,
                    shortcut: RailShortcut(key: "return"),
                    subtitle: method?.title ?? (picked == 0 ? "From the origin" : "Pick more"), isOn: true,
                    isEnabled: method != nil || picked == 0,
                    help: "Make the \(kind.rawValue) from what is picked: faces, edges, corners, datums and origin planes, axes and points"
                ) { session.makeDatum(kind) },
                RailItem(id: "datum.stop", title: "Stop", symbol: "xmark", shortcut: RailShortcut(key: "esc")) {
                    session.cancelDatum()
                },
            ]
        }
        return [RailItem(
            id: "datum", title: "Construct", symbol: "square.on.square.dashed",
            help: "A plane, an axis or a point to build on, made from what is picked",
            menu: Feature.Datum.Kind.allCases.map { kind in
                let method = session.datumMethod(kind)
                return RailItem(
                    id: "datum." + kind.rawValue, title: kind.title + (method.map { ": \($0.title)" } ?? ""),
                    symbol: Feature.Datum(kind: kind, references: []).symbolName
                ) { session.addDatum(kind) }
            }
        )]
    }
}

/// While a datum is being picked for: the corners of the solids, as dots
/// to pick, those picked filled and numbered.
struct DatumCornerOverlay: View {
    var session: DocumentSession
    var viewpoint: Viewpoint
    @Environment(\.colorScheme) private var scheme

    /// More corners than this on screen at once are not offered, but for
    /// the solids something is picked on.
    static let most = 1500

    var body: some View {
        GeometryReader { proxy in
            let dots = corners(in: proxy.size)
            ZStack {
                ForEach(Array(dots.enumerated()), id: \.offset) { _, dot in
                    let index = session.pickedCorners.firstIndex { $0.feature == dot.corner.feature && $0.corner == dot.corner.corner }
                    ZStack {
                        Circle()
                            .fill(index == nil ? Color.white.opacity(0.85) : Color.orange)
                            .overlay(Circle().stroke(Color.orange, lineWidth: 1.5))
                            .frame(width: index == nil ? 9 : 14, height: index == nil ? 9 : 14)
                        if let index {
                            Text("\(index + 1)").font(.system(size: 8, weight: .bold)).foregroundStyle(.white)
                        }
                    }
                    .frame(width: 22, height: 22)
                    .contentShape(Circle())
                    .onTapGesture { session.toggleCorner(dot.corner) }
                    .help(dot.corner.corner.title)
                    .position(dot.point)
                }
            }
        }
    }

    /// The corners in front, where they are on screen.
    private func corners(in size: CGSize) -> [(corner: PickedCorner, point: CGPoint)] {
        guard size.width > 0 else { return [] }
        let model = session.model
        let projection = viewpoint.screenProjection(in: size, model: model)
        let picked = Set(session.subSelection.map(\.objectID))
        var solids = [(part: DimensionalPart, feature: UUID, topology: SolidTopology, frame: Placement)]()
        for part in model.parts where !part.isSketch && !part.isSectionCap {
            guard let feature = session.feature(ofPart: part.id), session.evaluation.partID(of: feature) == part.id,
                  let topology = session.state(of: feature)?.topology, !topology.vertices.isEmpty else { continue }
            solids.append((part, feature, topology, session.built.frame(of: feature)))
        }
        if solids.reduce(0, { $0 + $1.topology.vertices.count }) > Self.most {
            solids = solids.filter { picked.contains($0.part.id) }
        }
        let slack = viewpoint.radius(in: model) * 2e-3
        var found = [(corner: PickedCorner, point: CGPoint)]()
        for solid in solids {
            for number in solid.topology.vertices.indices {
                let at = SIMD3<Float>(solid.frame.place(solid.topology.vertices[number].at))
                guard let screen = projection.project(at) else { continue }
                // Behind a face, it is not offered.
                let sight = projection.ray(toward: at)
                let reach = simd_dot(at - sight.origin, sight.direction)
                if let blocker = model.firstFace(hitBy: sight), blocker.distance < reach - slack,
                   !(model.parts.first { $0.id == blocker.partID }?.isSketch ?? false) { continue }
                guard let reference = solid.topology.reference(toVertex: number + 1) else { continue }
                found.append((
                    PickedCorner(feature: solid.feature, corner: reference, at: at),
                    CGPoint(x: CGFloat(screen.x), y: CGFloat(screen.y))
                ))
            }
        }
        return found
    }
}

// MARK: Origins

// Every body and every part has an origin: three axes, three planes and a
// point, listed under an Origin row at the top of the thing's rows in the
// sidebar, as FreeCAD lists them, folded away until wanted. They are not
// features and are not saved: a body's are where its own coordinates are,
// a part's where the part's are. Picked by their rows, they are what the
// tools that take a plane, an axis or a point start from: Sketch draws on
// an origin plane picked, and Plane, Axis and Point are made from what is
// picked, the origin's planes, axes and point among it. The Origin row's
// eye draws all seven on the canvas; one picked is drawn lit. The Origin
// row picked itself draws the axes and the point for as long as it is, and
// is nothing the tools start from.

/// An origin plane, axis or point of a body or a part, picked by its row:
/// of a part by the part, of a body by the feature it starts from.
struct OriginPick: Hashable {
    var owner: UUID
    var origin: Feature.Datum.Origin
}

extension Feature.Datum.Origin {
    /// The order the sidebar lists them in, as FreeCAD does: the axes, the
    /// planes, then the point.
    static let listed: [Self] = [.x, .y, .z, .xy, .xz, .yz, .origin]

    /// Its row's name: X Axis, XY Plane, Origin Point.
    var rowTitle: String { self == .origin ? "Origin Point" : title }

    var isPlane: Bool { self == .xy || self == .xz || self == .yz }
    var isAxis: Bool { self == .x || self == .y || self == .z }

    /// Its kind, as a datum made from it alone would be.
    var datumKind: Feature.Datum.Kind { isPlane ? .plane : isAxis ? .axis : .point }

    var symbolName: Symbol { Feature.Datum(kind: datumKind, references: []).symbolName }

    /// The plane a sketch on it lies on, in its thing's coordinates, its X
    /// and Y as FreeCAD places them.
    var principalPlane: PrincipalPlane? { PrincipalPlane(rawValue: rawValue.lowercased()) }

    /// Where it is in its thing's coordinates, as a stand-in for what a
    /// datum is made from (`DocumentSession.datumPicks`).
    var stand: DatumPrimitive {
        switch self {
        case .xy: .plane(origin: .zero, normal: SIMD3(0, 0, 1))
        case .xz: .plane(origin: .zero, normal: SIMD3(0, -1, 0))
        case .yz: .plane(origin: .zero, normal: SIMD3(1, 0, 0))
        case .x: .line(origin: .zero, direction: SIMD3(1, 0, 0), ends: nil)
        case .y: .line(origin: .zero, direction: SIMD3(0, 1, 0), ends: nil)
        case .z: .line(origin: .zero, direction: SIMD3(0, 0, 1), ends: nil)
        case .origin: .point(.zero)
        }
    }

    /// The color its axis is drawn in, as the view cube's: X red, Y green,
    /// Z blue; nil for a plane or the point.
    var axisColor: Color? {
        switch self {
        case .x: Color(red: 0.86, green: 0.2, blue: 0.2)
        case .y: Color(red: 0.25, green: 0.7, blue: 0.25)
        case .z: Color(red: 0.25, green: 0.45, blue: 0.95)
        default: nil
        }
    }
}

extension DocumentContents {
    /// The part whose coordinates what is made from a thing's origin is
    /// given in: a part's own, or the part a body is in; nil for the
    /// document's.
    func originHome(of owner: UUID) -> UUID? {
        feature(owner)?.isPart == true ? owner : partOf[owner]
    }

    /// What the body or the part an origin is of is called.
    func originOwnerName(_ owner: UUID) -> String {
        guard let thing = feature(owner) else { return "" }
        return thing.isPart ? thing.label : body(containing: owner)?.label ?? thing.label
    }

    /// Where a body's or a part's own coordinates stand in its home part's
    /// (`originHome`): nowhere else for a part, and for a body wherever it
    /// stands of its own.
    func originPlacement(of owner: UUID) -> Placement {
        guard let thing = feature(owner), !thing.isPart else { return .identity }
        return thing.bodyPlacement ?? .identity
    }

    /// Where a body's or a part's own coordinates stand in the document.
    func originFrame(of owner: UUID) -> Placement {
        let home = originHome(of: owner).flatMap { partFrames[$0] } ?? .identity
        return home.then(originPlacement(of: owner))
    }
}

extension DocumentSession {
    /// The one origin plane picked, with nothing else, which a sketch can
    /// be started on.
    var pickedOriginPlane: OriginPick? {
        guard pickedOrigins.count == 1, selection.isEmpty, subSelection.isEmpty, pickedCorners.isEmpty,
              let pick = pickedOrigins.first, pick.origin.isPlane, current.feature(pick.owner) != nil else { return nil }
        return pick
    }

    /// The origins picked that a datum can be made from, with where it
    /// would go: those in the coordinates of the part the datum goes into
    /// (the part of what else is picked, or of the first origin picked).
    /// A body that stands somewhere of its own has an origin that is not
    /// its part's, which a datum cannot yet name, and it is left out.
    fileprivate func datumOrigins(home: UUID??) -> [OriginPick] {
        let contents = current
        let usable = pickedOrigins.filter {
            contents.feature($0.owner) != nil && contents.originPlacement(of: $0.owner).isIdentity
        }
        guard let first = usable.first else { return [] }
        let into: UUID? = home ?? contents.originHome(of: first.owner)
        return usable.filter { contents.originHome(of: $0.owner) == into }
    }

    /// Makes a sketch on an origin plane of a body or a part and opens it
    /// for drawing. It goes into the part the origin is in, on the plane
    /// where the thing has it; on a body's own plane, what is extruded from
    /// it goes onto that body, as from a sketch on one of its faces.
    func newSketch(onOrigin pick: OriginPick) {
        let contents = current
        guard let plane = pick.origin.principalPlane, contents.feature(pick.owner) != nil else { return }
        let home = contents.originHome(of: pick.owner)
        let frame = home.flatMap { contents.partFrames[$0] } ?? .identity
        let own = contents.originPlacement(of: pick.owner)
        var sketch = Feature.Sketch()
        sketch.plane = own.then(plane.placement)
        var made: Feature?
        adoptsNewFeatures = false
        let body = bodyForNewSketch(on: contents.feature(pick.owner)?.isPart == true ? nil : pick.owner, home: home, in: contents)
        commit?("New Sketch") { contents in
            made = contents.add(.sketch(sketch), named: "Sketch")
            contents.features[contents.features.count - 1].container = home
            contents.putLastSketch(in: body)
        }
        adoptsNewFeatures = true
        guard let made else { return }
        // A body that stands somewhere of its own builds what is added to
        // it in its own coordinates, where this sketch's plane is not.
        if contents.feature(pick.owner)?.isPart == false, own.isIdentity,
           let tip = contents.body(containing: pick.owner)?.tip {
            sketchHosts[made.id] = tip
        }
        letGoOfOrigins()
        selection = []
        subSelection = []
        beginSketch(made.id, label: made.label, sketch: sketch, frame: frame)
    }

    /// The origin planes, axes and points drawn on the canvas: all of a
    /// thing's whose Origin row has its eye open, the axes and the point of
    /// one whose Origin row is picked, and those picked by their own rows.
    func drawnOrigins(in contents: DocumentContents) -> [OriginPick] {
        let shown = originsShown(in: contents)
        var drawn = [OriginPick]()
        for owner in shown.union(pickedOriginRows).sorted(by: { $0.uuidString < $1.uuidString }) {
            for origin in Feature.Datum.Origin.listed where shown.contains(owner) || !origin.isPlane {
                drawn.append(OriginPick(owner: owner, origin: origin))
            }
        }
        let others = pickedOrigins.filter { !drawn.contains($0) }
        return (drawn + others).filter { contents.feature($0.owner) != nil }
    }

    /// The marks of the origins drawn, each with where its thing's
    /// coordinates stand in the document: faint for the eye, bold for the
    /// Origin row picked, and lit for one picked by its own row.
    func originMarks(in contents: DocumentContents) -> [OriginMark] {
        let picked = Set(pickedOrigins)
        return drawnOrigins(in: contents).map { pick in
            OriginMark(
                frame: contents.originFrame(of: pick.owner), origin: pick.origin, isLit: picked.contains(pick),
                isBold: pickedOriginRows.contains(pick.owner) && !pick.origin.isPlane
            )
        }
    }
}

/// An origin plane, axis or point to draw, where its thing's coordinates
/// stand in the document, and whether it is picked: by itself, which
/// lights it, or with its whole origin, which draws an axis solid in its
/// own color, so that it is plain which is which.
struct OriginMark: Equatable {
    var frame: Placement
    var origin: Feature.Datum.Origin
    var isLit: Bool
    var isBold = false
}

/// The origins asked for, over the canvas: a plane as a square about the
/// origin, an axis as a line through it in its color, the point as a dot.
/// As large as a plane tile is when a sketch's plane is being chosen.
struct OriginMarks: View {
    var marks: [OriginMark]
    var viewpoint: Viewpoint
    var model: DimensionalModel

    var body: some View {
        GeometryReader { geometry in
            let projection = viewpoint.screenProjection(in: geometry.size, model: model)
            let size = Double(DocumentSession.tileSize(forRadius: viewpoint.radius(in: model)))
            let accent = HandleColor.swiftUI(HandleColor.lit)
            ZStack {
                // The faint first, the lit over them.
                ForEach(Array(marks.enumerated().sorted { !$0.element.isLit && $1.element.isLit }), id: \.offset) { _, mark in
                    shape(mark, projection: projection, size: size, accent: accent)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func shape(_ mark: OriginMark, projection: ScreenProjection, size: Double, accent: Color) -> some View {
        let seen = { (local: SIMD3<Double>) -> CGPoint? in
            projection.project(SIMD3<Float>(mark.frame.place(local))).map { CGPoint(x: CGFloat($0.x), y: CGFloat($0.y)) }
        }
        let tint = mark.isLit ? accent : Color.secondary
        let isStrong = mark.isLit || mark.isBold
        if let plane = mark.origin.principalPlane {
            let corners = [SIMD3<Double>(1, 1, 0), SIMD3(-1, 1, 0), SIMD3(-1, -1, 0), SIMD3(1, -1, 0)]
                .compactMap { seen(plane.placement.place($0 * size)) }
            if corners.count == 4 {
                Path { $0.addLines(corners); $0.closeSubpath() }.fill(tint.opacity(mark.isLit ? 0.14 : 0.05))
                Path { $0.addLines(corners); $0.closeSubpath() }
                    .stroke(tint.opacity(mark.isLit ? 1 : 0.55), style: StrokeStyle(lineWidth: mark.isLit ? 1.5 : 1, lineJoin: .round))
            }
        } else if case let .line(_, direction, _) = mark.origin.stand {
            if let a = seen(-direction * size * 1.2), let b = seen(direction * size * 1.2) {
                Path { $0.move(to: a); $0.addLine(to: b) }
                    .stroke(
                        mark.isLit ? accent : (mark.origin.axisColor ?? .secondary).opacity(mark.isBold ? 1 : 0.8),
                        style: StrokeStyle(lineWidth: isStrong ? 2.5 : 1.5, lineCap: .round, dash: isStrong ? [] : [6, 3])
                    )
            }
        } else if let p = seen(.zero) {
            Circle().fill(.white).frame(width: 8, height: 8).position(p)
            Circle().stroke(mark.isBold ? accent : tint, lineWidth: isStrong ? 2.5 : 1.5).frame(width: 8, height: 8).position(p)
        }
    }
}

/// What the inspector says of the Origin rows picked: whose each is.
struct OriginRowSection: View {
    var owners: Set<UUID>
    var contents: DocumentContents

    var body: some View {
        Section(owners.count == 1 ? "Origin" : "Origins") {
            ForEach(contents.features.filter { owners.contains($0.id) }) { thing in
                LabeledContent(thing.isPart ? "Part" : "Body", value: contents.originOwnerName(thing.id))
            }
            Text("Its axes and point are drawn while it is picked. The eye on its row keeps them drawn, with its planes.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }
}

/// What the inspector says of the origin planes, axes and points picked:
/// whose each is, and what can be done with it.
struct OriginSection: View {
    var picks: [OriginPick]
    var contents: DocumentContents

    var body: some View {
        Section(picks.count == 1 ? "Origin" : "Origins") {
            ForEach(picks, id: \.self) { pick in
                LabeledContent {
                    Text(contents.originOwnerName(pick.owner))
                } label: {
                    Label {
                        Text(pick.origin.rowTitle)
                    } icon: {
                        Image(symbol: pick.origin.symbolName).foregroundStyle(pick.origin.axisColor ?? .secondary)
                    }
                }
            }
            Text(picks.count == 1 && picks[0].origin.isPlane
                ? "Sketch draws on it. Construct makes a plane, an axis or a point from it, with whatever else is picked."
                : "Construct makes a plane, an axis or a point from what is picked.")
                .font(.callout)
                .foregroundStyle(.secondary)
            if picks.contains(where: { !contents.originPlacement(of: $0.owner).isIdentity }) {
                Label(
                    "A body moved to where it stands has an origin that is not its part's: Sketch draws on it, but Construct cannot yet make anything from it.",
                    systemImage: "info.circle"
                )
                .font(.callout)
                .foregroundStyle(.secondary)
            }
        }
    }
}

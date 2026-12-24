// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import SwiftUI
import simd

// Picking what a polar pattern turns about on the canvas: in its tool, or
// with the pick button beside its Axis in the inspector. Only what has a
// line to turn about lights under the pointer and can be clicked — a round
// face, a straight or a round edge, a line, an arc or a circle of a sketch,
// a datum axis — and a flat face, a sphere or a spline edge is passed over.
// What has a line is read off the kernel's landmarks of each solid drawn
// (Landmarks.swift), once for each model, so the pointer asks nothing of
// the kernel as it moves.

/// What on the model as drawn can be a polar pattern's axis, and the line
/// each gives, in the document's coordinates.
struct AxisCandidates: Equatable {
    /// The model they were found on.
    var model: UUID
    var lines: [DimensionalSubElement: AxisLine] = [:]
    /// Whether the kernel has answered yet: until it has, nothing is lit.
    var isFound = false
}

/// An axis picked by its row in the sidebar, in place of a click on the
/// model: a datum axis, or an axis of a body's or a part's origin.
enum ListedAxis: Equatable {
    case datum(UUID)
    case origin(OriginPick)
}

/// What a click picked for a polar pattern's axis.
enum PickedAxis: Equatable {
    case reference(Feature.PolarPattern.AxisReference)
    case datum(UUID)
}

extension DocumentSession {
    /// Whether a polar pattern's axis is being picked: in its tool, or by
    /// the inspector's button.
    var picksPatternAxis: Bool {
        if let patternTool { return patternTool.draft.kind == .polar && patternTool.picksAxis }
        return referencePick?.wants == .axis
    }

    /// Whether the canvas may light `element` and take a click on it now:
    /// anything, unless a reference is being picked, when only what it
    /// takes (PickedList.swift), and for a polar pattern's axis only what
    /// has a line to turn about.
    func canPick(_ element: DimensionalSubElement) -> Bool {
        guard picksPatternAxis else { return referencePick.map { canPick(element, for: $0) } ?? true }
        guard let found = axisCandidates, found.model == model.id else {
            findAxisCandidates()
            return false
        }
        return found.lines[element] != nil
    }

    /// Looks again for what has a line on the model as drawn: at once for
    /// sketches and datum axes, and for solids when the kernel answers.
    func findAxisCandidates() {
        let model = model
        if axisCandidates?.model == model.id { return }
        var lines = [DimensionalSubElement: AxisLine]()
        let sources = evaluation.partSources
        var solids = Set<UUID>()
        for part in model.parts where !part.isUnpicked {
            guard let id = feature(ofPart: part.id), let feature = current.feature(id) else { continue }
            if let datum = state(of: id)?.datum, datum.kind == .axis {
                // A datum axis is drawn as its line and a tick at each end:
                // any of them is the axis.
                let line = AxisLine(origin: datum.center, direction: datum.direction)
                for edge in Set(part.mesh.edgeIDs) { lines[DimensionalSubElement(objectID: part.id, element: .edge(Int(edge)))] = line }
            } else if case let .sketch(sketch) = feature.kind {
                // Its pieces as drawn, numbered as `Evaluator.wire` numbers them.
                let drawn = state(of: id)?.sketch ?? sketch
                for (index, segment) in drawn.segments.enumerated() {
                    guard let line = try? Feature.PolarPattern.AxisReference.line(ofPiece: segment.name, in: drawn, called: "")
                    else { continue }
                    lines[DimensionalSubElement(objectID: part.id, element: .edge(index + 1))] = line
                }
            } else if let source = sources[part.id] {
                solids.insert(source.feature)
            }
        }
        axisCandidates = AxisCandidates(model: model.id, lines: lines, isFound: solids.isEmpty)
        guard !solids.isEmpty else { return }
        let evaluator = evaluator
        Task { [weak self] in
            let built = await evaluator.landmarks(of: solids)
            guard let self, self.axisCandidates?.model == model.id else { return }
            var found = self.axisCandidates ?? AxisCandidates(model: model.id)
            for part in model.parts {
                guard let source = sources[part.id], let landmarks = built[source.feature], landmarks.info == source.info
                else { continue }
                let placement = source.placement ?? .identity
                for (index, face) in landmarks.landmarks.faces.enumerated() {
                    guard let line = face.axisLine else { continue }
                    found.lines[DimensionalSubElement(objectID: part.id, element: .face(index + 1))] = line.placed(by: placement)
                }
                for (index, edge) in landmarks.landmarks.edges.enumerated() {
                    guard let line = edge.axisLine else { continue }
                    found.lines[DimensionalSubElement(objectID: part.id, element: .edge(index + 1))] = line.placed(by: placement)
                }
            }
            found.isFound = true
            self.axisCandidates = found
        }
    }

    /// What a click on `element` picks for a polar pattern's axis, and the
    /// line it gives, in the document; or why it cannot be one.
    func pickedAxis(_ element: DimensionalSubElement?) -> Result<(axis: PickedAxis, line: AxisLine), AxisRefusal> {
        let noun = "a round face, an edge, a line or circle of a sketch, or a datum axis"
        guard let element, let id = feature(ofPart: element.objectID), let feature = current.feature(id) else {
            return .failure(AxisRefusal("Click \(noun)."))
        }
        var found = axisCandidates?.model == model.id ? axisCandidates?.lines[element] : nil
        // Before the kernel has said, an edge's line is read off how it is drawn.
        if found == nil, axisCandidates?.isFound != true, case let .edge(number) = element.element,
           let part = model.parts.first(where: { $0.id == element.objectID }) {
            if let edge = part.mesh.line(ofEdge: number) {
                found = AxisLine(origin: edge.point, direction: edge.direction)
            } else if let circle = part.mesh.circle(ofEdge: number) {
                found = AxisLine(origin: circle.center, direction: circle.normal)
            }
        }
        guard let line = found else {
            return .failure(AxisRefusal("That has no line to turn about. Click \(noun)."))
        }
        if feature.datum?.kind == .axis { return .success((.datum(id), line)) }
        if case let .sketch(sketch) = feature.kind, case let .edge(number) = element.element {
            let drawn = state(of: id)?.sketch ?? sketch
            guard drawn.segments.indices.contains(number - 1) else { return .failure(AxisRefusal("Click \(noun).")) }
            return .success((.reference(.sketch(id, piece: drawn.segments[number - 1].name)), line))
        }
        guard let topology = state(of: id)?.topology else { return .failure(AxisRefusal("Click \(noun).")) }
        switch element.element {
        case let .face(number):
            guard let face = topology.reference(toFace: number) else {
                return .failure(AxisRefusal("That face has no name to be referred to by."))
            }
            return .success((.reference(.face(face)), line))
        case let .edge(number):
            guard let edge = topology.edgeReference(number) else {
                return .failure(AxisRefusal("That edge has no name to be referred to by."))
            }
            return .success((.reference(.edge(edge)), line))
        }
    }

    /// The line an axis listed in the sidebar is, in the document: a datum
    /// axis where it was last found, or an axis of a body's or a part's
    /// origin where the thing's coordinates stand. Nil for anything else.
    func line(of listed: ListedAxis) -> AxisLine? {
        let contents = current
        switch listed {
        case let .datum(id):
            guard let found = state(of: id)?.datum, found.kind == .axis else { return nil }
            return AxisLine(origin: found.center, direction: found.direction).placed(by: contents.frame(of: id))
        case let .origin(pick):
            guard pick.origin.isAxis, contents.feature(pick.owner) != nil,
                  case let .line(origin, direction, _) = pick.origin.stand else { return nil }
            return AxisLine(origin: origin, direction: direction).placed(by: contents.originFrame(of: pick.owner))
        }
    }

    /// An axis picked by its row in the sidebar while a polar pattern's
    /// axis is being picked, in its tool or by the inspector's button: the
    /// copies turn about it. A datum axis is followed, as one clicked on
    /// the model is; an origin's axis is taken as the line it is. True
    /// when the row was the pick's: it is then not selected, and the
    /// pattern stays what is worked on.
    func patternAxisRowPick(_ listed: ListedAxis) -> Bool {
        if let tool = patternTool {
            guard tool.draft.kind == .polar else { return false }
            guard let line = line(of: listed) else {
                status = "That axis has not been found yet."
                return true
            }
            var draft = tool.draft
            switch listed {
            case let .datum(id): (draft.axisReference, draft.axisDatum) = (nil, id)
            case .origin: (draft.axisReference, draft.axisDatum) = (nil, nil)
            }
            let inverse = tool.frame.inverse
            draft.isAxisReversed = false
            draft.axis = inverse.rotation.act(line.direction)
            draft.origin = inverse.place(line.origin)
            updatePattern { $0.draft = draft; $0.picksAxis = false }
            status = nil
            return true
        }
        guard let pick = referencePick, pick.wants == .axis, pick.owner == .feature else { return false }
        let contents = current
        guard var feature = contents.feature(pick.feature), case var .polarPattern(pattern) = feature.kind else {
            return false
        }
        switch listed {
        case let .datum(id):
            Self.turn(&pattern, about: .datum(id))
        case .origin:
            guard let line = line(of: listed) else {
                referenceRefusal = "That axis has not been found yet."
                return true
            }
            // In the pattern's own coordinates, as its numbers are.
            let inverse = contents.frame(of: feature.id).inverse
            pattern.axisReference = nil
            pattern.axisDatum = nil
            pattern.isReversed = false
            pattern.origin = inverse.place(line.origin)
            pattern.axis = inverse.rotation.act(line.direction)
        }
        feature.kind = .polarPattern(pattern)
        referenceRefusal = nil
        if feature != contents.feature(pick.feature) {
            let changed = feature
            commit?("Change \(feature.label)") { contents in
                guard let index = contents.features.firstIndex(where: { $0.id == changed.id }) else { return }
                contents.features[index] = changed
            }
        }
        endReferencePick()
        return true
    }

    /// Changes the polar pattern `id` to turn about what was picked.
    static func turn(_ pattern: inout Feature.PolarPattern, about picked: PickedAxis) {
        switch picked {
        case let .reference(reference):
            pattern.axisReference = reference
            pattern.axisDatum = nil
        case let .datum(datum):
            pattern.axisReference = nil
            pattern.axisDatum = datum
        }
        pattern.isReversed = false
    }
}

extension DocumentSession {
    /// The line the one polar pattern selected turns about, in the
    /// document, with how far to draw it and about where its copies are:
    /// shown while it is selected, its inspector up. Nil while a tool is.
    var selectedPatternAxis: (line: AxisLine, reach: Double, near: SIMD3<Double>)? {
        guard !hasTool, editing == nil, selection.count == 1, let id = selection.first,
              case .polarPattern? = current.feature(id)?.kind, let state = state(of: id), let line = state.patternAxis
        else { return nil }
        let frame = current.frame(of: id)
        let info = state.info
        let near = info.map { frame.place($0.center) } ?? frame.place(line.origin)
        return (line.placed(by: frame), max((info?.diagonal ?? 20) * 0.6, 4), near)
    }
}

/// Why something clicked cannot be an axis, as the hint says it.
struct AxisRefusal: Error, Equatable {
    var message: String
    init(_ message: String) { self.message = message }
}

/// The axes of the origin a polar pattern can be put back on.
enum OriginAxis: String, CaseIterable, Identifiable {
    case x = "X", y = "Y", z = "Z"
    var id: String { rawValue }
    var direction: SIMD3<Double> {
        switch self {
        case .x: SIMD3(1, 0, 0)
        case .y: SIMD3(0, 1, 0)
        case .z: SIMD3(0, 0, 1)
        }
    }

    /// The one a line through the origin lies along, either way.
    init?(_ origin: SIMD3<Double>, _ axis: SIMD3<Double>) {
        guard simd_length(origin) < 1e-9, simd_length(axis) > 1e-12 else { return nil }
        let unit = simd_normalize(axis)
        guard let found = Self.allCases.first(where: { abs(abs(simd_dot($0.direction, unit)) - 1) < 1e-9 }) else { return nil }
        self = found
    }
}

extension FeatureInspector {
    /// A polar pattern's axis: what it turns about — an axis of the origin,
    /// a datum axis, or something picked on the model — with the button to
    /// pick it, and a way to turn the other way about it.
    @ViewBuilder
    func polarAxisRows(_ pattern: Feature.PolarPattern) -> some View {
        let reference = pattern.axisReference
        let title = reference?.title(label: label)
        LabeledContent("Axis") {
            HStack(spacing: 6) {
                Menu {
                    ForEach(OriginAxis.allCases) { axis in
                        Button("\(axis.rawValue) of the Origin") {
                            set {
                                var p = pattern
                                p.axisReference = nil
                                p.axisDatum = nil
                                p.isReversed = false
                                p.origin = .zero
                                p.axis = axis.direction
                                $0.kind = .polarPattern(p)
                            }
                        }
                    }
                    let index = contents.features.firstIndex { $0.id == feature.id } ?? contents.features.count
                    let datums = contents.features[..<index].filter { $0.datum?.kind == .axis }
                    if !datums.isEmpty {
                        Divider()
                        ForEach(datums) { datum in
                            Button(datum.label) {
                                set { var p = pattern; DocumentSession.turn(&p, about: .datum(datum.id)); $0.kind = .polarPattern(p) }
                            }
                        }
                    }
                } label: {
                    if let title {
                        referenceLabel(title)
                    } else if let datum = pattern.axisDatum {
                        Text(label(datum))
                    } else if let axis = OriginAxis(pattern.origin, pattern.axis) {
                        Text("\(axis.rawValue) of the Origin")
                    } else {
                        Text("A Line")
                    }
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("What the copies turn about. Pick a round face, an edge, a sketch's line or circle, or a datum axis on the model, or an axis in the sidebar, with the button beside it.")
                pickButton(
                    "axis", .axis,
                    prompt: "Click a round face, an edge, a line or circle of a sketch, or a datum axis to turn the copies about, or pick an axis in the sidebar. Only those light up."
                ) { [session] changed, hit in
                    // A datum axis picked by its row in the sidebar.
                    if hit.element == nil, session.current.feature(hit.solid)?.datum?.kind == .axis,
                       case var .polarPattern(p) = changed.kind {
                        DocumentSession.turn(&p, about: .datum(hit.solid))
                        changed.kind = .polarPattern(p)
                        return nil
                    }
                    switch session.pickedAxis(hit.element) {
                    case let .failure(refusal):
                        return refusal.message
                    case let .success(picked):
                        guard case var .polarPattern(p) = changed.kind else { return "\(changed.label) is not a polar pattern." }
                        DocumentSession.turn(&p, about: picked.axis)
                        changed.kind = .polarPattern(p)
                        return nil
                    }
                }
            }
        }
        if reference != nil || pattern.axisDatum != nil {
            Toggle("Reversed", isOn: Binding(
                get: { pattern.isReversed },
                set: { v in set { var p = pattern; p.isReversed = v; $0.kind = .polarPattern(p) } }
            ))
            .help("Turn the copies the other way about the axis")
        } else {
            vector("Through", named: "Center", pattern.origin) { v in set { var p = pattern; p.origin = v; $0.kind = .polarPattern(p) } }
            vector("Axis", pattern.axis, unit: "") { v in set { var p = pattern; p.axis = v; $0.kind = .polarPattern(p) } }
        }
    }
}

/// The line a polar pattern turns about, drawn over the canvas while it is
/// being set up or is selected: dashed, as long as what it turns, with an
/// arrowhead the way it turns, which the right hand curls about.
struct PatternAxisMark: View {
    var line: AxisLine
    /// How far it is drawn each way from where it is nearest the copies.
    var reach: Double
    var near: SIMD3<Double>
    var viewpoint: Viewpoint
    var model: DimensionalModel
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let ink = CanvasPalette(scheme).ink
        GeometryReader { geometry in
            let projection = viewpoint.screenProjection(in: geometry.size, model: model)
            let screen: (SIMD3<Double>) -> CGPoint? = { point in
                projection.project(SIMD3<Float>(point)).map { CGPoint(x: CGFloat($0.x), y: CGFloat($0.y)) }
            }
            let middle = line.origin + line.direction * simd_dot(near - line.origin, line.direction)
            if let a = screen(middle - line.direction * reach), let b = screen(middle + line.direction * reach) {
                let length = hypot(b.x - a.x, b.y - a.y)
                ZStack {
                    Path { $0.move(to: a); $0.addLine(to: b) }
                        .stroke(Color.accentColor.opacity(0.9), style: StrokeStyle(lineWidth: 1.5, dash: [8, 3, 2, 3]))
                    if length > 1 {
                        // The head, at the end it points to.
                        let (ux, uy) = ((b.x - a.x) / length, (b.y - a.y) / length)
                        Path { path in
                            path.move(to: b)
                            path.addLine(to: CGPoint(x: b.x - ux * 10 - uy * 5, y: b.y - uy * 10 + ux * 5))
                            path.addLine(to: CGPoint(x: b.x - ux * 10 + uy * 5, y: b.y - uy * 10 - ux * 5))
                            path.closeSubpath()
                        }
                        .fill(Color.accentColor)
                    }
                }
                .foregroundStyle(ink)
                .allowsHitTesting(false)
            }
        }
    }
}

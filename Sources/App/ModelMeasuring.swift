// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import SwiftUI
import simd

// Measuring in the model. There is no mode to it: whatever is picked is
// measured, and what it comes to is in the inspector and drawn on the
// canvas. One or two things are measured: a face, an edge or a solid alone,
// or two of them against each other. The ruler, on the right rail, is for
// what a selection cannot do: it picks corners as well, and every click
// adds to what it has rather than replacing it, keeping the last two.

/// One thing measured: a face or an edge, a corner, or a whole solid, of a
/// part on the canvas.
enum MeasureTarget: Hashable {
    case element(DimensionalSubElement)
    /// A corner by its number in the part's drawn topology, from 1.
    case corner(part: Int, vertex: Int)
    case solid(part: Int)

    var part: Int {
        switch self {
        case let .element(element): element.objectID
        case let .corner(part, _), let .solid(part): part
        }
    }
}

extension DocumentSession {
    /// What is measured, as one or two groups, each of one part.
    var measureGroups: [[MeasureTarget]] {
        var targets: [MeasureTarget]
        if let ruler {
            targets = ruler
        } else {
            targets = subSelection.sorted { $0.description < $1.description }.map { .element($0) }
            let sketches = Set(model.parts.lazy.filter(\.isSketch).map(\.id))
            let drawn = Set(model.parts.lazy.map(\.id))
            let solids = selectedParts.filter { part in
                evaluation.partSources[part] != nil && drawn.contains(part) && !sketches.contains(part)
            }
            targets += solids.sorted().map { .solid(part: $0) }
        }
        if targets.count <= 2 { return targets.map { [$0] } }
        // Several faces or edges of one solid: what they come to together.
        if Set(targets.map(\.part)).count == 1, !targets.contains(where: { if case .solid = $0 { true } else { false } }) {
            return [targets]
        }
        return []
    }

    /// What decides the measurement: what is measured, and the model it is
    /// measured on.
    struct MeasureKey: Hashable {
        var groups: [[MeasureTarget]]
        var model: UUID
    }

    var measureKey: MeasureKey { MeasureKey(groups: measureGroups, model: model.id) }

    /// Measures what is picked, away from the main thread, and shows it if
    /// nothing has been picked since.
    func remeasure() async {
        let key = measureKey
        guard !key.groups.isEmpty else {
            measurement = nil
            measureProblem = nil
            return
        }
        var features = [UUID](), picks = [MeasurePick]()
        for group in key.groups {
            guard let part = group.first?.part, let source = evaluation.partSources[part] else {
                measurement = nil
                measureProblem = nil
                return
            }
            if !features.contains(source.feature) { features.append(source.feature) }
            let index = features.firstIndex(of: source.feature) ?? 0
            var pick = MeasurePick(solid: index, placement: source.placement)
            let topology = source.topology
            for target in group {
                switch target {
                case let .element(element):
                    switch element.element {
                    case let .face(number):
                        guard let id = topology?.faces[safe: number - 1]?.id else { return give(up: key) }
                        pick.faces.append(id)
                    case let .edge(number):
                        guard let id = topology?.edges[safe: number - 1]?.id else { return give(up: key) }
                        pick.edges.append(id)
                    }
                case let .corner(_, vertex):
                    guard let id = topology?.vertices[safe: vertex - 1]?.id else { return give(up: key) }
                    pick.vertices.append(id)
                case .solid:
                    pick.whole = true
                }
            }
            picks.append(pick)
        }
        var solids = [KernelSolid]()
        for feature in features {
            guard let solid = await evaluator.builtSolid(of: feature) else { return give(up: key) }
            solids.append(solid)
        }
        let result = await Task.detached(priority: .userInitiated) { [picks, solids] in
            Result { try Kernel.measure(picks, of: solids) }
        }.value
        guard key == measureKey else { return }
        switch result {
        case let .success(made):
            measurement = made
            measureProblem = nil
        case let .failure(error):
            measurement = nil
            measureProblem = error.localizedDescription
        }
    }

    private func give(up key: MeasureKey) {
        guard key == measureKey else { return }
        measurement = nil
        measureProblem = "What is picked could not be measured."
    }

    // MARK: The ruler

    /// Takes the ruler up, starting from what is picked, or puts it down.
    func toggleRuler() {
        if ruler != nil {
            ruler = nil
        } else {
            erases = false
            ruler = Array(measureGroups.flatMap { $0 }.suffix(2))
        }
    }

    /// Escape with the ruler in hand: what it has picked, and then the ruler.
    func rulerEscape() {
        guard let picked = ruler else { return }
        if picked.isEmpty {
            ruler = nil
        } else {
            ruler = []
            subSelection = []
            selection = []
        }
    }

    /// A click with the ruler in hand: a corner near the pointer, or else
    /// the face or edge under it, is added to what the ruler has, and the
    /// first of three is let go. A second click on what was just picked
    /// takes its whole solid. False, leaving the click to others, with no
    /// ruler in hand.
    func rulerClick(at point: CGPoint, in size: CGSize, element: DimensionalSubElement?) -> Bool {
        guard var picked = ruler else { return false }
        var target: MeasureTarget?
        if let corner = corner(near: point, in: size) {
            target = corner
        } else if let element {
            target = .element(element)
            if picked.last == target { picked.removeLast(); target = .solid(part: element.objectID) }
        } else if let part = model.firstPart(hitBy: viewpoint.ray(through: point, in: size, model: model))?.id {
            target = .solid(part: part)
        }
        rulerTake(target, among: picked)
        return true
    }

    /// What the ruler takes, added to what it has, and the first of three
    /// let go: what a click was on, or what was chosen from the menu of
    /// what is under a right-click. Nothing lets go of all it has.
    func rulerTake(_ target: MeasureTarget?, among picks: [MeasureTarget]? = nil) {
        guard var picked = picks ?? ruler else { return }
        if let target {
            picked.removeAll { $0 == target }
            picked.append(target)
            picked = Array(picked.suffix(2))
        } else {
            picked = []
        }
        ruler = picked
        // What the ruler has is shown picked, as a selection is.
        subSelection = Set(picked.compactMap { if case let .element(e) = $0 { e } else { nil } })
        selection = Set(picked.compactMap { if case let .solid(part) = $0 { feature(ofPart: part) } else { nil } })
    }

    /// The corner of a solid within a few points of `point` on screen, and
    /// not hidden behind a face.
    func corner(near point: CGPoint, in size: CGSize, within tolerance: Float = 7) -> MeasureTarget? {
        let projection = viewpoint.screenProjection(in: size, model: model)
        let pointer = SIMD2(Float(point.x), Float(point.y))
        let slack = model.bounds.radius * 2e-3
        var best: (target: MeasureTarget, screen: Float)?
        for part in model.parts where !part.isSketch && !part.isSectionCap {
            guard let source = evaluation.partSources[part.id], let vertices = source.topology?.vertices else { continue }
            for (index, vertex) in vertices.enumerated() {
                let placed = source.placement?.place(vertex.at) ?? vertex.at
                let at = SIMD3<Float>(placed)
                guard let screen = projection.project(at) else { continue }
                let distance = simd_distance(screen, pointer)
                guard distance <= tolerance, distance < best?.screen ?? .infinity else { continue }
                let sight = projection.ray(toward: at)
                let reach = simd_dot(at - sight.origin, sight.direction)
                if let blocker = model.firstFace(hitBy: sight), blocker.distance < reach - slack { continue }
                best = (.corner(part: part.id, vertex: index + 1), distance)
            }
        }
        return best?.target
    }

    /// Where each corner the ruler has picked stands, to mark it.
    var rulerCorners: [SIMD3<Double>] {
        (ruler ?? []).compactMap { target in
            guard case let .corner(part, vertex) = target, let source = evaluation.partSources[part],
                  let at = source.topology?.vertices[safe: vertex - 1]?.at else { return nil }
            return source.placement?.place(at) ?? at
        }
    }

    // MARK: Mass properties

    /// The parts the inspector weighs: the solids selected, or those of the
    /// faces and edges picked, or with nothing picked every solid drawn.
    var weighedParts: (parts: [Int], title: String) {
        // Looked up by id once, not a search through the parts for each:
        // this is asked at every turn of the view while it is shown.
        let byID = Dictionary(model.parts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        func solid(_ id: Int) -> Bool {
            guard evaluation.partSources[id] != nil, let part = byID[id] else { return false }
            return !part.isSketch && !part.isSectionCap && !part.isThermalSlice
        }
        let selected = selectedParts.filter(solid)
        if !selected.isEmpty {
            return (selected.sorted(), selected.count == 1 ? "Mass Properties" : "Mass Properties of \(selected.count) Solids")
        }
        let picked = Set(subSelection.map(\.objectID)).filter(solid)
        if !picked.isEmpty {
            return (picked.sorted(), picked.count == 1 ? "Mass Properties of the Solid" : "Mass Properties of \(picked.count) Solids")
        }
        let all = model.parts.map(\.id).filter(solid)
        return (all, "Mass Properties of the Model")
    }

    /// The mass properties of `parts` together, each where it stands and of
    /// its material; and those of them with no material, which are weighed
    /// as though of water.
    func massProperties(of parts: [Int]) -> (properties: MassProperties, unmade: Int)? {
        var unmade = 0
        let wanted = Set(parts)
        let materials = Dictionary(
            model.parts.lazy.filter { wanted.contains($0.id) }.map { ($0.id, $0.object.material) },
            uniquingKeysWith: { first, _ in first }
        )
        let each = parts.compactMap { id -> MassProperties? in
            guard let source = evaluation.partSources[id], let info = source.info else { return nil }
            let material = materials[id] ?? nil
            if material == nil { unmade += 1 }
            return MassProperties(info, density: material?.properties.density ?? 1000, placement: source.placement)
        }
        return MassProperties(combining: each).map { ($0, unmade) }
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

/// What is measured, drawn over the canvas as Stairstep draws it: in the
/// accent color, a line between the two points measured, numbered 1 and 2
/// at its ends, with its run along X, Y and Z beside it in the axes'
/// colors, and its length in a pill that lies along the line. One thing
/// measured alone has its line and pill. The corners the ruler has picked
/// are marked, and the center of mass where it is asked for.
struct MeasureOverlay: View {
    var session: DocumentSession
    var viewpoint: Viewpoint

    static let axisX = Color(red: 0.95, green: 0.20, blue: 0.16)
    static let axisY = Color(red: 0.20, green: 0.78, blue: 0.30)
    static let axisZ = Color(red: 0.22, green: 0.48, blue: 1.00)

    var body: some View {
        let line = session.measurement?.line(unit: session.lengthUnit)
        let corners = session.rulerCorners
        let center = session.showsCenterOfMass
            ? session.massProperties(of: session.weighedParts.parts)?.properties.center : nil
        GeometryReader { proxy in
            let size = proxy.size
            let model = session.model
            let screen: (SIMD3<Double>) -> CGPoint? = { viewpoint.project(SIMD3<Float>($0), in: size, model: model) }
            let ends = line.flatMap { line in screen(line.from).flatMap { a in screen(line.to).map { (a, $0) } } }
            ZStack {
                Canvas { context, _ in
                    if let line, let ends {
                        let (a, b) = ends
                        if line.isBetween {
                            // The run along each axis: a staircase from the
                            // first point to the second, X, then Y, then Z.
                            let x = SIMD3(line.to.x, line.from.y, line.from.z)
                            let xy = SIMD3(line.to.x, line.to.y, line.from.z)
                            for (from, to, color) in [(line.from, x, Self.axisX), (x, xy, Self.axisY), (xy, line.to, Self.axisZ)] {
                                guard simd_distance(from, to) > 1e-9, let p = screen(from), let q = screen(to) else { continue }
                                var leg = Path()
                                leg.move(to: p)
                                leg.addLine(to: q)
                                context.stroke(leg, with: .color(color), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                            }
                        }
                        var path = Path()
                        path.move(to: a)
                        path.addLine(to: b)
                        context.stroke(path, with: .color(.accentColor), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    }
                    for corner in corners {
                        guard let at = screen(corner) else { continue }
                        let dot = Path(ellipseIn: CGRect(x: at.x - 4.5, y: at.y - 4.5, width: 9, height: 9))
                        context.fill(dot, with: .color(.accentColor))
                        context.stroke(dot, with: .color(.white), lineWidth: 1.5)
                    }
                    if let center, let at = screen(center) {
                        Self.centerOfMass(at: at, in: &context)
                    }
                }
                if let line, let ends {
                    if line.isBetween {
                        Self.marker(1).position(ends.0)
                        Self.marker(2).position(ends.1)
                    }
                    Self.pill(line.label, along: CGPoint(x: ends.1.x - ends.0.x, y: ends.1.y - ends.0.y))
                        .position(x: (ends.0.x + ends.1.x) / 2, y: (ends.0.y + ends.1.y) / 2)
                }
            }
        }
        .allowsHitTesting(false)
    }

    /// A numbered end of the line: white on the accent color.
    static func marker(_ number: Int) -> some View {
        Text("\(number)")
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 17, height: 17)
            .background(Circle().fill(Color.accentColor))
            .overlay(Circle().stroke(.white, lineWidth: 1.5))
    }

    /// The length, in a pill turned to lie along the line as it is seen,
    /// and never upside down.
    static func pill(_ text: String, along direction: CGPoint) -> some View {
        var angle = atan2(direction.y, direction.x)
        if angle > .pi / 2 { angle -= .pi } else if angle < -.pi / 2 { angle += .pi }
        if hypot(direction.x, direction.y) < 1 { angle = 0 }
        return Text(text)
            .font(.system(size: 13, weight: .medium).monospacedDigit())
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(Color.accentColor))
            .fixedSize()
            .rotationEffect(.radians(angle))
    }

    /// The center of mass symbol: a circle in quarters, two of them filled.
    static func centerOfMass(at: CGPoint, in context: inout GraphicsContext) {
        let r: CGFloat = 9
        let circle = Path(ellipseIn: CGRect(x: at.x - r, y: at.y - r, width: 2 * r, height: 2 * r))
        context.fill(circle, with: .color(.white))
        for start in [0.0, 180.0] {
            var quarter = Path()
            quarter.move(to: at)
            quarter.addArc(center: at, radius: r, startAngle: .degrees(start), endAngle: .degrees(start + 90), clockwise: false)
            quarter.closeSubpath()
            context.fill(quarter, with: .color(.black))
        }
        context.stroke(circle, with: .color(.black), lineWidth: 1.5)
    }
}

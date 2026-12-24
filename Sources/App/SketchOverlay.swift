// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import SwiftUI
import simd

/// The sketch being edited, drawn over the canvas: its geometry in the
/// solver's colors, its dimensions and constraint marks, the shape being
/// drawn, and where the pointer would snap.
///
/// A SwiftUI canvas over the RealityKit view rather than entities in it. The
/// rubber band follows every pointer move, and rebuilding meshes at that rate
/// is the wrong tool; text, dashes and screen-sized markers are what a 2D
/// canvas is for. Every point is placed through `Viewpoint.project`, the exact
/// inverse of the ray a click is turned into, so what is drawn here is what a
/// click lands on. It draws on top of the model regardless of depth, which is
/// what FreeCAD does in sketch mode too: the sketch is what you are working on.
struct SketchOverlay: View {
    var session: SketchSession
    var pointer: SketchPointer
    var viewpoint: Viewpoint
    var model: DimensionalModel
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        // The colors for the canvas as it is, light or dark.
        let palette = CanvasPalette(scheme)
        // Read here, on the main actor, which is also what has the overlay
        // redrawn when the pointer moves; the canvas's renderer gets a copy.
        let pointer = PointerState(
            snap: pointer.snap, caught: pointer.caught, hovered: pointer.hovered, arcSweep: pointer.arcSweep,
            // Only the Dimension tool's ghost follows the bare pointer; read
            // for any other tool, it would redraw this on every move.
            location: session.tool == .dimension && !session.dimensionPicks.isEmpty ? pointer.location : nil
        )
        Canvas { context, size in
            let painter = Painter(
                context: context, size: size, session: session, pointer: pointer,
                viewpoint: viewpoint, model: model, palette: palette
            )
            painter.paint()
        }
        .allowsHitTesting(false)
    }
}

/// The field a dimension's number turns into when it is double-clicked: it
/// sits where the number was, takes the keyboard, and hands back what was
/// typed on Return. Escape, or a click elsewhere, leaves the number alone.
struct SketchDimensionEditor: View {
    var session: SketchSession
    var constraint: SketchConstraint
    var viewpoint: Viewpoint
    var model: DimensionalModel
    /// Told where the field is, in a canvas of what size, as it opens and
    /// as a keyboard on the screen takes some of the canvas.
    var onPlace: (CGPoint, CGSize) -> Void = { _, _ in }
    /// Called with what was typed, worked out in the unit shown; nil to
    /// give up.
    var onFinish: (Calculator.Entry?) -> Void

    var body: some View {
        GeometryReader { proxy in
            if let at = position(in: proxy.size) {
                CanvasValueField(
                    initial: (constraint.formula.map { "=" + $0 } ?? number(constraint.displayValue))
                        // One that only follows the calculation is not there to type over.
                        + (constraint.displayTolerance?.written.map { " " + $0.text(number) } ?? ""),
                    unit: constraint.unit, marks: " ⌀R°", onFinish: onFinish
                )
                .position(at)
                .onChange(of: proxy.size, initial: true) { _, size in
                    if let at = position(in: size) { onPlace(at, size) }
                }
            }
        }
    }

    /// A number of the dimension as it is typed over: a length in the
    /// document's unit, to the places a field keeps.
    private func number(_ value: Double) -> String {
        guard !constraint.isAngle else { return SketchDimensionLayout.format(value) }
        return NumberField.format(session.lengthUnit.length(value), places: max(4, session.lengthUnit.usualPlaces + 1))
    }

    private func position(in size: CGSize) -> CGPoint? {
        func screen(_ point: SIMD2<Double>) -> CGPoint? {
            viewpoint.project(session.plane.place(point), in: size, model: model)
        }
        guard let origin = screen(.zero), let x = screen(SIMD2(1, 0)), let y = screen(SIMD2(0, 1)) else { return nil }
        let scale = max(hypot(x.x - origin.x, x.y - origin.y), hypot(y.x - origin.x, y.y - origin.y))
        guard scale > 1e-9, let layout = SketchDimensionLayout(
            constraint, in: session.geometry, unitsPerPoint: 1 / Double(scale), unit: session.lengthUnit
        ) else { return nil }
        return screen(layout.label)
    }
}

/// The field a spline's equation is typed in, on the canvas under the
/// middle of the curve: it opens with the equation the curve follows, if
/// it follows one, and hands back what was typed on Return. Why the sketch
/// cannot take it is said under it, and the field stays open; Escape, or a
/// click elsewhere, leaves the curve as it was.
struct SketchEquationEditor: View {
    var session: SketchSession
    var curve: Int
    var viewpoint: Viewpoint
    var model: DimensionalModel
    /// Called with what was typed, or nil to give up; answers why it was
    /// refused, or nil once it is taken.
    var onFinish: (String?) -> String?

    @State private var text = ""
    @State private var problem: String?
    @State private var isDone = false
    @FocusState private var isFocused: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        GeometryReader { proxy in
            if let at = position(in: proxy.size) {
                field.position(x: at.x, y: at.y + 26 + (problem == nil ? 0 : 18))
            }
        }
    }

    private var field: some View {
        let palette = CanvasPalette(scheme)
        return VStack(spacing: 4) {
            TextField("", text: $text, prompt: Text("y = a*x^2 + c"))
                .textFieldStyle(.plain)
                .font(.system(size: 12, weight: .medium, design: .monospaced))
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .frame(width: 220)
                .background(palette.sketchField, in: RoundedRectangle(cornerRadius: 5))
                .overlay(RoundedRectangle(cornerRadius: 5).stroke(problem == nil ? Color.accentColor : .red, lineWidth: 1.5))
                .help("An equation in the sketch's x and y, such as y = a*x^2 + c or 2x^2 + y^2 = a, or two in t, such as x = r*cos(t), y = r*sin(t). Each other name is a parameter the solver fits to the curve's points.")
                .foregroundStyle(palette.ink)
                .focused($isFocused)
                .onSubmit {
                    if let refused = onFinish(text) {
                        problem = refused
                        isFocused = true
                    } else {
                        isDone = true
                    }
                }
                .onChange(of: text) { problem = nil }
                #if os(macOS)
                .onExitCommand { finish() }
                #endif
                .onChange(of: isFocused) { _, focused in
                    if !focused { Task { @MainActor in if !isFocused { finish() } } }
                }
                .onAppear {
                    text = session.equation(on: curve)?.equation?.text ?? ""
                    isFocused = true
                }
            if let problem {
                Text(problem)
                    .font(.system(size: 11))
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 260)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(palette.sketchField, in: RoundedRectangle(cornerRadius: 5))
            }
        }
    }

    private func finish() {
        guard !isDone else { return }
        isDone = true
        _ = onFinish(nil)
    }

    private func position(in size: CGSize) -> CGPoint? {
        guard let piece = session.geometry.piece(at: curve) else { return nil }
        return viewpoint.project(session.plane.place(piece.labelAnchor), in: size, model: model)
    }
}

/// A number on the canvas opened for typing — a sketch dimension's, or the
/// distance an extrusion is pulled: it takes the keyboard, works out what
/// was typed (a number, a calculation, or one of the document's named
/// values, through `valueContext`) in `unit`, and hands it back on Return.
/// Escape, or a click elsewhere, gives up. Placed by whoever shows it.
struct CanvasValueField: View {
    /// What the field says when it opens.
    var initial: String
    var unit: String
    /// The marks the number is drawn with, which are not part of it.
    var marks = " "
    /// Called with what was typed, worked out in `unit`; nil to give up.
    var onFinish: (Calculator.Entry?) -> Void

    @State private var text = ""
    /// Why what was typed is not a number, while it is not.
    @State private var problem: String?
    /// Set once the field has answered, so that losing the keyboard after
    /// Return is not taken for giving up as well.
    @State private var isDone = false
    @FocusState private var isFocused: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.valueContext) private var context
    @Environment(\.lengthUnit) private var lengthUnit

    var body: some View {
        TextField("", text: $text)
            .numberEntry()
            .textFieldStyle(.plain)
            .font(.system(size: 12, weight: .medium, design: .monospaced))
            .multilineTextAlignment(.center)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            // Wider for a tolerance after the number, or a long calculation.
            .frame(width: max(84, CGFloat(text.count) * 7.5 + 20))
            .background(CanvasPalette(scheme).sketchField, in: RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(problem == nil ? Color.accentColor : .red, lineWidth: 1.5))
            .help(problem ?? "A number, a calculation, or a named value, and after it ± what it may be out by: 10 ± 0.1.")
            .foregroundStyle(CanvasPalette(scheme).ink)
            .focused($isFocused)
            .modifier(ValueSuggestions(text: text, isActive: isFocused))
            .onSubmit {
                let typed = text.trimmingCharacters(in: CharacterSet(charactersIn: marks))
                do {
                    // A length of the model, "mm", is typed in the document's unit.
                    let entry = unit == "mm"
                        ? try context?.contents.entry(typed, length: lengthUnit, for: context?.feature)
                            ?? Calculator.entry(typed, length: lengthUnit)
                        : try context?.entry(typed, unit: unit) ?? Calculator.entry(typed, unit: unit)
                    finish(entry)
                } catch {
                    problem = error.localizedDescription
                    isFocused = true
                }
            }
            #if os(macOS)
            .onExitCommand { finish(nil) }
            #endif
            .onChange(of: isFocused) { _, focused in
                // Return ends the editing too, and its submit may come after:
                // leaving gives up only once that has had its turn.
                if !focused { Task { @MainActor in if !isFocused { finish(nil) } } }
            }
            .onAppear {
                text = initial
                isFocused = true
            }
    }

    private func finish(_ entry: Calculator.Entry?) {
        guard !isDone else { return }
        isDone = true
        onFinish(entry)
    }
}

/// What the overlay needs of `SketchPointer`, as a value.
private struct PointerState {
    var snap: SketchSnap?
    var caught: SketchSnap?
    var hovered: SketchElement?
    var arcSweep: Double
    var location: SIMD2<Double>?
}

private struct Painter {
    var context: GraphicsContext
    var size: CGSize
    var session: SketchSession
    var pointer: PointerState
    var viewpoint: Viewpoint
    var model: DimensionalModel
    /// The solver's colors and the rest (see `CanvasPalette`).
    var palette: CanvasPalette

    func screen(_ point: SIMD2<Double>) -> CGPoint? {
        viewpoint.project(session.plane.place(point), in: size, model: model)
    }

    func path(_ points: [SIMD2<Double>]) -> Path {
        var path = Path()
        for (index, point) in points.enumerated() {
            guard let at = screen(point) else { continue }
            if index == 0 { path.move(to: at) } else { path.addLine(to: at) }
        }
        return path
    }

    /// Geometry the constraints picked, or the solver's complaint, name.
    var flaggedGeometry: (conflicting: Set<Int>, highlighted: Set<Int>) {
        let flagged = session.solver?.flagged ?? []
        let conflicting = Set(session.constraints.filter { flagged.contains($0.id) }
            .flatMap(\.elements).map(\.geometry))
        let highlighted = Set(session.pickedConstraints.flatMap(\.elements).map(\.geometry))
        return (conflicting, highlighted)
    }

    func paint() {
        paintAxes()
        let flagged = flaggedGeometry
        let fullyConstrained = session.solver?.status == .fullyConstrained
        let selectedCurves = Set((session.selected + session.dimensionPicks).filter { $0.point == .curve }.map(\.geometry))
        let hoveredCurve = pointer.hovered.flatMap { $0.point == .curve ? $0.geometry : nil }
        // A copy lying on a piece of the profile is that piece over again:
        // drawn, it would dash a line that is solid.
        let doubled = Feature.Sketch.doubledCopies(in: session.geometry)

        for piece in session.geometry where piece.kind != .point && !doubled.contains(piece.id) {
            var color = piece.projection != nil ? palette.sketchProjected
                : piece.isConstruction ? palette.sketchConstruction
                : fullyConstrained ? palette.sketchConstrained : palette.sketchFree
            var width: CGFloat = 1.5
            if flagged.conflicting.contains(piece.id) { color = palette.sketchConflicting }
            if hoveredCurve == piece.id { color = palette.sketchHovered; width = 2.5 }
            if selectedCurves.contains(piece.id) { color = palette.sketchSelected; width = 2.5 }
            if flagged.highlighted.contains(piece.id) { color = palette.sketchHighlighted; width = 3 }
            // A projection is drawn whole, as FreeCAD draws its external
            // geometry: it is the model's edge, not a line to build against.
            let style = piece.isConstruction && piece.projection == nil
                ? StrokeStyle(lineWidth: width, dash: [6, 4])
                : StrokeStyle(lineWidth: width, lineCap: .round)
            context.stroke(path(piece.polyline()), with: .color(color), style: style)
        }

        paintPattern(passing: doubled)
        paintPoints(fullyConstrained: fullyConstrained, highlighted: flagged.highlighted, passing: doubled)
        paintConstraints()
        paintDimensionGhost()
        paintPreview()
        paintSnap()
    }

    /// The dimension the Dimension tool would put on with its number under
    /// the pointer, faint, its kind named beside the number: across the
    /// line the number reads along, so under a level number and to the
    /// right of an upright one, clear of the number's oval however it is
    /// turned and off the dimension line, which runs on through the number.
    func paintDimensionGhost() {
        guard let location = pointer.location, let ghost = session.dimensionGhost(at: location) else { return }
        let color = palette.sketchSelected
        paintDimension(ghost.constraint, color: color)
        guard let layout = SketchDimensionLayout(ghost.constraint, in: session.geometry, unitsPerPoint: unitsPerPoint, unit: session.lengthUnit),
              let at = screen(layout.label) else { return }
        let shape = numberShape(layout.text, at: at, reading: layout.reading, from: layout.label, color: color)
        // Square to the way the number reads, toward the bottom of the
        // screen, or its right where the number is upright.
        let across = CGPoint(x: -sin(shape.angle), y: cos(shape.angle))
        let title = context.resolve(Text(ghost.title).font(.system(size: 11, weight: .medium)).foregroundStyle(color.opacity(0.85)))
        let size = title.measure(in: CGSize(width: 400, height: 100))
        let off = shape.oval.height / 2 + 3 + abs(across.x) * size.width / 2 + abs(across.y) * size.height / 2
        context.draw(title, at: CGPoint(x: at.x + across.x * off, y: at.y + across.y * off))
    }

    /// The sketch's own axes, faint: FreeCAD draws them in red and green, and
    /// they are things a constraint can be made against.
    func paintAxes() {
        let reach = Double(viewpoint.radius(in: model)) * 40
        context.stroke(path([SIMD2(-reach, 0), SIMD2(reach, 0)]), with: .color(palette.sketchAxes[0]), lineWidth: 1)
        context.stroke(path([SIMD2(0, -reach), SIMD2(0, reach)]), with: .color(palette.sketchAxes[1]), lineWidth: 1)
    }

    func paintPoints(fullyConstrained: Bool, highlighted: Set<Int>, passing doubled: Set<Int> = []) {
        let selected = Set((session.selected + session.dimensionPicks).filter(\.isPoint))
        let highlightedPoints = Set(session.pickedConstraints.flatMap(\.elements).filter(\.isPoint))
        for piece in session.geometry where !doubled.contains(piece.id) {
            if piece.kind == .bspline { paintControls(of: piece, selected: selected, highlighted: highlightedPoints) }
            // What a spline goes through: rings, to tell them from the
            // points a constraint can hold. They are dragged by hand.
            if piece.kind == .spline {
                for index in piece.loosePoints {
                    guard let at = screen(piece.handles[index]) else { continue }
                    let ring = CGRect(x: at.x - 3.5, y: at.y - 3.5, width: 7, height: 7)
                    context.stroke(Path(ellipseIn: ring), with: .color(palette.sketchFree), lineWidth: 1.5)
                }
            }
            for position in piece.pointPositions {
                guard let location = piece.location(of: position), let at = screen(location) else { continue }
                let element = SketchElement(geometry: piece.id, point: position)
                var color = piece.projection != nil ? palette.sketchProjected
                    : piece.isConstruction && piece.kind != .point ? palette.sketchConstruction
                    : fullyConstrained ? palette.sketchConstrained : palette.sketchFree
                var radius: CGFloat = piece.kind == .point ? 3.5 : 2.5
                if pointer.hovered == element { color = palette.sketchHovered; radius = 4 }
                if selected.contains(element) { color = palette.sketchSelected; radius = 4.5 }
                if highlightedPoints.contains(element) { color = palette.sketchHighlighted; radius = 5 }
                dot(at, radius: radius, color: color)
            }
        }
        if let origin = screen(.zero) {
            let color = selected.contains(.origin) ? palette.sketchSelected
                : pointer.hovered == .origin ? palette.sketchHovered
                : highlightedPoints.contains(.origin) ? palette.sketchHighlighted : palette.sketchFree.opacity(0.7)
            dot(origin, radius: selected.contains(.origin) ? 4.5 : 3, color: color)
        }
        // A selected or highlighted axis is drawn over its faint line.
        for axis in [SketchElement.horizontalAxis, .verticalAxis] {
            let lit = session.selected.contains(axis) ? palette.sketchSelected
                : session.pickedConstraints.contains { $0.elements.contains(axis) } ? palette.sketchHighlighted
                : pointer.hovered == axis ? palette.sketchHovered : nil
            guard let lit else { continue }
            let reach = Double(viewpoint.radius(in: model)) * 40
            let ends: [SIMD2<Double>] = axis == .horizontalAxis
                ? [SIMD2(-reach, 0), SIMD2(reach, 0)] : [SIMD2(0, -reach), SIMD2(0, reach)]
            context.stroke(path(ends), with: .color(lit), lineWidth: 2)
        }
    }

    /// A B-spline's controls, as FreeCAD's sketcher draws them: its control
    /// polygon, each leg a construction line that can be picked and
    /// constrained; each pole a point in a ring as large as its weight
    /// (where no circle of an import's stands for it); and, while the curve
    /// or one of its controls is picked or pointed at, its degree by the
    /// middle of the polygon and how many times each knot counts beside
    /// where the curve passes it.
    func paintControls(of piece: SketchGeometry, selected: Set<SketchElement>, highlighted: Set<SketchElement>) {
        guard let curve = piece.bspline else { return }
        let picked = Set(session.selected + session.dimensionPicks)
        let lit = Set(session.pickedConstraints.flatMap(\.elements))
        for leg in piece.legElements {
            guard let ends = piece.leg(leg.index) else { continue }
            var color = palette.sketchConstruction.opacity(0.7)
            var width: CGFloat = 1
            if pointer.hovered == leg { color = palette.sketchHovered; width = 2 }
            if picked.contains(leg) { color = palette.sketchSelected; width = 2 }
            if lit.contains(leg) { color = palette.sketchHighlighted; width = 2.5 }
            context.stroke(path([ends.start, ends.end]), with: .color(color), style: StrokeStyle(lineWidth: width, dash: [4, 3]))
        }
        let tied = session.constraints.tiedPoles(of: piece.id)
        let weights = curve.weights
        for (index, pole) in curve.poles.enumerated() where !tied.contains(index) {
            guard let at = screen(pole) else { continue }
            // A ring of 7 points for a weight of 1, larger for more.
            let ring = CGFloat(7 * min(max(weights[index], 0.25), 6))
            context.stroke(
                Path(ellipseIn: CGRect(x: at.x - ring, y: at.y - ring, width: ring * 2, height: ring * 2)),
                with: .color(palette.sketchConstruction.opacity(0.55)), lineWidth: 1
            )
        }
        for element in piece.poleElements {
            guard let location = piece.location(of: element), let at = screen(location) else { continue }
            var color = piece.isConstruction ? palette.sketchConstruction : palette.sketchFree
            var radius: CGFloat = 2.5
            if pointer.hovered == element { color = palette.sketchHovered; radius = 4 }
            if selected.contains(element) { color = palette.sketchSelected; radius = 4.5 }
            if highlighted.contains(element) { color = palette.sketchHighlighted; radius = 5 }
            dot(at, radius: radius, color: color)
        }
        let active = (Array(picked) + [pointer.hovered].compactMap { $0 } + Array(lit)).contains {
            $0.geometry == piece.id && !$0.isFixedReference
        }
        guard active, curve.problem == nil else { return }
        let ink = palette.sketchConstruction
        // The degree by the middle of the polygon, off its middle leg.
        let middle = curve.poles.count / 2
        let near = (curve.poles[max(0, middle - 1)] + curve.poles[middle]) / 2
        if let at = screen(near) {
            label("\(curve.degree)", at: CGPoint(x: at.x + 10, y: at.y - 10), color: ink, boxed: false)
        }
        // Each distinct knot's count where the curve passes it.
        let flatKnots = curve.knots
        let range = curve.domain
        for (knot, count) in zip(flatKnots, curve.multiplicities) {
            guard knot >= range.lowerBound - 1e-12, knot <= range.upperBound + 1e-12 else { continue }
            if curve.isPeriodic, knot == flatKnots.last { continue }
            guard let at = screen(curve.point(at: min(max(knot, range.lowerBound), range.upperBound))) else { continue }
            label("(\(count))", at: CGPoint(x: at.x + 12, y: at.y + 10), color: ink, boxed: false)
        }
    }

    func dot(_ at: CGPoint, radius: CGFloat, color: Color) {
        context.fill(
            Path(ellipseIn: CGRect(x: at.x - radius, y: at.y - radius, width: radius * 2, height: radius * 2)),
            with: .color(color)
        )
    }

    // MARK: Constraints

    /// Dimensions as their values, beside what they measure; the geometric
    /// constraints as small marks by what they hold (see
    /// `SketchSession.constraintMarks`). The one picked is lit, and its
    /// mark set on a plate as a number is.
    func paintConstraints() {
        let flagged = session.solver?.flagged ?? []
        for constraint in session.constraints where constraint.isDimensional {
            let isFlagged = flagged.contains(constraint.id)
            let isHighlighted = session.pickedConstraints.contains { $0.id == constraint.id }
            let color = isFlagged ? palette.sketchConflicting
                : isHighlighted ? palette.sketchHighlighted
                : constraint.isDriving ? palette.sketchDriving : palette.sketchReference
            paintDimension(constraint, color: color)
        }
        for mark in session.constraintMarks(unitsPerPoint: unitsPerPoint) {
            guard let at = screen(mark.at) else { continue }
            let isHighlighted = session.pickedConstraints.contains { $0.id == mark.constraint }
            // An equation the curve cannot be laid out by is as wrong as
            // a constraint that conflicts.
            let isTroubled = flagged.contains(mark.constraint) || session.solver?.equations[mark.constraint]?.problem != nil
            let color = isTroubled ? palette.sketchConflicting
                : isHighlighted ? palette.sketchHighlighted : palette.sketchGlyph
            label(mark.glyph, at: at, color: color, boxed: isHighlighted)
        }
    }

    /// How much of the sketch a point on screen covers.
    var unitsPerPoint: Double {
        guard let origin = screen(.zero), let x = screen(SIMD2(1, 0)), let y = screen(SIMD2(0, 1)) else { return 1 }
        let scale = max(hypot(x.x - origin.x, x.y - origin.y), hypot(y.x - origin.x, y.y - origin.y))
        return scale > 1e-9 ? 1 / Double(scale) : 1
    }

    /// A dimension: its extension lines, its line with an arrowhead at each
    /// end, and its number — which is not drawn while it is being typed
    /// over.
    func paintDimension(_ constraint: SketchConstraint, color: Color) {
        guard let layout = SketchDimensionLayout(constraint, in: session.geometry, unitsPerPoint: unitsPerPoint, unit: session.lengthUnit)
        else { return }
        let faint = color.opacity(0.7)
        for (from, to) in layout.lines {
            context.stroke(path([from, to]), with: .color(faint), lineWidth: 0.75)
        }
        for arrow in layout.arrows {
            guard let tip = screen(arrow.tip), let ahead = screen(arrow.tip + arrow.direction * unitsPerPoint * 10)
            else { continue }
            let length = max(hypot(ahead.x - tip.x, ahead.y - tip.y), 1e-6)
            let way = CGPoint(x: (ahead.x - tip.x) / length, y: (ahead.y - tip.y) / length)
            var head = Path()
            head.move(to: tip)
            head.addLine(to: CGPoint(x: tip.x - way.x * 7 - way.y * 2.5, y: tip.y - way.y * 7 + way.x * 2.5))
            head.addLine(to: CGPoint(x: tip.x - way.x * 7 + way.y * 2.5, y: tip.y - way.y * 7 - way.x * 2.5))
            head.closeSubpath()
            context.fill(head, with: .color(faint))
        }
        guard session.editingDimension != constraint.id, let at = screen(layout.label) else { return }
        // A dimension that follows a calculation says so: its number is
        // not one to set here without letting the calculation go.
        let text = constraint.isDriving && constraint.formula != nil ? "ƒ " + layout.text : layout.text
        number(constraint.isDriving ? text : "(\(text))", at: at, reading: layout.reading, from: layout.label, color: color)
    }

    /// A dimension's number: along the dimension line, turned to read from
    /// the left or from below as on a drawing, in an oval outlined in the
    /// dimension's color that the line runs into.
    func number(_ text: String, at point: CGPoint, reading: SIMD2<Double>, from label: SIMD2<Double>, color: Color) {
        let (angle, resolved, oval) = numberShape(text, at: point, reading: reading, from: label, color: color)
        var turned = context
        turned.translateBy(x: point.x, y: point.y)
        turned.rotate(by: .radians(angle))
        let shape = Path(roundedRect: oval, cornerRadius: oval.height / 2)
        turned.fill(shape, with: .color(palette.sketchLabel))
        turned.stroke(shape, with: .color(color), lineWidth: 1)
        turned.draw(resolved, at: .zero)
    }

    /// How a dimension's number lies on the screen: the angle it is turned
    /// to, to read along its line from the left or from below, its text,
    /// and the oval it is drawn in, about its middle before it is turned.
    func numberShape(
        _ text: String, at point: CGPoint, reading: SIMD2<Double>, from label: SIMD2<Double>, color: Color
    ) -> (angle: Double, text: GraphicsContext.ResolvedText, oval: CGRect) {
        var angle = 0.0
        if let ahead = screen(label + reading * unitsPerPoint * 10) {
            var (dx, dy) = (Double(ahead.x - point.x), Double(ahead.y - point.y))
            // Down the screen is up the page turned over: read it upward.
            if dx < -1e-3 || (abs(dx) <= 1e-3 && dy > 0) { (dx, dy) = (-dx, -dy) }
            if hypot(dx, dy) > 1e-6 { angle = atan2(dy, dx) }
        }
        let resolved = context.resolve(Text(text)
            .font(.system(size: 11, weight: .medium, design: .monospaced)).foregroundStyle(color))
        let measured = resolved.measure(in: CGSize(width: 400, height: 100))
        let oval = CGRect(
            x: -measured.width / 2 - 6, y: -measured.height / 2 - 2,
            width: measured.width + 12, height: measured.height + 4
        )
        return (angle, resolved, oval)
    }

    /// A length of the sketch, as its dimensions say it.
    func format(_ value: Double) -> String { SketchDimensionLayout.format(value, in: session.lengthUnit) }

    /// A rounded rectangle's outline, in order round it: each corner's arc
    /// before the side it leads to.
    static func outline(_ plan: SketchDrawPlan) -> [SIMD2<Double>] {
        guard plan.geometry.count >= 8 else { return [] }
        let around = (0..<4).flatMap { [plan.geometry[4 + $0].polyline(), [plan.geometry[$0].start, plan.geometry[$0].end]] }
        return around.flatMap { $0 } + [plan.geometry[4].start]
    }

    // MARK: A mirror or a pattern being set up

    /// What the operation being set up makes, lit, and what it is measured
    /// from: the line a mirror is across, the center a circular pattern
    /// turns about, the two ways a linear one runs.
    func paintPattern(passing doubled: Set<Int> = []) {
        guard let edit = session.patternEdit else { return }
        let pattern = edit.pattern
        let lit = palette.sketchHighlighted
        for piece in session.geometry where piece.copy?.pattern == pattern.id && piece.kind != .point && !doubled.contains(piece.id) {
            context.stroke(path(piece.polyline()), with: .color(lit.opacity(0.55)), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
        }
        let reach = Double(viewpoint.radius(in: model)) * 40
        let picking = edit.picking == .axis || edit.picking == .center
        switch pattern.kind {
        case let .mirror(axis):
            var ends: [SIMD2<Double>]
            switch axis {
            case .horizontal: ends = [SIMD2(-reach, 0), SIMD2(reach, 0)]
            case .vertical: ends = [SIMD2(0, -reach), SIMD2(0, reach)]
            case let .line(tag):
                guard let line = session.geometry.first(where: { $0.tag == tag }) else { return }
                // The whole line it lies on, the mirror being across that.
                let along = simd_normalize(line.end - line.start)
                ends = [line.start - along * reach, line.end + along * reach]
            }
            context.stroke(path(ends), with: .color(lit.opacity(picking ? 0.4 : 0.9)), style: StrokeStyle(lineWidth: 2, dash: [10, 4, 2, 4]))
        case let .circular(circular):
            var center = SIMD2<Double>.zero
            if case let .point(tag, point) = circular.center,
               let at = session.geometry.first(where: { $0.tag == tag })?.location(of: point) {
                center = at
            }
            guard let at = screen(center) else { return }
            context.stroke(Path(ellipseIn: CGRect(x: at.x - 7, y: at.y - 7, width: 14, height: 14)), with: .color(lit), lineWidth: 2)
            var cross = Path()
            cross.move(to: CGPoint(x: at.x - 11, y: at.y))
            cross.addLine(to: CGPoint(x: at.x + 11, y: at.y))
            cross.move(to: CGPoint(x: at.x, y: at.y - 11))
            cross.addLine(to: CGPoint(x: at.x, y: at.y + 11))
            context.stroke(cross, with: .color(lit), lineWidth: 1.5)
            label("× \(circular.count)", at: CGPoint(x: at.x + 22, y: at.y - 14), color: lit, boxed: true)
        case let .linear(linear):
            // From the middle of the first piece it repeats.
            let positions = Dictionary(session.geometry.map { ($0.tag, $0.id) }, uniquingKeysWith: { a, _ in a })
            let first: SketchGeometry? = switch pattern.sources {
            case .all: session.geometry.first { $0.copy == nil && !$0.isConstruction }
            case let .pieces(tags): tags.lazy.compactMap { positions[$0] }.first.map { session.geometry[$0] }
            }
            guard let first else { return }
            let start = first.kind == .circle || first.kind == .arc ? first.center : first.labelAnchor
            for (count, spacing, angle) in [(linear.count, linear.spacing, linear.angle), (linear.rows, linear.rowSpacing, linear.rowAngle)]
            where count > 1 {
                let end = start + SIMD2(cos(angle), sin(angle)) * spacing * Double(count - 1)
                arrow(from: start, to: end, color: lit)
                if let at = screen((start + end) / 2) {
                    label("\(count) × \(format(abs(spacing)))", at: CGPoint(x: at.x, y: at.y - 12), color: lit, boxed: true)
                }
            }
        }
    }

    /// A line with a head at its far end.
    func arrow(from: SIMD2<Double>, to: SIMD2<Double>, color: Color) {
        guard let a = screen(from), let b = screen(to) else { return }
        let length = hypot(b.x - a.x, b.y - a.y)
        guard length > 1 else { return }
        let way = CGPoint(x: (b.x - a.x) / length, y: (b.y - a.y) / length)
        var line = Path()
        line.move(to: a)
        line.addLine(to: b)
        context.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 1.5, dash: [6, 3]))
        var head = Path()
        head.move(to: b)
        head.addLine(to: CGPoint(x: b.x - way.x * 9 - way.y * 3.5, y: b.y - way.y * 9 + way.x * 3.5))
        head.addLine(to: CGPoint(x: b.x - way.x * 9 + way.y * 3.5, y: b.y - way.y * 9 - way.x * 3.5))
        head.closeSubpath()
        context.fill(head, with: .color(color))
    }

    func label(_ text: String, at point: CGPoint, color: Color, boxed: Bool) {
        let resolved = context.resolve(Text(text)
            // A boxed label is a quantity, set in SF Mono as on a drawing.
            .font(.system(size: 11, weight: .medium, design: boxed ? .monospaced : .default)).foregroundStyle(color))
        if boxed {
            let measured = resolved.measure(in: CGSize(width: 400, height: 100))
            let box = CGRect(
                x: point.x - measured.width / 2 - 4, y: point.y - measured.height / 2 - 1,
                width: measured.width + 8, height: measured.height + 2
            )
            context.fill(Path(roundedRect: box, cornerRadius: 4), with: .color(palette.sketchLabel))
        }
        context.draw(resolved, at: point)
    }

    // MARK: Drawing in progress

    /// The shape the next click would make, from the clicks so far to where
    /// the pointer snaps now.
    func paintPreview() {
        guard session.tool.draws, let snap = pointer.snap else { return }
        let pending = session.pending.map(\.point)
        let to = snap.point
        let style = StrokeStyle(lineWidth: 1.5, dash: [5, 3])
        // Construction is drawn in its own color from the first click.
        let previewColor = session.drawsConstruction ? palette.sketchConstruction : palette.sketchPreview
        var shape: [SIMD2<Double>] = []
        switch session.tool {
        case .line, .polyline:
            shape = pending.isEmpty ? [] : pending + [to]
            if let from = pending.last, SketchSnapper.straightening(from: from, to: to) != nil,
               let at = screen((from + to) / 2) {
                let kind = SketchSnapper.straightening(from: from, to: to) == .horizontal ? "H" : "V"
                label(kind, at: CGPoint(x: at.x, y: at.y - 12), color: palette.sketchPreview, boxed: false)
            }
        case .rectangle:
            if let a = pending.first {
                shape = [a, SIMD2(to.x, a.y), to, SIMD2(a.x, to.y), a]
                if let plan = SketchPlanner.rectangle(
                    from: SketchSnap(a), to: SketchSnap(to), radius: session.rectangleRadius, base: 0
                ), plan.shape?.isRounded == true {
                    shape = Self.outline(plan)
                }
            }
        case .centerRectangle:
            if let middle = pending.first {
                let far = middle * 2 - to
                shape = [far, SIMD2(to.x, far.y), to, SIMD2(far.x, to.y), far]
                if let plan = SketchPlanner.centerRectangle(
                    center: SketchSnap(middle), corner: SketchSnap(to), radius: session.rectangleRadius, base: 0
                ), plan.shape?.isRounded == true {
                    shape = Self.outline(plan)
                }
                context.stroke(path([middle, to]), with: .color(previewColor.opacity(0.5)), style: style)
            }
        case .spline:
            if !pending.isEmpty {
                // The curve on the poles so far, with its control polygon.
                let closes = snap.target == .pendingStart && pending.count >= 3
                let poles = closes ? pending : pending + [to]
                let curve = SketchBSpline.uniform(poles: poles, degree: min(3, poles.count - 1), periodic: closes)
                shape = curve.problem == nil ? curve.polyline() : poles
                context.stroke(
                    path(closes ? poles + [poles[0]] : poles), with: .color(previewColor.opacity(0.5)),
                    style: StrokeStyle(lineWidth: 1, dash: [4, 3])
                )
            }
        case .circle:
            if let center = pending.first {
                let radius = simd_distance(center, to)
                shape = SketchGeometry.circle(center: center, radius: radius).polyline()
                context.stroke(path([center, to]), with: .color(previewColor.opacity(0.5)), style: style)
            }
        case .arc:
            if pending.count == 1 {
                shape = [pending[0], to]
            } else if pending.count == 2 {
                let center = pending[0]
                let radius = simd_distance(center, pending[1])
                let start = SketchAngles.angle(of: pending[1], from: center)
                let sweep = pointer.arcSweep
                if abs(sweep) > 1e-6 {
                    let from = sweep > 0 ? start : start + sweep
                    shape = SketchGeometry.arc(center: center, radius: radius, from: from, to: from + abs(sweep))
                        .polyline()
                }
                context.stroke(path([center, pending[1]]), with: .color(previewColor.opacity(0.5)), style: style)
            }
        case .polygon:
            if let center = pending.first,
               let plan = SketchPlanner.polygon(
                   center: SketchSnap(center), corner: SketchSnap(to), sides: session.polygonSides, base: 0
               ) {
                shape = plan.geometry.prefix(session.polygonSides).map(\.start) + [plan.geometry[0].start]
            }
        case .slot:
            if pending.count == 1 {
                shape = [pending[0], to]
            } else if pending.count == 2, let plan = SketchPlanner.slot(
                from: SketchSnap(pending[0]), to: SketchSnap(pending[1]), edge: SketchSnap(to), base: 0
            ) {
                shape = plan.geometry.flatMap { $0.polyline() }
            }
        case .ellipse:
            if pending.count == 1 {
                shape = [pending[0], to]
            } else if pending.count == 2, let plan = SketchPlanner.ellipse(
                center: SketchSnap(pending[0]), end: SketchSnap(pending[1]), side: SketchSnap(to), base: 0
            ) {
                shape = plan.geometry[0].polyline()
            }
        case .fillet, .chamfer:
            // What the click would cut each picked corner back to, and how
            // far that is; nothing where the lines are too short for it.
            if let cut = session.tool.cut, let size = session.cornerSize(at: to) {
                let cuts = session.corners.compactMap { session.geometry.cornerPreview($0, cut, size: size) }
                for piece in cuts {
                    context.stroke(path(piece.polyline()), with: .color(palette.sketchPreview), style: style)
                }
                if !cuts.isEmpty, let at = screen(to) {
                    label(
                        (cut == .fillet ? "R " : "") + format(size), at: CGPoint(x: at.x + 14, y: at.y + 14),
                        color: palette.sketchPreview, boxed: false
                    )
                }
            }
            // The corners picked, and a first line waiting for its second.
            for corner in session.corners {
                if let at = session.geometry.location(of: corner.first).flatMap(screen) {
                    dot(at, radius: 4, color: palette.sketchSelected)
                }
            }
            if let line = session.cornerLine.flatMap({ session.geometry.piece(at: $0) }) {
                context.stroke(path(line.polyline()), with: .color(palette.sketchSelected), lineWidth: 2.5)
            }
        case .select, .point, .trim, .erase, .offset, .project, .dimension:
            break
        }
        if shape.count >= 2 {
            context.stroke(path(shape), with: .color(previewColor), style: style)
        }
        for point in pending {
            if let at = screen(point) { dot(at, radius: 3, color: previewColor) }
        }
    }

    /// A marker where the pointer has snapped, and what to: a drawing
    /// tool's pointer, or with the select tool a point being dragged.
    func paintSnap() {
        guard let snap = session.tool.draws ? pointer.snap : pointer.caught, let at = screen(snap.point)
        else { return }
        let size: CGFloat = 5
        var marker = Path()
        switch snap.target {
        case .point, .pendingStart:
            marker.addRect(CGRect(x: at.x - size, y: at.y - size, width: size * 2, height: size * 2))
        case .midpoint:
            marker.move(to: CGPoint(x: at.x, y: at.y - size - 1))
            marker.addLine(to: CGPoint(x: at.x + size, y: at.y + size))
            marker.addLine(to: CGPoint(x: at.x - size, y: at.y + size))
            marker.closeSubpath()
        case .curve:
            marker.move(to: CGPoint(x: at.x - size, y: at.y - size))
            marker.addLine(to: CGPoint(x: at.x + size, y: at.y + size))
            marker.move(to: CGPoint(x: at.x + size, y: at.y - size))
            marker.addLine(to: CGPoint(x: at.x - size, y: at.y + size))
        case nil:
            // No snap: a small crosshair, so the pointer's point on the plane
            // is still visible.
            marker.move(to: CGPoint(x: at.x - 4, y: at.y))
            marker.addLine(to: CGPoint(x: at.x + 4, y: at.y))
            marker.move(to: CGPoint(x: at.x, y: at.y - 4))
            marker.addLine(to: CGPoint(x: at.x, y: at.y + 4))
        }
        let color = snap.target == nil ? palette.sketchPreview.opacity(0.7) : palette.sketchSelected
        context.stroke(marker, with: .color(color), lineWidth: 1.5)
        if let text = snap.label {
            label(text, at: CGPoint(x: at.x + 14, y: at.y - 14), color: palette.sketchSelected, boxed: true)
        }
    }
}

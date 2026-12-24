// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import SwiftUI
import simd

// A section made by pointing at the sheet. A line drawn across a view says
// where the model is cut: its ends catch on corners, middles and centers,
// and it is squared up, a plane being square to an axis. The line then
// wears an arrow either side; dragging one out sets the section down on
// that side, in line with the view it was cut on, looking the way that side
// means in the drawing's angle of projection.
//
// What the pointer's places come to is `Sources/Core/Drawing/
// DrawingSectionLine.swift`. Here is the state of the tool, the steps the
// sheet's gestures (and the scripted scenario) take it through, and how it
// is drawn over the sheet.

/// A section being made on the sheet. Places are on the sheet, in
/// millimeters from its bottom left corner.
struct SectionDraft: Equatable {
    /// Where a cutting line was begun, while one is being drawn.
    var start: SIMD2<Double>?
    /// Where the pointer is.
    var pointer: SIMD2<Double>?
    /// The cutting line, once drawn.
    var line: Drawing.SectionLine?
    /// Where the section has been dragged to, while an arrow is held.
    var placing: SIMD2<Double>?
    /// Command is down: nothing catches and nothing is rounded.
    var isFree = false
    /// The place the pointer's end of the line is caught by, of those the
    /// sheet rings: kept so that the hand is told of it once, on arriving.
    var under: SheetReference?
}

/// What a press on the sheet took hold of while a section is being made.
enum SectionHold: Equatable {
    /// One of a cutting line's two arrows: the side it points to.
    case arrow(Double)
    /// A cutting line, which this press began or an earlier click did.
    case line(begun: Bool)
}

/// How far things reach on the sheet, which is a matter of how big the
/// sheet is on the screen.
struct SectionReach {
    /// Millimeters of the sheet to a point of the screen.
    var perPoint: Double
    /// How near a corner, a middle or a center an end is caught by it.
    var caught: Double { 8 * perPoint }
    /// How far from the middle of the line its arrows stand.
    var arrowOffset: Double { 15 * perPoint }
    /// How near an arrow a press takes hold of it.
    var arrowGrip: Double { 13 * perPoint }

    /// The round value a free line's place is brought to, in the model's
    /// millimeters at `scale`: the finest of 1, 2, 5 and their tens that is
    /// a few points of the screen wide.
    func step(at scale: Double) -> Double {
        let least = 4 * perPoint / max(scale, 1e-9)
        var decade = pow(10, floor(log10(max(least, 1e-9))))
        decade = max(decade, 0.1)
        for factor in [1.0, 2, 5, 10] where decade * factor >= least { return decade * factor }
        return decade * 10
    }
}

extension DocumentSession {
    var sectioning: Bool { sectionDraft != nil }

    /// Takes up the tool, or puts it down.
    func toggleSectioning() {
        sectionDraft = sectionDraft == nil ? SectionDraft() : nil
    }

    /// The cutting line as it would be if the one being drawn ended at
    /// `end`.
    func sectionLine(drawnTo end: SIMD2<Double>, in drawing: Drawing, reach: SectionReach) -> Drawing.SectionLine? {
        guard let draft = sectionDraft, let start = draft.start else { return nil }
        return drawing.sectionLine(
            from: start, to: end, in: drawingGeometry, reach: reach.caught,
            step: reach.step(at: drawing.scale), snaps: !draft.isFree
        )
    }

    /// The two arrows of the line that is drawn: the side each points to
    /// and where it is.
    func sectionArrows(reach: SectionReach) -> [(side: Double, at: SIMD2<Double>)] {
        guard let line = sectionDraft?.line else { return [] }
        return [-1.0, 1].map { ($0, line.middle + line.across * $0 * reach.arrowOffset) }
    }

    /// The arrow at `point`, if one is.
    func sectionArrow(at point: SIMD2<Double>, reach: SectionReach) -> Double? {
        sectionArrows(reach: reach)
            .filter { simd_distance($0.at, point) <= reach.arrowGrip }
            .min { simd_distance($0.at, point) < simd_distance($1.at, point) }?.side
    }

    /// The pointer over the sheet, or gone from it.
    func sectionHover(at point: SIMD2<Double>?, isFree: Bool = false) {
        guard sectionDraft != nil else { return }
        if sectionDraft?.pointer != point { sectionDraft?.pointer = point }
        if sectionDraft?.isFree != isFree { sectionDraft?.isFree = isFree }
    }

    /// Tells the hand when the pointer comes onto a place a line catches
    /// on: the one the sheet rings, where a press would begin a line or the
    /// one being drawn would end. Called when the pointer has moved.
    func sectionFeel(in drawing: Drawing, reach: SectionReach) {
        guard let draft = sectionDraft else { return }
        var under: SheetReference?
        // Nothing catches a line that is drawn, an arrow in hand, or a
        // pointer that Command lets go anywhere.
        if let pointer = draft.pointer, draft.line == nil, draft.placing == nil, !draft.isFree {
            if draft.start == nil {
                under = drawing.reference(near: pointer, within: reach.caught, in: drawingGeometry)
            } else {
                // Of what the line runs through, the end the pointer is at.
                under = sectionLine(drawnTo: pointer, in: drawing, reach: reach)?.caught
                    .last { simd_distance($0.position, pointer) <= reach.caught }
            }
            // One it has been told of is not told of again until the
            // pointer has been well clear of it.
            if under == nil, let held = draft.under, simd_distance(held.position, pointer) <= reach.caught * 1.5 {
                under = held
            }
        }
        guard under != draft.under else { return }
        sectionDraft?.under = under
        if under != nil { Haptics.alignment() }
    }

    /// A press: on an arrow, it is held; anywhere else it begins a line,
    /// in place of the one there was, or carries on the one a click began.
    func sectionPress(at point: SIMD2<Double>, reach: SectionReach) -> SectionHold? {
        guard let draft = sectionDraft else { return nil }
        if let side = sectionArrow(at: point, reach: reach) {
            sectionDraft?.placing = point
            return .arrow(side)
        }
        if draft.start != nil { return .line(begun: false) }
        sectionDraft?.line = nil
        sectionDraft?.start = point
        sectionDraft?.pointer = point
        return .line(begun: true)
    }

    /// The press carried to `point`.
    func sectionDrag(_ hold: SectionHold, to point: SIMD2<Double>, isFree: Bool = false) {
        guard sectionDraft != nil else { return }
        sectionDraft?.isFree = isFree
        sectionDraft?.pointer = point
        if case .arrow = hold { sectionDraft?.placing = point }
    }

    /// The press let go at `point`. An arrow that was dragged sets the
    /// section down, picked, and the tool is put down with it. A line that
    /// was dragged out is drawn; a click begins one, and the next click
    /// ends it.
    func sectionRelease(
        _ hold: SectionHold, at point: SIMD2<Double>, dragged: Bool, in drawing: Drawing, reach: SectionReach,
        change: (String, (inout Drawing) -> Void) -> Void
    ) {
        guard let draft = sectionDraft else { return }
        switch hold {
        case .arrow:
            sectionDraft?.placing = nil
            guard dragged, let line = draft.line, drawing.sectionPlacement(of: line, toward: point) != nil else { return }
            var added: UUID?
            change("Add Section") { added = $0.addSection(along: line, toward: point)?.id }
            guard let added else { return }
            sectionDraft = nil
            drawingView = added
        case let .line(begun):
            // A click that began a line leaves it to be ended by the next.
            guard dragged || !begun else { return }
            if let line = sectionLine(drawnTo: point, in: drawing, reach: reach) {
                sectionDraft?.line = line
                sectionDraft?.start = nil
            } else if dragged {
                sectionDraft?.start = nil
            }
        }
    }

    /// Escape, one step at a time: the section in hand, the line drawn or
    /// begun, then the tool.
    func sectionEscape() {
        guard let draft = sectionDraft else { return }
        if draft.placing != nil {
            sectionDraft?.placing = nil
        } else if draft.start != nil || draft.line != nil {
            sectionDraft?.start = nil
            sectionDraft?.line = nil
        } else {
            sectionDraft = nil
        }
    }

    /// What the hint says to do next.
    var sectionPrompt: String {
        guard let draft = sectionDraft else { return "" }
        if draft.line != nil {
            return "Drag an arrow out to set the section down on that side, or draw another line in place of this one."
        }
        if draft.start != nil { return "End the cutting line on the far side of the view." }
        return "Draw a line across a view to cut it there. It catches on corners, middles and centers, and slopes by 15°; hold ⌘ for a free line."
    }
}

/// A section being made, drawn over the sheet: the places a line catches
/// on, the line, its arrows, and where the section is going.
struct SectionOverlay {
    var drawing: Drawing
    var geometry: DrawingGeometry
    var draft: SectionDraft
    /// The line as it would be if it ended where the pointer is.
    var preview: Drawing.SectionLine?
    /// The arrows of the line that is drawn.
    var arrows: [(side: Double, at: SIMD2<Double>)]
    var reach: SectionReach
    /// A place on the sheet, on the screen.
    var screen: (SIMD2<Double>) -> CGPoint
    var tint: Color
    var ink: Color
    var paper: Color

    func draw(in context: inout GraphicsContext) {
        let line = draft.line ?? preview
        if draft.placing == nil { marks(in: &context) }

        if let line {
            stroke(line, in: &context)
            // What it runs through, and what it is.
            if draft.placing == nil {
                // While it is being drawn; once it is, its arrows are there.
                if draft.line == nil { for reference in line.caught { ring(reference, in: &context) } }
                let value = line.position.formatted(.number.precision(.fractionLength(0...3)))
                let top = [line.from, line.to].map(screen).min { $0.y < $1.y } ?? screen(line.middle)
                let slope = abs(line.tilt).formatted(.number.precision(.fractionLength(0...1)))
                chip(
                    line.tilt == 0 ? "\(line.axis.title) \(value) mm" : "\(slope)° off \(line.axis.title)",
                    at: CGPoint(x: top.x, y: top.y - 13), in: &context
                )
            }
        } else if let pointer = draft.pointer, !draft.isFree,
                  let under = drawing.reference(near: pointer, within: reach.caught, in: geometry) {
            // Nothing begun: what a press here would be caught by.
            ring(under, in: &context)
        }
        if let start = draft.start, line == nil {
            let at = screen(start)
            context.fill(Path(ellipseIn: CGRect(x: at.x - 3, y: at.y - 3, width: 6, height: 6)), with: .color(tint))
        }

        guard let drawn = draft.line else { return }
        if let placing = draft.placing, let placement = drawing.sectionPlacement(of: drawn, toward: placing) {
            going(drawn, placement, in: &context)
        } else {
            for arrow in arrows {
                let isLit = draft.pointer.map { simd_distance($0, arrow.at) <= reach.arrowGrip } ?? false
                self.arrow(at: arrow.at, toward: drawn.across * arrow.side, isLit: isLit, in: &context)
            }
        }
    }

    /// The way `direction` on the sheet points on the screen.
    private func turned(_ direction: SIMD2<Double>) -> CGVector {
        CGVector(dx: direction.x, dy: -direction.y)
    }

    /// Every place a line catches on: a dot at a corner, a cross at a
    /// middle, a ring at a center.
    private func marks(in context: inout GraphicsContext) {
        let color = tint.opacity(0.85)
        for reference in drawing.references(in: geometry) {
            let at = screen(reference.position)
            switch reference.kind {
            case .corner:
                context.fill(Path(ellipseIn: CGRect(x: at.x - 2, y: at.y - 2, width: 4, height: 4)), with: .color(color))
            case .middle:
                var cross = Path()
                cross.move(to: CGPoint(x: at.x - 3.5, y: at.y))
                cross.addLine(to: CGPoint(x: at.x + 3.5, y: at.y))
                cross.move(to: CGPoint(x: at.x, y: at.y - 3.5))
                cross.addLine(to: CGPoint(x: at.x, y: at.y + 3.5))
                context.stroke(cross, with: .color(color), lineWidth: 1.2)
            case .center:
                context.stroke(
                    Path(ellipseIn: CGRect(x: at.x - 3, y: at.y - 3, width: 6, height: 6)), with: .color(color), lineWidth: 1.2
                )
            }
        }
    }

    /// A place the line has caught on, and what kind of place it is.
    private func ring(_ reference: SheetReference, in context: inout GraphicsContext) {
        let at = screen(reference.position)
        context.stroke(Path(ellipseIn: CGRect(x: at.x - 6, y: at.y - 6, width: 12, height: 12)), with: .color(tint), lineWidth: 1.5)
        chip(reference.kind.title, at: CGPoint(x: at.x + 34, y: at.y - 14), in: &context)
    }

    /// A few words on a plate, clear of the lines under them.
    private func chip(_ text: String, at point: CGPoint, in context: inout GraphicsContext) {
        let words = context.resolve(
            Text(text).font(.system(size: 11, weight: .medium, design: .monospaced)).foregroundStyle(tint)
        )
        let size = words.measure(in: CGSize(width: 400, height: 40))
        let plate = CGRect(x: point.x - size.width / 2 - 6, y: point.y - size.height / 2 - 3, width: size.width + 12, height: size.height + 6)
        context.fill(Path(roundedRect: plate, cornerRadius: 5), with: .color(paper.opacity(0.94)))
        context.stroke(Path(roundedRect: plate, cornerRadius: 5), with: .color(tint.opacity(0.5)), lineWidth: 0.75)
        context.draw(words, at: point)
    }

    /// The cutting line: a chain line with a heavy end either side, as it
    /// will be drawn once the section is made.
    private func stroke(_ line: Drawing.SectionLine, in context: inout GraphicsContext) {
        let from = screen(line.from), to = screen(line.to)
        var chain = Path()
        chain.move(to: from)
        chain.addLine(to: to)
        context.stroke(chain, with: .color(tint), style: StrokeStyle(lineWidth: 1.2, dash: [14, 3, 2, 3]))
        let length = max(hypot(to.x - from.x, to.y - from.y), 1e-6)
        let unit = CGVector(dx: (to.x - from.x) / length, dy: (to.y - from.y) / length)
        // As long as the six millimeters they are on the sheet.
        let end = min(6 / reach.perPoint, length / 3)
        var ends = Path()
        ends.move(to: from)
        ends.addLine(to: CGPoint(x: from.x + unit.dx * end, y: from.y + unit.dy * end))
        ends.move(to: to)
        ends.addLine(to: CGPoint(x: to.x - unit.dx * end, y: to.y - unit.dy * end))
        context.stroke(ends, with: .color(tint), lineWidth: 2.6)
    }

    /// One of the line's two arrows, to be dragged out to its side.
    private func arrow(
        at place: SIMD2<Double>, toward direction: SIMD2<Double>, isLit: Bool, in context: inout GraphicsContext
    ) {
        let center = screen(place)
        let along = turned(direction), side = CGVector(dx: -along.dy, dy: along.dx)
        func point(_ forward: CGFloat, _ out: CGFloat) -> CGPoint {
            CGPoint(x: center.x + along.dx * forward + side.dx * out, y: center.y + along.dy * forward + side.dy * out)
        }
        var shape = Path()
        shape.move(to: point(-8, -2.5))
        shape.addLine(to: point(1, -2.5))
        shape.addLine(to: point(1, -6))
        shape.addLine(to: point(9, 0))
        shape.addLine(to: point(1, 6))
        shape.addLine(to: point(1, 2.5))
        shape.addLine(to: point(-8, 2.5))
        shape.closeSubpath()
        context.fill(shape, with: .color(isLit ? tint : paper))
        context.stroke(shape, with: .color(isLit ? tint : ink.opacity(0.75)), style: StrokeStyle(lineWidth: 1.2, lineJoin: .round))
    }

    /// Where the section is going while its arrow is held: the room it
    /// will take, its name under it, and at the ends of the line the
    /// arrows that say which way it looks.
    private func going(
        _ line: Drawing.SectionLine, _ placement: Drawing.SectionPlacement, in context: inout GraphicsContext
    ) {
        let name = drawing.nextSectionName
        let room = drawing.sectionRoom(of: line, placed: placement, in: geometry)
        let a = screen(SIMD2(room.low.x, room.high.y)), b = screen(SIMD2(room.high.x, room.low.y))
        let box = CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y)
        context.fill(Path(box), with: .color(tint.opacity(0.08)))
        context.stroke(Path(box), with: .color(tint), lineWidth: 1.4)
        context.draw(
            Text("\(name)–\(name)").font(.system(size: 12, weight: .medium, design: .monospaced)).foregroundStyle(tint),
            at: CGPoint(x: box.midX, y: box.maxY + 13)
        )

        // It looks from the side it is seen from toward the other.
        let look = turned(line.across * (placement.isFlipped ? 1 : -1))
        for end in [line.from, line.to] {
            let tip = screen(end)
            let tail = CGPoint(x: tip.x - look.dx * 20, y: tip.y - look.dy * 20)
            var shaft = Path()
            shaft.move(to: tail)
            shaft.addLine(to: CGPoint(x: tip.x - look.dx * 6, y: tip.y - look.dy * 6))
            context.stroke(shaft, with: .color(tint), lineWidth: 1.2)
            let side = CGVector(dx: -look.dy, dy: look.dx)
            var head = Path()
            head.move(to: tip)
            head.addLine(to: CGPoint(x: tip.x - look.dx * 8 + side.dx * 2.6, y: tip.y - look.dy * 8 + side.dy * 2.6))
            head.addLine(to: CGPoint(x: tip.x - look.dx * 8 - side.dx * 2.6, y: tip.y - look.dy * 8 - side.dy * 2.6))
            head.closeSubpath()
            context.fill(head, with: .color(tint))
            context.draw(
                Text(name).font(.system(size: 12, weight: .medium, design: .monospaced)).foregroundStyle(tint),
                at: CGPoint(x: tail.x - look.dx * 9, y: tail.y - look.dy * 9)
            )
        }
    }
}

// MARK: - Details

// A detail made by pointing at the sheet: a press on a view puts the middle
// of its circle there, and a drag out from it sets how far the circle
// reaches. Let go, and the detail is set down beside the views at a scale
// larger than its parent's, picked, to be moved or given another scale.

/// A detail being made on the sheet. Places are on the sheet, in
/// millimeters from its bottom left corner.
struct DetailDraft: Equatable {
    /// The view the circle is on, once pressed.
    var parent: UUID?
    /// The circle's middle, once pressed.
    var center: SIMD2<Double>?
    /// Where the pointer is.
    var pointer: SIMD2<Double>?

    /// How far the circle reaches on the sheet: to the pointer, or, for a
    /// click, `DetailDraft.clicked`.
    var radius: Double? {
        guard let center else { return nil }
        let reach = pointer.map { simd_distance($0, center) } ?? 0
        return reach < 1.5 ? Self.clicked : reach
    }

    /// How far a circle made by a click reaches, on the sheet.
    static let clicked = 12.0
}

extension DocumentSession {
    var detailing: Bool { detailDraft != nil }

    /// Takes up the tool, or puts it down.
    func toggleDetailing() {
        detailDraft = detailDraft == nil ? DetailDraft() : nil
    }

    /// The pointer over the sheet, or gone from it.
    func detailHover(at point: SIMD2<Double>?) {
        guard detailDraft != nil, detailDraft?.pointer != point else { return }
        detailDraft?.pointer = point
    }

    /// A press: on a view that a detail can be of, the circle's middle.
    /// Gives whether it took.
    @discardableResult
    func detailPress(at point: SIMD2<Double>, on sheet: SheetDrawing, in drawing: Drawing) -> Bool {
        guard detailDraft != nil, let id = sheet.view(at: point), let view = drawing.view(id), view.detail == nil, view.flat == nil
        else { return false }
        detailDraft = DetailDraft(parent: id, center: point, pointer: point)
        return true
    }

    /// The press let go: the detail is made, picked, and the tool put down.
    func detailRelease(at point: SIMD2<Double>, change: (String, (inout Drawing) -> Void) -> Void) {
        guard var draft = detailDraft, let parent = draft.parent, let center = draft.center else { return }
        draft.pointer = point
        guard let radius = draft.radius else { return }
        let geometry = drawingGeometry
        var added: UUID?
        change("Add Detail") { added = $0.addDetail(of: parent, at: center, radius: radius, in: geometry)?.id }
        detailDraft = nil
        drawingView = added
    }

    /// Escape: the circle begun, then the tool.
    func detailEscape() {
        guard let draft = detailDraft else { return }
        detailDraft = draft.center == nil ? nil : DetailDraft(pointer: draft.pointer)
    }

    /// What the hint says to do next.
    var detailPrompt: String {
        detailDraft?.center == nil
            ? "Press on a view where the detail's middle goes, and drag out to how far it reaches. A click makes a small one."
            : "Let go where the circle should reach."
    }
}

/// A detail being made, drawn over the sheet: its circle and its letter,
/// and the scale it will be drawn at.
struct DetailOverlay {
    var drawing: Drawing
    var draft: DetailDraft
    /// A place on the sheet, on the screen, and millimeters of the sheet
    /// to a point of the screen.
    var screen: (SIMD2<Double>) -> CGPoint
    var perPoint: Double
    var tint: Color
    var paper: Color

    func draw(in context: inout GraphicsContext) {
        guard let center = draft.center, let radius = draft.radius, let parent = drawing.view(draft.parent) else {
            if let pointer = draft.pointer {
                let at = screen(pointer)
                let ring = DetailDraft.clicked / perPoint
                context.stroke(
                    Path(ellipseIn: CGRect(x: at.x - ring, y: at.y - ring, width: ring * 2, height: ring * 2)),
                    with: .color(tint.opacity(0.4)), style: StrokeStyle(lineWidth: 1, dash: [6, 3, 1.5, 3])
                )
            }
            return
        }
        let at = screen(center), ring = radius / perPoint
        let box = CGRect(x: at.x - ring, y: at.y - ring, width: ring * 2, height: ring * 2)
        context.fill(Path(ellipseIn: box), with: .color(tint.opacity(0.08)))
        context.stroke(Path(ellipseIn: box), with: .color(tint), style: StrokeStyle(lineWidth: 1.4, dash: [12, 3, 2, 3]))
        let inModel = radius / drawing.scale(of: parent)
        let scale = drawing.detailScale(of: parent, radius: inModel)
        let reach = inModel.formatted(.number.precision(.fractionLength(0...2)))
        let words = context.resolve(
            Text("\(drawing.nextSectionName)  R \(reach) mm  →  \(Drawing.scaleText(scale))")
                .font(.system(size: 11, weight: .medium, design: .monospaced)).foregroundStyle(tint)
        )
        let size = words.measure(in: CGSize(width: 400, height: 40))
        let point = CGPoint(x: at.x, y: at.y - ring - 14)
        let plate = CGRect(x: point.x - size.width / 2 - 6, y: point.y - size.height / 2 - 3, width: size.width + 12, height: size.height + 6)
        context.fill(Path(roundedRect: plate, cornerRadius: 5), with: .color(paper.opacity(0.94)))
        context.stroke(Path(roundedRect: plate, cornerRadius: 5), with: .color(tint.opacity(0.5)), lineWidth: 0.75)
        context.draw(words, at: point)
    }
}

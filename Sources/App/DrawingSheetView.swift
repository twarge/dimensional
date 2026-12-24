// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import SwiftUI
import simd

/// A drawing's sheet, in the canvas's place while the drawing is open.
///
/// The sheet is drawn by the same code that makes the PDF of it, so what is
/// on screen is what is exported. A view is picked by a click and moved by
/// dragging it; the standard views the sheet lacks can be shown as empty
/// boxes where they would go, each with a button that adds it.
struct DrawingSheetView: View {
    var drawing: Drawing
    var session: DocumentSession
    /// The document the drawing is of, where a size on the sheet can be
    /// typed over to change it (DrawingDimensionEditing.swift): a sheet
    /// shown without it is only looked at.
    var contents: DocumentContents?
    /// Changes the drawing as one step that Undo takes back.
    var change: (String, (inout Drawing) -> Void) -> Void

    /// A press that is under way: on a view, which follows the pointer, or
    /// on the sheet itself, which slides.
    private struct Grab {
        var view: UUID?
        /// A dimension, whose figures follow the pointer and its line
        /// with them.
        var dimension: UUID?
        /// What a section being made is held by: its line or an arrow.
        var section: SectionHold?
        /// The circle of a detail being made, dragged out from its middle.
        var detail = false
        /// A break, carried along its axis; by one of its ends alone, the
        /// stretch it leaves out made longer or shorter.
        var breakBand: SheetDrawing.BreakBand?
        var movesFrom = true
        var movesTo = true
        var from = SIMD2<Double>.zero
        var by = SIMD2<Double>.zero
        /// A view carried with Command down goes alone and anywhere; and
        /// how near its row a section comes back into it, on the sheet.
        var isFree = false
        var reach = 0.0
        /// Whether a section that had left its row is back in it, which the
        /// hand is told of when it happens.
        var inLine = false
        var pan = CGSize.zero
    }

    @State private var grab: Grab?
    /// The dimension last pressed and when, by which a second press on it
    /// soon after is a double-click: the press takes every click on the
    /// sheet as it goes down, so a tap counted twice is never heard.
    @State private var lastPress: (dimension: UUID, at: Date)?
    @State private var zoom = 1.0
    @State private var pan = CGSize.zero
    @GestureState private var pinch = 1.0
    @Environment(\.colorScheme) private var scheme
    @Environment(\.panelClearance) private var sides
    @Environment(\.phoneRoom) private var phone

    /// Where the sheet is on screen.
    private struct Layout {
        /// Points to a millimeter.
        var scale: Double
        /// The sheet's bottom left corner.
        var origin: CGPoint

        func screen(_ point: SIMD2<Double>) -> CGPoint {
            CGPoint(x: origin.x + point.x * scale, y: origin.y - point.y * scale)
        }

        func sheet(_ point: CGPoint) -> SIMD2<Double> {
            SIMD2(Double(point.x - origin.x), Double(origin.y - point.y)) / scale
        }

        func rect(_ low: SIMD2<Double>, _ high: SIMD2<Double>) -> CGRect {
            let a = screen(SIMD2(low.x, high.y)), b = screen(SIMD2(high.x, low.y))
            return CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y)
        }
    }

    /// How much a pinch of `magnification` zooms by, within what the zoom
    /// is kept to.
    private func pinchFactor(_ magnification: Double) -> Double {
        min(max(zoom * magnification, 0.3), 12) / zoom
    }

    private func layout(in size: CGSize) -> Layout {
        let sheet = drawing.sheet.extent
        // Clear of the rails at the sides, and of the toolbar above and
        // the sheet's status below. (The hint hangs below the toolbar only
        // while the inspector is hidden; beside it, it is at its top.)
        // Nor under the panels the sheet's desk runs out under.
        let room = CGSize(
            width: max(size.width - 2 * sides - (phone == nil ? 170 : 2 * RailMetrics.width + 16), 120),
            height: max(size.height - (phone == .sideways ? 80 : 120), 120)
        )
        // A pinch zooms about the middle of the screen: what is there stays
        // there, so the sheet's own middle goes out from it as it grows.
        let pinched = pinchFactor(pinch)
        let scale = min(room.width / sheet.x, room.height / sheet.y) * zoom * pinched
        let middle = CGPoint(x: size.width / 2 + pan.width * pinched, y: size.height / 2 + pan.height * pinched)
        return Layout(
            scale: scale, origin: CGPoint(x: middle.x - sheet.x * scale / 2, y: middle.y + sheet.y * scale / 2)
        )
    }

    /// The drawing as it is shown: with the view in hand where the pointer
    /// has carried it, which the document hears of when it is let go.
    private var shown: Drawing {
        // With the dimensions it has worked out for itself, if it does
        // that, away from the main thread (see `DocumentSession.showing`):
        // here they are its own, so that one in hand can be moved.
        var shown = session.showing(drawing)
        shown.isAutomatic = false
        // Likewise where it lays itself out: the view in hand among them
        // where they are now.
        shown.keepLayout()
        if let grab, let view = grab.view {
            shown.move(view: view, to: grab.from + grab.by, freely: grab.isFree, within: grab.reach)
        }
        if let grab, let index = shown.dimensions.firstIndex(where: { $0.id == grab.dimension }) {
            shown.dimensions[index].labelOffset = grab.from + grab.by
        }
        if let grab, grab.breakBand != nil {
            move(grab, in: &shown)
        }
        return shown
    }

    /// A break in hand where the pointer has carried it: along the model's
    /// axis by as far as the pointer went across the view, at the view's
    /// scale. Held by one of its ends, that end alone, never past the other.
    private func move(_ grab: Grab, in drawing: inout Drawing) {
        guard let band = grab.breakBand, let view = drawing.view(band.view) else { return }
        let geometry = session.drawingGeometry
        let along = drawing.sense(of: drawing.breakItem(band.id)?.axis ?? .x, across: band.axis, on: view)
            * grab.by[band.axis] / drawing.scale(of: view)
        let (movesFrom, movesTo) = (grab.movesFrom, grab.movesTo)
        drawing.changeBreaks(in: geometry) { drawing in
            guard let index = drawing.breaks.firstIndex(where: { $0.id == band.id }) else { return }
            var made = drawing.breaks[index]
            let low = geometry.low[made.axis.index], high = geometry.high[made.axis.index]
            if movesFrom, movesTo {
                // The whole stretch, kept on the part.
                let by = min(max(along, low - made.from), high - made.to)
                made.from += by
                made.to += by
            } else if movesFrom {
                made.from = min(max(made.from + along, low), made.to - 1e-3)
            } else if movesTo {
                made.to = max(min(made.to + along, high), made.from + 1e-3)
            }
            drawing.breaks[index] = made
        }
    }

    /// What is on the sheet as shown. While nothing is in hand that is the
    /// sheet as the session laid it out, away from the main thread, once it
    /// has for this drawing as it is. Otherwise it is laid out here, and
    /// since sliding and zooming the sheet change neither the drawing nor
    /// its lines, only where they fall on screen, what was laid out last is
    /// kept until one of them changes: working out the dimensions and the
    /// hatching again for every step of a scroll is what made the sheet
    /// stutter under two fingers.
    private func rendered(_ shown: Drawing) -> SheetDrawing {
        let revision = session.drawingGeometryRevision
        if grab == nil, let made = session.drawingLaidOut, made.drawing == drawing, made.geometry == revision {
            return made.sheet
        }
        if let sheet = laid.sheet, laid.revision == revision, laid.shown == shown { return sheet }
        let sheet = shown.rendered(session.drawingGeometry)
        laid.revision = revision
        laid.shown = shown
        laid.sheet = sheet
        return sheet
    }

    /// The sheet as it was last laid out here, and what it was laid out
    /// from. Not state the view is drawn from, so a class, which changing
    /// does not ask for the view again.
    private final class Laid {
        var revision = -1
        var shown: Drawing?
        var sheet: SheetDrawing?
    }

    @State private var laid = Laid()

    // A blueprint in the dark and paper in the light (see `CanvasPalette`).
    private var paper: Color { CanvasPalette(scheme).sheet }

    private var ink: CGColor { CanvasPalette(scheme).sheetInk }

    private var pickedTint: CGColor { CanvasPalette(scheme).sheetPicked }

    var body: some View {
        GeometryReader { proxy in
            let layout = layout(in: proxy.size)
            let shown = shown
            let geometry = session.drawingGeometry
            let sheet = rendered(shown)
            ZStack {
                Canvas { context, _ in
                    #if DEBUG
                    if DrawingProbe.isAsked { DrawingProbe.sheetDrawn() }
                    #endif
                    let whole = layout.rect(.zero, sheet.size)
                    var shadow = context
                    shadow.addFilter(.shadow(color: .black.opacity(0.3), radius: 8, y: 3))
                    shadow.fill(Path(whole), with: .color(paper))
                    if session.picksProjections { ghosts(shown, extents: geometry.extents, layout: layout, in: &context) }
                    context.withCGContext { graphics in
                        graphics.saveGState()
                        graphics.translateBy(x: layout.origin.x, y: layout.origin.y)
                        graphics.scaleBy(x: layout.scale, y: -layout.scale)
                        var tints = [UUID: CGColor]()
                        if let picked = session.drawingView ?? session.drawingDimension { tints[picked] = pickedTint }
                        // No thinner than most of a point, whatever the zoom.
                        sheet.draw(
                            in: graphics, ink: ink, tints: tints, finest: 0.7 / layout.scale,
                            shade: CanvasPalette(scheme).sheetShade
                        )
                        graphics.restoreGState()
                    }
                    if session.measuring {
                        // What has been picked, and what a press would pick.
                        var lit = session.measuredView.flatMap { shown.view($0) }.map { view in
                            session.measured.map { (view, $0) }
                        } ?? []
                        if let pointer = session.measurePointer, let under = edge(at: pointer, of: shown, layout: layout) {
                            lit.append(under)
                        }
                        for (view, shape) in lit {
                            context.stroke(
                                outline(of: shape, on: view, in: shown, layout: layout), with: .color(Color(cgColor: pickedTint)),
                                style: StrokeStyle(lineWidth: 3, lineCap: .round)
                            )
                        }
                        // The dimension of what is picked, as a press where
                        // the pointer is would set it down.
                        if let pointer = session.measurePointer, let view = session.measuredView,
                           let ghost = shown.dimensionPreview(of: session.measured, on: view, at: pointer, in: geometry) {
                            context.withCGContext { graphics in
                                graphics.saveGState()
                                graphics.translateBy(x: layout.origin.x, y: layout.origin.y)
                                graphics.scaleBy(x: layout.scale, y: -layout.scale)
                                ghost.draw(in: graphics, ink: pickedTint, finest: 0.7 / layout.scale)
                                graphics.restoreGState()
                            }
                        }
                    }
                    if let draft = session.sectionDraft {
                        let reach = SectionReach(perPoint: 1 / layout.scale)
                        SectionOverlay(
                            drawing: shown, geometry: geometry, draft: draft,
                            preview: draft.line == nil ? draft.pointer.flatMap {
                                session.sectionLine(drawnTo: $0, in: shown, reach: reach)
                            } : nil,
                            arrows: session.sectionArrows(reach: reach), reach: reach, screen: layout.screen,
                            tint: Color(cgColor: pickedTint), ink: Color(cgColor: ink), paper: paper
                        ).draw(in: &context)
                    }
                    if let draft = session.detailDraft {
                        DetailOverlay(
                            drawing: shown, draft: draft, screen: layout.screen, perPoint: 1 / layout.scale,
                            tint: Color(cgColor: pickedTint), paper: paper
                        ).draw(in: &context)
                    }
                    if let picked = session.drawingBreak {
                        for band in sheet.breakBands where band.id == picked {
                            let box = layout.rect(band.extent.low, band.extent.high)
                            context.stroke(
                                Path(roundedRect: box, cornerRadius: 3),
                                with: .color(Color(cgColor: pickedTint).opacity(0.7)),
                                style: StrokeStyle(lineWidth: 1, dash: [4, 3])
                            )
                        }
                    }
                    if let picked = session.drawingView, let extent = sheet.extents[picked] {
                        let box = layout.rect(extent.low, extent.high).insetBy(dx: -6, dy: -6)
                        context.stroke(
                            Path(roundedRect: box, cornerRadius: 4), with: .color(Color(cgColor: pickedTint).opacity(0.7)),
                            style: StrokeStyle(lineWidth: 1, dash: [4, 3])
                        )
                    }
                }
                if session.picksProjections {
                    projectionButtons(shown, sheet: sheet, extents: geometry.extents, layout: layout)
                    turnButtons(shown, sheet: sheet, extents: geometry.extents, layout: layout)
                }
                if let contents { typing(shown, sheet: sheet, layout: layout, in: contents) }
                SheetStatus(session: session, isEmpty: geometry.views.isEmpty, hasViews: !drawing.views.isEmpty)
                if let notice = session.drawingNotice {
                    Label(notice, systemImage: "exclamationmark.circle")
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: 420)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
                        .padding(.bottom, 56)
                        .clearsPanels()
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .background { scrolling(in: proxy.size) }
            .gesture(press(layout: layout, sheet: sheet))
            #if os(iOS)
            .gesture(TwoFingerPan { pan = CGSize(width: pan.width + $0.width, height: pan.height + $0.height) })
            #endif
            .simultaneousGesture(
                MagnifyGesture()
                    .updating($pinch) { value, pinch, _ in pinch = value.magnification }
                    .onEnded { value in
                        // About the middle of the screen, as it was drawn
                        // while the fingers were down (`layout`).
                        let factor = pinchFactor(value.magnification)
                        pan = CGSize(width: pan.width * factor, height: pan.height * factor)
                        zoom *= factor
                    }
            )
            .onContinuousHover { phase in
                switch phase {
                case let .active(point):
                    if session.measuring || session.measurePointer != nil {
                        session.measurePointer = session.measuring ? layout.sheet(point) : nil
                    }
                    if session.sectioning, grab == nil {
                        session.sectionHover(at: layout.sheet(point), isFree: isFree)
                        session.sectionFeel(in: shown, reach: SectionReach(perPoint: 1 / layout.scale))
                    }
                    if session.detailing, grab == nil { session.detailHover(at: layout.sheet(point)) }
                case .ended:
                    if session.measurePointer != nil { session.measurePointer = nil }
                    if grab == nil {
                        session.sectionHover(at: nil)
                        session.detailHover(at: nil)
                    }
                }
            }
            .onChange(of: session.isBuilding || session.isProjecting) { _, busy in
                // The sheet now says what was typed over a size.
                if !busy { session.drawingTyped = nil }
            }
            .onTapGesture(count: 2) {
                guard !session.measuring, !session.sectioning, !session.detailing else { return }
                // Back to the whole sheet.
                withAnimation(.easeInOut(duration: 0.25)) {
                    zoom = 1
                    pan = .zero
                }
            }
        }
        .background(CanvasPalette(scheme).desk)
        .accessibilityLabel("Drawing sheet \(drawing.title)")
    }

    /// Two fingers on a trackpad slide the sheet, as they slide a page; a
    /// mouse's wheel, which has only the one direction, zooms, and so do two
    /// fingers with Option held, as on the model. (On an iPad two fingers
    /// on the glass, or on its trackpad, slide it: `TwoFingerPan`.)
    @ViewBuilder
    private func scrolling(in size: CGSize) -> some View {
        #if os(macOS)
        ScrollCatcher { delta, zooms, point in
            if zooms {
                let factor = min(max(zoom * exp(delta.height * 0.01), 0.3), 12) / zoom
                // About the pointer: what is under it stays under it.
                let from = CGSize(width: point.x - size.width / 2, height: point.y - size.height / 2)
                pan = CGSize(
                    width: from.width - (from.width - pan.width) * factor,
                    height: from.height - (from.height - pan.height) * factor
                )
                zoom *= factor
            } else {
                pan = CGSize(width: pan.width + delta.width, height: pan.height + delta.height)
            }
        }
        #endif
    }

    /// A press on a view picks it and a drag carries it; on the sheet
    /// between views, a press lets go of what was picked and a drag slides
    /// the sheet.
    private func press(layout: Layout, sheet: SheetDrawing) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if grab == nil, session.measuring {
                    // A press picks an edge when it is let go; a drag
                    // slides the sheet, and moves no view.
                    grab = Grab(pan: pan)
                }
                let reach = SectionReach(perPoint: 1 / layout.scale)
                if grab == nil, session.sectioning {
                    // A press draws the cutting line or takes hold of one
                    // of its arrows, and moves neither a view nor the sheet.
                    session.sectionHover(at: layout.sheet(value.startLocation), isFree: isFree)
                    grab = Grab(section: session.sectionPress(at: layout.sheet(value.startLocation), reach: reach), pan: pan)
                }
                if let hold = grab?.section {
                    session.sectionDrag(hold, to: layout.sheet(value.location), isFree: isFree)
                    session.sectionFeel(in: shown, reach: reach)
                    return
                }
                if grab == nil, session.detailing {
                    // A press on a view puts the circle's middle there;
                    // anywhere else, it slides the sheet.
                    let took = session.detailPress(at: layout.sheet(value.startLocation), on: sheet, in: shown)
                    grab = Grab(detail: took, pan: pan)
                }
                if grab?.detail == true {
                    session.detailHover(at: layout.sheet(value.location))
                    return
                }
                if grab == nil {
                    // A press anywhere leaves a size being typed over as
                    // it was, and what was said of one unsaid.
                    if session.drawingEdit != nil { session.drawingEdit = nil }
                    if session.drawingNotice != nil { session.drawingNotice = nil }
                    let point = layout.sheet(value.startLocation)
                    // A dimension's figures lie over its view, and are
                    // what is meant by a press on them: one the drawing
                    // made for itself as much as one of its own.
                    if let id = sheet.dimension(at: point), let dimension = session.showing(drawing).dimension(id) {
                        grab = Grab(dimension: id, from: dimension.labelOffset)
                        session.drawingDimension = id
                        // Pressed again at once, its size opens for typing
                        // over, which changes the model: of a hole's
                        // callout, the size under the pointer.
                        let now = Date()
                        if let contents, !session.measuring, let last = lastPress, last.dimension == id,
                           now.timeIntervalSince(last.at) < Self.doubleClick {
                            lastPress = nil
                            session.beginDrawingEdit(dimension, part: sheet.figure(of: id, at: point), on: shown, in: contents)
                        } else {
                            lastPress = (id, now)
                        }
                    } else if let band = sheet.breakBand(at: point), let made = drawing.breakItem(band.id),
                              let view = drawing.view(band.view) {
                        // Near one of its lines, that end; between them,
                        // the whole of it.
                        let edge = 2.5, at = point[band.axis]
                        let nearLow = at < band.extent.low[band.axis] + edge
                        let nearHigh = at > band.extent.high[band.axis] - edge
                        // Which of its ends is at the low side of the view.
                        let lowIsFrom = drawing.sense(of: made.axis, across: band.axis, on: view) >= 0
                        var held = Grab(breakBand: band)
                        if nearLow != nearHigh {
                            held.movesFrom = nearLow == lowIsFrom
                            held.movesTo = !held.movesFrom
                        }
                        grab = held
                        session.drawingBreak = band.id
                    } else if let id = sheet.view(at: point), let view = drawing.view(id) {
                        grab = Grab(view: id, from: view.position)
                        session.drawingView = id
                    } else {
                        grab = Grab(pan: pan)
                    }
                }
                guard let held = grab else { return }
                if held.view != nil || held.dimension != nil || held.breakBand != nil {
                    let by = SIMD2(Double(value.translation.width), -Double(value.translation.height)) / layout.scale
                    grab?.by = by
                    // A section stays in line with the view it was cut on
                    // and carries its row, unless Command is down.
                    grab?.isFree = isFree
                    // One that has left its row comes back into it from
                    // near, which is felt, and stays in it from half as far
                    // again, so that it does not flicker at the edge.
                    let within = (held.inLine ? 9 : 6) / layout.scale
                    grab?.reach = within
                    if let view = held.view {
                        let inLine = !isFree && drawing.settles(view: view, at: held.from + by, within: within)
                        if inLine, !held.inLine { Haptics.alignment() }
                        grab?.inLine = inLine
                    }
                } else {
                    pan = CGSize(
                        width: held.pan.width + value.translation.width,
                        height: held.pan.height + value.translation.height
                    )
                }
            }
            .onEnded { value in
                defer { grab = nil }
                guard let held = grab else { return }
                let travel = hypot(value.translation.width, value.translation.height)
                if held.detail {
                    session.detailRelease(at: layout.sheet(value.location), change: change)
                } else if let hold = held.section {
                    session.sectionRelease(
                        hold, at: layout.sheet(value.location), dragged: travel > 3, in: shown,
                        reach: SectionReach(perPoint: 1 / layout.scale), change: change
                    )
                } else if let view = held.view {
                    if travel > 2 {
                        // Put by hand, the scale and every view are the
                        // drawing's own from here on, where they were.
                        let laid = session.showing(drawing)
                        change("Move View") {
                            $0.keepLayout(as: laid)
                            $0.move(view: view, to: held.from + held.by, freely: held.isFree, within: held.reach)
                        }
                    }
                } else if held.breakBand != nil {
                    if travel > 2 {
                        change("Move Break") { move(held, in: &$0) }
                    }
                } else if let id = held.dimension {
                    if travel > 2 {
                        let geometry = session.drawingGeometry
                        change("Move Dimension") { drawing in
                            // Moved by hand, they are all the drawing's
                            // own from here on.
                            drawing.ownDimensions(in: geometry)
                            guard let index = drawing.dimensions.firstIndex(where: { $0.id == id }) else { return }
                            drawing.dimensions[index].labelOffset = held.from + held.by
                        }
                    }
                } else if travel <= 2, session.measuring {
                    measure(at: layout.sheet(value.startLocation), layout: layout)
                } else if travel <= 2 {
                    session.drawingView = nil
                    session.drawingDimension = nil
                    session.drawingBreak = nil
                }
            }
    }

    /// How soon a second press has to follow the first to be a double-click.
    private static var doubleClick: TimeInterval {
        #if os(macOS)
        NSEvent.doubleClickInterval
        #else
        0.35
        #endif
    }

    /// A size being typed over: the field where its figures are; or, once
    /// typed, what was typed standing over them until the sheet is drawn
    /// again and says it.
    @ViewBuilder
    private func typing(_ shown: Drawing, sheet: SheetDrawing, layout: Layout, in contents: DocumentContents) -> some View {
        if let edit = session.drawingEdit, let dimension = shown.dimension(edit.dimension),
           let figure = contents.figure(edit.part, of: dimension, on: shown, in: session.drawingGeometry), figure.drives,
           let extent = extent(of: edit.part, of: edit.dimension, on: sheet) {
            SheetValueField(
                initial: shown.figures.entryText(of: figure),
                submit: { text in session.typeOver(figure, of: dimension.id, with: text, on: shown) },
                cancel: { session.drawingEdit = nil }
            )
            .environment(\.valueContext, ValueContext(contents: contents, feature: figure.feature, report: session.values))
            .position(layout.screen(extent.middle))
            .id(edit)
        } else if let typed = session.drawingTyped, session.isBuilding || session.isProjecting,
                  let extent = extent(of: typed.part, of: typed.dimension, on: sheet) {
            let box = layout.rect(extent.low, extent.high)
            Text(typed.text)
                .font(.system(size: max(9, 3.0 * layout.scale), weight: .medium, design: .monospaced))
                .foregroundStyle(Color(cgColor: pickedTint))
                .fixedSize()
                .padding(.horizontal, 3)
                .frame(minWidth: box.width, minHeight: box.height)
                .background(paper, in: RoundedRectangle(cornerRadius: 3))
                .position(x: box.midX, y: box.midY)
                .allowsHitTesting(false)
                .accessibilityLabel("Typed, being built: \(typed.text)")
        }
    }

    /// The room one of a dimension's sizes takes on the sheet: its own
    /// figures in a callout, or all the dimension's.
    private func extent(of part: DimensionFigure.Part, of dimension: UUID, on sheet: SheetDrawing) -> SheetDrawing.Extent? {
        sheet.figures[dimension]?.first { $0.part == part }?.extent ?? sheet.dimensions[dimension]
    }

    /// Command is down, which asks for nothing to catch or be brought into
    /// line.
    private var isFree: Bool {
        #if os(macOS)
        NSEvent.modifierFlags.contains(.command)
        #else
        false
        #endif
    }

    /// The edge of a view, or the corner of a body on it, under a place on
    /// the sheet, near enough to it on the screen to be meant.
    private func edge(at point: SIMD2<Double>, of drawing: Drawing, layout: Layout) -> (Drawing.View, ViewShape)? {
        let geometry = session.drawingGeometry
        for view in drawing.views where !view.isIsometric {
            let scale = drawing.scale(of: view)
            // Seven points of the screen, in the view's own millimeters.
            let reach = 7 / layout.scale / scale
            // Where it is on the view whole, through its breaks; in the
            // gap of one, on nothing.
            guard let at = drawing.inView(point, of: view, in: geometry) else { continue }
            // A corner before the edges that end at it.
            if let corner = geometry.corner(near: at, on: view, within: reach) {
                return (view, corner)
            }
            if let shape = geometry.shape(near: at, on: view.id, within: reach) {
                return (view, shape)
            }
        }
        return nil
    }

    /// A press while measuring: on an edge, it is picked, the second on
    /// the same view as the first; anywhere else, or with two picked
    /// already, it is where the dimension of what is picked goes.
    private func measure(at point: SIMD2<Double>, layout: Layout) {
        let under = edge(at: point, of: shown, layout: layout)
        if let (view, shape) = under, session.measured.count < 2,
           session.measured.isEmpty || session.measuredView == view.id {
            // A second press on the same edge is not a second edge.
            let again = session.measured.contains {
                $0.source == shape.source && $0.edge == shape.edge && $0.face == shape.face && $0.part == shape.part
                    && $0.corner == shape.corner
            }
            if !again {
                session.measured.append(shape)
                session.measuredView = view.id
            }
            return
        }
        guard !session.measured.isEmpty, let view = session.measuredView else { return }
        let picked = session.measured
        let geometry = session.drawingGeometry
        var placed = false
        change("Add Dimension") { drawing in
            drawing.ownDimensions(in: geometry)
            if let added = drawing.addDimension(of: picked, on: view, at: point, in: geometry) {
                session.drawingDimension = added.id
                placed = true
            }
        }
        session.measured = []
        // Its one dimension set down, the tool is put down, as a sketch's
        // tools are.
        if placed { session.measuring = false }
    }

    /// An edge as a path on the screen.
    private func outline(of shape: ViewShape, on view: Drawing.View, in drawing: Drawing, layout: Layout) -> Path {
        let geometry = session.drawingGeometry
        func screen(_ point: SIMD2<Double>) -> CGPoint { layout.screen(drawing.onSheet(point, of: view, in: geometry)) }
        // Where a point is shown at all: nowhere in a stretch a break
        // leaves out, where the edge's path lifts.
        let maps = drawing.breakMaps(of: view, in: geometry)
        let scale = drawing.scale(of: view)
        func trace(_ points: [SIMD2<Double>], into path: inout Path) {
            for run in maps.cut(points) {
                path.addLines(run.map { layout.screen(view.position + $0 * scale) })
            }
        }
        var path = Path()
        if shape.corner != nil {
            // A corner is a ring about its place, the same size at any zoom.
            let at = screen(shape.low)
            path.addEllipse(in: CGRect(x: at.x - 5, y: at.y - 5, width: 10, height: 10))
            return path
        }
        switch shape.form {
        case let .line(from, to):
            trace([from, to], into: &path)
        case let .circle(center, radius, start, sweep):
            let steps = 64
            trace((0...steps).map { step in
                let angle = start + sweep * Double(step) / Double(steps)
                return center + SIMD2(cos(angle), sin(angle)) * radius
            }, into: &path)
        case .other:
            let low = screen(shape.low), high = screen(shape.high)
            path.addRect(CGRect(
                x: min(low.x, high.x), y: min(low.y, high.y), width: abs(high.x - low.x), height: abs(high.y - low.y)
            ))
        }
        return path
    }

    /// Where a standard view is, or would go, and the room it takes.
    private func place(
        of projection: DrawingProjection, in drawing: Drawing, extents: SIMD3<Double>
    ) -> (middle: SIMD2<Double>, size: SIMD2<Double>) {
        let shown = drawing.view(showing: projection)
        let size = simd_max(drawing.size(of: projection, as: shown, extents: extents) * drawing.scale, SIMD2(repeating: 14))
        let middle = shown?.position
            ?? drawing.defaultPosition(of: projection, extents: extents)
        return (middle, size)
    }

    /// The standard views the sheet lacks, as empty boxes where they
    /// would go.
    private func ghosts(
        _ drawing: Drawing, extents: SIMD3<Double>, layout: Layout, in context: inout GraphicsContext
    ) {
        let color = Color(cgColor: ink).opacity(0.45)
        for projection in DrawingProjection.allCases where drawing.view(showing: projection) == nil {
            let (middle, size) = place(of: projection, in: drawing, extents: extents)
            let box = layout.rect(middle - size / 2, middle + size / 2)
            context.stroke(
                Path(roundedRect: box, cornerRadius: 3), with: .color(color),
                style: StrokeStyle(lineWidth: 1, dash: [5, 4])
            )
            context.draw(
                Text(drawing.title(of: projection)).font(.caption).foregroundStyle(color),
                at: CGPoint(x: box.midX, y: box.maxY + 10)
            )
        }
    }

    /// A button on each standard view: to add one the sheet lacks, in the
    /// middle of where it would go, or to take off one it has, at the
    /// view's corner. Front stays: the others are laid out about it.
    private func projectionButtons(
        _ drawing: Drawing, sheet: SheetDrawing, extents: SIMD3<Double>, layout: Layout
    ) -> some View {
        ForEach(DrawingProjection.allCases) { projection in
            let (middle, size) = place(of: projection, in: drawing, extents: extents)
            if let view = drawing.view(showing: projection) {
                if projection != .front {
                    let corner = sheet.extents[view.id].map { SIMD2($0.high.x, $0.high.y) } ?? middle + size / 2
                    Button {
                        change("Remove \(drawing.title(of: projection)) View") { $0.remove(view: view.id) }
                        if session.drawingView == view.id { session.drawingView = nil }
                    } label: {
                        Image(systemName: "minus.circle.fill").font(.system(size: 18))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.white, .red)
                    .help("Take the \(drawing.title(of: projection).lowercased()) view off the sheet")
                    .accessibilityLabel("Remove \(drawing.title(of: projection)) view")
                    .position(layout.screen(corner))
                }
            } else {
                Button {
                    change("Add \(drawing.title(of: projection)) View") { $0.add(projection, extents: extents) }
                } label: {
                    Image(systemName: "plus.circle.fill").font(.system(size: 22))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white, Color.accentColor)
                .help("Add the \(drawing.title(of: projection).lowercased()) view")
                .accessibilityLabel("Add \(drawing.title(of: projection)) view")
                .position(layout.screen(middle))
            }
        }
    }
}

extension DrawingSheetView {
    /// Arrows about Front that turn the part a quarter turn, so that
    /// another face is its Front: one at each side, which takes the face
    /// now at the front that way, and one at each top corner, which spins
    /// the part about the line of sight. The model does not move; the
    /// drawing looks at it from elsewhere, and Undo takes each turn back.
    private func turnButtons(
        _ drawing: Drawing, sheet: SheetDrawing, extents: SIMD3<Double>, layout: Layout
    ) -> some View {
        let front = drawing.view(showing: .front)
        let box: (low: SIMD2<Double>, high: SIMD2<Double>)? = front.map { view in
            if let extent = sheet.extents[view.id] { return (extent.low, extent.high) }
            let half = simd_max(drawing.size(of: .front, extents: extents) * drawing.scale, SIMD2(repeating: 14)) / 2
            return (view.position - half, view.position + half)
        }
        return ZStack {
            if let box {
                let low = layout.screen(box.low), high = layout.screen(box.high)
                let middle = CGPoint(x: (low.x + high.x) / 2, y: (low.y + high.y) / 2)
                // Clear of the lines, in the gap between Front and its neighbors.
                let out: CGFloat = 18
                ForEach(DrawingOrientation.Turn.allCases) { turn in
                    let place: CGPoint = switch turn {
                    case .up: CGPoint(x: middle.x, y: high.y - out)
                    case .down: CGPoint(x: middle.x, y: low.y + out)
                    case .left: CGPoint(x: low.x - out, y: middle.y)
                    case .right: CGPoint(x: high.x + out, y: middle.y)
                    case .counterclockwise: CGPoint(x: low.x - out, y: high.y - out)
                    case .clockwise: CGPoint(x: high.x + out, y: high.y - out)
                    }
                    Button {
                        change("\(turn.title)") { $0.turn(turn, extents: extents) }
                        // A section the turn may have taken off is no longer there to pick.
                        if drawing.view(session.drawingView)?.section != nil { session.drawingView = nil }
                    } label: {
                        Image(systemName: Self.symbol(of: turn)).font(.system(size: 20))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.white, Color.accentColor.opacity(0.85))
                    .help(Self.help(of: turn))
                    .accessibilityLabel("\(turn.title)")
                    .position(place)
                }
            }
        }
    }

    private static func symbol(of turn: DrawingOrientation.Turn) -> String {
        switch turn {
        case .up: "arrow.up.circle.fill"
        case .down: "arrow.down.circle.fill"
        case .left: "arrow.left.circle.fill"
        case .right: "arrow.right.circle.fill"
        case .counterclockwise: "arrow.counterclockwise.circle.fill"
        case .clockwise: "arrow.clockwise.circle.fill"
        }
    }

    private static func help(of turn: DrawingOrientation.Turn) -> String {
        switch turn {
        case .up: "Turn the part a quarter turn so that the face at the front goes to the top"
        case .down: "Turn the part a quarter turn so that the face at the front goes to the bottom"
        case .left: "Turn the part a quarter turn so that the face at the front goes to the left"
        case .right: "Turn the part a quarter turn so that the face at the front goes to the right"
        case .counterclockwise: "Spin the part a quarter turn counterclockwise, as Front sees it"
        case .clockwise: "Spin the part a quarter turn clockwise, as Front sees it"
        }
    }
}

#if os(iOS)
import UIKit

/// Two fingers slid over the sheet, or over a trackpad with the pointer on
/// it, which slide the sheet as they slide a page: by how far since the
/// last. With the pinch, which goes on zooming while they slide.
private struct TwoFingerPan: UIGestureRecognizerRepresentable {
    var moved: (CGSize) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.minimumNumberOfTouches = 2
        pan.maximumNumberOfTouches = 2
        // A trackpad's two-finger scroll on an iPad arrives as this pan.
        pan.allowedScrollTypesMask = .continuous
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        guard pan.state == .changed else { return }
        let by = pan.translation(in: pan.view)
        pan.setTranslation(.zero, in: pan.view)
        moved(CGSize(width: by.x, height: by.y))
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(
            _ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
        ) -> Bool { true }
    }
}
#endif

#if os(macOS)
import AppKit

/// Scrolling over a view, which SwiftUI has no gesture for: how far, whether
/// it is a zoom, and where the pointer is, from the view's top left.
///
/// A monitor, as the keys' catcher is, because the scroll is sent to
/// whatever is under the pointer, and that is the sheet's own SwiftUI view
/// and not one put behind it.
struct ScrollCatcher: NSViewRepresentable {
    var handle: (CGSize, Bool, CGPoint) -> Void

    func makeNSView(context: Context) -> CatcherView {
        let view = CatcherView()
        view.handle = handle
        return view
    }

    func updateNSView(_ view: CatcherView, context: Context) {
        view.handle = handle
    }

    final class CatcherView: NSView {
        var handle: ((CGSize, Bool, CGPoint) -> Void)?
        private var monitor: Any?

        override var isFlipped: Bool { true }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self, let window = self.window, event.window === window, window.attachedSheet == nil,
                      self.takes(event.locationInWindow) else { return event }
                let delta = CGSize(width: event.scrollingDeltaX, height: event.scrollingDeltaY)
                let zooms = !event.hasPreciseScrollingDeltas || event.modifierFlags.contains(.option)
                self.handle?(delta, zooms, self.convert(event.locationInWindow, from: nil))
                return nil
            }
        }

        /// Whether a scroll at a place in the window is this view's: over
        /// it, and not over something lying on it that scrolls for itself,
        /// as a list in a popover does. What this view is itself inside is
        /// not lying on it, and the window's columns are scroll views each
        /// of them: taking those for a list gave every scroll away, and
        /// two fingers slid nothing.
        func takes(_ locationInWindow: NSPoint) -> Bool {
            guard let window, bounds.contains(convert(locationInWindow, from: nil)) else { return false }
            var under = window.contentView?.hitTest(locationInWindow)
            while let view = under {
                if view is NSScrollView, !isDescendant(of: view) { return false }
                under = view.superview
            }
            return true
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            super.viewWillMove(toWindow: newWindow)
            if newWindow == nil, let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
        }
    }
}
#endif

/// How drawing the sheet's views is going, over the sheet: in the middle
/// while it has nothing on it yet, and along its foot while views already
/// drawn are drawn again. A view of its own, so that each step of it asks
/// for nothing else to be drawn again: neither the sheet, whose lines on a
/// big model are many, nor the inspector, whose form is laid out whole.
struct SheetStatus: View {
    var session: DocumentSession
    /// Whether the sheet has no lines yet.
    var isEmpty: Bool
    /// Whether the drawing has views to draw.
    var hasViews: Bool

    var body: some View {
        if isEmpty {
            Group {
                if session.isProjecting {
                    VStack(spacing: 8) {
                        ProgressView(value: session.drawingProgress).frame(width: 180)
                        Text("Drawing the views…").font(.callout).foregroundStyle(.secondary)
                        Button("Stop") { session.stopDrawing() }
                    }
                    .padding(14)
                } else if session.drawingIsStopped {
                    VStack(spacing: 8) {
                        Text("Drawing the views was stopped.").font(.callout).foregroundStyle(.secondary)
                        Button("Draw the Views") { session.resumeDrawing() }
                    }
                    .padding(14)
                } else if hasViews {
                    Text("Nothing to draw: the bodies this drawing was made of are gone or did not build.")
                        .font(.callout)
                        .padding(12)
                }
            }
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        } else {
            Group {
                if session.isProjecting {
                    HStack(spacing: 8) {
                        ProgressView(value: session.drawingProgress).frame(width: 120)
                        Text("Drawing the views…").font(.callout).foregroundStyle(.secondary)
                        Button("Stop Drawing the Views", systemImage: "xmark.circle.fill") { session.stopDrawing() }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(.regularMaterial, in: Capsule())
                } else if session.drawingIsStopped {
                    HStack(spacing: 8) {
                        Text("Views stopped").font(.callout).foregroundStyle(.secondary)
                        Button("Draw") { session.resumeDrawing() }.linkButtonStyle()
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(.regularMaterial, in: Capsule())
                }
            }
            .padding(.bottom, 14)
            .clearsPanels()
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
    }
}

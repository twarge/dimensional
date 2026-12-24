// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import SwiftUI

/// An open render, on the model's canvas: its frame, with what is outside
/// it dimmed, handles to drag the frame by, and under it the lock, the
/// shape and the size. The canvas under it goes on turning, sliding and
/// zooming; what is in the frame when it stops is the render.
///
/// Once the view has stopped the picture is made — drawn, or ray traced —
/// and faded in over the model, in the frame, where it shows exactly what
/// the model showed there. Any move of the view, or of the frame, drops
/// the picture at once: the model is back, and the picture is made again
/// when the view next stops. A locked render's view does not move.
///
/// A render opened again has its picture already: the canvas turns to the
/// render's view, and the picture is faded in over it as it arrives. Only
/// what is left of it to make is made.
struct RenderFrameView: View {
    var render: ExportRender
    var session: DocumentSession
    /// Changes the render as one step that Undo takes back.
    var change: (String, (inout ExportRender) -> Void) -> Void

    @Environment(\.toolbarClearance) private var clearance
    /// How far the canvas runs out under the panels at each side of this,
    /// which is laid on what is between them.
    @Environment(\.panelClearance) private var sides
    @Environment(\.footClearance) private var foot
    /// An iPhone held upright has the state of the picture under the rest
    /// of the caption: beside it, it would run under the rail.
    @Environment(\.phoneRoom) private var phone
    private var isUpright: Bool { phone == .upright }
    @Environment(\.displayScale) private var displayScale
    @State private var canvas = CGSize.zero
    /// The frame as a handle has dragged it, until the render has it.
    @State private var drag: (fraction: CGFloat, aspect: CGFloat)?
    /// The frame a drag under way began from.
    @State private var dragFrom: (fraction: CGFloat, aspect: CGFloat)?
    /// The shape there is a name for that a free frame in hand is caught
    /// by, and whether the frame is as far as its handle takes it: what
    /// the hand has been told of, so that it is told once.
    @State private var dragShape: CGFloat?
    @State private var dragStopped = false
    @State private var image: CGImage?
    /// Whether the picture is up, over the model.
    @State private var shows = false
    @State private var passes = 0
    @State private var isMaking = false
    /// The view has stopped, and the render is of it.
    @State private var isAtRest = false
    @State private var resting: Task<Void, Never>?
    @State private var hasSettled = false
    @State private var problem: String?

    private static let space = "render frame"
    /// How long the view has to be still before the picture is made.
    static let rest = Duration.milliseconds(350)
    /// The model going over to its picture.
    private static let fade = Animation.easeInOut(duration: 0.45)

    /// What decides where the frame lies: laid again when any of it changes.
    private struct Placing: Equatable {
        var render: UUID
        var opening: Int
        var size: CGSize
        var clearance: CGFloat
        var isBuilt: Bool
    }

    /// What the picture is of: made again when any of it changes.
    private struct Subject: Hashable {
        var key: String
        var model: UUID
        var isAtRest: Bool
        var across: Int
    }

    /// Where the canvas's camera is, which is all of the view that a
    /// picture follows.
    private struct Camera: Equatable {
        var turntable: [Float]
        var target: SIMD3<Float>?
        var zoom: Float
        var fitRadius: Float?
        var projection: Viewpoint.Projection
        var fieldOfView: Float

        init(_ view: Viewpoint) {
            turntable = [view.azimuth, view.elevation, view.roll]
            target = view.target
            zoom = view.zoom
            fitRadius = view.fitRadius
            projection = view.projection
            fieldOfView = view.fieldOfView
        }
    }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let fraction = drag?.fraction ?? session.renderFraction
            let aspect = drag?.aspect ?? render.aspect
            ZStack {
                if let fraction, size.width > 0, size.height > 0 {
                    let rect = RenderFrame.rect(fraction: fraction, aspect: aspect, in: size)
                    Dim(hole: rect, spread: sides, foot: foot)
                        .fill(.black.opacity(0.45), style: FillStyle(eoFill: true))
                        .allowsHitTesting(false)
                    if let image {
                        Image(decorative: image, scale: 1)
                            .resizable()
                            .frame(width: rect.width, height: rect.height)
                            .position(x: rect.midX, y: rect.midY)
                            .opacity(shows ? 1 : 0)
                            .allowsHitTesting(false)
                            .accessibilityLabel("\(render.title), \(render.summary)")
                    }
                    Rectangle()
                        .strokeBorder(.white.opacity(0.9), lineWidth: 1)
                        .frame(width: rect.width + 2, height: rect.height + 2)
                        .position(x: rect.midX, y: rect.midY)
                        .shadow(color: .black.opacity(0.6), radius: 1.5)
                        .allowsHitTesting(false)
                    if !render.isLocked {
                        ForEach(RenderFrame.Handle.allCases, id: \.self) { handle in
                            grip(handle, on: rect, in: size)
                        }
                    }
                    caption
                        .position(x: size.width / 2, y: min(rect.maxY + (isUpright ? 44 : 34), size.height - (isUpright ? 34 : 24)))
                }
            }
            .frame(width: size.width, height: size.height)
            .coordinateSpace(.named(Self.space))
            .onChange(
                of: Placing(
                    render: render.id, opening: session.renderOpenings, size: size, clearance: clearance,
                    isBuilt: session.hasBuilt && !session.model.bounds.isEmpty
                ),
                initial: true
            ) { old, new in
                canvas = new.size
                session.renderCanvas = new.size
                // Turned to a render that is opened, over a moment; put
                // where a window that changed shape now has it, at once.
                settle(animated: !hasSettled || old.opening != new.opening || old.isBuilt != new.isBuilt)
            }
        }
        // The canvas moved: by the hand, by the view cube, by a move of
        // the camera on its way somewhere.
        .onChange(of: Camera(session.viewpoint)) { moved() }
        // The render's own view changed from elsewhere — Undo, or its
        // projection in the inspector: the canvas goes to it.
        .onChange(of: Camera(render.viewpoint)) {
            guard let seen = seen(), !seen.isSameCamera(as: RenderPicture.viewpoint(of: render), in: session.model)
            else { return }
            settle(animated: true)
        }
        .onChange(of: render) { if dragFrom == nil { drag = nil } }
        .onChange(of: render.isLocked, initial: true) { session.holdsView = render.isLocked }
        .onChange(of: render.look, initial: true) { session.viewpoint.drawStyle = render.canvasStyle }
        .task(id: Subject(
            key: render.key, model: session.model.id, isAtRest: isAtRest && session.hasBuilt && !session.isBuiltCut,
            across: across
        )) { await make() }
        .onDisappear { resting?.cancel() }
    }

    /// How many pixels across the frame is on this screen: as many as the
    /// picture made for it has, and no more than the render does.
    private var across: Int {
        guard let fraction = session.renderFraction, canvas.height > 0 else { return 0 }
        let shown = fraction * canvas.height * render.aspect * displayScale
        return min(render.width, max(16, Int((shown / 8).rounded()) * 8))
    }

    /// The view through the frame, as the canvas has it now.
    private func seen() -> Viewpoint? {
        guard let fraction = session.renderFraction, !session.model.bounds.isEmpty else { return nil }
        return session.viewpoint.framed(fraction: Float(fraction), aspect: Float(render.aspect), in: session.model)
    }

    // MARK: Where the frame lies

    /// Turns the canvas to the render's view and lays the frame on it.
    private func settle(animated: Bool) {
        guard canvas.width > 0, canvas.height > 0, session.hasBuilt, !session.model.bounds.isEmpty else { return }
        hasSettled = true
        let opening = RenderFrame.opening(
            RenderPicture.viewpoint(of: render), aspect: render.aspect, in: canvas, clearance: clearance,
            model: session.model
        )
        // From a sheet, there is nothing for the view to be seen turning from.
        let atOnce = session.opensRenderAtOnce
        session.opensRenderAtOnce = false
        session.renderFraction = opening.fraction
        session.restingFieldOfView = opening.view.fieldOfView
        session.holdsView = render.isLocked
        // Exactly the shape the view was worked out for.
        session.viewpoint.aspect = opening.view.aspect
        session.glide(to: opening.view, duration: animated && !atOnce ? DocumentSession.sketchGlideDuration : 0)
        if atOnce { putKept(fades: false) }
        // Even if the canvas was there already, and nothing moved.
        moved()
    }

    /// Whether the canvas has come to the render's view, and stands there.
    private var isAtRender: Bool {
        guard session.viewGoal == nil, dragFrom == nil, let seen = seen() else { return false }
        return seen.isSameCamera(as: RenderPicture.viewpoint(of: render), in: session.model)
    }

    /// Puts up the picture the render had when it was last looked at, if it
    /// would be the same picture now, and says whether it did.
    @discardableResult
    private func putKept(fades: Bool = true) -> Bool {
        guard isAtRender, let kept = session.renderPictures[render.id], kept.isOf(render, session.model)
        else { return false }
        if image !== kept.image { image = kept.image }
        if !shows {
            if fades { withAnimation(Self.fade) { shows = true } } else { shows = true }
        }
        return true
    }

    /// The view moved: the model is what is looked at, and the picture
    /// waits for it to stop. Come to the render's own view, the picture it
    /// had there goes up without waiting.
    private func moved() {
        if !putKept(), shows {
            withAnimation(.easeOut(duration: 0.12)) { shows = false }
        }
        isAtRest = false
        resting?.cancel()
        resting = Task {
            // A glide that is held up for longer than this has not stopped:
            // the render would be given the view it had got to.
            repeat {
                try? await Task.sleep(for: Self.rest)
                guard !Task.isCancelled else { return }
            } while session.viewGoal != nil
            rested()
        }
    }

    /// The view has stopped. The render takes it — unless it is locked,
    /// and something turned the canvas all the same: then the canvas goes
    /// back to the render.
    private func rested() {
        guard dragFrom == nil, let seen = seen() else { return }
        if !seen.isSameCamera(as: RenderPicture.viewpoint(of: render), in: session.model) {
            guard !render.isLocked else { return settle(animated: true) }
            change("Change Render View") { $0.take(camera: seen) }
        }
        isAtRest = true
    }

    // MARK: The handles

    private func grip(_ handle: RenderFrame.Handle, on rect: CGRect, in size: CGSize) -> some View {
        Grip(handle: handle)
            .frame(width: 30, height: 30)
            .contentShape(Rectangle())
            #if os(macOS)
            .pointerStyle(.frameResize(position: handle.resizePosition))
            #endif
            .position(handle.point(on: rect))
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
                    .onChanged { value in
                        let from = dragFrom ?? (session.renderFraction ?? 0.7, render.aspect)
                        if dragFrom == nil {
                            dragFrom = from
                            moved()
                            // What it is against, or caught by, as it is
                            // taken hold of is not news to the hand.
                            dragStopped = RenderFrame.isStopped(
                                from, by: handle, isFree: render.ratio == nil, in: size, clearance: clearance
                            )
                            dragShape = render.ratio == nil
                                ? RenderFrame.caught(from, by: handle, holding: nil, in: size, clearance: clearance).shape : nil
                        }
                        // The handle goes as far as the pointer has, from where it was.
                        let began = handle.point(on: RenderFrame.rect(fraction: from.fraction, aspect: from.aspect, in: size))
                        let point = CGPoint(x: began.x + value.translation.width, y: began.y + value.translation.height)
                        let isFree = render.ratio == nil
                        var made = RenderFrame.dragged(
                            handle, to: point, from: from, isFree: isFree, in: size, clearance: clearance
                        )
                        // As far as it goes, which is felt on coming to it.
                        let stopped = RenderFrame.isStopped(made, by: handle, isFree: isFree, in: size, clearance: clearance)
                        if stopped, !dragStopped { Haptics.detent() }
                        dragStopped = stopped
                        // A free frame is caught by a shape there is a name
                        // for, which is felt too, unless the key that lets a
                        // drag go anywhere is down.
                        var shape: CGFloat?
                        if isFree, !DocumentView.dragsFreely {
                            (made, shape) = RenderFrame.caught(made, by: handle, holding: dragShape, in: size, clearance: clearance)
                        }
                        if let shape, shape != dragShape { Haptics.alignment() }
                        dragShape = shape
                        drag = made
                    }
                    .onEnded { _ in finishDrag() }
            )
            .accessibilityLabel("Frame handle")
    }

    /// The frame has been let go of: the render takes its shape, and the
    /// view through it.
    private func finishDrag() {
        defer {
            dragFrom = nil
            dragShape = nil
            dragStopped = false
        }
        guard let dragged = drag, let from = dragFrom, !session.model.bounds.isEmpty else {
            drag = nil
            return
        }
        var made = render
        if render.ratio == nil, abs(dragged.aspect - from.aspect) > 1e-6 {
            made.reshape(to: Double(dragged.aspect))
            // Free from here on, whatever its pixels happen to come to.
            made.isFreeform = true
        }
        // The frame is of the picture's shape, which whole pixels only come near.
        drag = (dragged.fraction, made.aspect)
        session.renderFraction = dragged.fraction
        made.take(camera: session.viewpoint.framed(
            fraction: Float(dragged.fraction), aspect: Float(made.aspect), in: session.model
        ))
        if made != render {
            change("Change Render Frame") { $0 = made }
        } else {
            drag = nil
        }
        isAtRest = true
    }

    // MARK: Under the frame

    /// The lock, the shape, the size, and how the picture is coming.
    private var caption: some View {
        VStack(spacing: 4) {
            settings
            if isUpright { status }
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.regularMaterial, in: isUpright ? AnyShape(RoundedRectangle(cornerRadius: 18)) : AnyShape(Capsule()))
        .fixedSize()
    }

    private var settings: some View {
        HStack(spacing: 10) {
            Button {
                change(render.isLocked ? "Unlock Render View" : "Lock Render View") { $0.isLocked.toggle() }
            } label: {
                Image(systemName: render.isLocked ? "lock.fill" : "lock.open")
                    .foregroundStyle(render.isLocked ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                    .frame(width: 18)
            }
            .buttonStyle(.borderless)
            .help(render.isLocked
                ? "The view is locked. Unlock it to turn, slide or zoom the view, or to drag the frame"
                : "Lock the view, so that nothing turns it or moves the frame")
            .accessibilityLabel(render.isLocked ? "Unlock View" : "Lock View")
            Divider().frame(height: 16)
            RenderShapeMenu(sizing: sizing)
            RenderPixelFields(sizing: sizing)
            if !isUpright {
                Divider().frame(height: 16)
                status
            }
        }
    }

    private var sizing: RenderSizing { RenderSizing(render: render, session: session, change: change) }

    @ViewBuilder
    private var status: some View {
        HStack(spacing: 6) {
            if let problem {
                Text(problem)
            } else if isMaking, !shows {
                ProgressView().controlSize(.small)
                Text(render.isRayTraced ? "Ray tracing…" : "Drawing…")
            } else if isMaking, render.isRayTraced {
                ProgressView(value: Double(passes), total: Double(RenderPicture.settled)).frame(width: 56)
                Text("Sharpening")
            } else {
                Text(render.look.title)
            }
        }
        .foregroundStyle(.secondary)
        .frame(minWidth: 96, alignment: isUpright ? .center : .leading)
    }

    // MARK: The picture

    private func make() async {
        // Not of a model still cut by the section there was when the render
        // was opened: the whole one is on its way, and the picture is of it.
        guard isAtRest, session.hasBuilt, !session.isBuiltCut, across > 0 else {
            isMaking = false
            return
        }
        let model = session.model
        let subject = render
        let setting = RenderPicture.setting
        problem = nil
        // As big as the frame is on this screen: the whole of it is made
        // for a file, by Save Picture and by an export.
        let scale = min(1, Double(across) / Double(subject.width))
        let width = RenderPicture.size(of: subject, scale: scale).width
        // The picture it had when it was last looked at.
        let kept = session.renderPictures[subject.id].flatMap { $0.isOf(subject, model) ? $0 : nil }
        putKept()
        passes = kept?.passes ?? 0
        if let kept, kept.isFinished, kept.image.width == width {
            isMaking = false
            return
        }
        isMaking = true
        defer { if !Task.isCancelled { isMaking = false } }
        do {
            if subject.isRayTraced {
                do {
                    let tracer: RayTracer
                    if let begun = session.renderTracing, begun.isOf(subject, model, width: width) {
                        tracer = begun.tracer
                    } else {
                        tracer = try RenderPicture.tracer(for: subject, of: model, scale: scale)
                        session.renderTracing = RenderTracing(
                            key: subject.key, model: model.id, setting: setting, tracer: tracer
                        )
                    }
                    // Up once its grain is fine enough to look at, and
                    // sharper from there on where it is; over one of
                    // another size, once it is as fine as that one.
                    let least = max(RenderPicture.presentable, kept?.passes ?? 0)
                    _ = try await RenderPicture.traced(by: tracer, passes: RenderPicture.settled) { made, count in
                        guard !Task.isCancelled else { return }
                        passes = count
                        guard count >= least else { return }
                        put(RenderShown(
                            key: subject.key, model: model.id, setting: setting, image: made, passes: count,
                            isFinished: count >= RenderPicture.settled
                        ), of: subject)
                    }
                    // Nothing more to go on to.
                    if !Task.isCancelled { session.renderTracing = nil }
                    return
                } catch is CancellationError {
                    return
                } catch {
                    session.status = "This \(isPhone ? "iPhone" : "Mac")'s graphics cannot ray trace: the render is drawn instead."
                }
            }
            let drawn = try await RenderPicture.drawn(subject, of: model, scale: scale)
            guard !Task.isCancelled else { return }
            put(RenderShown(key: subject.key, model: model.id, setting: setting, image: drawn), of: subject)
        } catch is CancellationError {
        } catch {
            problem = error.localizedDescription
        }
    }

    private func put(_ made: RenderShown, of subject: ExportRender) {
        image = made.image
        session.renderPictures[subject.id] = made
        if !shows { withAnimation(Self.fade) { shows = true } }
    }
}

/// Everything but a hole, for dimming what is outside a frame.
private struct Dim: Shape {
    var hole: CGRect
    /// How far past each side it goes, over what of the canvas is under
    /// the panels there.
    var spread: CGFloat = 0
    /// And past the foot, under an iPhone's home indicator.
    var foot: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        var path = Path(CGRect(
            x: rect.minX - spread, y: rect.minY, width: rect.width + 2 * spread, height: rect.height + foot
        ))
        path.addRect(hole)
        return path
    }
}

/// A handle of the frame: a bracket at a corner, a bar at a side.
private struct Grip: View {
    var handle: RenderFrame.Handle

    var body: some View {
        Canvas { context, size in
            let middle = CGPoint(x: size.width / 2, y: size.height / 2)
            let place = handle.place
            var path = Path()
            if handle.isCorner {
                // Two arms, back along the frame's sides from its corner.
                path.move(to: CGPoint(x: middle.x - place.x * 11, y: middle.y))
                path.addLine(to: middle)
                path.addLine(to: CGPoint(x: middle.x, y: middle.y - place.y * 11))
            } else if handle.movesAcross {
                path.move(to: CGPoint(x: middle.x, y: middle.y - 9))
                path.addLine(to: CGPoint(x: middle.x, y: middle.y + 9))
            } else {
                path.move(to: CGPoint(x: middle.x - 9, y: middle.y))
                path.addLine(to: CGPoint(x: middle.x + 9, y: middle.y))
            }
            let line = StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round)
            context.stroke(path, with: .color(.black.opacity(0.35)), style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
            context.stroke(path, with: .color(.white), style: line)
        }
    }
}

#if os(macOS)
extension RenderFrame.Handle {
    var resizePosition: FrameResizePosition {
        switch self {
        case .topLeading: .topLeading
        case .top: .top
        case .topTrailing: .topTrailing
        case .leading: .leading
        case .trailing: .trailing
        case .bottomLeading: .bottomLeading
        case .bottom: .bottom
        case .bottomTrailing: .bottomTrailing
        }
    }
}
#endif

/// What changes a render's shape and size: for the controls under its
/// frame, and for the inspector's.
@MainActor
struct RenderSizing {
    var render: ExportRender
    var session: DocumentSession
    var change: (String, (inout ExportRender) -> Void) -> Void

    /// The ratio its picture is held to; none while its frame is free.
    var ratio: Binding<RenderRatio?> {
        Binding(
            get: { render.ratio },
            set: { ratio in
                guard ratio != render.ratio || (ratio == nil && !render.isFreeform) else { return }
                change("Change Render Shape") { made in
                    session.reshape(&made) { made in
                        if let ratio { made.hold(to: ratio) } else { made.isFreeform = true }
                    }
                }
            }
        )
    }

    /// Taller than it is wide.
    var isUpright: Binding<Bool> {
        Binding(
            get: { render.isUpright },
            set: { upright in
                guard upright != render.isUpright else { return }
                change("Turn Render on Its Side") { made in
                    session.reshape(&made) { ($0.width, $0.height) = ($0.height, $0.width) }
                }
            }
        )
    }

    /// Pixels across; those down follow, to keep its shape.
    var across: Binding<Int> {
        Binding(
            get: { render.width },
            set: { pixels in
                guard pixels != render.width else { return }
                change("Change Render Size") { $0.resize(across: pixels) }
            }
        )
    }

    /// Pixels down; those across follow.
    var down: Binding<Int> {
        Binding(
            get: { render.height },
            set: { pixels in
                guard pixels != render.height else { return }
                change("Change Render Size") { $0.resize(down: pixels) }
            }
        )
    }
}

/// The shape of a render's picture, as a menu: free, or one of the ratios,
/// and which way up.
struct RenderShapeMenu: View {
    var sizing: RenderSizing

    var body: some View {
        let render = sizing.render
        Menu {
            Picker("Aspect Ratio", selection: sizing.ratio) {
                Text("Free").tag(RenderRatio?.none)
                ForEach(RenderRatio.allCases) { Text($0.title).tag(RenderRatio?.some($0)) }
            }
            .pickerStyle(.inline)
            Divider()
            Picker("Which Way Up", selection: sizing.isUpright) {
                Text("Landscape").tag(false)
                Text("Portrait").tag(true)
            }
            .pickerStyle(.inline)
            .disabled(render.width == render.height)
        } label: {
            Text(render.ratio?.title ?? "Free").monospacedDigit()
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("The shape of the picture: held to a ratio, or free to be whatever its frame is dragged to")
        .accessibilityLabel("Aspect Ratio")
    }
}

/// The size of a render's picture in pixels, across and down: either is
/// typed, and the other follows to keep its shape.
struct RenderPixelFields: View {
    var sizing: RenderSizing

    var body: some View {
        HStack(spacing: 4) {
            TextField("Across", value: sizing.across, format: .number.grouping(.never))
                .numberEntry(calculates: false)
                .frame(width: isPhone ? 64 : 50)
                .accessibilityLabel("Pixels across")
            Text("×").foregroundStyle(.secondary)
            TextField("Down", value: sizing.down, format: .number.grouping(.never))
                .numberEntry(calculates: false)
                .frame(width: isPhone ? 64 : 50)
                .accessibilityLabel("Pixels down")
        }
        .multilineTextAlignment(.trailing)
        .labelsHidden()
        .textFieldStyle(.roundedBorder)
        .help("Pixels across and down. Typing one changes the other, to keep the picture's shape")
    }
}

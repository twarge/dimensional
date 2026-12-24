// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import SwiftUI

#if os(macOS)
import AppKit
import RealityKit
#else
import UIKit
import UIKit.UIGestureRecognizerSubclass
#endif

/// What the pointer, the trackpad or the fingers asked the canvas to do, in
/// terms that mean the same on a Mac and on an iPad.
///
/// The canvas reacts to these and nothing else; turning events into them is
/// each platform's backing view's job (`CanvasInputLayer`). That keeps the
/// camera and picking logic in one place, and is what lets a touch
/// implementation drop in behind the same vocabulary.
enum CanvasGesture: Equatable {
    /// Turning the view: the translation since the gesture began, in points.
    /// Measured from the start; `OrbitDrag` takes it a step at a time.
    /// `coasting` is the turn a trackpad goes on giving after two fingers
    /// have lifted, which no hand is steering.
    case orbit(CGSize, ended: Bool, coasting: Bool = false)
    /// The primary button held and moved, on a Mac: the translation since
    /// it went down, with the modifier keys held. It moves whatever the
    /// press landed on — a handle, a piece of a sketch — and otherwise
    /// draws a lasso round what is to be selected.
    case drag(CGSize, modifiers: CanvasModifiers, ended: Bool)
    /// A drag taken back, having got this far: a second finger has landed to
    /// move the view, or the system wants the first for something else. What
    /// it was moving goes back to where it was.
    case putBack(CGSize)
    /// Sliding the view, by this much since the last report, in points. The
    /// content follows: the sign is the direction the fingers or pointer went.
    case pan(CGSize)
    /// A fractional change in distance — positive moves the camera closer —
    /// about a point on screen, which stays where it is.
    case zoom(Double, at: CGPoint)
    /// Fingers on a touch screen, since the last report: what was under the
    /// one point is under the other, and this many times the size.
    case carry(from: CGPoint, to: CGPoint, scale: Double)
    /// A press that did not travel, where it landed, with the modifier keys
    /// held and how many in a row it is — two for the second click of a
    /// double-click.
    case tap(CGPoint, modifiers: CanvasModifiers, count: Int)
    /// The button went down here. A Mac reports it, ahead of whichever of a
    /// tap or an orbit the press turns out to be, so the canvas can decide
    /// what a drag from this spot would mean.
    case press(CGPoint)
    /// Where the pointer is resting; nil once it leaves the canvas or is over
    /// a control on top of it. Only a device with a pointer reports it.
    case hover(CGPoint?)
    /// Turning the view about the line of sight, by this much since the
    /// last report, in radians: two fingers twisted on a trackpad.
    case roll(Double)
    /// Everything brought into view: a trackpad's two-finger double tap.
    case fit
    /// The side of an Apple Pencil double-tapped, on an iPad or through
    /// Sidecar, or the Pencil squeezed: what that is set to do, and where
    /// the tip is, if it is near enough to say.
    case pencil(PencilAction, at: CGPoint?)
    /// A secondary click that did not travel, on a Mac, or a finger held
    /// still on an iPad: where it landed, for the menu of what is there.
    case secondaryTap(CGPoint)
}

/// What a double tap on an Apple Pencil's side, or a squeeze of it, asks for.
enum PencilAction: Equatable {
    /// The eraser, or what was in hand before it.
    case erase
    /// The tool in hand put down for the last one, and back.
    case swap
    /// The palette of what can be done where the tip is.
    case palette

    #if canImport(UIKit)
    /// As Apple Pencil in the system's Settings has it; nil where that is
    /// nothing, or something the system does itself.
    init?(_ preferred: UIPencilPreferredAction) {
        switch preferred {
        case .switchEraser: self = .erase
        case .switchPrevious: self = .swap
        case .showColorPalette, .showInkAttributes, .showContextualPalette: self = .palette
        case .ignore, .runSystemShortcut: return nil
        @unknown default: return nil
        }
    }
    #endif
}

/// What a finger that lands on the canvas takes hold of, and drags in place
/// of the view.
enum FingerHold {
    /// A handle: a tool's arrow, the gizmo, a point of a sketch.
    case handle
    /// A part, which has a menu too for a finger held still on it.
    case part
}

/// Modifier keys held during a gesture.
struct CanvasModifiers: OptionSet, Equatable {
    let rawValue: Int
    static let shift = CanvasModifiers(rawValue: 1 << 0)
    static let command = CanvasModifiers(rawValue: 1 << 1)
    static let option = CanvasModifiers(rawValue: 1 << 2)
    static let control = CanvasModifiers(rawValue: 1 << 3)

    /// Shift or Command on a click adds what is under it to the selection,
    /// or takes it out if it was there already, as a Mac's lists do with
    /// Command; on a rectangle or a lasso, adds what it holds.
    var extendsSelection: Bool { !intersection([.shift, .command]).isEmpty }
    /// Option on a click on the model picks the whole body struck rather
    /// than its face, a double-click being taken by changing the feature
    /// that made the face. With Shift or Command as well, the body is
    /// added, or taken out.
    var picksBody: Bool { contains(.option) }
}

/// A transparent layer over the canvas that owns the canvas's input and
/// reports it as `CanvasGesture`s.
///
/// It sits on top of the RealityView, so the events are its own by ordinary
/// hit testing: controls drawn over the canvas — the sketch bar — sit above it
/// and take their own clicks first, and nothing in any other window is ever
/// seen. `ignoring` is a second line of defense for exactly that: a rectangle,
/// in the layer's coordinates, whose events are left to whatever is under them.
struct CanvasInputLayer: View {
    var ignoring: CGRect = .zero
    /// While a sketch tool is drawing, on a touch screen: one finger dragging
    /// is the pointer, and does not slide the view. A finger has no hover, so the rubber band
    /// and the snap marker follow it while it is down, and lifting it places
    /// the point where it is — tap to place a point, or drag to see where it
    /// will go first. Two fingers still slide and zoom. A Mac ignores this: its
    /// pointer hovers.
    var dragTracksPointer = false
    /// Whether a finger held still on an iPad asks for a menu. Only while
    /// something wants one: otherwise a finger rested before it moves the
    /// view would move nothing.
    var holdsForMenu = false
    /// What a finger that lands here takes hold of, as a Pencil does; nil
    /// where it slides the view.
    var fingerHolds: ((CGPoint) -> FingerHold?)?
    var handler: (CanvasGesture) -> Void

    var body: some View {
        CanvasInputRepresentable(
            ignoring: ignoring, dragTracksPointer: dragTracksPointer, holdsForMenu: holdsForMenu,
            fingerHolds: fingerHolds, handler: handler
        )
    }
}

#if os(macOS)

private struct CanvasInputRepresentable: NSViewRepresentable {
    var ignoring: CGRect
    var dragTracksPointer: Bool
    var holdsForMenu: Bool
    var fingerHolds: ((CGPoint) -> FingerHold?)?
    var handler: (CanvasGesture) -> Void

    func makeNSView(context: Context) -> CanvasInputView {
        let view = CanvasInputView()
        view.handler = handler
        view.ignoring = ignoring
        view.dragTracksPointer = dragTracksPointer
        return view
    }

    func updateNSView(_ view: CanvasInputView, context: Context) {
        view.handler = handler
        view.ignoring = ignoring
        view.dragTracksPointer = dragTracksPointer
    }
}

/// The Mac's backing view: mouse, trackpad and scroll wheel, by overriding the
/// event methods of a view that receives them by right.
final class CanvasInputView: NSView {
    var handler: ((CanvasGesture) -> Void)?
    var ignoring: CGRect = .zero
    /// A sketch tool is drawing. A mouse is unaffected. A pen is — an Apple
    /// Pencil on an iPad that is this Mac's display through Sidecar, or a
    /// tablet's: its tip seldom lands and lifts without traveling, so
    /// while it is down it is the pointer, and where it lifts is the click.
    var dragTracksPointer = false
    /// The press under way is such a pen's.
    private var penTracks = false

    /// Whether an event came from a pen rather than a mouse or trackpad.
    private static func isPen(_ event: NSEvent) -> Bool {
        event.subtype == .tabletPoint
    }

    /// Where the button went down, to tell a click from the start of a drag.
    private var downAt: CGPoint?
    /// The last drag position, for a pan's step-by-step report.
    private var lastDrag: CGPoint?
    private enum Drag { case select, orbit, pan }
    private var drag: Drag?

    /// Matches SwiftUI's coordinate space, so a reported point can be used
    /// against the view's size without flipping it first.
    override var isFlipped: Bool { true }

    /// The click that brings the window forward also picks, as it did when a
    /// window-wide monitor saw every click.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        guard bounds.contains(local), !ignoring.contains(local) else { return nil }
        return self
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(
            rect: .zero,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self
        ))
    }

    private func location(of event: NSEvent) -> CGPoint {
        convert(event.locationInWindow, from: nil)
    }

    private static func modifiers(of event: NSEvent) -> CanvasModifiers {
        var modifiers = CanvasModifiers()
        if event.modifierFlags.contains(.shift) { modifiers.insert(.shift) }
        if event.modifierFlags.contains(.command) { modifiers.insert(.command) }
        if event.modifierFlags.contains(.option) { modifiers.insert(.option) }
        if event.modifierFlags.contains(.control) { modifiers.insert(.control) }
        return modifiers
    }

    /// The canvas takes the keyboard when it is clicked: back from the
    /// values' text or a field, so that its keys are the canvas's again
    /// (`KeyCatcher`, `CanvasKeyboardBadge`).
    override var acceptsFirstResponder: Bool { true }

    /// Watches who has the keyboard, for RealityKit's view under this one.
    private var responderWatch: NSKeyValueObservation?

    /// RealityKit's view under this one takes the keyboard when the window
    /// opens, and Tab stops on it on its way round the window, with nothing
    /// to show or do there. It is handed on: to this view, whose keys are
    /// the canvas's and whose ring says it has them; or, when Shift-Tab
    /// came to it from this view, to whatever is before it.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        responderWatch = window?.observe(\.firstResponder, options: [.old, .new]) { [weak self] _, change in
            let cameFromCanvas = (change.oldValue ?? nil) === self
            DispatchQueue.main.async { [weak self] in
                guard let self, let window = self.window, let under = window.firstResponder as? ARView else { return }
                if cameFromCanvas {
                    window.selectKeyView(preceding: under)
                } else {
                    window.makeFirstResponder(self)
                }
            }
        }
    }

    private func takeKeyboard() {
        if let window, window.firstResponder !== self { window.makeFirstResponder(self) }
    }

    override func mouseDown(with event: NSEvent) {
        takeKeyboard()
        downAt = location(of: event)
        lastDrag = downAt
        drag = nil
        penTracks = dragTracksPointer && Self.isPen(event)
        if penTracks {
            reportHover(at: location(of: event))
            return
        }
        if let downAt { handler?(.press(downAt)) }
    }

    /// A drag with the primary button belongs to what is under it, or draws
    /// a lasso. It begins once the pointer has moved a point, and is
    /// measured from where the button went down.
    override func mouseDragged(with event: NSEvent) {
        if penTracks {
            reportHover(at: location(of: event))
            return
        }
        dragged(with: event, as: .select)
    }

    override func mouseUp(with event: NSEvent) {
        let point = location(of: event)
        if penTracks {
            penTracks = false
            downAt = nil
            lastDrag = nil
            drag = nil
            if bounds.contains(point), !ignoring.contains(point) {
                handler?(.tap(point, modifiers: Self.modifiers(of: event), count: 1))
            }
            reportHover(at: point)
            return
        }
        released(with: event)
        // A click is a press that did not travel. Anything further is a drag,
        // and the canvas has already answered it. A pen's tip wanders more
        // than a button's click does.
        if let downAt, hypot(point.x - downAt.x, point.y - downAt.y) < (Self.isPen(event) ? 6 : 3) {
            handler?(.tap(point, modifiers: Self.modifiers(of: event), count: event.clickCount))
        }
        downAt = nil
        lastDrag = nil
        drag = nil
        reportHover(at: point)
    }

    /// The secondary button turns the view, and slides it with Shift held
    /// as the drag starts: a mouse's way to what two fingers do on a
    /// trackpad.
    override func rightMouseDown(with event: NSEvent) {
        takeKeyboard()
        downAt = location(of: event)
        lastDrag = downAt
        drag = nil
    }

    override func rightMouseDragged(with event: NSEvent) {
        dragged(with: event, as: event.modifierFlags.contains(.shift) ? .pan : .orbit)
    }

    override func rightMouseUp(with event: NSEvent) {
        let point = location(of: event)
        // One that turned nothing asks for the menu of what it is on.
        if drag == nil, let downAt, hypot(point.x - downAt.x, point.y - downAt.y) < 3,
           bounds.contains(point), !ignoring.contains(point) {
            handler?(.secondaryTap(point))
        }
        released(with: event)
        downAt = nil
        lastDrag = nil
        drag = nil
    }

    /// A modifier key going down or coming up in the middle of a drag with
    /// the primary button changes what the drag asks, where one changes it
    /// (the key that lets a handle go anywhere): the drag is told again
    /// where it is, and reads the keys as they are now.
    override func flagsChanged(with event: NSEvent) {
        super.flagsChanged(with: event)
        guard drag == .select, let downAt, let lastDrag else { return }
        let traveled = CGSize(width: lastDrag.x - downAt.x, height: lastDrag.y - downAt.y)
        handler?(.drag(traveled, modifiers: Self.modifiers(of: event), ended: false))
    }

    /// The middle button slides the view.
    override func otherMouseDown(with event: NSEvent) {
        takeKeyboard()
        downAt = location(of: event)
        lastDrag = downAt
        drag = nil
    }

    override func otherMouseDragged(with event: NSEvent) {
        dragged(with: event, as: .pan)
    }

    override func otherMouseUp(with event: NSEvent) {
        downAt = nil
        lastDrag = nil
        drag = nil
    }

    private func dragged(with event: NSEvent, as kind: Drag) {
        guard let downAt else { return }
        let point = location(of: event)
        if drag == nil {
            guard hypot(point.x - downAt.x, point.y - downAt.y) >= 1 else { return }
            drag = kind
        }
        let traveled = CGSize(width: point.x - downAt.x, height: point.y - downAt.y)
        switch drag {
        case .select:
            handler?(.drag(traveled, modifiers: Self.modifiers(of: event), ended: false))
        case .orbit:
            handler?(.orbit(traveled, ended: false))
        case .pan:
            let last = lastDrag ?? downAt
            handler?(.pan(CGSize(width: point.x - last.x, height: point.y - last.y)))
        case nil:
            break
        }
        lastDrag = point
    }

    /// The button coming up ends a drag where it is.
    private func released(with event: NSEvent) {
        guard let downAt else { return }
        let point = location(of: event)
        let traveled = CGSize(width: point.x - downAt.x, height: point.y - downAt.y)
        switch drag {
        case .select: handler?(.drag(traveled, modifiers: Self.modifiers(of: event), ended: true))
        case .orbit: handler?(.orbit(traveled, ended: true))
        case .pan, nil: break
        }
    }

    override func mouseMoved(with event: NSEvent) {
        reportHover(at: location(of: event))
    }

    override func mouseExited(with event: NSEvent) {
        handler?(.hover(nil))
    }

    private func reportHover(at point: CGPoint) {
        handler?(.hover(bounds.contains(point) && !ignoring.contains(point) ? point : nil))
    }

    /// Two fingers turn the view, and with Shift held they slide it; a pinch
    /// zooms. A mouse has no pinch, so its wheel keeps zooming —
    /// `hasPreciseScrollingDeltas` tells them apart. Option is the escape
    /// hatch: it zooms from the trackpad too, for anyone who would rather
    /// not pinch.
    override func scrollWheel(with event: NSEvent) {
        guard event.hasPreciseScrollingDeltas, !event.modifierFlags.contains(.option) else {
            handler?(.zoom(event.scrollingDeltaY * 0.01, at: location(of: event)))
            return
        }
        let delta = CGSize(width: event.scrollingDeltaX, height: event.scrollingDeltaY)
        if event.modifierFlags.contains(.shift) {
            // Scroll deltas already carry the system's scroll direction, so
            // the content follows the fingers without inverting anything.
            endScrollOrbit()
            handler?(.pan(delta))
            return
        }
        // An orbit is reported from where it began, so the scroll's steps
        // are summed. The fingers lifting ends one; the coasting that
        // follows is another, starting from where the first left the view.
        if event.phase == .began || event.momentumPhase == .began { endScrollOrbit() }
        coasts = !event.momentumPhase.isEmpty
        // Half a drag's turn for the same travel: two fingers cover the
        // trackpad faster than a pointer covers the screen.
        let total = CGSize(
            width: (scrolled?.width ?? 0) + delta.width * 0.5, height: (scrolled?.height ?? 0) + delta.height * 0.5
        )
        scrolled = total
        handler?(.orbit(total, ended: false, coasting: coasts))
        if !event.phase.intersection([.ended, .cancelled]).isEmpty || event.momentumPhase == .ended {
            endScrollOrbit()
        }
    }

    /// How far a two-finger turn has gone since it began, and whether it is
    /// the coasting after the fingers lifted.
    private var scrolled: CGSize?
    private var coasts = false

    private func endScrollOrbit() {
        guard let scrolled else { return }
        handler?(.orbit(scrolled, ended: true, coasting: coasts))
        self.scrolled = nil
    }

    override func magnify(with event: NSEvent) {
        handler?(.zoom(event.magnification, at: location(of: event)))
    }

    /// Two fingers twisted roll the view about the line of sight.
    override func rotate(with event: NSEvent) {
        handler?(.roll(Double(event.rotation) * .pi / 180))
    }

    /// A two-finger double tap brings everything into view.
    override func smartMagnify(with event: NSEvent) {
        handler?(.fit)
    }

    /// The side of an Apple Pencil double-tapped, through Sidecar.
    override func changeMode(with event: NSEvent) {
        handler?(.pencil(.erase, at: nil))
    }
}

#else

// The touch half, in the same vocabulary as the Mac's view. One finger drags
// the part or the handle it lands on, and elsewhere slides the view; two turn
// it, or hold it and zoom; and either becomes the other as a finger lands or
// lifts (`FingerDrag`). While a sketch tool draws, one
// finger is the pointer instead (`dragTracksPointer`). A tap picks.
//
// A trackpad or a mouse on an iPad does what it does on a Mac
// (`CanvasInputView`), but for the two-finger double tap, which iPadOS does
// not tell an app of.
//
// Every finger's tap is reported as a single one. The only thing a click count means
// to the canvas is the Mac's double-click that ends a polyline, and on a
// touch screen the second tap of a double tap would first land as a point of
// its own; the sketch bar's Step Back ends a polyline instead.

private struct CanvasInputRepresentable: UIViewRepresentable {
    var ignoring: CGRect
    var dragTracksPointer: Bool
    var holdsForMenu: Bool
    var fingerHolds: ((CGPoint) -> FingerHold?)?
    var handler: (CanvasGesture) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        // Otherwise it is told of one finger and no more.
        view.isMultipleTouchEnabled = true
        context.coordinator.install(on: view)
        context.coordinator.handler = handler
        context.coordinator.fingerHolds = fingerHolds
        context.coordinator.ignoring = ignoring
        context.coordinator.dragTracksPointer = dragTracksPointer
        context.coordinator.holdsForMenu = holdsForMenu
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        context.coordinator.handler = handler
        context.coordinator.fingerHolds = fingerHolds
        context.coordinator.ignoring = ignoring
        context.coordinator.dragTracksPointer = dragTracksPointer
        context.coordinator.holdsForMenu = holdsForMenu
    }

    static func dismantleUIView(_ view: UIView, coordinator: Coordinator) { coordinator.uninstall() }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var handler: ((CanvasGesture) -> Void)?
        var ignoring: CGRect = .zero
        var dragTracksPointer = false {
            didSet { hold?.isEnabled = holdsForMenu && !dragTracksPointer }
        }
        /// A finger held still asks for a menu; not while it is drawing,
        /// where resting before moving is part of placing a point.
        var holdsForMenu = false {
            didSet { hold?.isEnabled = holdsForMenu && !dragTracksPointer }
        }
        private var hold: UILongPressGestureRecognizer?
        /// What a finger landing at a point takes hold of.
        var fingerHolds: ((CGPoint) -> FingerHold?)?
        private weak var fingers: UIGestureRecognizer?
        /// Whether the Pencil's drag under way is the pointer — decided when
        /// it begins, so a tool changed mid-drag does not turn half a drag
        /// into the other.
        private var tracking = false
        /// Where the Pencil's tip or the pointer's button came down. A pan is
        /// told of only once it has gone some way, and what it has gone by
        /// then does not say from where: further off than a press reaches.
        private var landed: CGPoint = .zero
        /// What the pointer's button, or two fingers on the trackpad, began
        /// doing, by the button and the keys held then.
        private enum Drag { case select, orbit, pan, zoom }
        private var dragging = Drag.select
        private var scrolling = Drag.orbit
        private var lastDrag: CGPoint = .zero
        private var lastScroll: CGPoint = .zero
        private var coast: Coast?
        /// The pointer's last click, for how many in a row the next one is.
        private var lastClick: (at: CGPoint, time: TimeInterval, count: Int)?

        func install(on view: UIView) {
            func types(_ types: UITouch.TouchType...) -> [NSNumber] { types.map { NSNumber(value: $0.rawValue) } }

            // Fingers move the view, but for one that lands on something to
            // drag. An Apple Pencil never does: it is the pointer, as a
            // mouse's primary button is on a Mac.
            let fingers = FingerRecognizer(target: nil, action: nil)
            fingers.allowedTouchTypes = types(.direct)
            fingers.makesPoints = { [weak self] in self?.dragTracksPointer ?? false }
            fingers.holds = { [weak self] in self?.fingerHolds?($0) != nil }
            fingers.onStep = { [weak self] in self?.take($0) }
            fingers.onLand = { [weak self] in self?.stopCoasting() }
            self.fingers = fingers
            let pencil = UIPanGestureRecognizer(target: self, action: #selector(pencil(_:)))
            pencil.maximumNumberOfTouches = 1
            pencil.allowedTouchTypes = types(.pencil)
            // A double tap on the Pencil's side, or a squeeze of it.
            view.addInteraction(UIPencilInteraction(delegate: self))
            let tap = UITapGestureRecognizer(target: self, action: #selector(tap(_:)))
            tap.allowedTouchTypes = types(.direct, .pencil)
            let hold = UILongPressGestureRecognizer(target: self, action: #selector(hold(_:)))
            hold.allowedTouchTypes = types(.direct, .pencil)
            hold.isEnabled = holdsForMenu && !dragTracksPointer
            self.hold = hold

            // A trackpad or a mouse.
            let hover = UIHoverGestureRecognizer(target: self, action: #selector(hover(_:)))
            let click = UITapGestureRecognizer(target: self, action: #selector(click(_:)))
            click.allowedTouchTypes = types(.indirectPointer)
            let secondary = UITapGestureRecognizer(target: self, action: #selector(secondaryClick(_:)))
            secondary.allowedTouchTypes = types(.indirectPointer)
            secondary.buttonMaskRequired = .secondary
            let drag = UIPanGestureRecognizer(target: self, action: #selector(drag(_:)))
            drag.allowedTouchTypes = types(.indirectPointer)
            let scroll = UIPanGestureRecognizer(target: self, action: #selector(scroll(_:)))
            scroll.allowedTouchTypes = []
            scroll.allowedScrollTypesMask = .continuous
            let wheel = UIPanGestureRecognizer(target: self, action: #selector(wheel(_:)))
            wheel.allowedTouchTypes = []
            wheel.allowedScrollTypesMask = .discrete
            let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinch(_:)))
            pinch.allowedTouchTypes = types(.indirectPointer)
            let twist = UIRotationGestureRecognizer(target: self, action: #selector(twist(_:)))
            twist.allowedTouchTypes = types(.indirectPointer)

            let all: [UIGestureRecognizer] = [
                fingers, pencil, tap, hold, hover, click, secondary, drag, scroll, wheel, pinch, twist,
            ]
            for recognizer in all {
                recognizer.delegate = self
                view.addGestureRecognizer(recognizer)
            }
        }

        /// The view is going away.
        func uninstall() { stopCoasting() }

        @objc private func hold(_ recognizer: UILongPressGestureRecognizer) {
            guard recognizer.state == .began else { return }
            // The finger has done what it came for: moved before it lifts, it
            // drags nothing out from under the menu.
            fingers?.isEnabled = false
            fingers?.isEnabled = true
            handler?(.secondaryTap(recognizer.location(in: recognizer.view)))
        }

        private func take(_ step: FingerDrag.Step) {
            func at(_ point: SIMD2<Double>) -> CGPoint { CGPoint(x: point.x, y: point.y) }
            func by(_ gone: SIMD2<Double>) -> CGSize { CGSize(width: gone.x, height: gone.y) }
            switch step {
            case let .orbit(gone, ended):
                handler?(.orbit(by(gone), ended: ended))
            case let .carry(from, to, scale):
                handler?(.carry(from: at(from), to: at(to), scale: scale))
            case let .point(point):
                self.point(at: at(point))
            case let .place(point):
                place(at: at(point))
            case .unpoint:
                handler?(.hover(nil))
            case let .press(point):
                handler?(.press(at(point)))
            case let .drag(gone, ended):
                handler?(.drag(by(gone), modifiers: fingers.map(Self.modifiers) ?? [], ended: ended))
            case let .putBack(gone):
                handler?(.putBack(by(gone)))
            }
        }

        /// The pointer, where it is while it moves.
        private func point(at point: CGPoint) {
            handler?(.hover(ignoring.contains(point) ? nil : point))
        }

        /// A tap where it lifts. A drag lifted over a control on the canvas
        /// places nothing there.
        private func place(at point: CGPoint) {
            if !ignoring.contains(point) { handler?(.tap(point, modifiers: [], count: 1)) }
            self.point(at: point)
        }

        /// The Pencil as the pointer, while a sketch tool draws.
        private func track(_ recognizer: UIPanGestureRecognizer) {
            let point = recognizer.location(in: recognizer.view)
            switch recognizer.state {
            case .began, .changed:
                self.point(at: point)
            case .ended:
                place(at: point)
                tracking = false
            default:
                handler?(.hover(nil))
                tracking = false
            }
        }

        /// The Pencil dragged. While a sketch tool draws it is the pointer,
        /// and where it lifts is the click; otherwise it takes hold of what
        /// it came down on — a handle, a piece of a sketch — or draws a
        /// lasso, as the primary button does on a Mac.
        @objc private func pencil(_ recognizer: UIPanGestureRecognizer) {
            if recognizer.state == .began { tracking = dragTracksPointer }
            if tracking {
                track(recognizer)
                return
            }
            select(recognizer)
        }

        /// A drag that takes hold of what it began on, or draws a lasso.
        private func select(_ recognizer: UIPanGestureRecognizer) {
            let point = recognizer.location(in: recognizer.view)
            let traveled = CGSize(width: point.x - landed.x, height: point.y - landed.y)
            let modifiers = Self.modifiers(of: recognizer)
            switch recognizer.state {
            case .began:
                handler?(.press(landed))
                handler?(.drag(traveled, modifiers: modifiers, ended: false))
            case .changed:
                handler?(.drag(traveled, modifiers: modifiers, ended: false))
            case .ended, .cancelled:
                handler?(.drag(traveled, modifiers: modifiers, ended: true))
            default:
                break
            }
        }

        /// A button held and moved: the primary one selects, the secondary
        /// one turns the view, or slides it with Shift held as it starts,
        /// and the middle one slides it.
        @objc private func drag(_ recognizer: UIPanGestureRecognizer) {
            if recognizer.state == .began {
                stopCoasting()
                lastDrag = .zero
                if recognizer.buttonMask.contains(.secondary) {
                    dragging = recognizer.modifierFlags.contains(.shift) ? .pan : .orbit
                } else {
                    dragging = recognizer.buttonMask.contains(.button(3)) ? .pan : .select
                }
            }
            let gone = recognizer.translation(in: recognizer.view)
            switch dragging {
            case .select:
                select(recognizer)
            case .pan:
                handler?(.pan(CGSize(width: gone.x - lastDrag.x, height: gone.y - lastDrag.y)))
            case .orbit, .zoom:
                let ended = recognizer.state == .ended || recognizer.state == .cancelled
                handler?(.orbit(CGSize(width: gone.x, height: gone.y), ended: ended))
            }
            lastDrag = gone
        }

        /// Half a drag's turn for the same travel, as on a Mac.
        private static let scrollTurn = 0.5

        /// Two fingers on the trackpad turn the view, slide it with Shift
        /// held, or zoom it with Option.
        @objc private func scroll(_ recognizer: UIPanGestureRecognizer) {
            let flags = recognizer.modifierFlags
            if recognizer.state == .began {
                stopCoasting()
                lastScroll = .zero
                scrolling = flags.contains(.alternate) ? .zoom : flags.contains(.shift) ? .pan : .orbit
            }
            let gone = recognizer.translation(in: recognizer.view)
            let step = CGSize(width: gone.x - lastScroll.x, height: gone.y - lastScroll.y)
            lastScroll = gone
            let ended = recognizer.state == .ended || recognizer.state == .cancelled
            switch scrolling {
            case .zoom:
                handler?(.zoom(step.height * 0.01, at: recognizer.location(in: recognizer.view)))
            case .pan:
                handler?(.pan(step))
            case .orbit, .select:
                let turned = CGSize(width: gone.x * Self.scrollTurn, height: gone.y * Self.scrollTurn)
                handler?(.orbit(turned, ended: ended))
            }
            if recognizer.state == .ended, scrolling != .zoom {
                startCoasting(at: recognizer.velocity(in: recognizer.view))
            }
        }

        /// The view goes on after two fingers flick it, as the Mac's own
        /// scrolling has it do.
        private func startCoasting(at velocity: CGPoint) {
            let slides = scrolling == .pan
            coast = Coast(velocity: velocity) { [weak self] step, gone, ended in
                if slides {
                    self?.handler?(.pan(step))
                } else {
                    let turned = CGSize(width: gone.width * Self.scrollTurn, height: gone.height * Self.scrollTurn)
                    self?.handler?(.orbit(turned, ended: ended, coasting: true))
                }
                if ended { self?.coast = nil }
            }
        }

        private func stopCoasting() { coast?.stop() }

        /// A mouse has no pinch, so its wheel zooms.
        @objc private func wheel(_ recognizer: UIPanGestureRecognizer) {
            stopCoasting()
            // A Mac's wheel counts lines, at ten points to one.
            handler?(.zoom(recognizer.translation(in: recognizer.view).y * 0.001, at: recognizer.location(in: recognizer.view)))
            recognizer.setTranslation(.zero, in: recognizer.view)
        }

        @objc private func pinch(_ recognizer: UIPinchGestureRecognizer) {
            stopCoasting()
            guard recognizer.state == .changed else { return }
            // Reported as a step since the last report, as a Mac trackpad's
            // magnification is, and the scale reset to measure the next.
            handler?(.zoom(Double(recognizer.scale - 1), at: recognizer.location(in: recognizer.view)))
            recognizer.scale = 1
        }

        /// Two fingers twisted roll the view. UIKit measures it clockwise,
        /// and a Mac the other way.
        @objc private func twist(_ recognizer: UIRotationGestureRecognizer) {
            stopCoasting()
            guard recognizer.state == .changed else { return }
            handler?(.roll(-Double(recognizer.rotation)))
            recognizer.rotation = 0
        }

        private static func modifiers(of recognizer: UIGestureRecognizer) -> CanvasModifiers {
            var modifiers = CanvasModifiers()
            if recognizer.modifierFlags.contains(.shift) { modifiers.insert(.shift) }
            if recognizer.modifierFlags.contains(.command) { modifiers.insert(.command) }
            if recognizer.modifierFlags.contains(.alternate) { modifiers.insert(.option) }
            if recognizer.modifierFlags.contains(.control) { modifiers.insert(.control) }
            return modifiers
        }

        @objc private func tap(_ recognizer: UITapGestureRecognizer) {
            guard recognizer.state == .ended else { return }
            stopCoasting()
            let point = recognizer.location(in: recognizer.view)
            // Two of a finger's in a row are the double-click on an iPhone,
            // where nothing else opens a dimension's number to be typed
            // over. It comes down less near the same place than a pointer.
            let isPhone = UIDevice.current.userInterfaceIdiom == .phone
            let count = isPhone && !dragTracksPointer ? clicks(at: point, within: 24) : 1
            handler?(.tap(point, modifiers: Self.modifiers(of: recognizer), count: count))
        }

        /// How many clicks in a row one at `point` makes.
        private func clicks(at point: CGPoint, within reach: CGFloat) -> Int {
            let now = ProcessInfo.processInfo.systemUptime
            var count = 1
            if let last = lastClick, now - last.time < 0.5, hypot(point.x - last.at.x, point.y - last.at.y) < reach {
                count = last.count + 1
            }
            lastClick = (point, now, count)
            return count
        }

        @objc private func click(_ recognizer: UITapGestureRecognizer) {
            guard recognizer.state == .ended else { return }
            stopCoasting()
            let point = recognizer.location(in: recognizer.view)
            handler?(.tap(point, modifiers: Self.modifiers(of: recognizer), count: clicks(at: point, within: 5)))
        }

        @objc private func secondaryClick(_ recognizer: UITapGestureRecognizer) {
            guard recognizer.state == .ended else { return }
            stopCoasting()
            handler?(.secondaryTap(recognizer.location(in: recognizer.view)))
        }

        @objc private func hover(_ recognizer: UIHoverGestureRecognizer) {
            switch recognizer.state {
            case .began, .changed:
                let point = recognizer.location(in: recognizer.view)
                handler?(.hover(ignoring.contains(point) ? nil : point))
            default:
                handler?(.hover(nil))
            }
        }

        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            let point = touch.location(in: recognizer.view)
            if touch.type != .direct { landed = point }
            guard !ignoring.contains(point) else { return false }
            // A finger rested on a handle before it drags it asks for no menu.
            return !(recognizer === hold && touch.type == .direct && fingerHolds?(point) == .handle)
        }

        /// A trackpad's turn, pinch and twist run together, as on a Mac. A
        /// finger that has moved something does not also pick.
        func gestureRecognizer(
            _ recognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
        ) -> Bool {
            let pair = [recognizer, other]
            return !(pair.contains { $0 is FingerRecognizer } && pair.contains { $0 is UITapGestureRecognizer })
        }
    }
}

/// The rest of a flick: its speed dying away, a frame at a time.
@MainActor
private final class Coast: NSObject {
    /// This step, all of it so far, and whether it is over.
    private let move: (CGSize, CGSize, Bool) -> Void
    private var velocity: CGPoint
    private var gone = CGSize.zero
    private var link: CADisplayLink?
    /// What is left of the speed after a second: a scroll view's own rate.
    private static let left = pow(UIScrollView.DecelerationRate.normal.rawValue, 1000)

    init(velocity: CGPoint, move: @escaping (CGSize, CGSize, Bool) -> Void) {
        self.velocity = velocity
        self.move = move
        super.init()
        let link = CADisplayLink(target: self, selector: #selector(step(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func step(_ link: CADisplayLink) {
        guard hypot(velocity.x, velocity.y) > 20 else { return stop() }
        let time = link.targetTimestamp - link.timestamp
        let step = CGSize(width: velocity.x * time, height: velocity.y * time)
        gone = CGSize(width: gone.width + step.width, height: gone.height + step.height)
        let slowed = pow(Self.left, time)
        velocity = CGPoint(x: velocity.x * slowed, y: velocity.y * slowed)
        move(step, gone, false)
    }

    func stop() {
        guard link != nil else { return }
        link?.invalidate()
        link = nil
        move(.zero, gone, true)
    }
}

/// Every finger on the canvas, as one gesture from the first to land to the
/// last to lift. UIKit's own pan and pinch each want a number of fingers and
/// do not take over from each other when one lands or lifts.
private final class FingerRecognizer: UIGestureRecognizer {
    /// Whether one finger is the pointer, asked as the first one lands.
    var makesPoints: () -> Bool = { false }
    /// Whether one landing here drags what is there, asked of the first.
    var holds: (CGPoint) -> Bool = { _ in false }
    var onLand: () -> Void = {}
    var onStep: (FingerDrag.Step) -> Void = { _ in }
    private var drag: FingerDrag?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        if drag == nil {
            onLand()
            let alone = touches.count == 1 ? touches.first : nil
            drag = FingerDrag(points: makesPoints(), holds: alone.map { holds($0.location(in: view)) } ?? false)
        }
        report(event)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        report(event)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        report(event)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        cancel()
        state = state == .possible ? .failed : .cancelled
    }

    /// Also when another gesture is taken instead.
    override func reset() {
        super.reset()
        cancel()
    }

    private func cancel() {
        let steps = drag?.cancel() ?? []
        drag = nil
        steps.forEach(onStep)
    }

    private func report(_ event: UIEvent) {
        guard var drag else { return }
        // Asked of the event each time: a list kept here would go on waiting
        // for a finger whose lifting it was never told of.
        let down = (event.touches(for: self) ?? []).filter { $0.phase != .ended && $0.phase != .cancelled }
        let fingers = down.map { touch in
            let at = touch.location(in: view)
            return FingerDrag.Finger(id: Int(bitPattern: ObjectIdentifier(touch)), at: SIMD2(at.x, at.y))
        }
        let steps = drag.report(fingers, at: event.timestamp)
        self.drag = drag
        steps.forEach(onStep)
        if down.isEmpty {
            state = drag.hasBegun ? .ended : .failed
        } else if drag.hasBegun {
            state = state == .possible ? .began : .changed
        }
    }
}

extension CanvasInputRepresentable.Coordinator: UIPencilInteractionDelegate {
    func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveTap tap: UIPencilInteraction.Tap) {
        guard let action = PencilAction(UIPencilInteraction.preferredTapAction) else { return }
        handler?(.pencil(action, at: tap.hoverPose?.location))
    }

    func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveSqueeze squeeze: UIPencilInteraction.Squeeze) {
        guard squeeze.phase == .ended, let action = PencilAction(UIPencilInteraction.preferredSqueezeAction) else { return }
        handler?(.pencil(action, at: squeeze.hoverPose?.location))
    }
}

#endif

#if os(macOS)
/// A small scope in the canvas's corner while the canvas has the keyboard,
/// as Horizontal's panes show: the keys go to the canvas unless text is
/// being typed, in the values or a field (the rule `KeyCatcher` keeps), and
/// only in the window in front. Its state is its own, so focus moving does
/// not make the window again.
struct CanvasKeyboardBadge: View {
    @State private var hasKeyboard = false

    var body: some View {
        Image(systemName: "scope")
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(.tint)
            .padding(3)
            .help("The canvas has the keyboard: its keys are the canvas's")
            .accessibilityLabel("Keyboard focus")
            .opacity(hasKeyboard ? 1 : 0)
            .animation(.easeOut(duration: 0.15), value: hasKeyboard)
            .allowsHitTesting(false)
            .background { KeyboardWatcher { hasKeyboard = $0 } }
    }
}

/// Says whether the window's keys go to the canvas, each time that changes.
private struct KeyboardWatcher: NSViewRepresentable {
    var changed: (Bool) -> Void

    func makeNSView(context: Context) -> WatcherView {
        let view = WatcherView()
        view.changed = changed
        return view
    }

    func updateNSView(_ view: WatcherView, context: Context) {
        view.changed = changed
    }

    final class WatcherView: NSView {
        var changed: ((Bool) -> Void)?
        private var responder: NSKeyValueObservation?
        private var observers: [NSObjectProtocol] = []
        private var said: Bool?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            responder = nil
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            said = nil
            guard let window else { return }
            // Said on the next turn: focus moves in the middle of updates,
            // and a field's editor takes over from the field.
            responder = window.observe(\.firstResponder, options: [.initial, .new]) { [weak self] _, _ in
                DispatchQueue.main.async { self?.report() }
            }
            for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
                observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.report() }
                })
            }
        }

        isolated deinit {
            observers.forEach(NotificationCenter.default.removeObserver)
        }

        private func report() {
            guard let window else { return }
            // Not while a field has the keys, nor a button or a switch
            // reached by Tab, whose Space and Return are its own: the
            // canvas, the window or the sidebar's list has them, as
            // `KeyHolder` says.
            let responder = window.firstResponder
            let has = window.isKeyWindow && window.attachedSheet == nil && !(responder is NSText)
                && (!(responder is NSView) || responder is CanvasInputView || responder is ARView || responder is NSTableView)
            guard has != said else { return }
            said = has
            changed?(has)
        }
    }
}
#endif

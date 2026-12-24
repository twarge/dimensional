// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

#if DEBUG && os(macOS)
import AppKit
import DimensionalCore
import simd
import SwiftUI

extension WindowProbe {
    /// The menu of what is under a right-click (CanvasPickMenu.swift),
    /// tried in the app's own window with the events a mouse and a keyboard
    /// send: a right-click over blocks standing one behind another, seen
    /// from above; the arrow keys down the menu, each row lit on the model
    /// as it is come to; Return on one that is behind another, which is
    /// then what is picked; Escape, which leaves what was picked; and a
    /// body chosen whole. Give it a document of solids one under another
    /// along Z about x 22, y 5, as three boxes 30 by 20 at the origin are:
    ///
    ///     DIMENSIONAL_WINDOW_PROBE=pickmenu DIMENSIONAL_PROBE_OUTPUT=out DIMENSIONAL_PROBE_IN_SIGHT=1 Dimensional Stack.dimensional
    ///
    /// out-menu-N-screen.png is the window with row N lit. A menu is the
    /// pointer's while it is up: it is up for a second or two at a time.
    static func pickMenu(
        _ view: DocumentView, window: NSWindow, say: @escaping (String) -> Void, shot: @escaping (String) -> Void
    ) async -> Int {
        let session = view.session
        var wrong = 0
        func check(_ isTrue: Bool, _ what: String) {
            say((isTrue ? "ok: " : "FAILED: ") + what)
            if !isTrue { wrong += 1 }
        }
        func rest(_ milliseconds: Int) async { try? await Task.sleep(for: .milliseconds(milliseconds)) }
        func views<T: NSView>(_ kind: T.Type, in view: NSView) -> [T] {
            ((view as? T).map { [$0] } ?? []) + view.subviews.flatMap { views(kind, in: $0) }
        }
        guard let content = window.contentView, let canvas = views(CanvasInputView.self, in: content).first else {
            say("FAILED: no canvas in the window")
            return 1
        }
        // From above, so that the blocks are one behind another.
        session.viewpoint.look(azimuth: 0, elevation: .pi / 2)
        if !session.model.bounds.isEmpty { session.viewpoint.fit(session.model.bounds) }
        await rest(1200)

        /// Where a point of the model is in the window.
        func inWindow(_ point: SIMD3<Float>) -> NSPoint? {
            let projection = session.viewpoint.screenProjection(in: canvas.bounds.size, model: session.model)
            return projection.project(point).map { canvas.convert(NSPoint(x: CGFloat($0.x), y: CGFloat($0.y)), to: nil) }
        }
        func post(_ type: NSEvent.EventType, at point: NSPoint) {
            guard let event = NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            ) else { return }
            NSApp.postEvent(event, atStart: false)
        }
        func key(_ characters: String, code: UInt16) {
            guard let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: characters,
                charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code
            ) else { return }
            NSApp.postEvent(event, atStart: false)
        }
        let down = String(UnicodeScalar(NSDownArrowFunctionKey)!)
        /// The menu that is up, if one is.
        func menuUp() -> NSMenu? { CanvasPickMenuListener.current?.menu }
        /// A right-click at a point of the model, as the mouse sends it;
        /// the menu it puts up, once it is up.
        func rightClick(_ point: SIMD3<Float>) async -> NSMenu? {
            guard let at = inWindow(point) else { return nil }
            return await rightClick(at: at)
        }
        func rightClick(at: NSPoint) async -> NSMenu? {
            CanvasPickMenuListener.current = nil
            post(.rightMouseDown, at: at)
            post(.rightMouseUp, at: at)
            for _ in 0..<40 where menuUp() == nil { await rest(50) }
            await rest(400)
            return menuUp()
        }
        /// Waits for the menu to be gone, and puts it away if it is not.
        func gone() async {
            for _ in 0..<40 where menuUp() != nil { await rest(50) }
            if let menu = menuUp() {
                say("the menu was still up, and was put away")
                menu.cancelTrackingWithoutAnimation()
                await rest(300)
            }
            await rest(300)
        }
        func lit() -> String { session.pickMenuLit.map { "\($0)" } ?? "nothing" }
        /// The menu as the screen has it, which is a window of its own: by
        /// `screencapture`, as `shot` takes the document's.
        func menuShot(_ name: String) {
            guard let output = ProcessInfo.processInfo.environment["DIMENSIONAL_PROBE_OUTPUT"],
                  let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else { return }
            let mine = list.filter {
                ($0[kCGWindowOwnerPID as String] as? Int32) == ProcessInfo.processInfo.processIdentifier
                    && ($0[kCGWindowLayer as String] as? Int ?? 0) > 0
            }
            guard let number = mine.first?[kCGWindowNumber as String] as? Int else {
                say("no window of a menu is on the screen")
                return
            }
            let capture = Process()
            capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            capture.arguments = ["-x", "-o", "-l", "\(number)", "\(output)-\(name)-screen.png"]
            try? capture.run()
            capture.waitUntilExit()
            say("screen: \(output)-\(name)-screen.png (\(capture.terminationStatus))")
        }

        let over = SIMD3<Float>(22, 5, 40)
        // 1. The rows, and each lit as the arrows come to it.
        guard let menu = await rightClick(over) else {
            say("FAILED: a right-click on the model put no menu up")
            return wrong + 1
        }
        let titles = menu.items.map { $0.isSeparatorItem ? "—" : $0.title }
        say("the menu: \(titles.joined(separator: " | "))")
        let pictured = menu.items.filter { !$0.isSeparatorItem && $0.image != nil }.count
        check(pictured == titles.filter { $0 != "—" }.count, "each row has its picture: \(pictured)")
        let pieces = Array(titles.prefix { $0 != "—" })
        check(pieces.count >= 4, "it lists the faces all the way through, \(pieces.count) of them")
        check(session.pickMenuLit == nil, "with the pointer on no row nothing is lit: \(lit())")
        let before = (session.selection, session.subSelection)
        var seen = [CanvasPickTarget?]()
        for row in 1...3 {
            key(down, code: 125)
            await rest(450)
            seen.append(session.pickMenuLit)
            say("row \(row), “\(row <= titles.count ? titles[row - 1] : "?")”: lit \(lit())")
            shot("menu-\(row)")
            if row == 3 { menuShot("menu-itself") }
        }
        check(seen.compactMap { $0 }.count == 3 && Set(seen.compactMap { $0 }).count == 3, "each row come to lights its own")
        check((session.selection, session.subSelection) == before, "and nothing is picked by that")
        // Return on the third: a face behind another.
        key("\r", code: 36)
        await gone()
        let third = seen.last.flatMap { $0 }?.element
        check((third.map { session.subSelection == [$0] } ?? false) && session.selection.isEmpty,
              "Return on the third row picks it, as a click on it would: \(session.subSelectionNames)")
        check(session.pickMenuLit == nil, "and nothing is left lit: \(lit())")
        shot("picked")

        // 2. Escape leaves what was picked.
        let kept = (session.selection, session.subSelection)
        if await rightClick(over) != nil {
            key(down, code: 125)
            await rest(400)
            check(session.pickMenuLit != nil, "a row is lit again: \(lit())")
            key("\u{1b}", code: 53)
            await gone()
            check((session.selection, session.subSelection) == kept, "Escape leaves what was picked: \(session.subSelectionNames)")
            check(session.pickMenuLit == nil, "and nothing lit: \(lit())")
        } else {
            check(false, "a second right-click put a menu up")
        }

        // 3. A body chosen whole: the first row after the faces.
        if let menu = await rightClick(over) {
            let rows = menu.items
            let first = (rows.firstIndex { $0.isSeparatorItem } ?? rows.count) + 1
            if first < rows.count {
                // Down to it, past the separator, which the arrows skip.
                for _ in 0..<(first) { key(down, code: 125); await rest(200) }
                await rest(300)
                say("on “\(rows[first].title)”: lit \(lit())")
                shot("menu-body")
                if case .body = session.pickMenuLit {} else { check(false, "a body's row lights the body: \(lit())") }
                key("\r", code: 36)
                await gone()
                let label = session.selection.first.flatMap { view.document.contents.feature($0)?.label } ?? "nothing"
                // A solid in no body of its own is picked as a click on it
                // picks it: itself, and no body whole.
                check(session.selection.count == 1 && session.subSelection.isEmpty
                        && session.bodySelection.isSubset(of: session.selection),
                      "Return on a body's row picks the body: \(label)")
            } else {
                check(false, "the menu lists what is picked whole after the faces")
                menu.cancelTrackingWithoutAnimation()
                await gone()
            }
        } else {
            check(false, "a third right-click put a menu up")
        }
        shot("body")

        // 4. On nothing, there is no menu: at a place on the canvas that
        // is the canvas's own and has none of the model under it.
        let size = canvas.bounds.size
        let empty = [CGPoint(x: size.width / 2, y: size.height - 30), CGPoint(x: size.width / 2, y: 90),
                     CGPoint(x: size.width / 4, y: size.height / 2)].first { point in
            let ray = session.viewpoint.ray(through: point, in: size, model: session.model)
            let place = canvas.convert(point, to: nil)
            return session.model.firstFace(hitBy: ray) == nil && content.hitTest(content.convert(place, from: nil)) === canvas
        }
        if let empty {
            let menuOnNothing = await rightClick(at: canvas.convert(empty, to: nil))
            check(menuOnNothing == nil, "a right-click on nothing puts no menu up")
            if let menuOnNothing {
                menuOnNothing.cancelTrackingWithoutAnimation()
                await gone()
            }
        } else {
            say("no empty place on the canvas to right-click: not tried")
        }

        // 5. With the ruler in hand a row is the ruler's, as a click is.
        session.selection = []
        session.subSelection = []
        session.ruler = []
        await rest(300)
        if let menu = await rightClick(over) {
            say("the ruler's menu: \(menu.items.map { $0.isSeparatorItem ? "—" : $0.title }.joined(separator: " | "))")
            key(down, code: 125)
            await rest(200)
            key(down, code: 125)
            await rest(300)
            let second = session.pickMenuLit?.element
            key("\r", code: 36)
            await gone()
            check(second != nil && session.ruler == second.map { [.element($0)] },
                  "Return on a row gives it to the ruler: \(session.ruler?.count ?? 0) taken")
            check(second.map { session.subSelection == [$0] } ?? false && session.selection.isEmpty,
                  "which shows it picked, as it shows what a click gives it")
        } else {
            check(false, "a right-click with the ruler in hand put a menu up")
        }
        shot("ruler")
        session.ruler = nil

        // 6. In a sketch that is open, the rows are its pieces under the
        // pointer, lit as the pointer lights them and picked as a click
        // picks them. A sketch with a circle in it on a plane across Z is
        // looked for, and a point of the circle clicked.
        let sketches = view.document.contents.features.filter { $0.isSketch }
        var circled: SIMD3<Float>?
        for feature in sketches where circled == nil {
            session.editSketch(feature)
            if let editing = session.editing, let circle = editing.geometry.first(where: { $0.kind == .circle }) {
                circled = editing.plane.place(SIMD2(circle.center.x + circle.radius, circle.center.y))
            } else {
                session.finishSketch()
            }
        }
        if let on = circled {
            for _ in 0..<60 where session.viewGoal != nil { await rest(50) }
            await rest(900)
            if let menu = await rightClick(on) {
                say("the sketch's menu: \(menu.items.map { $0.isSeparatorItem ? "—" : $0.title }.joined(separator: " | "))")
                check(session.pointer.hovered == nil, "nothing of the sketch is lit before a row is come to")
                key(down, code: 125)
                await rest(400)
                let lit = session.pointer.hovered
                check(lit != nil, "the first row lights its piece of the sketch")
                shot("sketch-menu")
                key("\r", code: 36)
                await gone()
                check(lit != nil && session.editing?.selected == lit.map { [$0] }, "Return picks it: \(session.editing?.selected.count ?? 0) picked")
                check(session.pointer.hovered == nil, "and nothing is left lit")
                shot("sketch-picked")
            } else {
                check(false, "a right-click on a circle of the sketch open put a menu up")
            }
            session.finishSketch()
        } else {
            say("no sketch with a circle in it: the sketch's menu not tried")
        }
        return wrong
    }
}
#endif

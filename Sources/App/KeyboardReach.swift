// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import SwiftUI
#if os(macOS)
import AppKit
import RealityKit
#endif

// Who a key pressed in the document window is for.
//
// The canvas's keys — a tool's letter, Escape, Return, Space, Tab and the
// arrows — are taken before anything else is asked (`KeyCatcher`), so that a
// letter runs its tool wherever the pointer was last. That was right while
// the only other thing that could hold the keyboard was a field being typed
// in. With keyboard navigation on (System Settings ▸ Keyboard, or Full
// Keyboard Access), Tab also reaches every button, switch and menu, and those
// work by Space and Return: a Space that hid the selection instead of pressing
// the button in focus left the button unpressable. So what holds the keyboard
// decides which of the canvas's keys it keeps for itself.

/// What holds a window's keyboard, as far as the canvas's keys go.
enum KeyHolder: Equatable {
    /// The canvas, or nothing in particular: a sheet or a table shown in its
    /// place, or the window itself. Every key of the canvas's is the
    /// canvas's.
    case canvas
    /// A list, the sidebar's: its arrows are its own, to move through its
    /// rows; the tools' letters, Space, Return and Escape are the canvas's,
    /// as they have always been there.
    case list
    /// A control reached by Tab, or clicked with keyboard navigation on: a
    /// button, a switch, a menu, a slider. Space, Return, Tab and the arrows
    /// are its own; a tool's letter, Escape and Delete are still the canvas's.
    case control
    /// A field being typed in: every key is its.
    case text
    /// Another window has the keys, or a sheet is over this one.
    case elsewhere

    /// Whether a key pressed while this holds the keyboard is left to the
    /// canvas.
    func leaves(_ stroke: KeyStroke) -> Bool {
        // ⌘↓ opens what is picked, from anywhere but a field: the list
        // would take it to its last row.
        if stroke.key == .down, stroke.modifiers == [.command] { return self == .canvas || self == .list || self == .control }
        return switch self {
        case .canvas: true
        case .list: !stroke.key.isArrow
        case .control:
            switch stroke.key {
            case .space, .return, .tab, .left, .right, .up, .down: false
            default: true
            }
        case .text, .elsewhere: false
        }
    }

    /// Whether the tools' letters are the canvas's: anywhere but a field.
    var leavesTools: Bool { self == .canvas || self == .list || self == .control }
    /// Whether Return, Space and Tab are.
    var leavesCanvasKeys: Bool { self == .canvas || self == .list }
}

extension KeyStroke.Key {
    var isArrow: Bool {
        switch self {
        case .left, .right, .up, .down: true
        default: false
        }
    }
}

// MARK: The sidebar's menus, in the menu bar

/// What the sidebar's right-click menus do to what is picked, offered in the
/// Model menu too, where the keys reach them: the menu bar is a key away
/// (⌃F2, or the Help menu's search), and a right-click is not. Each is
/// absent while it cannot be done, which grays its item out.
struct PickedCommands {
    struct Opened: Identifiable {
        var id: UUID
        var title: String
    }

    /// Opens what is picked, as a double-click on its row does: a sketch to
    /// draw in, any other feature to change as it was made, a part or a body
    /// made the active one, a plane of an origin sketched on.
    var open: (() -> Void)?
    /// Whether ⌘↓ is the menu's: not while a field is being typed in, whose
    /// ⌘↓ goes to the end of its text.
    var opensByKey = true
    var makeActive: (title: String, action: () -> Void)?
    var instance: (() -> Void)?
    /// Makes what is picked again beside itself (TreeClipboard.swift).
    var duplicate: (() -> Void)?
    var group: (() -> Void)?
    var ungroup: (() -> Void)?
    var dissolve: (() -> Void)?
    var showUpTo: (title: String, action: () -> Void)?
    var drawings: [Opened] = []
    var openDrawing: (UUID) -> Void = { _ in }
    var boms: [Opened] = []
    var openBOM: (UUID) -> Void = { _ in }
    var renders: [Opened] = []
    var openRender: (UUID) -> Void = { _ in }
}

extension FocusedValues {
    @Entry var pickedCommands: PickedCommands?
}

/// The Model menu's items for what is picked, after its own.
struct PickedMenuContent: View {
    var commands: PickedCommands?

    var body: some View {
        if commands?.opensByKey == false {
            Button("Open Selection") { commands?.open?() }
                .disabled(commands?.open == nil)
        } else {
            Button("Open Selection") { commands?.open?() }
                .keyboardShortcut(.downArrow, modifiers: .command)
                .disabled(commands?.open == nil)
        }
        Button(commands?.makeActive?.title ?? "Make Active") { commands?.makeActive?.action() }
            .disabled(commands?.makeActive == nil)
        Button("Make an Instance") { commands?.instance?() }
            .disabled(commands?.instance == nil)
        Button("Duplicate") { commands?.duplicate?() }
            .keyboardShortcut("d", modifiers: .command)
            .disabled(commands?.duplicate == nil)
        Button("Group into a Part") { commands?.group?() }
            .disabled(commands?.group == nil)
        Button("Take out of Its Part") { commands?.ungroup?() }
            .disabled(commands?.ungroup == nil)
        Button("Dissolve Part") { commands?.dissolve?() }
            .disabled(commands?.dissolve == nil)
        Button(commands?.showUpTo?.title ?? "Roll Back to Here") { commands?.showUpTo?.action() }
            .disabled(commands?.showUpTo == nil)
        Divider()
        opened("Open Drawing", commands?.drawings ?? []) { commands?.openDrawing($0) }
        opened("Open Bill of Materials", commands?.boms ?? []) { commands?.openBOM($0) }
        opened("Open Render", commands?.renders ?? []) { commands?.openRender($0) }
    }

    private func opened(_ title: String, _ items: [PickedCommands.Opened], open: @escaping (UUID) -> Void) -> some View {
        Menu(title) {
            ForEach(items) { item in
                Button(item.title) { open(item.id) }
            }
        }
        .disabled(items.isEmpty)
    }
}

extension DocumentView {
    var pickedCommands: PickedCommands {
        let ids = session.selection
        let one = ids.count == 1 ? ids.first : nil
        let feature = one.flatMap(contents.feature)
        // A body picked by its row, which is its tip to everything else.
        let body = one.flatMap { session.bodySelection.contains($0) ? contents.body(containing: $0) : nil }
        var commands = PickedCommands()
        #if os(macOS)
        commands.opensByKey = keyboard.holder != .text
        #endif
        if canOpenPickedRow { commands.open = { _ = openPickedRow() } }
        if canCopyPicked { commands.duplicate = { duplicatePicked() } }
        if let body {
            commands.makeActive = ("Make Active", { session.makeActive(body: body.base) })
        } else if let feature, feature.isPart {
            commands.makeActive = session.chosenPart(in: contents) == feature.id
                ? ("Stop Making Things in It", { session.makeActive(part: nil) })
                : ("Make Active", { session.makeActive(part: feature.id) })
        }
        if let feature, !feature.isSketch, !feature.isDecal, !feature.isNote, !feature.isOptical, !feature.isStudy {
            let shown = body?.base ?? feature.id
            commands.instance = { makeInstance(of: shown) }
        }
        if !ids.isEmpty {
            commands.group = {
                edit("Group into a Part") { contents in
                    let part = contents.group(ids)
                    session.selection = [part.id]
                }
            }
            let partOf = contents.partOf
            if ids.contains(where: { partOf[$0] != nil }) {
                commands.ungroup = { edit("Take out of Its Part") { $0.ungroup(ids) } }
            }
        }
        if let feature, feature.isPart {
            commands.dissolve = { edit("Dissolve Part") { $0.dissolve(feature.id) } }
        }
        if let one {
            if session.shownUpTo.contains(one) {
                commands.showUpTo = ("Roll Forward", { session.toggleShownUpTo(one, in: contents) })
            } else if session.canRollBack(to: one, in: contents) == true {
                commands.showUpTo = ("Roll Back to Here", { session.toggleShownUpTo(one, in: contents) })
            }
        }
        commands.drawings = contents.drawings.map { .init(id: $0.id, title: $0.title) }
        commands.openDrawing = { openDrawing($0) }
        commands.boms = contents.boms.lists.map { .init(id: $0.id, title: $0.name) }
        commands.openBOM = { session.openBOM = $0 }
        commands.renders = contents.exports.renders.map { .init(id: $0.id, title: $0.name) }
        commands.openRender = { openRender($0) }
        return commands
    }

    /// Whether ⌘↓ would open something.
    private var canOpenPickedRow: Bool {
        if session.selection.isEmpty, session.subSelection.isEmpty, session.pickedOrigins.count == 1 {
            return session.pickedOrigins[0].origin.isPlane
        }
        return session.selection.count + session.subSelection.count == 1
    }

    /// ⌘↓: what is picked opened as a double-click on its row opens it; a
    /// body's row makes it the active one, a plane of an origin is sketched
    /// on, and anything else opens as Return opens it on the canvas.
    func openPickedRow() -> Bool {
        if session.selection.isEmpty, session.subSelection.isEmpty, session.pickedOrigins.count == 1 {
            let origin = session.pickedOrigins[0]
            guard origin.origin.isPlane else { return false }
            session.newSketch(onOrigin: origin)
            return true
        }
        if session.selection.count == 1, let tip = session.selection.first, session.bodySelection.contains(tip),
           let body = contents.body(containing: tip) {
            session.makeActive(body: body.base)
            return true
        }
        return openPicked()
    }
}

#if os(macOS)
/// The list a name was being typed over in, given the keyboard back when
/// the typing ends by Return or Escape: otherwise it falls to the window,
/// and the arrows that were going through the list's rows would go to the
/// canvas instead.
enum ListKeyboard {
    @MainActor static func giveBack() {
        // The window in front; or, the application not being in front, the
        // one with a field being typed in.
        guard let window = NSApp.keyWindow ?? NSApp.windows.first(where: { $0.isVisible && $0.firstResponder is NSText }),
              var view = window.firstResponder as? NSView else { return }
        // The field's editor is in the field, and the field in the list's row.
        while !(view is NSTableView), let up = view.superview { view = up }
        guard let list = view as? NSTableView else { return }
        DispatchQueue.main.async { [weak window, weak list] in
            guard let window, let list, !(window.firstResponder is NSText) else { return }
            window.makeFirstResponder(list)
        }
    }
}

extension KeyHolder {
    /// What a window's first responder is, to the canvas's keys.
    init(_ responder: NSResponder?) {
        switch responder {
        case nil, is NSWindow: self = .canvas
        // A field's editor, the values' text, a field in the inspector.
        case is NSText: self = .text
        // The canvas's own view; and RealityKit's, under it, which is
        // where the keyboard is when the window opens.
        case is CanvasInputView, is ARView: self = .canvas
        // The sidebar's list, a table.
        case is NSTableView: self = .list
        // A control: an AppKit one, or a SwiftUI button, switch or menu,
        // whose hosting view holds the keyboard for it.
        case is NSView: self = .control
        default: self = .canvas
        }
    }

    /// Whether keyboard navigation is on, so that Tab reaches every control
    /// and each shows a ring while it has the keyboard: System Settings ▸
    /// Keyboard ▸ Keyboard navigation, which Full Keyboard Access turns on
    /// too.
    @MainActor static var navigatesByKeyboard: Bool { NSApp.isFullKeyboardAccessEnabled }
}

/// A ring round the canvas while it has the keyboard and keyboard
/// navigation is on, as a button or a field shows one: Tab comes round to the
/// canvas as to any control, and its arrows, Return and Space are then the
/// canvas's. Not with keyboard navigation off, where every click on the
/// canvas would ring it.
struct CanvasFocusRing: View {
    @State private var shows = false

    var body: some View {
        Rectangle()
            .strokeBorder(Color.accentColor.opacity(0.7), lineWidth: 3)
            .opacity(shows ? 1 : 0)
            .animation(.easeOut(duration: 0.15), value: shows)
            .accessibilityHidden(true)
            .background { KeyHolderWatcher { holder in shows = holder == .canvas && KeyHolder.navigatesByKeyboard } }
            // The ring and its watcher lie over the whole canvas: every
            // click, scroll and pinch goes through them to the canvas.
            .allowsHitTesting(false)
    }
}

/// Says what holds the window's keyboard, each time that changes.
struct KeyHolderWatcher: NSViewRepresentable {
    var changed: (KeyHolder) -> Void

    func makeNSView(context: Context) -> WatcherView {
        let view = WatcherView()
        view.changed = changed
        return view
    }

    func updateNSView(_ view: WatcherView, context: Context) {
        view.changed = changed
    }

    final class WatcherView: NSView {
        var changed: ((KeyHolder) -> Void)?
        private var responder: NSKeyValueObservation?
        private var observers: [NSObjectProtocol] = []
        private var said: KeyHolder?

        /// Only watches: never what a click or a scroll is for.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            responder = nil
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            said = nil
            guard let window else { return }
            // Said on the next turn: focus moves in the middle of updates,
            // and RealityKit's view hands the keyboard on (`CanvasInputView`).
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
            let holder = window.isKeyWindow && window.attachedSheet == nil ? KeyHolder(window.firstResponder) : .elsewhere
            guard holder != said else { return }
            said = holder
            changed?(holder)
        }
    }
}
#endif

// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import SwiftUI

// The keys the canvas takes, in the menu bar.
//
// A tool's key is the rail's: Sketch on S, Extrude on E, Line on L in a
// sketch. The canvas takes those itself (`KeyCatcher`, `handleKey`), since
// a key equivalent would be asked before a field being typed in. That left
// none of them in the menu bar, which is where a Mac says what its keys
// are, and what an iPad's keyboard shows when Command is held.
//
// The Tools menu is the rails over again: whatever they offer by a key just
// now, from the same list `handleKey` reads, so that the two cannot come to
// differ. Its key equivalents are there only while the canvas has the
// keyboard. While a name or a number is being typed the items are still
// there to click, without keys: the keys are not the tools' then, and a
// menu that claimed L would take every L typed.

/// Whether the canvas has the keyboard: told by the key catchers, read by
/// the Tools menu for whether its keys are live.
@MainActor
@Observable
final class KeyboardOwner {
    /// No field is being typed in, no sheet is over the window, and the
    /// window is the one the keys go to: the tools' letters are live.
    private(set) var canvasHasKeys = false
    /// What holds the keyboard (`KeyHolder`): which of the canvas's own
    /// keys are live besides the letters.
    private(set) var holder = KeyHolder.elsewhere
    @ObservationIgnored private var holders = [ObjectIdentifier: KeyHolder]()
    /// Whether something stands over the canvas that keys are not to act
    /// behind, asked when a command is run from the menu.
    @ObservationIgnored var isCovered: (() -> Bool)?
    @ObservationIgnored private var last: (stroke: KeyStroke, source: Source, time: TimeInterval)?

    enum Source { case catcher, menu }

    /// A catcher says whether it has the keys; nil when it is gone.
    func set(_ catcher: AnyObject, has: Bool?) {
        set(catcher, holder: has.map { $0 ? .canvas : .elsewhere })
    }

    /// A catcher says what holds its window's keyboard; nil when it is gone.
    func set(_ catcher: AnyObject, holder: KeyHolder?) {
        holders[ObjectIdentifier(catcher)] = holder
        let order: [KeyHolder] = [.canvas, .list, .control, .text, .elsewhere]
        let now = order.first { holders.values.contains($0) } ?? .elsewhere
        if now != self.holder { self.holder = now }
        if now.leavesTools != canvasHasKeys { canvasHasKeys = now.leavesTools }
    }

    /// Whether a key that has come one way has not just come the other: a
    /// press that reached both the catcher and the menu's key equivalent
    /// is one press, to be acted on once.
    func isFirst(_ stroke: KeyStroke, from source: Source) -> Bool {
        let now = ProcessInfo.processInfo.systemUptime
        defer { last = (stroke, source, now) }
        guard let last, last.stroke == stroke, last.source != source else { return true }
        return now - last.time > 0.25
    }
}

/// What the Tools menu lists: the rails' commands that have a key, and the
/// keys that are the canvas's own.
struct KeyCommands {
    struct Item: Identifiable {
        var id: Int
        var title: String
        /// Its key, while it is live: nil while the canvas has not the
        /// keyboard, or another item has the key first.
        var shortcut: KeyboardShortcut?
        var isEnabled = true
        var action: () -> Void = {}
    }

    /// The rails' commands, a group to a rail.
    var groups: [[Item]] = []
    /// Escape, Return, Tab and Space.
    var canvas: [Item] = []
    /// The arrows: picking by keys, and turning and sliding the view
    /// (`CanvasKeyPicking.swift`).
    var arrows: [Item] = []

    /// With no document in front: the canvas's keys, named and grayed out.
    static var none: KeyCommands {
        KeyCommands(
            canvas: canvasTitles.enumerated().map { Item(id: $0.offset, title: $0.element, isEnabled: false) },
            arrows: arrowKeys.enumerated().map { Item(id: $0.offset, title: $0.element.title, isEnabled: false) }
        )
    }

    static let canvasTitles = ["Cancel or Step Back", "Finish", "Next Choice", "Show or Hide Selection"]

    /// The arrows' commands, in the menu's order.
    static let arrowKeys: [(title: String, stroke: KeyStroke)] = [
        ("Pick Next", KeyStroke(key: .right)),
        ("Pick Previous", KeyStroke(key: .left)),
        ("Pick Inside", KeyStroke(key: .down)),
        ("Pick Outside", KeyStroke(key: .up)),
        ("Add Next to Picked", KeyStroke(key: .right, modifiers: .shift)),
        ("Add Previous to Picked", KeyStroke(key: .left, modifiers: .shift)),
        ("Turn View Left", KeyStroke(key: .left, modifiers: .option)),
        ("Turn View Right", KeyStroke(key: .right, modifiers: .option)),
        ("Turn View Up", KeyStroke(key: .up, modifiers: .option)),
        ("Turn View Down", KeyStroke(key: .down, modifiers: .option)),
        ("Slide View Left", KeyStroke(key: .left, modifiers: [.option, .shift])),
        ("Slide View Right", KeyStroke(key: .right, modifiers: [.option, .shift])),
        ("Slide View Up", KeyStroke(key: .up, modifiers: [.option, .shift])),
        ("Slide View Down", KeyStroke(key: .down, modifiers: [.option, .shift])),
    ]
}

extension FocusedValues {
    @Entry var keyCommands: KeyCommands?
}

extension RailShortcut {
    /// The same key, as a menu shows and takes it.
    var keyboardShortcut: KeyboardShortcut {
        var modifiers = EventModifiers()
        if shift { modifiers.insert(.shift) }
        if command { modifiers.insert(.command) }
        let equivalent: KeyEquivalent = switch key {
        case "esc": .escape
        case "return": .return
        case "delete": .delete
        default: KeyEquivalent(Character(key))
        }
        return KeyboardShortcut(equivalent, modifiers: modifiers)
    }

    /// Whether it is Escape or Return, which are the canvas's own to take
    /// whatever a tile says (`handleKey` asks them first).
    var isCanvasKey: Bool { !shift && !command && (key == "esc" || key == "return") }
}

extension DocumentView {
    /// The Tools menu for this window as it stands.
    var keyCommands: KeyCommands {
        let hasKeys = keyboard.canvasHasKeys
        let holder = keyboard.holder
        // With a tool in hand the rails' keys are not asked (`handleKey`).
        let toolKeys = hasKeys && workbench != .tool
        // In the order the keys are looked up, so that where two tiles
        // have a key the menu gives it to the one a press would run: the
        // first that can be run, or failing that the first.
        let rails = [railItems + deselectCommand, railFooter, constraintItems, viewItems].map { rail in
            // A tile that runs the first of its family is that one over
            // again, with its name and its key: said once.
            var said = Set<String>()
            return rail.flatMap(\.commands).filter { item in
                guard let shortcut = item.shortcut else { return false }
                return said.insert(item.title + shortcut.chips.joined()).inserted
            }
        }
        let all = rails.flatMap { $0 }
        var owner = [String: Int]()
        for (index, item) in all.enumerated() {
            guard let shortcut = item.shortcut, !shortcut.isCanvasKey else { continue }
            let name = shortcut.chips.joined()
            if owner[name] == nil || (item.isEnabled && !all[owner[name]!].isEnabled) { owner[name] = index }
        }
        var groups = [[KeyCommands.Item]]()
        var index = 0
        for rail in rails {
            var group = [KeyCommands.Item]()
            for item in rail {
                defer { index += 1 }
                guard let shortcut = item.shortcut else { continue }
                let action = item.action
                let keyboard = keyboard
                group.append(KeyCommands.Item(
                    id: index, title: item.title,
                    shortcut: toolKeys && owner[shortcut.chips.joined()] == index ? shortcut.keyboardShortcut : nil,
                    isEnabled: item.isEnabled
                ) {
                    // A press the canvas took already is not taken again.
                    guard keyboard.isCovered?() != true,
                          keyboard.isFirst(KeyStroke(shortcut), from: .menu) else { return }
                    action()
                })
            }
            if !group.isEmpty { groups.append(group) }
        }
        // Escape is the canvas's wherever a field does not have it; Return,
        // Tab and Space not while a button or a switch has the keyboard,
        // whose keys they are then (`KeyHolder`).
        let canvas: [(KeyStroke.Key, KeyEquivalent, Bool, Bool)] = [
            (.escape, .escape, true, hasKeys), (.return, .return, canConfirm, holder.leavesCanvasKeys),
            (.tab, .tab, canTakeNextChoice, holder.leavesCanvasKeys),
            (.space, .space, canShowOrHideSelection, holder.leavesCanvasKeys),
        ]
        // The arrows only while the canvas itself has the keyboard: a list's
        // and a control's are their own.
        let picksByKeys = canStepPicks, turnsByKeys = canTurnByKeys
        let arrows = KeyCommands.arrowKeys.enumerated().map { place, entry in
            let keyboard = keyboard
            let stroke = entry.stroke
            return KeyCommands.Item(
                id: place, title: entry.title,
                shortcut: holder == .canvas ? stroke.keyboardShortcut : nil,
                isEnabled: stroke.modifiers.contains(.option) ? turnsByKeys : picksByKeys
            ) {
                guard keyboard.isCovered?() != true, keyboard.isFirst(stroke, from: .menu) else { return }
                _ = handleKey(stroke)
            }
        }
        return KeyCommands(groups: groups, canvas: canvas.enumerated().map { place, key in
            let keyboard = keyboard
            let stroke = KeyStroke(key: key.0)
            return KeyCommands.Item(
                id: place, title: KeyCommands.canvasTitles[place],
                shortcut: key.3 ? KeyboardShortcut(key.1, modifiers: []) : nil, isEnabled: key.2
            ) {
                guard keyboard.isCovered?() != true, keyboard.isFirst(stroke, from: .menu) else { return }
                _ = handleKey(stroke)
            }
        }, arrows: arrows)
    }
}

extension KeyStroke {
    /// The same press, as a menu shows and takes it: an arrow's, with the
    /// modifiers held.
    var keyboardShortcut: KeyboardShortcut? {
        let equivalent: KeyEquivalent
        switch key {
        case .left: equivalent = .leftArrow
        case .right: equivalent = .rightArrow
        case .up: equivalent = .upArrow
        case .down: equivalent = .downArrow
        default: return nil
        }
        var held = EventModifiers()
        if modifiers.contains(.shift) { held.insert(.shift) }
        if modifiers.contains(.option) { held.insert(.option) }
        if modifiers.contains(.command) { held.insert(.command) }
        return KeyboardShortcut(equivalent, modifiers: held)
    }

    /// The press a rail's shortcut is.
    init(_ shortcut: RailShortcut) {
        var modifiers = CanvasModifiers()
        if shortcut.shift { modifiers.insert(.shift) }
        if shortcut.command { modifiers.insert(.command) }
        let key: Key = switch shortcut.key {
        case "esc": .escape
        case "return": .return
        case "delete": .delete
        default: .character(shortcut.key)
        }
        self.init(key: key, modifiers: modifiers)
    }
}

/// The Tools menu: the rails' keys and the canvas's, for the window in
/// front.
struct ToolsMenuCommands: Commands {
    @FocusedValue(\.keyCommands) private var focused

    var body: some Commands {
        CommandMenu("Tools") {
            let commands = focused ?? .none
            ForEach(Array(commands.groups.enumerated()), id: \.offset) { _, group in
                ForEach(group) { KeyMenuButton(item: $0) }
                Divider()
            }
            ForEach(commands.canvas) { KeyMenuButton(item: $0) }
            Divider()
            ForEach(commands.arrows) { KeyMenuButton(item: $0) }
        }
    }
}

private struct KeyMenuButton: View {
    var item: KeyCommands.Item

    var body: some View {
        if let shortcut = item.shortcut {
            Button(item.title, action: item.action).keyboardShortcut(shortcut).disabled(!item.isEnabled)
        } else {
            Button(item.title, action: item.action).disabled(!item.isEnabled)
        }
    }
}

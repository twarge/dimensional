// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#else
import UIKit
#endif

// Cut, Copy, Paste and Duplicate of what is picked in the model: bodies,
// parts with all that is in them, sketches, datums, instances.
//
// What goes on the pasteboard is text, in Cadmium: a document of what was
// copied and all it is made from (Clip.swift), which pastes into any
// document, into a text editor, or into a conversation. Beside it goes a
// note only this app reads, of which document it was copied from and what
// of it only came along: pasted back into that document, what came along
// is not made a second time.
//
// On the Mac the Edit menu's own Cut, Copy and Paste do it, by a responder
// put after the window in its chain (`TreeClipboardReach`): a field being
// typed in is asked first, as ever, and takes them for its text.

/// The pasteboard, as the model's Copy and Paste use it.
@MainActor
enum ModelPasteboard {
    /// The note beside the text: a property list of `document`, `copied`
    /// and `context`.
    static let noteType = "com.twarge.app.dimensional.clip"

    #if os(macOS)
    /// The pasteboard used: the one everything shares, but for the window
    /// probe, which leaves that one as the person has it.
    static var board = NSPasteboard.general
    #endif

    /// What tells one open document from another, for as long as it is open.
    private static let tokens = NSMapTable<DocumentSession, NSString>.weakToStrongObjects()

    static func token(of session: DocumentSession) -> String {
        if let token = tokens.object(forKey: session) { return token as String }
        let token = UUID().uuidString
        tokens.setObject(token as NSString, forKey: session)
        return token
    }

    static func write(_ clip: Clip, from session: DocumentSession) {
        let note: [String: Any] = ["document": token(of: session), "copied": clip.copied, "context": clip.context]
        let data = try? PropertyListSerialization.data(fromPropertyList: note, format: .binary, options: 0)
        #if os(macOS)
        board.clearContents()
        board.setString(clip.text, forType: .string)
        if let data { board.setData(data, forType: NSPasteboard.PasteboardType(noteType)) }
        #else
        var item: [String: Any] = [UTType.utf8PlainText.identifier: clip.text]
        if let data { item[noteType] = data }
        UIPasteboard.general.setItems([item])
        #endif
    }

    /// What is on the pasteboard to paste.
    struct Held {
        var text: String
        /// The document it was copied from, where it was copied here.
        var document: String?
        /// What of it only came along with what was copied.
        var context: [String: String] = [:]
    }

    /// Whether there is text to try: asked for every time the menu is
    /// drawn, so nothing is read.
    static var holdsText: Bool {
        #if os(macOS)
        board.availableType(from: [.string]) != nil
        #else
        UIPasteboard.general.hasStrings
        #endif
    }

    static func read() -> Held? {
        #if os(macOS)
        guard let text = board.string(forType: .string) else { return nil }
        let data = board.data(forType: NSPasteboard.PasteboardType(noteType))
        #else
        guard let text = UIPasteboard.general.string else { return nil }
        let data = UIPasteboard.general.data(forPasteboardType: noteType)
        #endif
        var held = Held(text: text)
        if let data, let note = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
            held.document = note["document"] as? String
            held.context = note["context"] as? [String: String] ?? [:]
        }
        return held
    }
}

extension DocumentView {
    /// What Copy, Cut and Duplicate take: the features picked in the
    /// model. None while a sketch is being drawn in, whose own picks are
    /// its lines and points.
    var clipPicks: Set<UUID> {
        guard document.isLoaded, session.editing == nil else { return [] }
        return session.selection.filter { document.contents.feature($0) != nil }
    }

    var canCopyPicked: Bool { !clipPicks.isEmpty }
    var canPasteModel: Bool { document.isLoaded && session.editing == nil && ModelPasteboard.holdsText }

    /// Copies what is picked, or `picks`, the rows a menu was opened on.
    /// Whether anything was.
    @discardableResult
    func copyPicked(_ picks: Set<UUID>? = nil) -> Bool {
        guard session.editing == nil, let clip = document.contents.clip(of: picks ?? clipPicks) else { return false }
        ModelPasteboard.write(clip, from: session)
        session.status = "Copied \(Self.listed(clip.copied))."
        return true
    }

    /// Copies what is picked and takes it out: a body whole, a part with
    /// all that is in it.
    func cutPicked(_ picks: Set<UUID>? = nil) {
        let picks = picks ?? clipPicks
        guard copyPicked(picks) else { return }
        let owned = document.contents.clipped(picks).owned
        edit("Cut") { $0.remove(owned) }
    }

    /// Pastes what was copied, into the part things are being made in.
    func pasteModel() {
        guard document.isLoaded, session.editing == nil, let held = ModelPasteboard.read() else { return }
        let isFromHere = held.document == ModelPasteboard.token(of: session)
        paste(held.text, reusing: isFromHere ? held.context : [:], into: session.activePart(in: document.contents),
              action: "Paste", isOurs: held.document != nil)
    }

    /// Makes what is picked again beside itself, in the part it is in.
    func duplicatePicked(_ picks: Set<UUID>? = nil) {
        let picks = picks ?? clipPicks, contents = document.contents
        guard session.editing == nil, let clip = contents.clip(of: picks) else { return }
        let partOf = contents.partOf
        let homes = Set(contents.clipped(picks).roots.map { partOf[$0] })
        paste(clip.text, reusing: clip.context, into: homes.count == 1 ? homes.first ?? nil : nil,
              action: "Duplicate", isOurs: true)
    }

    private func paste(_ text: String, reusing context: [String: String], into part: UUID?, action: String, isOurs: Bool) {
        var added = Set<UUID>()
        var failure: String?
        edit(action) { contents in
            do {
                added = try contents.paste(text, reusing: context, into: part)
            } catch {
                failure = error.localizedDescription
            }
        }
        if let failure {
            // Text from anywhere else is most often no model at all.
            if isOurs { problem = failure } else { session.status = "What was copied is not a model: there is nothing of one to paste." }
            return
        }
        // What was pasted is picked, each body by its row.
        let rows = document.contents.rows(madeOf: added)
        guard !rows.isEmpty else { return }
        var picked = Set<UUID>(), whole = Set<UUID>()
        for row in rows {
            switch row.content {
            case let .body(_, _, tip):
                picked.insert(tip)
                whole.insert(tip)
            case let .feature(feature):
                picked.insert(feature.id)
            case .constraints:
                break
            }
        }
        session.subSelection = []
        session.selection = picked
        session.bodySelection = whole
        let names = rows.compactMap { row -> String? in
            switch row.content {
            case let .body(label, _, _): label
            case let .feature(feature): feature.label
            case .constraints: nil
            }
        }
        session.status = "\(action == "Duplicate" ? "Made" : "Pasted") \(Self.listed(names))."
    }

    /// Puts rows dragged in the sidebar where they were let go of
    /// (TreeMoving.swift). A body picked by its row stays picked when a
    /// feature taken up or down it leaves it ending with another.
    func rearrange(_ rows: [String], to spot: TreeSpot) {
        let before = document.contents
        guard let placed = before.placing(rows, at: spot) else { return }
        let picked = session.bodySelection.compactMap { tip in before.body(containing: tip).map { (tip, $0.base) } }
        edit("Move") { $0 = placed }
        let after = document.contents
        for (tip, base) in picked {
            guard let now = after.bodies.first(where: { $0.base == base })?.tip, now != tip else { continue }
            if session.selection.remove(tip) != nil { session.selection.insert(now) }
            if session.bodySelection.remove(tip) != nil { session.bodySelection.insert(now) }
        }
    }

    /// A few names as a phrase: "Bracket", "Bracket and Lid", "Bracket,
    /// Lid and 3 more".
    static func listed(_ names: [String]) -> String {
        switch names.count {
        case 0: "nothing"
        case 1: names[0]
        case 2: "\(names[0]) and \(names[1])"
        default: "\(names[0]), \(names[1]) and \(names.count - 2) more"
        }
    }
}

#if os(macOS)
/// Puts the model's Cut, Copy and Paste where the Edit menu's items find
/// them: on a responder after the window in its chain, which is asked when
/// nothing that has the keys (a field, the list, the canvas) answers them
/// itself.
struct TreeClipboardReach: NSViewRepresentable {
    var canCopy: () -> Bool
    var canPaste: () -> Bool
    var copy: () -> Void
    var cut: () -> Void
    var paste: () -> Void

    func makeNSView(context: Context) -> ReachView {
        let view = ReachView()
        update(view.responder)
        return view
    }

    func updateNSView(_ view: ReachView, context: Context) { update(view.responder) }

    private func update(_ responder: TreeClipboardResponder) {
        responder.canCopy = canCopy
        responder.canPaste = canPaste
        responder.doCopy = copy
        responder.doCut = cut
        responder.doPaste = paste
    }

    final class ReachView: NSView {
        let responder = TreeClipboardResponder()
        private weak var spliced: NSWindow?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            // Out of the chain of the window it was in, and into this one's.
            if let was = spliced, was !== window, was.nextResponder === responder {
                was.nextResponder = responder.nextResponder
            }
            spliced = nil
            guard let window, window.nextResponder !== responder else { return }
            responder.nextResponder = window.nextResponder
            window.nextResponder = responder
            spliced = window
        }
    }
}

final class TreeClipboardResponder: NSResponder, NSMenuItemValidation {
    var canCopy: () -> Bool = { false }
    var canPaste: () -> Bool = { false }
    var doCopy: () -> Void = {}
    var doCut: () -> Void = {}
    var doPaste: () -> Void = {}

    @objc func copy(_ sender: Any?) { doCopy() }
    @objc func cut(_ sender: Any?) { doCut() }
    @objc func paste(_ sender: Any?) { doPaste() }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(copy(_:)), #selector(cut(_:)): canCopy()
        case #selector(paste(_:)): canPaste()
        default: true
        }
    }
}
#endif

#if DEBUG && os(macOS)
/// The window probe's `clip`: Copy, Paste and Cut as the Edit menu sends
/// them, to whatever has the keys, with a body picked; and Duplicate.
///
///     DIMENSIONAL_WINDOW_PROBE=clip Dimensional model.dimensional
///
/// It uses a pasteboard of its own, and changes the document it is given.
@MainActor
enum ClipProbe {
    static func run(_ view: DocumentView, in window: NSWindow, say: (String) -> Void) async {
        ModelPasteboard.board = NSPasteboard(name: NSPasteboard.Name("com.twarge.app.dimensional.clip-probe.\(getpid())"))
        ModelPasteboard.board.clearContents()
        var wrong = 0
        func check(_ isRight: Bool, _ what: String) {
            if !isRight { wrong += 1 }
            say("\(isRight ? "ok" : "WRONG") \(what)")
        }
        func rest(_ milliseconds: Int) async { try? await Task.sleep(for: .milliseconds(milliseconds)) }
        func views<T: NSView>(_ kind: T.Type, in view: NSView) -> [T] {
            ((view as? T).map { [$0] } ?? []) + view.subviews.flatMap { views(kind, in: $0) }
        }
        /// Who answers an action sent from what has the keys, as a menu
        /// item's is: the first up the chain that takes it.
        func answerer(_ action: Selector) -> NSResponder? {
            var at = window.firstResponder
            while let responder = at {
                if responder.responds(to: action) { return responder }
                at = responder.nextResponder
            }
            return nil
        }
        func send(_ action: Selector) -> String {
            guard let responder = answerer(action) else { return "nobody" }
            let item = NSMenuItem(title: "", action: action, keyEquivalent: "")
            if let validator = responder as? any NSMenuItemValidation, !validator.validateMenuItem(item) {
                return "\(type(of: responder)), grayed out"
            }
            responder.perform(action, with: nil)
            return "\(type(of: responder))"
        }
        let session = view.session
        guard let content = window.contentView,
              let body = view.document.contents.bodies.first(where: \.isShown) else {
            say("no body to copy")
            exit(1)
        }
        let copy = #selector(NSText.copy(_:)), paste = #selector(NSText.paste(_:)), cut = #selector(NSText.cut(_:))
        let holders: [(String, NSView?)] = [
            ("the sidebar's list", views(NSTableView.self, in: content).first),
            ("the canvas", views(CanvasInputView.self, in: content).first),
        ]
        for (name, holder) in holders {
            guard let holder else {
                check(false, "\(name) is in the window")
                continue
            }
            session.selection = [body.tip]
            session.bodySelection = [body.tip]
            window.makeFirstResponder(holder)
            await rest(300)
            ModelPasteboard.board.clearContents()
            let before = view.document.contents
            let copied = send(copy)
            let text = ModelPasteboard.board.string(forType: .string) ?? ""
            check(!text.isEmpty && (try? DocumentContents(script: text))?.features.isEmpty == false,
                  "Copy, with \(name) having the keys, puts the body on the pasteboard as text (\(copied); \(text.count) characters)")
            let pasted = send(paste)
            await rest(500)
            let after = view.document.contents
            check(after.bodies.count == before.bodies.count + 1,
                  "Paste makes the body again: \(before.bodies.count) bodies, then \(after.bodies.count) (\(pasted))")
            check(after.features.count - before.features.count <= body.features.count + after.bodyMembership.count,
                  "and makes nothing but the body")
            check(!session.selection.isEmpty && session.selection.isDisjoint(with: before.features.map(\.id)),
                  "what was pasted is what is picked")
            // The copy, which is picked, is cut again.
            window.makeFirstResponder(holder)
            let didCut = send(cut)
            await rest(500)
            check(view.document.contents.bodies.count == before.bodies.count,
                  "Cut takes it out again: \(view.document.contents.bodies.count) bodies (\(didCut))")
        }
        // Text that is no model is not pasted.
        ModelPasteboard.board.clearContents()
        ModelPasteboard.board.setString("not a model at all", forType: .string)
        let before = view.document.contents
        view.pasteModel()
        await rest(300)
        check(view.document.contents == before, "text that is no model changes nothing: \(session.status ?? "nothing said")")
        // Duplicate, of a part where there is one, with all that is in it.
        if let part = before.features.first(where: { $0.isPart && !before.members(of: $0.id).isEmpty }) {
            session.selection = [part.id]
            session.bodySelection = []
            view.duplicatePicked()
            await rest(600)
            let after = view.document.contents
            let parts = after.features.filter(\.isPart).count - before.features.filter(\.isPart).count
            let made = after.features.count - before.features.count
            check(parts >= 1 && made >= before.members(of: part.id).count + 1,
                  "Duplicate makes a part again with what is in it: \(parts) more parts, \(made) more features, of \(before.members(of: part.id).count) in it")
        }
        say(wrong == 0 ? "clip: copied, pasted, cut and made again" : "clip: \(wrong) WRONG")
        exit(wrong == 0 ? 0 : 1)
    }
}
#endif

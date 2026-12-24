// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import SwiftUI
#if os(macOS)
import AppKit
#endif

// What the sidebar's rows share: a name that can be typed over, and the row
// of something that opens in place of the model.
//
// A name is typed over the Finder's way: a click on the name of what is
// already picked, or already open — click, pause, click. A double click is
// still a double click, and does what it did.
//
// Which name is being typed over is the session's to say (`renamingRow`,
// `renamingBody`), however it was asked for: the list gives Return and the
// arrows to the name while one is, and keeps them for itself otherwise.

/// A row's name, which can be typed over when asked: Return keeps what is
/// typed, and Escape, or nothing typed, leaves it as it was.
struct RowName: View {
    var label: String
    var placeholder: String
    var isActive = false
    var isStruck = false
    /// Asked to be typed over; told when the typing is over, kept or not.
    var requested = false
    var ended: () -> Void = {}
    var rename: ((String) -> Void)?
    /// For a row the list picks: whether it is the one thing picked,
    /// asked when the name is clicked. A click on the name of a row that
    /// already is, with no second click after it, asks for the name to be
    /// typed over, as the row's menu does: `requested` comes back true.
    var isPickedAlone: (() -> Bool)?
    var ask: () -> Void = {}
    /// For a row that is not picked but opened: a click on the name,
    /// which the row makes of what it will.
    var clicked: (() -> Void)?

    @State private var name = ""
    @State private var isRenaming = false
    @FocusState private var isFocused: Bool

    var body: some View {
        Group {
            if isRenaming {
                TextField(placeholder, text: $name)
                    .focused($isFocused)
                    .onSubmit {
                        // Ended by a key, the keys go back to the list, to
                        // go on through its rows; ended by a click
                        // elsewhere, they are where the click put them.
                        #if os(macOS)
                        ListKeyboard.giveBack()
                        #endif
                        commit()
                    }
                    #if os(macOS)
                    .onExitCommand {
                        ListKeyboard.giveBack()
                        isRenaming = false
                        ended()
                    }
                    #endif
                    .onChange(of: isFocused) { _, focused in if !focused { commit() } }
            } else {
                Text(label)
                    .strikethrough(isStruck)
                    .fontWeight(isActive ? .semibold : .regular)
                    .lineLimit(1)
                    .modifier(NameClicks(isOn: rename != nil, isPickedAlone: isPickedAlone, clicked: clicked, ask: ask))
            }
        }
        .onChange(of: requested, initial: true) { _, requested in
            guard requested, rename != nil else { return }
            begin()
        }
    }

    private func begin() {
        guard !isRenaming, rename != nil else { return }
        name = label
        isRenaming = true
        isFocused = true
    }

    private func commit() {
        guard isRenaming else { return }
        isRenaming = false
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        if !trimmed.isEmpty, trimmed != label { rename?(trimmed) }
        ended()
    }
}

/// What a click on a name does, of the two kinds of row.
private struct NameClicks: ViewModifier {
    var isOn: Bool
    var isPickedAlone: (() -> Bool)?
    var clicked: (() -> Void)?
    var ask: () -> Void

    func body(content: Content) -> some View {
        if let clicked {
            content.contentShape(Rectangle()).onTapGesture(perform: clicked)
        } else if isOn, let isPickedAlone {
            #if os(macOS)
            content.background { RenameMark(isReady: isPickedAlone, begin: ask) }
            #else
            content
            #endif
        } else {
            content
        }
    }
}

/// How long after a click a second one still makes a double click of it.
@MainActor var doubleClickInterval: TimeInterval {
    #if os(macOS)
    NSEvent.doubleClickInterval
    #else
    0.35
    #endif
}

#if os(macOS)

/// Marks where a name is, for `RenameClicks` to tell a click on it by. It
/// takes no clicks itself: the list goes on picking, opening and dragging
/// its rows as if it were not there.
private struct RenameMark: NSViewRepresentable {
    var isReady: () -> Bool
    var begin: () -> Void

    func makeNSView(context: Context) -> NameMarkView {
        let view = NameMarkView()
        RenameClicks.shared.add(view)
        return view
    }

    func updateNSView(_ view: NameMarkView, context: Context) {
        view.isReady = isReady
        view.begin = begin
    }
}

final class NameMarkView: NSView {
    var isReady: () -> Bool = { false }
    var begin: () -> Void = {}

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Whether a click was on the name, in a window that is showing it.
    func holds(_ event: NSEvent) -> Bool {
        guard let window, event.window === window, !isHiddenOrHasHiddenAncestor else { return false }
        return bounds.contains(convert(event.locationInWindow, from: nil))
    }
}

/// Watches the clicks for the one that asks to type over a name: a single
/// click, with nothing held, on the name of a row that was already the one
/// thing picked; let go of where it went down; and not followed by another
/// before a double click's time is up. It only watches: every click goes
/// on to where it was going, so the list picks, opens and drags as ever.
///
/// Only the button going down is seen here. A list follows the pointer
/// itself from there until the button comes up, and takes those events
/// before anything that watches could; so whether it came up, and where,
/// is asked of the mouse.
@MainActor
final class RenameClicks {
    static let shared = RenameClicks()

    private let marks = NSHashTable<NameMarkView>.weakObjects()
    private var monitor: Any?
    private var pending: Task<Void, Never>?

    func add(_ mark: NameMarkView) {
        marks.add(mark)
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            self?.pressed(event)
            return event
        }
    }

    private func pressed(_ event: NSEvent) {
        // Any click ends the wait for one: this is the double click's
        // second, or a click on something else.
        pending?.cancel()
        pending = nil
        let held = event.modifierFlags.intersection([.shift, .command, .control, .option])
        guard event.clickCount == 1, held.isEmpty,
              let mark = marks.allObjects.first(where: { $0.holds(event) }), mark.isReady() else { return }
        let began = NSEvent.mouseLocation
        pending = Task { [weak mark] in
            let wait = NSEvent.doubleClickInterval
            let started = Date()
            var isUp = false
            while Date().timeIntervalSince(started) < wait {
                try? await Task.sleep(for: .milliseconds(20))
                guard !Task.isCancelled else { return }
                guard !isUp else { continue }
                if NSEvent.pressedMouseButtons & 1 == 0 {
                    isUp = true
                    continue
                }
                // Moved with the button down, it is a drag.
                let now = NSEvent.mouseLocation
                guard hypot(now.x - began.x, now.y - began.y) < 4 else { return }
            }
            // Still held is not a click; and the row is to be the one
            // picked still, whatever the keys did meanwhile.
            guard isUp, !Task.isCancelled, let mark, mark.isReady() else { return }
            mark.begin()
        }
    }
}

#endif

// MARK: - Sidebar icons in Exposé: a workaround for a fault in macOS
//
// WHAT IS WRONG, AND WHERE. Found 2026-12-14 on macOS 27.2 (Xcode 27 SDK).
// In Mission Control and App Exposé the icons of the sidebar's rows blink
// as the windows shrink and grow, and at some sizes are missing for as
// long as Exposé is up. The names beside them and the eye buttons are
// steady. The fault is the system's, not the list's: nothing here is
// redrawn while it happens.
//
// WHY. An icon of a `Label` in a sidebar `List` that is given no
// foreground style of its own is drawn by SwiftUI in the sidebar's own
// icon style. On macOS 27 that is a layer blended against whatever is
// behind it (a Core Animation layer whose `compositingFilter` is
// `vibrantColorMatrixSourceOver`). When the window server draws a window
// scaled, which is what Exposé does, it leaves layers of that kind out at
// many scales and draws them at others (seen missing at 0.964 and 0.611
// of full size; there at 1, 0.983, 0.5 and 0.4). Everything else in a row
// is an ordinary layer and is drawn at every scale.
//
// WHAT THIS DOES ABOUT IT. `sidebarIconInk()` gives the icon a foreground
// style of its own, which is all it takes for SwiftUI to draw it as an
// ordinary layer. That takes the icon out of the system's style
// altogether, so what that style did is done here by hand: the accent
// color in the window that is active, and a faint gray in one that is
// not, as in the Finder's sidebar; and for a symbol drawn in levels (a
// body's cube, a feature's symbol) the second and third levels a little
// stronger than SwiftUI's own, which is how the system's style has them.
// The numbers in `SidebarIconInk` were matched to the system's own on
// macOS 27.2, light and dark, by measuring pictures of the two side by
// side; the accent's lighter levels come out a touch more violet than
// the system's, which blends them its own way, and nothing more. A row
// that is selected keeps the same colors, as the system's does.
//
// A NEW ROW IN THE SIDEBAR needs it too: an `Image` that is a `Label`'s
// icon in the list takes `.sidebarIconInk()`, or
// `.sidebarIconInk(layered: true)` in place of
// `.symbolRenderingMode(.hierarchical)`, unless it already sets a
// `.foregroundStyle` on the image itself (as the Origin rows do), which
// has the same effect. A style set on the `Label` does not count.
//
// TO TURN IT OFF, build with the compilation condition
// `SIDEBAR_ICONS_SYSTEM_STYLE` set. The icons are then drawn exactly as
// they were before the workaround, by the system's style:
//
//   - from the command line:  make app DEFINE=SIDEBAR_ICONS_SYSTEM_STYLE
//   - in Xcode: the Dimensional target > Build Settings > Active
//     Compilation Conditions > Debug, add SIDEBAR_ICONS_SYSTEM_STYLE
//     beside DEBUG (and take it out again afterwards: do not commit it).
//
// TO CHECK WHETHER IT IS STILL NEEDED, on each new macOS (27.3, 28, …):
//
//   1. Build with the condition set, as above, and open a document with a
//      body, a sketch and a few features, the sidebar showing, and the
//      Origin row of a body in sight.
//   2. Open Mission Control (Control-Up, or F3) and close it, several
//      times, and App Exposé (Control-Down) likewise; once with the
//      window the active one and once with another application in front.
//   3. Watch the row icons (the cube of a body, a sketch's and an
//      extrusion's symbols, the ƒ(x) of Values, a drawing's page) against
//      the Origin row's icon and the eye buttons, which were never
//      affected. Look both while the windows are moving and once they
//      have come to rest: a missing icon at rest is the same fault.
//   4. If the row icons blink or go missing, the fault is still there:
//      leave the workaround in, and put the version tried in the line
//      "LAST CHECKED" below. While the condition is set the icons are
//      the system's own, so it is also the time to see whether their
//      colors still match what is done by hand here (active and not,
//      light and dark), and to change `SidebarIconInk` if they do not.
//   5. If they are steady every time, the system has been fixed. Take the
//      workaround out: delete `sidebarIconInk`, `SidebarIconInk` and this
//      comment, and the section about it in docs/design/window.md,
//      "Sidebar icons in Exposé"; and on each icon (search for `sidebarIconInk`:
//      four in FeatureList.swift, one below) take `.sidebarIconInk()`
//      off and put `.symbolRenderingMode(.hierarchical)` back where it
//      says `.sidebarIconInk(layered: true)`. The Makefile's `DEFINE`
//      can stay; it is of use for the next one.
//
// Without Exposé: docs/design/window.md, "Sidebar icons in Exposé", says how the
// fault was shown in a test copy by scaling one window alone.
//
// LAST CHECKED: macOS 27.2, 2026-12-14: still needed.
// Not reported to Apple from here; if it is, put the feedback number here.

extension View {
    /// Draws a sidebar row's icon in a foreground style of its own, so
    /// that Exposé does not make it blink (see above): in the accent
    /// color, or gray in a window that is not the active one, as the
    /// system's own style has it. `layered` is for a symbol drawn in
    /// levels, in place of `.symbolRenderingMode(.hierarchical)`. On an
    /// iPad, and with `SIDEBAR_ICONS_SYSTEM_STYLE` set, the icon is left
    /// to the system's style, as it was before the workaround.
    func sidebarIconInk(layered: Bool = false) -> some View {
        #if os(macOS) && !SIDEBAR_ICONS_SYSTEM_STYLE
        modifier(SidebarIconInk(isLayered: layered))
        #else
        symbolRenderingMode(layered ? .hierarchical : nil)
        #endif
    }
}

#if os(macOS) && !SIDEBAR_ICONS_SYSTEM_STYLE
private struct SidebarIconInk: ViewModifier {
    var isLayered: Bool
    @Environment(\.appearsActive) private var appearsActive
    @Environment(\.colorScheme) private var colorScheme
    /// Increased in a selected row, which is filled with the accent color.
    @Environment(\.backgroundProminence) private var prominence

    /// How much of the primary ink an icon is drawn in, in a window that
    /// is not active: what comes out as the system's gray there.
    private var dimmed: Double { colorScheme == .dark ? 0.235 : 0.15 }

    /// How strong a layered symbol's second and third levels are, of its
    /// first: the system's, in the accent color and in the gray.
    private var levels: (second: Double, third: Double) { appearsActive ? (0.6, 0.3) : (0.5, 0.25) }

    func body(content: Content) -> some View {
        // On the selection the accent color would not be seen: white there.
        let ink = prominence == .increased ? AnyShapeStyle(.white) : appearsActive ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary.opacity(dimmed))
        if isLayered {
            // Palette, not hierarchical: the same levels of the symbol,
            // each in the style given for it.
            content.symbolRenderingMode(.palette)
                .foregroundStyle(ink, ink.opacity(levels.second), ink.opacity(levels.third))
        } else {
            content.foregroundStyle(ink)
        }
    }
}
#endif

/// The row of something that opens in place of the model, or on it — a
/// drawing, a bill of materials, a render: its icon and name, and under
/// them its small picture when it has one, which its disclosure arrow
/// folds away. A click anywhere on it opens it, the picture included; on
/// one that is open, a click on its name types over the name, and a click
/// anywhere else goes back to the model.
struct SidebarOpenRow<Trailing: View>: View {
    /// What it is the row of: its name is typed over when the session's
    /// `renamingRow` is this, which its menu's Rename sets too.
    var id: UUID
    var session: DocumentSession
    var title: String
    /// An SF Symbol that has a filled form, which the open row shows.
    var symbol: String
    var isOpen: Bool
    var preview: CGImage?
    /// The shape, width over height, of a picture still to come: a space
    /// of it is held until it comes, so that the rows below stay put.
    var coming: CGFloat?
    /// Whether it is of something with a small picture, which an arrow
    /// before it folds away, kept so with the document's view
    /// (`DocumentSession.collapsedRows`).
    var foldsPicture = false
    var openHelp: String
    var placeholder: String
    /// Opens it, or, open, goes back to the model.
    var toggle: () -> Void
    var rename: ((String) -> Void)?
    @ViewBuilder var trailing: Trailing

    @State private var openedAt = Date.distantPast

    /// The key its picture's being folded away is kept by.
    static func pictureID(_ id: UUID) -> String { "picture-\(id.uuidString)" }

    var body: some View {
        let folded = foldsPicture && session.collapsedRows.contains(Self.pictureID(id))
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                if foldsPicture {
                    Button { setFolded(!folded) } label: {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .rotationEffect(.degrees(folded ? 0 : 90))
                            .frame(width: 14, height: 14)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help(folded ? "Show its picture" : "Fold its picture away")
                    // As close to the icon as the model's arrows are.
                    .padding(.trailing, -4)
                }
                Label {
                    RowName(
                        label: title, placeholder: placeholder, isActive: isOpen,
                        requested: session.renamingRow == id,
                        ended: { if session.renamingRow == id { session.renamingRow = nil } },
                        rename: rename, clicked: { nameClicked() }
                    )
                } icon: {
                    Image(systemName: isOpen ? symbol + ".fill" : symbol)
                        .sidebarIconInk()
                }
                Spacer(minLength: 0)
                trailing
            }
            if !folded, preview != nil || coming != nil {
                SidebarPicture(image: preview, aspect: coming ?? 1).padding(.leading, foldsPicture ? 38 : 22)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture(perform: toggle)
        .help(isOpen ? "Go back to the model" : openHelp)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default, toggle)
        .accessibilityActions {
            if foldsPicture {
                Button(folded ? "Show Picture" : "Fold Picture Away") { setFolded(!folded) }
            }
        }
        .onChange(of: isOpen, initial: true) { was, now in
            // Counted from when it opened: open all along, it is ready.
            if now, !was { openedAt = .now }
        }
    }

    private func setFolded(_ folded: Bool) {
        let key = Self.pictureID(id)
        if folded { session.collapsedRows.insert(key) } else { session.collapsedRows.remove(key) }
    }

    /// A click on the name opens what is shut. On what is open it is the
    /// second click of click, pause, click — unless it came so soon after
    /// the first that the two were one double click.
    private func nameClicked() {
        guard isOpen, rename != nil else { return toggle() }
        if Date.now.timeIntervalSince(openedAt) > doubleClickInterval { session.renamingRow = id }
    }
}

/// A small picture in the sidebar, under what it is of; or, while it is
/// still being made, a space of its shape, so that nothing below moves
/// when it comes.
struct SidebarPicture: View {
    var image: CGImage?
    /// The shape of the picture to come, width over height.
    var aspect: CGFloat
    /// Whether what the picture is of is still being worked out, which
    /// the space says; or, over a picture of it as it was, the picture.
    var isWorking = false
    /// Whether the picture is of something that has changed since.
    var isFaded = false

    var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: 1).resizable().scaledToFit()
                    .opacity(isWorking || isFaded ? 0.5 : 1)
                    .overlay { if isWorking { ProgressView().controlSize(.small) } }
            } else {
                Rectangle().fill(.quaternary)
                    .aspectRatio(max(aspect, 0.1), contentMode: .fit)
                    .overlay { if isWorking { ProgressView().controlSize(.small) } }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 3))
        .overlay(RoundedRectangle(cornerRadius: 3).stroke(.separator))
        .frame(maxWidth: .infinity, maxHeight: 110, alignment: .leading)
    }
}

extension SidebarOpenRow where Trailing == EmptyView {
    init(
        id: UUID, session: DocumentSession, title: String, symbol: String, isOpen: Bool, preview: CGImage? = nil,
        coming: CGFloat? = nil, foldsPicture: Bool = false, openHelp: String, placeholder: String,
        toggle: @escaping () -> Void, rename: ((String) -> Void)? = nil
    ) {
        self.init(
            id: id, session: session, title: title, symbol: symbol, isOpen: isOpen, preview: preview, coming: coming,
            foldsPicture: foldsPicture, openHelp: openHelp, placeholder: placeholder, toggle: toggle, rename: rename
        ) { EmptyView() }
    }
}

// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import SwiftUI
import simd

// The controls that float over the canvas: a rail of tools down the left
// that offers only what applies to what is selected, the view's controls
// and a sketch's constraints down the right, a line saying what the tool in
// hand expects, and what is selected along the bottom. A typical CAD app's
// arrangement: the model has the window, and the tools come to it.

/// A key that runs a rail item, and how it is shown beside it.
struct RailShortcut: Equatable {
    /// A lower-case character, or "esc", "return", "delete".
    var key: String
    var shift = false
    var command = false

    var chips: [String] {
        var chips = [String]()
        if shift { chips.append("⇧") }
        if command { chips.append("⌘") }
        switch key {
        case "esc": chips.append("Esc")
        case "return": chips.append("↵")
        case "delete": chips.append("⌫")
        default: chips.append(key.uppercased())
        }
        return chips
    }
}

/// One thing a rail offers.
/// What a tile shows in place of its symbol while what it stands for is
/// under way.
enum RailProgress: Equatable {
    /// Under way, with no saying how far.
    case busy
    /// This far, from zero to one.
    case share(Double)
}

/// Where a tile asks what is under way. A thing of its own, and not a
/// bare closure, so that the closure written after a `RailItem(…)` is
/// still its action.
struct RailProgressSource {
    var read: () -> RailProgress?
}

struct RailItem: Identifiable {
    var id: String
    var title: String
    /// A shorter name, for the line under a family's tile: "Center" for
    /// Center Rectangle.
    var shortTitle: String?
    var symbol: Symbol
    var shortcut: RailShortcut?
    /// Keys to show when the shortcut is someone else's to run — a menu
    /// command's.
    var shownKeys: [String]?
    /// Keys that run it too without being shown: an old key kept working
    /// for a while after its tool took another.
    var otherShortcuts: [RailShortcut] = []
    /// The variant or state under the title: "Off", "Shaded", "2 faces".
    var subtitle: String?
    /// The tool in hand, or a switch that is on.
    var isOn = false
    var isEnabled = true
    var isDestructive = false
    /// The color its symbol is drawn in, for a tile that tells how
    /// something stands: a sketch's status, green when it is fully
    /// constrained and red when it cannot be solved.
    var tint: Color?
    /// Why it is disabled, or what it does.
    var help: String?
    /// What it opens instead of doing something itself — or, on a split
    /// tile, as well.
    var menu: [RailItem] = []
    /// A split tile: a click or a tap runs its own action, and its menu of
    /// kindred things opens on a right-click, a click held down or a long
    /// press. Without it, an item with a menu only opens the menu.
    var isSplit = false
    /// A split tile grayed for what a click would do whose menu still
    /// opens on a click, for what in it can be done.
    var keepsMenu = false
    /// In a menu, a rule above it: the first of another kind of thing.
    var startsGroup = false
    /// What is under way, if anything is, for a ring on the tile in place
    /// of its symbol. Asked by the tile's face in a body of its own, so
    /// that each step redraws the ring and not the rail, still less
    /// whatever made the rail's items.
    var progress: RailProgressSource?
    var action: () -> Void = {}
    /// A control of its own that a click pops out beside the tile, in
    /// place of running an action: a slider, say. It is no command to be
    /// run by name or by key.
    var panel: (() -> AnyView)?

    var keys: [String] { shownKeys ?? shortcut?.chips ?? [] }

    /// Whether a click runs its action, rather than opening a menu only.
    var runsItself: Bool { menu.isEmpty || isSplit }

    /// Grayed, with a menu a click still opens (`keepsMenu`).
    var opensMenuDisabled: Bool { keepsMenu && isSplit && !isEnabled && menu.contains(where: \.isEnabled) }

    /// Itself, if it does something, and everything under it that does.
    var commands: [RailItem] { (runsItself && panel == nil ? [self] : []) + menu.flatMap(\.commands) }
}

/// What is drawn on a tile: its symbol, or while what it stands for is
/// under way (`RailItem.progress`) a ring that fills as that goes, or
/// turns where there is no saying how far it has got. It is the ring
/// exactly while its source says something is under way: whether that
/// has gone on long enough to be worth saying is the source's to judge.
private struct RailTileFace: View {
    var symbol: Symbol
    var progress: RailProgressSource?

    var body: some View {
        let now = progress?.read()
        ZStack {
            if let now {
                RailRing(progress: now).transition(.opacity)
            } else {
                Image(symbol: symbol).transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.15), value: now != nil)
        .accessibilityValue(Self.spoken(now))
    }

    static func spoken(_ progress: RailProgress?) -> String {
        switch progress {
        case nil: ""
        case .busy: "Working"
        case let .share(share): share.formatted(.percent.precision(.fractionLength(0)))
        }
    }
}

/// The ring itself, in the tile's own ink: a faint circle and over it as
/// much of one as has been done, from the top, or a quarter of one going
/// round.
private struct RailRing: View {
    var progress: RailProgress
    @State private var isTurning = false

    var body: some View {
        ZStack {
            Circle().stroke(lineWidth: 2).opacity(0.25)
            switch progress {
            case .busy:
                Circle()
                    .trim(from: 0, to: 0.25)
                    .stroke(style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .rotationEffect(.degrees(isTurning ? 270 : -90))
                    .animation(.linear(duration: 0.9).repeatForever(autoreverses: false), value: isTurning)
                    .onAppear { isTurning = true }
            case let .share(share):
                Circle()
                    // A sliver at zero, so that it is seen to have begun.
                    .trim(from: 0, to: max(0.03, min(share, 1)))
                    .stroke(style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.linear(duration: 0.2), value: share)
            }
        }
        .frame(width: RailMetrics.symbol + 2, height: RailMetrics.symbol + 2)
    }
}

/// How large a rail's buttons are: a pointer's size on a Mac, and a
/// finger's, 44 points each way, anywhere else.
enum RailMetrics {
    #if os(macOS)
    static let tile = CGSize(width: 32, height: 28)
    /// A button's height, which takes a click or a tap from edge to edge.
    static let row: CGFloat = 32
    static let spacing: CGFloat = 3
    static let corner: CGFloat = 8
    static let symbol: CGFloat = 13
    static let mark: CGFloat = 4
    #else
    static let tile = CGSize(width: 44, height: 40)
    static let row: CGFloat = 44
    static let spacing: CGFloat = 1
    static let corner: CGFloat = 11
    static let symbol: CGFloat = 17
    static let mark: CGFloat = 5
    #endif
    static let margin: CGFloat = 6

    /// How wide a rail is without its names, for what keeps clear of it.
    static let width = tile.width + 2 * margin
}

/// A rail of tools: a tile each, its name beside it.
struct ToolRail: View {
    var items: [RailItem]
    /// Switches kept at the foot, whatever is selected.
    var footer: [RailItem] = []
    /// Tiles on the right and names to their left, for the far side.
    var isTrailing = false

    /// The names hide until the pointer is over the rail, unless Settings
    /// says to keep them.
    @AppStorage(Preference.hidesRailNames) private var hidesNames = true
    /// Or never show them at all.
    @AppStorage(Preference.neverShowsRailNames) private var neverShowsNames = false
    /// Or keep the buttons too out of sight until the pointer is here.
    @AppStorage(Preference.hidesRails) private var hidesRails = false
    /// Distraction-free mode hides them so too (see `WindowChrome`).
    @AppStorage(Preference.distractionFree) private var isDistractionFree = false
    /// Only where there is sure to be a pointer to bring them back: the
    /// setting reaches an iPad from a Mac through iCloud (`CloudSettings`),
    /// and under a finger buttons out of sight would stay there.
    private var hidesRail: Bool {
        #if os(macOS)
        hidesRails || isDistractionFree
        #else
        false
        #endif
    }
    /// The window's scheme, which the canvas follows: it decides the
    /// tiles' tone and the names' (see `CanvasPalette`).
    @Environment(\.colorScheme) private var windowScheme
    @State private var isPointerOver = false
    /// Whether the names are up: they outlast the pointer by a moment, so
    /// that passing between two buttons does not make them flicker.
    @State private var showsNames = false
    @State private var hiding: Task<Void, Never>?
    /// The tile that has the keyboard, reached by Tab with keyboard
    /// navigation on: the names come up for it as for the pointer, and a
    /// rail kept out of sight comes into it.
    @FocusState private var focused: String?

    var body: some View {
        let isUp = showsNames || focused != nil
        let named = !hidesNames || (isUp && !neverShowsNames)
        let isLight = windowScheme == .light
        VStack(alignment: isTrailing ? .trailing : .leading, spacing: RailMetrics.spacing) {
            Spacer(minLength: 0)
            let tiles = ForEach(items) {
                RailButton(item: $0, isTrailing: isTrailing, showsName: named, isLight: isLight)
                    .focused($focused, equals: $0.id)
            }
            #if os(macOS)
            tiles
            #else
            // A sketch's rails are taller than an iPhone, or than an iPad's
            // window made small: a drag along one scrolls it.
            ScrollsWhenTall { VStack(alignment: isTrailing ? .trailing : .leading, spacing: RailMetrics.spacing) { tiles } }
            #endif
            Spacer(minLength: 0)
            if !footer.isEmpty {
                Capsule().fill(CanvasPalette(windowScheme).ink.opacity(0.25))
                    .frame(width: 18, height: 2).padding(.horizontal, (RailMetrics.tile.width - 18) / 2)
                ForEach(footer) {
                    RailButton(item: $0, isTrailing: isTrailing, showsName: named, isLight: isLight)
                        .focused($focused, equals: "footer." + $0.id)
                }
            }
        }
        .padding(.vertical, 8)
        .padding(.horizontal, RailMetrics.margin)
        // Out of sight, and out of the way of a click meant for the canvas,
        // until the pointer is over where they are; they linger as the
        // names do.
        .opacity(hidesRail && !isUp ? 0 : 1)
        .allowsHitTesting(!hidesRail || isUp)
        #if os(macOS)
        // Tab goes through a rail's tiles before it goes on.
        .focusSection()
        #endif
        .onHover { pointer(isOver: $0) }
        #if os(macOS)
        // What takes no clicks is told of no pointer either, so while the
        // buttons are away something else watches for it: a view that
        // tracks the pointer over the same ground and is never clicked.
        .background { if hidesRail { PointerWatcher { pointer(isOver: $0) } } }
        #endif
    }

    private func pointer(isOver over: Bool) {
        guard over != isPointerOver || (over && !showsNames) else { return }
        isPointerOver = over
        hiding?.cancel()
        if over {
            withAnimation(.easeOut(duration: 0.12)) { showsNames = true }
        } else {
            hiding = Task {
                try? await Task.sleep(for: .milliseconds(700))
                guard !Task.isCancelled, !isPointerOver else { return }
                withAnimation(.easeIn(duration: 0.25)) { showsNames = false }
            }
        }
    }
}

#if os(macOS)
/// Says when the pointer comes over where it is and when it goes, and
/// lets every click through to whatever is behind.
struct PointerWatcher: NSViewRepresentable {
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

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(
                rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                owner: self, userInfo: nil
            ))
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func mouseEntered(with event: NSEvent) { changed?(true) }
        override func mouseExited(with event: NSEvent) { changed?(false) }
    }
}
#endif

struct RailButton: View {
    var item: RailItem
    var isTrailing = false
    /// Whether its name and keys stand beside it.
    var showsName = true
    /// Light tiles with dark symbols and dark names beside them, for a
    /// window in light mode, where the canvas is light too.
    var isLight = false
    private var palette: CanvasPalette { .of(light: isLight) }
    @State private var isHovered = false
    /// Whether its control is popped out, for one that has one.
    @State private var showsPanel = false

    var body: some View {
        Group {
            if item.panel != nil {
                Button { showsPanel.toggle() } label: { label }
            } else if item.menu.isEmpty {
                Button {
                    #if os(iOS)
                    afterTyping(item.action)
                    #else
                    item.action()
                    #endif
                } label: { label }
            } else if item.opensMenuDisabled {
                // Grayed for what a click would do, and still a list of
                // the kindred things that can be done.
                Menu { menuEntries } label: { label }
                    .menuIndicator(.hidden)
                    .menuStyle(.button)
                    .fixedSize()
            } else if item.isSplit {
                // With its indicator hidden, a menu with a primary action
                // runs it on a click or a tap and opens on a click held
                // down or a long press.
                Menu { menuEntries } label: { label } primaryAction: { item.action() }
                    .menuIndicator(.hidden)
                    .menuStyle(.button)
                    .fixedSize()
                    #if os(macOS)
                    // And on a right-click, as anything's menu does on a
                    // Mac. Not on an iPad, where a context menu opens on a
                    // long press too, and would fight the menu for it.
                    .contextMenu { menuEntries }
                    #endif
            } else {
                Menu { menuEntries } label: { label }
                    .menuIndicator(.hidden)
                    .menuStyle(.button)
                    .fixedSize()
            }
        }
        .buttonStyle(.plain)
        .background(alignment: isTrailing ? .trailing : .leading) {
            if glassIsBehind {
                Color.clear
                    .frame(width: RailMetrics.tile.width, height: RailMetrics.tile.height)
                    .glassEffect(tileGlass, in: Self.tileShape)
                    .opacity(item.isEnabled ? 1 : 0.38)
            }
        }
        .disabled(!item.isEnabled && !item.opensMenuDisabled)
        .onHover { isHovered = $0 }
        .help(item.help ?? item.title)
        .accessibilityLabel(item.title)
    }

    /// The rows of its menu, each with its key, if it has one: as a badge
    /// at the row's end on a Mac, whose menus show no second line, and as
    /// that second line on an iPad, whose menus show no badge. Never as a
    /// key equivalent, which would take the key from a field being typed
    /// in (see `KeyCatcher`).
    ///
    /// A row that is on is a toggle that is on, which the menu ticks
    /// itself. It was its symbol swapped for a tick, which went with the
    /// symbols where the Mac's menus leave them out, as the Display menu
    /// does: nothing in it was ticked, not even the style in use.
    @ViewBuilder private var menuEntries: some View {
        ForEach(item.menu) { entry in
            let keys = entry.keys.joined()
            if entry.startsGroup { Divider() }
            Group {
                if entry.isOn {
                    Toggle(isOn: Binding(get: { true }, set: { _ in entry.action() })) {
                        menuRow(entry, keys: keys)
                    }
                } else {
                    Button(action: entry.action) { menuRow(entry, keys: keys) }
                }
            }
            #if os(macOS)
            .badge(keys.isEmpty ? nil : Text(keys))
            #endif
            .disabled(!entry.isEnabled)
        }
    }

    @ViewBuilder private func menuRow(_ entry: RailItem, keys: String) -> some View {
        Label(entry.title, symbol: entry.symbol)
        #if !os(macOS)
        if !keys.isEmpty { Text(keys) }
        #endif
    }

    private var label: some View {
        HStack(spacing: 9) {
            if isTrailing, showsName { caption.transition(.opacity) }
            tile
            if !isTrailing, showsName { caption.transition(.opacity) }
        }
        // One height whether or not the name is up, and whether or not it
        // has a second line: the buttons must not move when the names go.
        .frame(height: RailMetrics.row)
        .opacity(item.isEnabled ? 1 : 0.38)
        .contentShape(Rectangle())
    }

    /// What is drawn on the tile: the window's primary ink on clear glass,
    /// white on the accent tint of one that is on.
    private var tileInk: Color {
        if item.isOn || showsPanel { return .white }
        if item.isDestructive { return .red }
        return item.tint ?? .primary
    }

    /// Liquid Glass, as the toolbar's buttons are: it follows the window's
    /// light or dark appearance and answers the pointer and a press itself.
    private var tileGlass: Glass {
        item.isOn || showsPanel ? .regular.tint(.accentColor).interactive() : .regular.interactive()
    }

    private static let tileShape = RoundedRectangle(cornerRadius: RailMetrics.corner, style: .continuous)

    /// Whether the tile's glass is behind the button and not in its label.
    /// An iPad takes glass in a menu's label to be the whole label's, and
    /// spreads it from the tile to under the name as well.
    private var glassIsBehind: Bool {
        #if os(iOS)
        item.panel == nil && !item.menu.isEmpty
        #else
        false
        #endif
    }

    private var tile: some View {
        RailTileFace(symbol: item.symbol, progress: item.progress)
            .font(.system(size: RailMetrics.symbol, weight: .medium))
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(tileInk)
            .frame(width: RailMetrics.tile.width, height: RailMetrics.tile.height)
            .overlay(alignment: .bottomTrailing) {
                // A corner mark on what opens a list.
                if !item.menu.isEmpty {
                    Image(systemName: "arrowtriangle.right.fill")
                        .font(.system(size: RailMetrics.mark))
                        .rotationEffect(.degrees(45))
                        .foregroundStyle(item.isOn ? Color.white.opacity(0.7) : Color.secondary)
                        .padding(3)
                }
            }
            .contentShape(Self.tileShape)
            .glassEffect(glassIsBehind ? .identity : tileGlass, in: Self.tileShape)
            // Its control, from the tile and towards the canvas: the tile
            // stays where it is as the names beside it come and go.
            .popover(isPresented: $showsPanel, arrowEdge: isTrailing ? .leading : .trailing) {
                if let panel = item.panel { panel().presentationCompactAdaptation(.popover) }
            }
    }

    private var caption: some View {
        VStack(alignment: isTrailing ? .trailing : .leading, spacing: 0) {
            HStack(spacing: 4) {
                if isTrailing { chips }
                Text(item.title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.ink)
                if !isTrailing { chips }
            }
            if let subtitle = item.subtitle {
                Text(subtitle)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(palette.ink.opacity(0.6))
            }
        }
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, 5)
        .padding(.vertical, 2)
        .background {
            if isHovered, item.isEnabled {
                RoundedRectangle(cornerRadius: 6, style: .continuous).fill(palette.nameHovered)
            }
        }
        // Names sit on the model itself; a soft edge keeps them readable
        // over a part of their own tone.
        .shadow(color: palette.halo, radius: 2)
    }

    private var chips: some View {
        HStack(spacing: 2) {
            ForEach(item.keys, id: \.self) { key in
                Text(key)
                    .font(.system(size: 8.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(palette.ink.opacity(0.75))
                    .padding(.horizontal, 3)
                    .frame(minWidth: 13, minHeight: 13)
                    .background(RoundedRectangle(cornerRadius: 3).fill(palette.chip))
            }
        }
    }
}

/// How dim the rest of the model is behind the sketch being edited: what
/// the sketch's Dim Model tile pops out. The canvas follows it as it is
/// dragged, and it is kept for every sketch after (`Preference.sketchDimming`).
struct SketchDimmingControl: View {
    @AppStorage(Preference.sketchDimming) private var dimming = Preference.defaultSketchDimming

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Dim Model").font(.headline)
                Spacer()
                Text(dimming, format: .percent.precision(.fractionLength(0)))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            Slider(value: $dimming, in: 0...1) {
                Text("Dim Model")
            } minimumValueLabel: {
                Image(systemName: "cube.fill").help("As it is")
            } maximumValueLabel: {
                Image(systemName: "cube.transparent").help("All but gone")
            }
            .labelsHidden()
            .accessibilityValue(Text(dimming, format: .percent.precision(.fractionLength(0))))
            HStack(alignment: .firstTextBaseline) {
                Text("How far the rest of the model stands back behind the sketch.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button("Reset") { dimming = Preference.defaultSketchDimming }
                    .disabled(abs(dimming - Preference.defaultSketchDimming) < 0.005)
            }
        }
        .padding(14)
        .frame(width: 270)
    }
}

/// What the tool in hand expects, across the top of the canvas.
struct HintCard: View {
    var symbol: Symbol
    /// Empty where only the detail or the failure is said.
    var text: String
    var detail: String?
    var detailColor: Color = .secondary
    var failure: String?
    /// More of what the detail says, under the pointer.
    var detailHelp: String?
    /// A card of its own floating over the canvas; false where it sits in
    /// something that has its own ground, at the top of the inspector.
    var isCard = true
    /// A button at the end of the card, for what a key ends elsewhere.
    var button: (title: String, action: () -> Void)?
    @Environment(\.colorScheme) private var scheme

    /// The same, set into what has its own ground.
    var plain: HintCard {
        var plain = self
        plain.isCard = false
        return plain
    }

    var body: some View {
        let palette = CanvasPalette(scheme)
        let content = HStack(alignment: .top, spacing: 10) {
            Image(symbol: symbol)
                .font(.system(size: 15, weight: .medium))
                .symbolRenderingMode(.hierarchical)
                .frame(width: 34, height: 30)
                .background {
                    if isCard {
                        RoundedRectangle(cornerRadius: 6).fill(palette.inset)
                    } else {
                        RoundedRectangle(cornerRadius: 6).fill(.quaternary)
                    }
                }
            VStack(alignment: .leading, spacing: 2) {
                if !text.isEmpty { Text(text).font(.system(size: 12, weight: .medium)) }
                if let detail {
                    let line = Text(detail).font(.system(size: 11)).foregroundStyle(detailColor)
                    if let detailHelp { line.help(detailHelp) } else { line }
                }
                if let failure {
                    Label(failure, systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            // One line is beside the middle of the symbol.
            .frame(minHeight: 30)
            if let button {
                Spacer(minLength: 0)
                Button(button.title, action: button.action)
                    .font(.system(size: 14, weight: .semibold))
                    .frame(minHeight: 30)
            }
        }
        if isCard {
            content
                .foregroundStyle(palette.ink)
                .padding(8)
                .frame(maxWidth: 360, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous).fill(palette.card)
                        .shadow(color: palette.tileShadow, radius: 3, y: 1)
                )
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(palette.cardEdge))
        } else {
            content.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Where the window's hint comes from: worked out when it is shown, in the
/// body that shows it, so that what it reads of the session draws that
/// body again and nothing round it.
struct HintSource {
    let card: () -> HintCard?
}

/// The hint, in a body of its own: a card floating over the canvas, or a
/// section at the top of the inspector.
struct HintSlot: View {
    var source: HintSource
    var isInInspector = false

    var body: some View {
        if let card = source.card() {
            if isInInspector {
                Section { card.plain }
            } else {
                card
            }
        }
    }
}

extension EnvironmentValues {
    /// The hint while it is at the top of the inspector rather than over
    /// the canvas: set by the window on whatever the inspector holds.
    @Entry var inspectorHint: HintSource?
}

/// The first section of whatever the inspector holds — the selection's,
/// a tool's — while the hint is there: what the tool in hand expects.
struct InspectorHint: View {
    @Environment(\.inspectorHint) private var source

    var body: some View {
        if let source { HintSlot(source: source, isInInspector: true) }
    }
}

/// What is selected and, with a tool in hand, how to end it.
struct SelectionBar: View {
    var summary: String?
    var onCancel: (() -> Void)?
    var onDone: (() -> Void)?
    @Environment(\.colorScheme) private var scheme
    /// On an iPhone the buttons are a finger's size and name no keys.
    @Environment(\.phoneRoom) private var phone
    private var palette: CanvasPalette { CanvasPalette(scheme) }

    var body: some View {
        HStack(spacing: 10) {
            if let summary {
                Text(summary).font(.system(size: 11, weight: .medium)).foregroundStyle(palette.ink.opacity(0.85))
            }
            if let onCancel { pill("Cancel", key: "Esc", action: onCancel) }
            if let onDone { pill("Done", key: "↵", action: onDone) }
        }
        .shadow(color: palette.halo, radius: 2)
    }

    private func pill(_ title: String, key: String, action: @escaping () -> Void) -> some View {
        Button {
            #if os(iOS)
            afterTyping(action)
            #else
            action()
            #endif
        } label: {
            HStack(spacing: 5) {
                Text(title).font(.system(size: phone == nil ? 11 : 15, weight: .semibold))
                if phone == nil {
                    Text(key)
                        .font(.system(size: 8.5, weight: .semibold, design: .rounded))
                        .padding(.horizontal, 3)
                        .frame(minHeight: 13)
                        .background(RoundedRectangle(cornerRadius: 3).fill(palette.pillKey))
                }
            }
            .foregroundStyle(palette.ink)
            .padding(.horizontal, phone == nil ? 8 : 16)
            .padding(.vertical, phone == nil ? 4 : 8)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous).fill(palette.pill)
                    .shadow(color: palette.tileShadow, radius: 1.5, y: 1)
            )
        }
        .buttonStyle(.plain)
    }
}

/// The numbers of an extrusion under way.
struct ExtrudePanel: View {
    var tool: ExtrudeTool
    var failure: String?
    var change: ((inout ExtrudeTool) -> Void) -> Void
    @Environment(\.phoneRoom) private var phone
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = CanvasPalette(scheme)
        VStack(alignment: .leading, spacing: 8) {
            Text(tool.heading).font(.system(size: 12, weight: .semibold))
            row("Profile") {
                Text(tool.sketchLabel)
                    .font(.system(size: 11))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(palette.well))
            }
            row("Regions", caption: tool.regions.isEmpty ? "Click one to pull it alone" : "Shift-click for more") {
                HStack(spacing: 4) {
                    Text(DocumentSession.regionsTitle(chosen: tool.regions.count, of: tool.regionCount))
                        .font(.system(size: 11))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(palette.well))
                    if !tool.regions.isEmpty {
                        Button {
                            change { $0.regions = [] }
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .help("Pull the whole sketch")
                    }
                }
            }
            row("Sides", caption: tool.sides.title) {
                Picker("Sides", selection: Binding(
                    get: { tool.sides }, set: { value in change { $0.sides = value } }
                )) {
                    ForEach(ExtrudeSides.allCases) { Image(systemName: $0.symbol).tag($0).help($0.title) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
            row("Extent") {
                Picker("Extent", selection: Binding(
                    get: { tool.reach }, set: { value in change { $0.reach = value } }
                )) {
                    ForEach(ExtrudeReach.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
                .help("Its own distance, or through or up to the body it works on. Pulling the arrow goes back to a distance.")
            }
            if tool.reach == .length {
                row("Distance") {
                    HStack(spacing: 4) {
                        // Takes the document's named values (`valueContext`), and a
                        // calculation that names one is kept, to follow it.
                        NumberField(
                            title: "Distance", value: tool.distanceShown, formula: tool.distanceFormula, places: 3,
                            follows: tool.distanceFormula != nil
                        ) { value, formula in
                            if let value { change { $0.distance = value; $0.distanceFormula = formula } }
                        }
                            .textFieldStyle(.roundedBorder)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 70)
                        UnitText("mm").font(.system(size: 11)).foregroundStyle(.secondary).fixedSize()
                        Stepper("Distance", value: Binding(
                            get: { tool.distance }, set: { value in change { $0.distance = value; $0.distanceFormula = nil } }
                        ), step: 1)
                            .labelsHidden()
                    }
                }
            } else {
                row("Direction") {
                    Button(tool.isAgainst ? "Against Normal" : "Along Normal") {
                        change { $0.distance = -$0.distance }
                    }
                    .controlSize(.small)
                    .help("Which way it goes through or up to the body; click to flip")
                }
            }
            if tool.isTwoSided {
                row("Second Extent", caption: "The other way") {
                    Picker("Second Extent", selection: Binding(
                        get: { tool.secondReach }, set: { value in change { $0.secondReach = value } }
                    )) {
                        ForEach(ExtrudeReach.second) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    .help("How far the second side goes: its own distance, or through or up to the body it works on.")
                }
            }
            if tool.showsSecondArrow {
                row("Second Distance", caption: "The other way") {
                    HStack(spacing: 4) {
                        NumberField(
                            title: "Second Distance", value: tool.secondDistance,
                            formula: tool.secondDistanceFormula, places: 3,
                            follows: tool.secondDistanceFormula != nil
                        ) { value, formula in
                            if let value { change { $0.secondDistance = abs(value); $0.secondDistanceFormula = formula } }
                        }
                            .textFieldStyle(.roundedBorder)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 70)
                        UnitText("mm").font(.system(size: 11)).foregroundStyle(.secondary).fixedSize()
                    }
                    .help("How far it goes the other way from where it starts.")
                }
            }
            row("Start Offset", caption: tool.startsAtReference
                ? (tool.startOffset == 0 ? "At its face or plane" : "On from its face or plane")
                : (tool.startOffset == 0 ? "At the sketch" : "On from the sketch")) {
                HStack(spacing: 4) {
                    NumberField(
                        title: "Start Offset", value: tool.startOffset, formula: tool.startOffsetFormula, places: 3,
                        follows: tool.startOffsetFormula != nil
                    ) { value, formula in
                        if let value { change { $0.setStartOffset(value, formula: formula) } }
                    }
                        .textFieldStyle(.roundedBorder)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 70)
                    UnitText("mm").font(.system(size: 11)).foregroundStyle(.secondary).fixedSize()
                }
                .help(tool.startOffsetHelp + " A face or a plane to start at is picked in the inspector once it is made.")
            }
            row("Taper", caption: tool.reach.isUpTo ? "Straight up to a face" : nil) {
                HStack(spacing: 4) {
                    NumberField(
                        title: "Taper", value: tool.taper, unit: "°", formula: tool.taperFormula, places: 3,
                        follows: tool.taperFormula != nil
                    ) { value, formula in
                        if let value { change { $0.setTaper(value, formula: formula) } }
                    }
                        .textFieldStyle(.roundedBorder)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 70)
                    Text("°").font(.system(size: 11)).foregroundStyle(.secondary).fixedSize()
                }
                .disabled(tool.reach.isUpTo)
                .help("How far the sides lean out as they leave the sketch; negative leans them in")
            }
            row("Result", caption: tool.resultTitle) {
                Picker("Result", selection: Binding(
                    get: { tool.result }, set: { value in change { $0.result = value } }
                )) {
                    ForEach(ExtrudeResult.allCases) { result in
                        Image(symbol: result.symbol).tag(result).help(result.title)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
            if let failure {
                Label(failure, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
        .padding(10)
        .frame(width: phone == nil ? 250 : 290, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(palette.card)
                .shadow(color: palette.tileShadow, radius: 3, y: 1)
        )
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(palette.cardEdge))
    }

    private func row(_ title: String, caption: String? = nil, @ViewBuilder control: () -> some View) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.system(size: 11, weight: .medium))
                if let caption {
                    Text(caption).font(.system(size: 9.5)).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            control()
        }
    }
}

/// The arrow an extrusion is pulled by, drawn over the canvas where the
/// session says a press takes hold of it, with the distance beside it. A
/// click on the distance opens it for typing, as a sketch dimension's
/// number opens: a number, a calculation or a named value, Return to take
/// it and Escape to leave it. Right through the body there is neither.
/// Two-sided, the second side has an arrow and a distance of its own, the
/// other way from where the pull starts.
/// A start offset is shown too, from what it is counted from to where the
/// pull starts, and its number opens the same way.
struct ExtrudeHandle: View {
    var tool: ExtrudeTool
    var viewpoint: Viewpoint
    var model: DimensionalModel
    /// Changes the tool, as `ExtrudePanel` does; nil leaves the distance
    /// shut to typing.
    var change: (((inout ExtrudeTool) -> Void) -> Void)?
    /// Whether the distance is open for typing. Set from outside to open it.
    @Binding var isEditing: Bool
    /// Whether the start offset is open for typing.
    @State private var isEditingOffset = false
    /// Whether the second side's distance is.
    @State private var isEditingSecond = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.lengthUnit) private var lengthUnit

    init(
        tool: ExtrudeTool, viewpoint: Viewpoint, model: DimensionalModel,
        isEditing: Binding<Bool> = .constant(false),
        change: (((inout ExtrudeTool) -> Void) -> Void)? = nil
    ) {
        self.tool = tool
        self.viewpoint = viewpoint
        self.model = model
        self._isEditing = isEditing
        self.change = change
    }

    var body: some View {
        let ink = CanvasPalette(scheme).ink
        GeometryReader { geometry in
            let size = geometry.size
            let projection = viewpoint.screenProjection(in: size, model: model)
            if let from = projection.project(SIMD3<Float>(tool.start)),
               let to = projection.project(SIMD3<Float>(tool.tip)) {
                let start = CGPoint(x: CGFloat(from.x), y: CGFloat(from.y))
                let tip = CGPoint(x: CGFloat(to.x), y: CGFloat(to.y))
                ZStack {
                    // Right through the body there is no distance to show
                    // or pull: the arrow is not drawn either (`showsArrow`).
                    if tool.showsArrow { distanceDisplay(start: start, tip: tip, ink: ink) }
                    if tool.startOffset != 0 || isEditingOffset, let at = projection.project(SIMD3<Float>(tool.anchor)) {
                        offsetDisplay(base: CGPoint(x: CGFloat(at.x), y: CGFloat(at.y)), start: start, ink: ink)
                    }
                    if tool.showsSecondArrow, let at = projection.project(SIMD3<Float>(tool.secondTip)) {
                        secondDisplay(start: start, tip: CGPoint(x: CGFloat(at.x), y: CGFloat(at.y)), ink: ink)
                    }
                }
            }
        }
    }

    /// The line the arrow is pulled along, from where the pull starts, and
    /// the distance beside it.
    @ViewBuilder
    private func distanceDisplay(start: CGPoint, tip: CGPoint, ink: Color) -> some View {
        let labelAt = CGPoint(x: (start.x + tip.x) / 2 + 34, y: (start.y + tip.y) / 2)
        ZStack {
            Path { path in
                path.move(to: start)
                path.addLine(to: tip)
            }
            .stroke(ink.opacity(0.85), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
            Circle().fill(ink).frame(width: 5, height: 5).position(start)
            // The arrow itself is the scene's: see `HandleLayer`.
        }
        // The arrow is taken hold of through the canvas, which
        // knows where it is (`toolHandle`), and not here.
        .allowsHitTesting(false)
        if isEditing, let change {
            CanvasValueField(
                initial: tool.distanceFormula.map { "=" + $0 }
                    ?? NumberField.format(lengthUnit.length(tool.distanceShown), places: 4),
                unit: "mm", marks: " "
            ) { entry in
                isEditing = false
                if let entry {
                    change { $0.distance = entry.value; $0.distanceFormula = entry.formula }
                }
            }
            .position(labelAt)
        } else {
            // A button, and not a tap on the text, so that the
            // click is its own and not the canvas's beneath it.
            // A click opens it; so does the double-click a sketch
            // dimension is opened with.
            Button {
                isEditingOffset = false
                isEditingSecond = false
                isEditing = true
            } label: {
                Text(label(tool.distance))
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 4).fill(.white))
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color(red: 0.25, green: 0.45, blue: 1), lineWidth: 1.5))
            }
            .buttonStyle(.plain)
            .allowsHitTesting(change != nil && tool.grip == nil)
            .help(change == nil ? "" : "Click to type a distance.")
            .accessibilityLabel("Distance")
            .accessibilityValue(label(tool.distance))
            .position(labelAt)
        }
    }

    /// The start offset where it is: a finer line from what it is counted
    /// from, the sketch or the face or plane the extrusion starts at, to
    /// where the pull starts, and its number on the other side of the
    /// line from the distance's. A click opens the number for typing, as
    /// the distance's opens; it is not pulled, having no arrow of its own.
    @ViewBuilder
    private func offsetDisplay(base: CGPoint, start: CGPoint, ink: Color) -> some View {
        let labelAt = CGPoint(x: (base.x + start.x) / 2 - 34, y: (base.y + start.y) / 2)
        ZStack {
            Path { path in
                path.move(to: base)
                path.addLine(to: start)
            }
            .stroke(ink.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
            Circle().stroke(ink, lineWidth: 1).frame(width: 5, height: 5).position(base)
            // Where the pull starts, when no arrow's line ends there.
            if !tool.showsArrow { Circle().fill(ink).frame(width: 5, height: 5).position(start) }
        }
        .allowsHitTesting(false)
        if isEditingOffset, let change {
            CanvasValueField(
                initial: tool.startOffsetFormula.map { "=" + $0 }
                    ?? NumberField.format(lengthUnit.length(tool.startOffset), places: 4),
                unit: "mm", marks: " "
            ) { entry in
                isEditingOffset = false
                if let entry { change { $0.setStartOffset(entry.value, formula: entry.formula) } }
            }
            .position(labelAt)
        } else {
            Button {
                isEditing = false
                isEditingSecond = false
                isEditingOffset = true
            } label: {
                Text(label(tool.startOffset))
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 4).fill(.white))
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color(white: 0.45), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .allowsHitTesting(change != nil && tool.grip == nil)
            .help(change == nil ? "" : "The start offset. Click to type it.")
            .accessibilityLabel("Start Offset")
            .accessibilityValue(label(tool.startOffset))
            .position(labelAt)
        }
    }

    /// The second side, two-sided: the line its arrow is pulled along, the
    /// other way from where the pull starts, and its distance beside it,
    /// which a click opens for typing as the first side's opens.
    @ViewBuilder
    private func secondDisplay(start: CGPoint, tip: CGPoint, ink: Color) -> some View {
        let labelAt = CGPoint(x: (start.x + tip.x) / 2 + 34, y: (start.y + tip.y) / 2)
        ZStack {
            Path { path in
                path.move(to: start)
                path.addLine(to: tip)
            }
            .stroke(ink.opacity(0.85), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
            Circle().fill(ink).frame(width: 5, height: 5).position(start)
            // Its arrow is the scene's too, taken hold of through the canvas.
        }
        .allowsHitTesting(false)
        if isEditingSecond, let change {
            CanvasValueField(
                initial: tool.secondDistanceFormula.map { "=" + $0 }
                    ?? NumberField.format(lengthUnit.length(tool.secondDistance), places: 4),
                unit: "mm", marks: " "
            ) { entry in
                isEditingSecond = false
                if let entry {
                    change { $0.secondDistance = abs(entry.value); $0.secondDistanceFormula = entry.formula }
                }
            }
            .position(labelAt)
        } else {
            Button {
                isEditing = false
                isEditingOffset = false
                isEditingSecond = true
            } label: {
                Text(label(tool.secondDistance))
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 4).fill(.white))
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color(red: 0.25, green: 0.45, blue: 1), lineWidth: 1.5))
            }
            .buttonStyle(.plain)
            .allowsHitTesting(change != nil && tool.grip == nil)
            .help(change == nil ? "" : "The second side's distance. Click to type it.")
            .accessibilityLabel("Second Distance")
            .accessibilityValue(label(tool.secondDistance))
            .position(labelAt)
        }
    }

    /// A distance as its label says it, in the document's unit.
    private func label(_ distance: Double) -> String {
        lengthUnit.said(distance == 0 ? 0 : distance, places: max(2, lengthUnit.usualPlaces))
    }
}

/// The three planes a sketch can start on, as tiles round the origin, with
/// the axes they lie between.
struct PlanePickOverlay: View {
    var pick: PlanePick
    var viewpoint: Viewpoint
    var model: DimensionalModel
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = CanvasPalette(scheme)
        Canvas { context, size in
            let projection = viewpoint.screenProjection(in: size, model: model)
            // Everything here is the active part's: its origin, its axes
            // and its planes, where the part stands.
            func point(_ position: SIMD3<Float>) -> CGPoint? {
                projection.project(pick.place(position)).map { CGPoint(x: CGFloat($0.x), y: CGFloat($0.y)) }
            }
            let side = DocumentSession.tileSize(forRadius: viewpoint.radius(in: model))
            let axes: [(SIMD3<Float>, Color)] = [
                (SIMD3(1, 0, 0), palette.axes[0]),
                (SIMD3(0, 1, 0), palette.axes[1]),
                (SIMD3(0, 0, 1), palette.axes[2]),
            ]
            if let origin = point(.zero) {
                for (axis, color) in axes {
                    guard let end = point(axis * side * 6) else { continue }
                    var line = Path()
                    line.move(to: origin)
                    line.addLine(to: end)
                    context.stroke(line, with: .color(color), lineWidth: 1)
                }
            }
            if let plane = pick.hovered {
                // Spaced as the sketch's grid will be when the plane is
                // taken, so that the one carries straight on as the other.
                drawGrid(on: plane, in: &context, span: viewpoint.visibleHalfHeight(in: model), ink: palette.ink, point: point)
            }
            for plane in PrincipalPlane.allCases {
                let corners = pick.tile(plane, size: side, toward: viewpoint.direction).compactMap {
                    projection.project($0).map { CGPoint(x: CGFloat($0.x), y: CGFloat($0.y)) }
                }
                guard corners.count == 4 else { continue }
                var tile = Path()
                tile.addLines(corners)
                tile.closeSubpath()
                let isHovered = pick.hovered == plane
                context.fill(tile, with: .color(isHovered ? palette.planeTileHovered : palette.planeTile))
                context.stroke(tile, with: .color(palette.ink.opacity(isHovered ? 0.9 : 0.3)), lineWidth: 1)
                let middle = CGPoint(
                    x: corners.map(\.x).reduce(0, +) / 4, y: corners.map(\.y).reduce(0, +) / 4
                )
                context.draw(
                    Text(plane.planeName).font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(palette.ink.opacity(isHovered ? 1 : 0.6)),
                    at: middle
                )
            }
        }
        .allowsHitTesting(false)
    }

    /// The grid of the plane under the pointer (see `PlaneGrid`).
    private func drawGrid(
        on plane: PrincipalPlane, in context: inout GraphicsContext, span: Float, ink: Color,
        point: (SIMD3<Float>) -> CGPoint?
    ) {
        let (u, v): (SIMD3<Float>, SIMD3<Float>) = switch plane {
        case .xy: (SIMD3(1, 0, 0), SIMD3(0, 1, 0))
        case .xz: (SIMD3(1, 0, 0), SIMD3(0, 0, 1))
        case .yz: (SIMD3(0, 1, 0), SIMD3(0, 0, 1))
        }
        PlaneGrid.draw(u: u, v: v, span: span, in: &context, ink: ink) { point($0) }
    }
}

/// The grid of the plane a sketch is drawn on, under what is drawn, for as
/// long as the sketch is open. Its step follows how near the view is, so
/// zooming in brings finer lines.
struct SketchGridOverlay: View {
    var plane: SketchPlane
    var viewpoint: Viewpoint
    var model: DimensionalModel
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let ink = CanvasPalette(scheme).ink
        Canvas { context, size in
            let projection = viewpoint.screenProjection(in: size, model: model)
            let span = viewpoint.visibleHalfHeight(in: model)
            PlaneGrid.draw(u: plane.xAxis, v: plane.yAxis, span: span, in: &context, ink: ink) { position in
                projection.project(plane.origin + position).map { CGPoint(x: CGFloat($0.x), y: CGFloat($0.y)) }
            }
        }
        .allowsHitTesting(false)
    }
}

/// What an empty model shows: the world's axes from the origin and the XY
/// plane's grid as a floor, so that there is a place to start rather than
/// a blank. The floor stays while a plane is being chosen, until another
/// plane is under the pointer and shows its own grid.
struct EmptySceneOverlay: View {
    var viewpoint: Viewpoint
    var model: DimensionalModel
    /// Whether the axes are drawn: not while a plane is chosen, which draws
    /// its own.
    var showsAxes = true
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = CanvasPalette(scheme)
        Canvas { context, size in
            let projection = viewpoint.screenProjection(in: size, model: model)
            func point(_ position: SIMD3<Float>) -> CGPoint? {
                projection.project(position).map { CGPoint(x: CGFloat($0.x), y: CGFloat($0.y)) }
            }
            PlaneGrid.draw(
                u: SIMD3(1, 0, 0), v: SIMD3(0, 1, 0), span: viewpoint.visibleHalfHeight(in: model),
                in: &context, ink: palette.ink, point: point
            )
            guard showsAxes, let origin = point(.zero) else { return }
            let reach = DocumentSession.tileSize(forRadius: viewpoint.radius(in: model)) * 6
            for (index, axis) in [SIMD3<Float>(1, 0, 0), SIMD3(0, 1, 0), SIMD3(0, 0, 1)].enumerated() {
                guard let end = point(axis * reach) else { continue }
                var line = Path()
                line.move(to: origin)
                line.addLine(to: end)
                context.stroke(line, with: .color(palette.axes[index]), lineWidth: 1)
            }
        }
        .allowsHitTesting(false)
    }
}

/// Every command there is just now, to type the name of.
struct CommandSearch: View {
    var items: [RailItem]
    var onClose: () -> Void
    @State private var query = ""
    @FocusState private var isFocused: Bool
    /// The row Return runs, which ↑ and ↓ move: the first, until they do.
    @State private var chosen: String?

    private var matches: [RailItem] {
        let wanted = query.trimmingCharacters(in: .whitespaces).lowercased()
        // A tile that stands for a family is also one of the family's own
        // entries: listed once.
        var seen = Set<String>()
        let enabled = items.filter { $0.isEnabled && seen.insert($0.title).inserted }
        guard !wanted.isEmpty else { return enabled }
        return enabled.filter { $0.title.lowercased().contains(wanted) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField("Search commands", text: $query)
                .textFieldStyle(.roundedBorder)
                .focused($isFocused)
                .onSubmit {
                    if let item = matches.first(where: { $0.id == current }) ?? matches.first { run(item) }
                }
                // ↑ and ↓ go through what is listed, the field keeping
                // the keys for what is typed.
                .onKeyPress(.downArrow) { move(by: 1) }
                .onKeyPress(.upArrow) { move(by: -1) }
                .onChange(of: query) { chosen = nil }
            ScrollViewReader { scroller in
            ScrollView {
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(matches) { item in
                        Button { run(item) } label: {
                            HStack {
                                Image(symbol: item.symbol).symbolRenderingMode(.hierarchical).frame(width: 20)
                                Text(item.title)
                                Spacer()
                                Text(item.keys.joined(separator: " ")).foregroundStyle(.secondary)
                            }
                            .contentShape(Rectangle())
                            .padding(.vertical, 3)
                            .padding(.horizontal, 4)
                            .background(
                                RoundedRectangle(cornerRadius: 4)
                                    .fill(item.id == current ? Color.accentColor.opacity(0.25) : .clear)
                            )
                        }
                        .buttonStyle(.plain)
                        .id(item.id)
                        .accessibilityAddTraits(item.id == current ? .isSelected : [])
                    }
                    if matches.isEmpty {
                        Text("Nothing by that name applies here.").foregroundStyle(.secondary)
                    }
                }
            }
            .frame(maxHeight: 280)
            .onChange(of: chosen) { _, id in if let id { scroller.scrollTo(id) } }
            }
        }
        .font(.system(size: 12))
        .padding(10)
        .frame(width: 260)
        .onAppear { isFocused = true }
    }

    /// The row Return would run.
    private var current: String? {
        chosen.flatMap { id in matches.contains { $0.id == id } ? id : nil } ?? matches.first?.id
    }

    private func move(by step: Int) -> KeyPress.Result {
        let ids = matches.map(\.id)
        guard !ids.isEmpty else { return .ignored }
        let index = current.flatMap(ids.firstIndex) ?? 0
        chosen = ids[min(max(index + step, 0), ids.count - 1)]
        return .handled
    }

    private func run(_ item: RailItem) {
        onClose()
        item.action()
    }
}

/// A key pressed over the canvas, told the same way on a Mac and an iPad:
/// the keys a rail names, and the modifiers held with them.
struct KeyStroke: Equatable {
    enum Key: Equatable {
        case escape, `return`, delete, space, tab
        /// The arrows, which step through what the canvas can pick
        /// (`CanvasKeyPicking.swift`) and turn the view with Option.
        case left, right, up, down
        /// Any other key: what it types, in lower case.
        case character(String)
    }

    var key: Key
    /// Shift, Command, Option and Control; no others.
    var modifiers: CanvasModifiers = []
}

extension RailShortcut {
    /// Whether a key press is this shortcut.
    func matches(_ stroke: KeyStroke) -> Bool {
        var wanted = CanvasModifiers()
        if shift { wanted.insert(.shift) }
        if command { wanted.insert(.command) }
        guard stroke.modifiers == wanted else { return false }
        switch key {
        case "esc": return stroke.key == .escape
        case "return": return stroke.key == .return
        case "delete": return stroke.key == .delete
        default: return stroke.key == .character(key)
        }
    }
}

#if os(macOS)
import AppKit

/// Keys for the window's tools, taken before the menus see them — unless
/// something is being typed into.
///
/// A monitor, not key equivalents on buttons: those are asked before the
/// field being typed in, and a tool on the L key would eat every L of a
/// feature's name.
struct KeyCatcher: View {
    /// Told whether the canvas has the keyboard, for the Tools menu, whose
    /// keys are these (`KeyMenu.swift`).
    var owner: KeyboardOwner?
    /// True when the key was used.
    var handle: (KeyStroke) -> Bool

    var body: some View {
        Monitor(owner: owner, handle: handle).frame(width: 0, height: 0)
    }

    private struct Monitor: NSViewRepresentable {
        var owner: KeyboardOwner?
        var handle: (KeyStroke) -> Bool

        func makeNSView(context: Context) -> CatcherView {
            let view = CatcherView()
            view.handle = handle
            view.owner = owner
            return view
        }

        func updateNSView(_ view: CatcherView, context: Context) {
            view.handle = handle
            view.owner = owner
        }
    }

    final class CatcherView: NSView {
        var handle: ((KeyStroke) -> Bool)?
        var owner: KeyboardOwner?
        private var monitor: Any?
        private var watching = [NSObjectProtocol]()
        private var responder: NSKeyValueObservation?

        /// What holds the keys pressed now, as far as the canvas is
        /// concerned: nil while they are not this window's at all — it is
        /// not the one keys go to, or a sheet is over it. A screenshot's
        /// window takes no keys (see `ScreenshotMode`).
        private var holder: KeyHolder? {
            guard !ScreenshotMode.isOn, let window, window.isKeyWindow, window.attachedSheet == nil else { return nil }
            return KeyHolder(window.firstResponder)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            stopWatching()
            guard let window else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard !ScreenshotMode.isOn, let self, let window = self.window, event.window === window,
                      window.attachedSheet == nil
                else { return event }
                // A field keeps every key; a button or a switch reached by
                // Tab keeps Space, Return, Tab and the arrows; the list keeps
                // its arrows (`KeyHolder`).
                let stroke = KeyStroke(event)
                guard KeyHolder(window.firstResponder).leaves(stroke) else { return event }
                return self.handle?(stroke) == true ? nil : event
            }
            // Whatever changes who a key would go to is told to the menu,
            // once it has settled: a sheet is not yet attached as it begins.
            let names = [
                NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification,
                NSWindow.willBeginSheetNotification, NSWindow.didEndSheetNotification,
            ]
            for name in names {
                watching.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    Task { @MainActor in self?.tell() }
                })
            }
            responder = window.observe(\.firstResponder) { [weak self] _, _ in
                Task { @MainActor in self?.tell() }
            }
            tell()
        }

        private func tell() {
            owner?.set(self, holder: window == nil ? nil : holder ?? .elsewhere)
        }

        private func stopWatching() {
            watching.forEach(NotificationCenter.default.removeObserver)
            watching = []
            responder = nil
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            super.viewWillMove(toWindow: newWindow)
            if newWindow == nil {
                if let monitor { NSEvent.removeMonitor(monitor) }
                monitor = nil
                stopWatching()
                owner?.set(self, has: nil)
            }
        }
    }
}

extension KeyStroke {
    /// A key press as AppKit tells it.
    init(_ event: NSEvent) {
        let flags = event.modifierFlags
        var modifiers = CanvasModifiers()
        if flags.contains(.shift) { modifiers.insert(.shift) }
        if flags.contains(.command) { modifiers.insert(.command) }
        if flags.contains(.option) { modifiers.insert(.option) }
        if flags.contains(.control) { modifiers.insert(.control) }
        let key: Key = switch event.keyCode {
        case 53: .escape
        case 36, 76: .return
        case 51, 117: .delete
        case 49: .space
        case 48: .tab
        case 123: .left
        case 124: .right
        case 125: .down
        case 126: .up
        default: .character(event.charactersIgnoringModifiers?.lowercased() ?? "")
        }
        self.init(key: key, modifiers: modifiers)
    }
}
#elseif os(iOS)
import UIKit

/// Keys for the window's tools from an iPad's keyboard — unless something is
/// being typed into, as on a Mac.
///
/// UIKit has no monitor, and key commands, like key equivalents on buttons,
/// are asked before the field being typed in. So the catcher holds the
/// keyboard itself, as the first responder, while no field does: once it is
/// on screen, as soon as a field is done with, and when the canvas is
/// touched, as a click on the canvas takes the keyboard back on a Mac. A
/// field touched takes the keyboard from it, and then the keys are the
/// field's.
struct KeyCatcher: View {
    /// Told whether the canvas has the keyboard, for the Tools menu, whose
    /// keys are these (`KeyMenu.swift`).
    var owner: KeyboardOwner?
    /// True when the key was used.
    var handle: (KeyStroke) -> Bool

    var body: some View {
        // As big as the canvas and behind it, so that a touch within its
        // bounds is a touch on the canvas or on what floats over it.
        Catcher(owner: owner, handle: handle)
    }

    private struct Catcher: UIViewRepresentable {
        var owner: KeyboardOwner?
        var handle: (KeyStroke) -> Bool

        func makeUIView(context: Context) -> CatcherView {
            let view = CatcherView()
            view.handle = handle
            view.take(owner)
            return view
        }

        func updateUIView(_ view: CatcherView, context: Context) {
            view.handle = handle
            view.take(owner)
        }
    }

    final class CatcherView: UIView, UIGestureRecognizerDelegate {
        var handle: ((KeyStroke) -> Bool)?
        private var owner: KeyboardOwner?

        /// The menu's keys are live while this has the keyboard, and what
        /// they run is not run behind a sheet.
        func take(_ owner: KeyboardOwner?) {
            guard owner !== self.owner else { return }
            self.owner?.set(self, has: nil)
            self.owner = owner
            owner?.isCovered = { [weak self] in self?.isCovered ?? false }
            owner?.set(self, has: window == nil ? nil : isFirstResponder)
        }

        @discardableResult
        override func becomeFirstResponder() -> Bool {
            let became = super.becomeFirstResponder()
            owner?.set(self, has: isFirstResponder)
            return became
        }

        @discardableResult
        override func resignFirstResponder() -> Bool {
            let resigned = super.resignFirstResponder()
            // Said outright: asked in the midst of resigning, UIKit may
            // still call this the first responder.
            owner?.set(self, has: resigned ? false : isFirstResponder)
            return resigned
        }
        /// The presses used, whose ends are not passed on either.
        private var used = Set<UIPress>()
        private var watcher: TouchWatcher?

        override var canBecomeFirstResponder: Bool { true }

        /// Touches go through to the canvas; the watcher on the window sees
        /// them begin.
        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? { nil }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let watcher { watcher.view?.removeGestureRecognizer(watcher) }
            watcher = nil
            for name in Self.fieldsEnding {
                NotificationCenter.default.removeObserver(self, name: name, object: nil)
            }
            guard let window else {
                owner?.set(self, has: nil)
                return
            }
            let watcher = TouchWatcher()
            watcher.began = { [weak self] touch, view in self?.touched(touch, on: view) }
            watcher.isAtLift = isPhone
            watcher.delegate = self
            window.addGestureRecognizer(watcher)
            self.watcher = watcher
            for name in Self.fieldsEnding {
                NotificationCenter.default.addObserver(self, selector: #selector(fieldEnded(_:)), name: name, object: nil)
            }
            takeKeyboardSoon()
        }

        private static let fieldsEnding = [UITextField.textDidEndEditingNotification, UITextView.textDidEndEditingNotification]

        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            true
        }

        /// A touch on the canvas, or on what floats over it, takes the
        /// keyboard; a touch on a field leaves it to the field.
        private func touched(_ touch: UITouch, on view: UIView?) {
            guard !isFirstResponder, bounds.contains(touch.location(in: self)), !isCovered else { return }
            if let view, sequence(first: view, next: { $0.superview }).contains(where: { $0 is UITextInput }) {
                return
            }
            becomeFirstResponder()
        }

        /// A field done with, by Return or by another taking over, leaves
        /// the keyboard to the canvas — unless the other is a field too.
        @objc private func fieldEnded(_ notification: Notification) {
            guard (notification.object as? UIView)?.window === window else { return }
            takeKeyboardSoon()
        }

        /// Takes the keyboard once focus has settled, if no field has it.
        private func takeKeyboardSoon() {
            Task { @MainActor [weak self] in
                guard let self, self.window != nil, !self.isFirstResponder, !self.isCovered,
                      !(FirstResponder.current is UITextInput)
                else { return }
                self.becomeFirstResponder()
            }
        }

        /// Whether something presented over the canvas has the keys, as a
        /// sheet's own window has them on a Mac: a sheet, an alert. A
        /// popover — a tip's — leaves them to the canvas.
        private var isCovered: Bool {
            guard var top = window?.rootViewController else { return true }
            while let presented = top.presentedViewController, presented.modalPresentationStyle != .popover {
                top = presented
            }
            return !isDescendant(of: top.view)
        }

        override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            var rest = Set<UIPress>()
            for press in presses {
                // A press the menu's key equivalent has just run is used
                // already (`KeyboardOwner.isFirst`).
                if let key = press.key, !isCovered,
                   owner?.isFirst(KeyStroke(key), from: .catcher) == false || handle?(KeyStroke(key)) == true {
                    used.insert(press)
                } else {
                    rest.insert(press)
                }
            }
            if !rest.isEmpty { super.pressesBegan(rest, with: event) }
        }

        override func pressesChanged(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            let rest = presses.subtracting(used)
            if !rest.isEmpty { super.pressesChanged(rest, with: event) }
        }

        override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            let rest = presses.subtracting(used)
            used.subtract(presses)
            if !rest.isEmpty { super.pressesEnded(rest, with: event) }
        }

        override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            let rest = presses.subtracting(used)
            used.subtract(presses)
            if !rest.isEmpty { super.pressesCancelled(rest, with: event) }
        }
    }

    /// Sees each touch in the window begin, and lets it go on to whatever
    /// it is for.
    private final class TouchWatcher: UIGestureRecognizer {
        var began: ((UITouch, UIView?) -> Void)?
        /// Whether it tells of a touch once that has lifted. An iPhone's
        /// keyboard has what floats over the canvas moved up for it: put
        /// away as a finger came down on a button, it would take the button
        /// from under the finger.
        var isAtLift = false
        /// The touches it is to tell of, with what each came down on, which
        /// a touch no longer says once it has lifted.
        private var waiting: [(touch: UITouch, view: UIView?)] = []

        override init(target: Any?, action: Selector?) {
            super.init(target: target, action: action)
            cancelsTouchesInView = false
            delaysTouchesBegan = false
            delaysTouchesEnded = false
        }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            guard isAtLift else {
                touches.forEach { began?($0, $0.view) }
                state = .failed
                return
            }
            waiting += touches.map { ($0, $0.view) }
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
            if waiting.allSatisfy({ $0.touch.phase == .ended || $0.touch.phase == .cancelled }) { state = .failed }
        }

        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
            touchesEnded(touches, with: event)
        }

        override func reset() {
            super.reset()
            let lifted = waiting
            waiting = []
            lifted.forEach { began?($0.touch, $0.view) }
        }
    }
}

/// The first responder, found by asking whoever it is to say so.
@MainActor
enum FirstResponder {
    static weak var found: UIResponder?

    static var current: UIResponder? {
        found = nil
        UIApplication.shared.sendAction(#selector(UIResponder.reportFirstResponder), to: nil, from: nil, for: nil)
        return found
    }
}

/// Does `action` once the field being typed in, if there is one, has handed
/// on what it says, which it does as the keyboard leaves it. For the buttons
/// over an iPhone's canvas, where a touch leaves the keyboard until it lifts.
@MainActor
func afterTyping(_ action: @escaping () -> Void) {
    guard isPhone, let field = FirstResponder.current, field is UITextInput else { return action() }
    field.resignFirstResponder()
    Task { @MainActor in
        try? await Task.sleep(for: .milliseconds(60))
        action()
    }
}

extension UIResponder {
    @objc(dimensionalReportFirstResponder)
    fileprivate func reportFirstResponder() { FirstResponder.found = self }
}

extension KeyStroke {
    /// A key press as UIKit tells it.
    @MainActor
    init(_ key: UIKey) {
        let flags = key.modifierFlags
        var modifiers = CanvasModifiers()
        if flags.contains(.shift) { modifiers.insert(.shift) }
        if flags.contains(.command) { modifiers.insert(.command) }
        if flags.contains(.alternate) { modifiers.insert(.option) }
        if flags.contains(.control) { modifiers.insert(.control) }
        let stroke: Key = switch key.keyCode {
        case .keyboardEscape: .escape
        case .keyboardReturnOrEnter, .keyboardReturn, .keypadEnter: .return
        case .keyboardDeleteOrBackspace, .keyboardDeleteForward: .delete
        case .keyboardSpacebar: .space
        case .keyboardTab: .tab
        case .keyboardLeftArrow: .left
        case .keyboardRightArrow: .right
        case .keyboardDownArrow: .down
        case .keyboardUpArrow: .up
        default: .character(key.charactersIgnoringModifiers.lowercased())
        }
        self.init(key: stroke, modifiers: modifiers)
    }
}
#endif

/// What the colors mean while faces are colored by their finish.
struct FinishLegend: View {
    var finishes: [SurfaceFinish]
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = CanvasPalette(scheme)
        VStack(alignment: .leading, spacing: 5) {
            Text("Surface Finishes").font(.system(size: 11, weight: .semibold)).foregroundStyle(palette.ink.opacity(0.7))
            if finishes.isEmpty {
                Text("No face has a finish yet.").font(.system(size: 12)).foregroundStyle(palette.ink.opacity(0.85))
            }
            ForEach(Array(finishes.enumerated()), id: \.offset) { index, finish in
                let color = CanvasMaterials.finishPalette[index % CanvasMaterials.finishPalette.count]
                HStack(spacing: 7) {
                    RoundedRectangle(cornerRadius: 3)
                        .fill(Color(red: Double(color.x), green: Double(color.y), blue: Double(color.z)))
                        .frame(width: 12, height: 12)
                    Text(finish.summary).font(.system(size: 12)).foregroundStyle(palette.ink)
                }
            }
            HStack(spacing: 7) {
                RoundedRectangle(cornerRadius: 3).fill(Color(white: 0.42)).frame(width: 12, height: 12)
                Text("Unspecified").font(.system(size: 12)).foregroundStyle(palette.ink.opacity(0.7))
            }
        }
        .padding(10)
        .background(palette.legend, in: RoundedRectangle(cornerRadius: 9))
        .frame(maxWidth: 360, alignment: .trailing)
        .allowsHitTesting(false)
    }
}

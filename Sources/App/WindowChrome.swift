// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import SwiftUI

// A document window's chrome: the toolbar, see-through or not, and the
// distraction-free mode, in which the toolbar keeps out of sight until the
// pointer goes to the top of the window and the feature list and the
// inspector are put away. Both are preferences (Settings ▸ Window, and
// View ▸ Distraction-Free Mode for the second), as they are in Typeset and
// Horizontal.
//
// The model and the inspector always run up under the toolbar, as in
// Horizontal: showing and hiding the toolbar never resizes the canvas, and
// the toolbar's background, which on macOS 26 is only the system's scroll
// edge effect over what scrolls under it, has them to show. The model runs
// out under the feature list and the inspector as well, to the window's
// edges, and they show it through their glass (`runsUnderChrome()`). What
// floats over the canvas — the rails, the hint, the view cube — keeps
// clear of the toolbar and of the panels by `clearsChrome()`, and what is
// in the inspector starts below the toolbar (`scrollsUnderToolbar()`). The
// toolbar's own background stays the system's: forcing one paints a bar
// over the sidebar's vibrancy.
//
// None of this is read by the window's own body: the state that follows
// the pointer lives in `WindowChrome`'s, so that revealing the toolbar does
// not make the window again (see `SpinProbe`).

extension Preference {
    /// Whether the toolbar has no background of its own, the model showing
    /// through it.
    static let transparentToolbar = "transparentToolbar"
    /// Whether windows are distraction-free: the toolbar hidden until the
    /// pointer is at the top of the window.
    static let distractionFree = "distractionFree"
    /// Whether distraction-free puts the feature list and the inspector
    /// away as well. On until it is turned off.
    static let distractionFreeHidesPanels = "distractionFreeHidesPanels"
}

/// What a window's distraction-free mode has put away, and what has been
/// brought back out in spite of it.
///
/// The panels' own state — whether the inspector is up, which the window
/// keeps for next time — is left as it was; distraction-free only hides
/// them over it, so turning it off puts back what was there.
@MainActor @Observable
final class WindowChromeState {
    /// Whether the feature list and the inspector are put away.
    fileprivate(set) var hidesPanels = false
    /// The sidebar, or the inspector, shown again while they are put away.
    var showsSidebarAnyway = false
    var showsInspectorAnyway = false

    fileprivate func setHidesPanels(_ hides: Bool) {
        guard hides != hidesPanels else { return }
        hidesPanels = hides
        showsSidebarAnyway = false
        showsInspectorAnyway = false
    }

    /// The sidebar's visibility as the split view is to have it.
    func columns(_ columns: Binding<NavigationSplitViewVisibility>) -> Binding<NavigationSplitViewVisibility> {
        Binding(
            get: { self.hidesPanels && !self.showsSidebarAnyway ? .detailOnly : columns.wrappedValue },
            set: { visibility in
                if self.hidesPanels {
                    self.showsSidebarAnyway = visibility != .detailOnly
                } else {
                    columns.wrappedValue = visibility
                }
            }
        )
    }

    /// Whether the inspector is up, as the window is to show it.
    func inspector(_ shows: Binding<Bool>) -> Binding<Bool> {
        Binding(
            get: { shows.wrappedValue && (!self.hidesPanels || self.showsInspectorAnyway) },
            set: { isShown in
                if self.hidesPanels {
                    self.showsInspectorAnyway = isShown
                    if isShown { shows.wrappedValue = true }
                } else {
                    shows.wrappedValue = isShown
                }
            }
        )
    }
}

extension View {
    /// The window's toolbar and distraction-free mode, as the preferences
    /// say. On the window's split view.
    func windowChrome(_ state: WindowChromeState) -> some View {
        modifier(WindowChrome(state: state))
    }

    /// The model, run up under the toolbar and out under the feature list
    /// and the inspector, which are over it as the toolbar is.
    func runsUnderChrome() -> some View {
        modifier(RunsUnderChrome())
    }

    /// A panel that scrolls, run up under the toolbar: its background
    /// reaches the top of the window and what it holds scrolls under the
    /// toolbar, but starts below it, inside the safe area.
    func scrollsUnderToolbar() -> some View {
        modifier(ScrollsUnderToolbar())
    }

    /// Something that floats over the model, kept below the toolbar the
    /// model runs under and in from the panels at its sides.
    func clearsChrome() -> some View {
        modifier(ClearsChrome())
    }

    /// Something at a side or the foot of the canvas, kept in from the
    /// panels the model runs under.
    func clearsPanels() -> some View {
        modifier(ClearsPanels())
    }
}

/// Tells how far the model runs up under the toolbar, and out under the
/// panels at each side, to what is not a view and cannot read it: laid
/// under the canvas, it is told what the canvas is.
struct ChromeClearanceReader: View {
    var tell: (_ toolbar: CGFloat, _ panels: CGFloat) -> Void
    @Environment(\.toolbarClearance) private var clearance
    @Environment(\.panelClearance) private var sides

    var body: some View {
        Color.clear.onChange(of: [clearance, sides], initial: true) { _, now in tell(now[0], now[1]) }
    }
}

extension EnvironmentValues {
    /// How far the model runs up under the toolbar: what floats over it
    /// stays below this.
    @Entry var toolbarClearance: CGFloat = 0
    /// How far the model runs out under the feature list and the
    /// inspector, the same at each side (see `RunsUnderChrome`): what
    /// floats over it stays in from both by this, and what it shows is
    /// laid out in what is between them.
    @Entry var panelClearance: CGFloat = 0
    /// How far the model runs down under an iPhone's home indicator: what
    /// floats at its foot stays above this. Nothing on an iPad or a Mac,
    /// where the canvas ends above it.
    @Entry var footClearance: CGFloat = 0
    /// Whether distraction-free has the navigation bar out of sight just now.
    @Entry var hidesNavigationBar = false
}

/// How long the toolbar waits, once the pointer has left it, before it goes.
private let hideDelay = Duration.milliseconds(350)

private struct WindowChrome: ViewModifier {
    var state: WindowChromeState
    @AppStorage(Preference.transparentToolbar) private var isTransparent = true
    @AppStorage(Preference.distractionFree) private var isDistractionFree = false
    @AppStorage(Preference.distractionFreeHidesPanels) private var hidesPanels = true
    /// Whether distraction-free has the toolbar out of sight just now.
    @State private var isHidden = false
    #if os(iOS)
    @State private var hideTask: Task<Void, Never>?
    #endif

    private var toolbarIsHidden: Bool { isDistractionFree && isHidden }

    func body(content: Content) -> some View {
        content
            #if os(macOS)
            .background {
                WindowChromeConfigurator(
                    isTransparent: isTransparent, isDistractionFree: isDistractionFree,
                    onHiddenChange: { hidden in
                        withAnimation(.easeInOut(duration: 0.18)) { isHidden = hidden }
                    }
                )
            }
            // A value and not an `if`, so that hiding the toolbar leaves
            // the window and everything in it as it was.
            .toolbar(toolbarIsHidden ? .hidden : .visible, for: .windowToolbar)
            .toolbarBackgroundVisibility(isTransparent || toolbarIsHidden ? .hidden : .automatic, for: .windowToolbar)
            #else
            // The split view keeps the bars' visibility to its columns: the
            // canvas, in the detail column, says it (`RunsUnderChrome`).
            // That column's bar is the document's, with its title and the
            // toolbar.
            .environment(\.hidesNavigationBar, toolbarIsHidden)
            // The pointer at the top of the screen, or a tap there, brings
            // the bar back; it goes again a moment after the pointer
            // leaves, or a few seconds after the tap.
            .onContinuousHover(coordinateSpace: .global) { phase in
                guard isDistractionFree else { return }
                if case let .active(point) = phase, point.y < (isHidden ? 24 : 110) {
                    hideTask?.cancel()
                    hideTask = nil
                    reveal()
                } else if !isHidden, hideTask == nil {
                    hide(after: hideDelay)
                }
            }
            .overlay(alignment: .top) {
                if toolbarIsHidden {
                    // Below the status bar, which keeps the taps on it, and
                    // above the view cube.
                    Color.clear
                        .frame(height: 28)
                        .frame(maxWidth: .infinity)
                        .contentShape(.rect)
                        .onTapGesture {
                            reveal()
                            hide(after: .seconds(4))
                        }
                        .accessibilityLabel("Show Toolbar")
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction { reveal() }
                }
            }
            #endif
            .onChange(of: isDistractionFree, initial: true) { _, isOn in
                // On a Mac the pointer says when the toolbar goes, and
                // `WindowChromeConfigurator` tells it so.
                if !isOn { isHidden = false }
                #if os(iOS)
                if isOn { isHidden = true }
                #endif
                withAnimation(.snappy(duration: 0.18)) {
                    state.setHidesPanels(isOn && hidesPanels)
                }
            }
            .onChange(of: hidesPanels) { _, hides in
                withAnimation(.snappy(duration: 0.18)) {
                    state.setHidesPanels(isDistractionFree && hides)
                }
            }
    }

    #if os(iOS)
    private func reveal() {
        withAnimation(.easeInOut(duration: 0.18)) { isHidden = false }
    }

    private func hide(after delay: Duration) {
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            hideTask = nil
            withAnimation(.easeInOut(duration: 0.18)) { isHidden = true }
        }
    }
    #endif
}

/// The feature list and the inspector lie over the detail column, which
/// has the whole window: they are its safe area at each side, as the
/// toolbar is at the top, and their glass shows what is under them. So the
/// canvas is laid out past the safe area, under both.
///
/// Its middle stays the middle of what is clear between them, so that the
/// model, a sheet and a render's frame are in the middle of what is seen
/// and a fit frames them there: it runs as far out at each side as the
/// wider panel reaches (`panelClearance`), which under the narrower one,
/// or where there is none, is past the window's edge by the difference.
/// What is drawn there is not seen; the camera needs no shift for it.
private struct RunsUnderChrome: ViewModifier {
    @AppStorage(Preference.transparentToolbar) private var isTransparent = true
    @AppStorage(Preference.distractionFree) private var isDistractionFree = false
    /// How far the view reaches up under the toolbar and title bar.
    @State private var underlap: CGFloat = 0
    #if !os(macOS)
    /// Where on an iPhone's screen the keyboard and its bar begin.
    @State private var keyboardTop: CGFloat?
    #endif
    @Environment(\.hidesNavigationBar) private var hidesNavigationBar

    func body(content: Content) -> some View {
        #if os(macOS)
        // In a scroll view that cannot scroll, its content exactly the room
        // with the toolbar's strip: that is what the system draws the
        // toolbar's background over, as its scroll edge effect, which
        // follows Liquid Glass and Reduce Transparency and looks the same
        // whether the window is active or not. The canvas takes its own
        // wheel and pinch events before the scroll view could.
        GeometryReader { proxy in
            let insets = proxy.safeAreaInsets
            let side = max(insets.leading, insets.trailing, 0)
            ScrollView(.vertical) {
                content
                    .environment(\.toolbarClearance, underlap)
                    .environment(\.panelClearance, side)
                    .frame(width: proxy.size.width + 2 * side, height: proxy.size.height + insets.top)
                    // The window's width, the canvas hard against the
                    // edge the wider panel is at.
                    .frame(
                        width: proxy.size.width + insets.leading + insets.trailing,
                        alignment: insets.leading >= insets.trailing ? .leading : .trailing
                    )
            }
            .scrollDisabled(true)
            .scrollIndicators(.hidden)
            .scrollEdgeEffectStyle(.hard, for: .top)
            .scrollEdgeEffectHidden(isTransparent || isDistractionFree, for: .top)
            .ignoresSafeArea(.container, edges: [.top, .horizontal])
        }
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.safeAreaInsets.top
        } action: { top in
            underlap = top
        }
        #else
        let runsUnder = isTransparent || isDistractionFree
        // An iPhone's canvas is to the foot of the screen: a strip kept
        // for the home indicator would cut the model off where it is seen.
        let sides: Edge.Set = runsUnder ? [.top, .horizontal] : .horizontal
        GeometryReader { proxy in
            let insets = proxy.safeAreaInsets
            let side = max(insets.leading, insets.trailing, 0)
            // With the keyboard up the canvas ends at the keyboard.
            let isToFoot = isPhone && insets.bottom < 60
            content
                .environment(\.toolbarClearance, runsUnder ? underlap : 0)
                .environment(\.panelClearance, side)
                // Which SwiftUI may take for lower than the bar over it.
                .environment(\.footClearance, isToFoot ? insets.bottom : keyboardTop.map {
                    max(0, proxy.frame(in: .global).maxY - $0)
                } ?? 0)
                .frame(width: proxy.size.width + 2 * side)
                .frame(
                    width: proxy.size.width + insets.leading + insets.trailing,
                    alignment: insets.leading >= insets.trailing ? .leading : .trailing
                )
                .ignoresSafeArea(.container, edges: isToFoot ? sides.union(.bottom) : sides)
        }
        .modifier(KeyboardTop(top: $keyboardTop))
        .toolbar(hidesNavigationBar ? .hidden : .automatic, for: .navigationBar)
        .toolbarBackgroundVisibility(isTransparent ? .hidden : .automatic, for: .navigationBar)
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.safeAreaInsets.top
        } action: { top in
            underlap = top
        }
        #endif
    }
}

private struct ScrollsUnderToolbar: ViewModifier {
    @AppStorage(Preference.transparentToolbar) private var isTransparent = true
    @AppStorage(Preference.distractionFree) private var isDistractionFree = false
    /// How far the panel reaches up under the toolbar and title bar.
    @State private var underlap: CGFloat = 0

    func body(content: Content) -> some View {
        #if os(macOS)
        content
            // What was the safe area is given back as a margin of what
            // scrolls, and of its scroll bar.
            .contentMargins(.top, underlap, for: .scrollContent)
            .contentMargins(.top, underlap, for: .scrollIndicators)
            .scrollEdgeEffectStyle(.hard, for: .top)
            .scrollEdgeEffectHidden(isTransparent || isDistractionFree, for: .top)
            .ignoresSafeArea(.container, edges: .top)
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.safeAreaInsets.top
            } action: { top in
                underlap = top
            }
        #else
        content
        #endif
    }
}

private struct ClearsChrome: ViewModifier {
    @Environment(\.toolbarClearance) private var clearance
    @Environment(\.panelClearance) private var sides
    @Environment(\.footClearance) private var foot

    func body(content: Content) -> some View {
        content.padding(.top, clearance).padding(.horizontal, sides).padding(.bottom, foot)
    }
}

private struct ClearsPanels: ViewModifier {
    @Environment(\.panelClearance) private var sides
    @Environment(\.footClearance) private var foot

    func body(content: Content) -> some View {
        content.padding(.horizontal, sides).padding(.bottom, foot)
    }
}

#if os(macOS)
import AppKit

/// Sets up the window for the toolbar the preferences ask for, and, while
/// the window is distraction-free, watches the pointer for when it goes to
/// the top of the window and leaves again.
///
/// The content always runs under the title bar (`.fullSizeContentView`),
/// which keeps the toolbar laid out the same over the split view's columns
/// whatever its background. A property of the window is written only when
/// it differs: this runs at every update, and writing the style mask makes
/// AppKit build the title bar again.
///
/// The traffic lights are left alone when the toolbar goes: hidden, even
/// by their alpha, they would take ⌘W and ⌘M with them, which work by
/// pressing those buttons.
private struct WindowChromeConfigurator: NSViewRepresentable {
    var isTransparent: Bool
    var isDistractionFree: Bool
    var onHiddenChange: (Bool) -> Void

    func makeNSView(context: Context) -> ChromeView {
        ChromeView()
    }

    func updateNSView(_ view: ChromeView, context: Context) {
        view.onHiddenChange = onHiddenChange
        view.isTransparent = isTransparent
        view.isDistractionFree = isDistractionFree
        view.configure()
    }

    final class ChromeView: NSView {
        var isTransparent = false
        var isDistractionFree = false
        var onHiddenChange: (Bool) -> Void = { _ in }

        private weak var watchedView: NSView?
        private var trackingArea: NSTrackingArea?
        private var toolbarGone = false
        private var hideTask: Task<Void, Never>?
        /// How far down from the top of the window the pointer brings the
        /// toolbar back, and how much further, once it is back, it holds it
        /// there, so that it does not flicker at the edge.
        private let revealHeight: CGFloat = 60
        private let holdHeight: CGFloat = 50

        isolated deinit {
            hideTask?.cancel()
            if let trackingArea { watchedView?.removeTrackingArea(trackingArea) }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            configure()
        }

        func configure() {
            guard let window else { return }
            if !window.styleMask.contains(.fullSizeContentView) {
                window.styleMask.insert(.fullSizeContentView)
            }
            let transparent = isTransparent || isDistractionFree
            if window.titlebarAppearsTransparent != transparent {
                window.titlebarAppearsTransparent = transparent
            }
            if isDistractionFree {
                watch(window)
                // Turned on with the pointer elsewhere, the toolbar goes.
                if !toolbarGone, hideTask == nil, !isPointerNearTop(of: window, at: NSEvent.mouseLocation) {
                    scheduleHide()
                }
            } else {
                stopWatching()
                hideTask?.cancel()
                hideTask = nil
                toolbarGone = false
            }
        }

        private func watch(_ window: NSWindow) {
            guard let contentView = window.contentView, watchedView !== contentView || trackingArea == nil else { return }
            stopWatching()
            let area = NSTrackingArea(
                rect: .zero,
                options: [.activeInKeyWindow, .inVisibleRect, .mouseEnteredAndExited, .mouseMoved, .enabledDuringMouseDrag],
                owner: self, userInfo: nil
            )
            contentView.addTrackingArea(area)
            trackingArea = area
            watchedView = contentView
        }

        private func stopWatching() {
            if let trackingArea { watchedView?.removeTrackingArea(trackingArea) }
            trackingArea = nil
            watchedView = nil
        }

        override func mouseEntered(with event: NSEvent) { pointerMoved(event) }
        override func mouseMoved(with event: NSEvent) { pointerMoved(event) }
        override func mouseDragged(with event: NSEvent) { pointerMoved(event) }
        override func rightMouseDragged(with event: NSEvent) { pointerMoved(event) }
        override func otherMouseDragged(with event: NSEvent) { pointerMoved(event) }
        override func mouseExited(with event: NSEvent) { pointerMoved(event) }

        private func pointerMoved(_ event: NSEvent) {
            guard isDistractionFree, let window else { return }
            let point = event.window.map { $0.convertPoint(toScreen: event.locationInWindow) } ?? NSEvent.mouseLocation
            if isPointerNearTop(of: window, at: point) {
                hideTask?.cancel()
                hideTask = nil
                setHidden(false)
            } else {
                scheduleHide()
            }
        }

        private func isPointerNearTop(of window: NSWindow, at point: NSPoint) -> Bool {
            let frame = window.frame
            guard point.x >= frame.minX, point.x <= frame.maxX else { return false }
            // Measured inclusively from the top edge: `NSRect.contains`
            // leaves out the edge itself, where the toolbar is.
            let fromTop = frame.maxY - point.y
            return fromTop >= 0 && fromTop <= (toolbarGone ? revealHeight : revealHeight + holdHeight)
        }

        private func scheduleHide() {
            guard !toolbarGone, hideTask == nil else { return }
            hideTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: hideDelay)
                guard let self, !Task.isCancelled else { return }
                self.hideTask = nil
                guard self.isDistractionFree, let window = self.window,
                      !self.isPointerNearTop(of: window, at: NSEvent.mouseLocation) else { return }
                self.setHidden(true)
            }
        }

        private func setHidden(_ hidden: Bool) {
            guard hidden != toolbarGone else { return }
            toolbarGone = hidden
            onHiddenChange(hidden)
        }
    }
}
#endif

#if os(iOS)
import UIKit

extension View {
    /// Keeps a document's window to one navigation bar, however the
    /// document was opened, and Back in it to where it should lead. In the
    /// split view's detail column.
    func documentBars(isNarrow: Bool) -> some View {
        background(DocumentBars(isNarrow: isNarrow).frame(width: 0, height: 0).accessibilityHidden(true))
    }
}

/// Hides the document group's own navigation bar where the system leaves
/// it up over the split view's, as in Spicy.
///
/// The document group holds each document in a navigation controller of its
/// own. With a `DocumentGroupLaunchScene` declared, SwiftUI gives the
/// document's Back and title to the split view's detail column and hides
/// that outer bar. For a document opened by its URL (from Files, Spotlight
/// or Handoff) it gives them over all the same but leaves the outer bar up.
///
/// So this hides the outer bar, and only when a column of the split view
/// has the document's Back, so that there is always a way to close it.
/// Where the system has already hidden the bar it does nothing.
///
/// And in a window with room for one column, Back on the model leads to the
/// list, and on the list out of the document. SwiftUI gives the model's
/// column the document's Back once there is room for two, and leaves it
/// there when an iPad's window is made narrow, or a large iPhone is turned
/// upright: Back would then close the document from the model, with no way
/// to the list. So this takes it off the model there, for the system's own
/// Back, and puts it back when there is room again.
private struct DocumentBars: UIViewRepresentable {
    /// Read for being told when it changes; the split view knows best.
    var isNarrow: Bool

    func makeUIView(context: Context) -> Probe { Probe() }
    func updateUIView(_ view: Probe, context: Context) { view.settleSoon() }

    final class Probe: UIView {
        private weak var followed: UINavigationItem?
        private var following: NSKeyValueObservation?

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            isHidden = true
        }

        required init?(coder: NSCoder) { nil }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            settleSoon()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            settleSoon()
        }

        /// Now, and once SwiftUI is through with the bars: it sets them up
        /// after the content first appears or a column comes or goes.
        func settleSoon() {
            settle()
            Task { [weak self] in self?.settle() }
        }

        private func settle() {
            guard window != nil else { return }
            hideOuterBar()
            pointBack()
        }

        /// SwiftUI may set the model's Back again at any change to its bar.
        private func follow(_ item: UINavigationItem?) {
            guard let item, item !== followed else { return }
            followed = item
            following = item.observe(\.backAction) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.pointBack() }
            }
        }

        private func pointBack() {
            let controllers = sequence(first: self as UIResponder, next: \.next).lazy.compactMap { $0 as? UIViewController }
            guard let split = controllers.compactMap({ $0 as? UISplitViewController }).first else { return }
            let stacks = split.viewControllers.compactMap { ($0 as? UINavigationController)?.viewControllers }
            if split.isCollapsed {
                for shown in stacks.flatMap({ $0.dropFirst() }) where shown.navigationItem.backAction != nil {
                    shown.navigationItem.backAction = nil
                }
                follow(stacks.first?.dropFirst().first?.navigationItem)
            } else if let model = stacks.last?.first, model.navigationItem.backAction == nil, stacks.count > 1 {
                model.navigationItem.backAction = stacks.first?.first?.navigationItem.backAction
            }
        }

        private func hideOuterBar() {
            let controllers = sequence(first: self as UIResponder, next: \.next).compactMap { $0 as? UIViewController }
            guard let inner = controllers.firstIndex(where: { $0 is UISplitViewController }),
                  let split = controllers[inner] as? UISplitViewController,
                  let outer = controllers[inner...].lazy.compactMap({ $0 as? UINavigationController }).first,
                  !outer.isNavigationBarHidden, hasDocumentBack(split) else { return }
            outer.setNavigationBarHidden(true, animated: false)
        }

        private func hasDocumentBack(_ split: UISplitViewController) -> Bool {
            split.viewControllers.contains { column in
                guard let navigation = column as? UINavigationController, navigation.view.window != nil else { return false }
                return navigation.viewControllers.contains { $0.navigationItem.backAction != nil }
            }
        }
    }
}
#endif

/// The window's chrome in the View menu: distraction-free mode, and on an
/// iPad, which has no Settings window, the transparent toolbar and the
/// appearance (`AppAppearance`) as well.
struct WindowChromeMenuContent: View {
    var keyboardShortcuts = true
    @AppStorage(Preference.distractionFree) private var isDistractionFree = false
    @AppStorage(Preference.transparentToolbar) private var isTransparent = true
    @AppStorage(Preference.showsViewCube) private var showsViewCube = true
    @AppStorage(Preference.appearance) private var appearance = AppAppearance.system

    var body: some View {
        // The cube in the corner of the canvas and over a render's frame.
        Toggle("View Cube", isOn: $showsViewCube)
        Toggle("Distraction-Free Mode", isOn: $isDistractionFree)
            .keyboardShortcut(keyboardShortcuts ? KeyboardShortcut("d", modifiers: [.command, .shift]) : nil)
        #if os(iOS)
        Toggle("Transparent Toolbar", isOn: $isTransparent)
        Picker("Appearance", selection: $appearance) {
            ForEach(AppAppearance.allCases) { Text($0.title).tag($0) }
        }
        #endif
    }
}

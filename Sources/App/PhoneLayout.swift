// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import SwiftUI
#if os(iOS)
import UIKit
#endif

// What an iPhone's window does differently. The window is the iPad's, in
// one column: the model, the list a step back from it, and the inspector a
// sheet over the lower half. What floats over the canvas was laid out for a
// canvas a hand could cover twice, so here the rails scroll once they are
// taller than the room, a tool's card stands at the foot, and the menus of
// the bar an iPhone has no room for are in one menu.
//
// None of it is asked of an iPad or a Mac: `phoneRoom` is nil there. An
// iPad's window made as narrow as an iPhone has the one column, the sheet
// and the scrolling rails, and the rest as it was.

/// An iPhone's window, by which way it is short of room.
enum PhoneRoom {
    /// Upright: narrow.
    case upright
    /// On its side: low.
    case sideways
}

extension EnvironmentValues {
    /// How an iPhone is held; nil on anything else, and on an iPhone with
    /// room enough for the iPad's arrangement.
    @Entry var phoneRoom: PhoneRoom?
}

extension View {
    /// A tool's name at the head of the inspector, beside Cancel and Done.
    /// Where a large iPhone on its side has the inspector as a column, those
    /// are a finger's size and leave the name no room for its symbol.
    @ViewBuilder
    func toolTitle() -> some View {
        if isPhone {
            labelStyle(.titleOnly).lineLimit(1).minimumScaleFactor(0.6)
        } else {
            self
        }
    }
}

/// Whether the app is on an iPhone, which has no menu bar.
@MainActor
var isPhone: Bool {
    #if os(iOS)
    UIDevice.current.userInterfaceIdiom == .phone
    #else
    false
    #endif
}

/// As tall as what it holds while there is room for that, and scrolling in
/// what room there is once there is not.
struct ScrollsWhenTall<Content: View>: View {
    @ViewBuilder var content: Content
    @State private var height: CGFloat = 0

    var body: some View {
        ScrollView(.vertical) {
            content
                .padding(Self.margin)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.hidden)
        .frame(maxHeight: height)
        .fixedSize(horizontal: true, vertical: false)
        .padding(-Self.margin)
    }

    /// Room for the borders and shadows of what is in it, which a scroll
    /// view cuts off at its own edge. It takes no room of the layout.
    private static var margin: CGFloat { 8 }
}

extension View {
    /// Where a tool's card floats over the canvas: beside the rail at the
    /// foot, clear of the names, and on an iPhone in the middle of the foot,
    /// above Cancel and Done, or on its side beside the bare rail.
    func toolCardPlace() -> some View {
        modifier(ToolCardPlace())
    }
}

#if !os(macOS)
/// Keeps where on an iPhone's screen the keyboard begins, with the bar over
/// it (`NumberPad.swift`); nil while there is none.
struct KeyboardTop: ViewModifier {
    @Binding var top: CGFloat?

    func body(content: Content) -> some View {
        #if os(iOS)
        content.onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { note in
            guard isPhone, let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
            let foot = (note.object as? UIScreen)?.bounds.height ?? .infinity
            top = frame.minY < foot ? frame.minY : nil
        }
        #else
        content
        #endif
    }
}
#endif

private struct ToolCardPlace: ViewModifier {
    @Environment(\.phoneRoom) private var phone
    /// How tall the canvas is, above the keyboard.
    @State private var room: CGFloat = 750

    func body(content: Content) -> some View {
        switch phone {
        case nil:
            content
                .padding(.leading, RailMetrics.width + 146)
                .padding(.bottom, 14)
                .clearsPanels()
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        case .upright:
            // No more than leaves the model to be seen above it, also with
            // the keyboard up.
            ScrollsWhenTall { content }
                .frame(maxHeight: min(300, room * 0.4), alignment: .bottom)
                .padding(.bottom, 56)
                .clearsChrome()
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { room = $0 }
        case .sideways:
            ScrollsWhenTall { content }
                .padding(.leading, RailMetrics.width + 8)
                .padding(.bottom, 8)
                .clearsChrome()
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        }
    }
}

/// The inspector as an iPhone has it, and an iPad's narrow window, a sheet: headed with what it holds
/// and a way to shut it, which on its side covers the button that opened
/// it, and half as tall as the screen until it is pulled up, with the model
/// above it still there to turn and pick from.
struct InspectorSheet: ViewModifier {
    /// Whether the inspector is a sheet: the window is narrow.
    var isSheet: Bool
    var title: String
    var close: () -> Void
    @Environment(\.phoneRoom) private var phone

    func body(content: Content) -> some View {
        if isSheet {
            VStack(spacing: 0) {
                HStack {
                    Text(title).font(.headline)
                    Spacer()
                    Button("Close", systemImage: "xmark", action: close)
                        .labelStyle(.iconOnly)
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.circle)
                }
                .padding(.horizontal, 20)
                .padding(.top, 18)
                .padding(.bottom, 6)
                // On its side the sheet is the whole screen, and the form's
                // ground is the header's too.
                .background { if phone == .sideways { Rectangle().fill(.background.secondary).ignoresSafeArea() } }
                content
            }
            .presentationDetents([.medium, .large])
            .presentationBackgroundInteraction(.enabled(upThrough: .medium))
            .presentationContentInteraction(.scrolls)
        } else {
            content
        }
    }
}

/// What an iPhone's menu puts up over the window.
enum PhoneSheet: String, Identifiable {
    case settings, about
    var id: Self { self }
}

#if os(iOS)
/// What the menu bar has on a Mac and an iPad and a rail does not: Undo,
/// the View menu, Settings and About.
struct PhoneMenu: View {
    var commands: ViewCommands
    @Binding var sheet: PhoneSheet?
    @Environment(\.undoManager) private var undoManager
    @AppStorage(Preference.showsViewCube) private var showsViewCube = true

    var body: some View {
        Menu("More", systemImage: "ellipsis") {
            ControlGroup {
                Button("Undo", systemImage: "arrow.uturn.backward") {
                    if undoManager?.canUndo == true { undoManager?.undo() }
                }
                Button("Redo", systemImage: "arrow.uturn.forward") {
                    if undoManager?.canRedo == true { undoManager?.redo() }
                }
            }
            Menu("View", systemImage: "eye") {
                ViewMenuContent(commands: commands, keyboardShortcuts: false)
                Toggle("View Cube", isOn: $showsViewCube)
            }
            Divider()
            Button("Settings", systemImage: "gearshape") { sheet = .settings }
            Button("About \(AboutDetails.name)", systemImage: "info.circle") { sheet = .about }
        }
    }
}

/// Settings, or About, over an iPhone's window.
struct PhoneSheetContent: View {
    var sheet: PhoneSheet
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                switch sheet {
                case .settings:
                    GeneralSettings().navigationTitle("Settings")
                case .about:
                    ScrollView { AboutView().frame(maxWidth: .infinity) }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            // The document's own Back, which every stack in its window has.
            .navigationBarBackButtonHidden()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark") { dismiss() }
                }
            }
        }
    }
}
#endif

/// Where the tip about turning the view points from: the canvas, or on an
/// iPhone the middle of its top, since it would otherwise run past the
/// whole width.
struct TurningTipPlace: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        if isPhone {
            content.background(alignment: .top) {
                Color.clear.frame(width: 1, height: 1).clearsChrome().popoverTip(TurningTip(), arrowEdge: .top)
            }
        } else {
            content.popoverTip(TurningTip(), arrowEdge: .top)
        }
    }
}

#if os(iOS)
/// Behind the canvas, for an iPhone and an iPad's window made as narrow: a swipe to the right from anywhere on the
/// screen is not the way back to the list, as it is over a page of text,
/// since here it slides the view. The one from the screen's edge still is.
struct KeepsSwipes: UIViewRepresentable {
    /// Read for being told when it changes: the canvas is in another stack
    /// then.
    var isNarrow: Bool

    func makeUIView(context: Context) -> Keeper { Keeper() }
    func updateUIView(_ keeper: Keeper, context: Context) { keeper.keep() }

    final class Keeper: UIView {
        private weak var swipe: UIGestureRecognizer?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil {
                swipe?.isEnabled = true
                swipe = nil
            } else {
                keep()
            }
        }

        func keep() {
            guard window != nil else { return }
            let above = sequence(first: self as UIResponder, next: \.next)
            guard let stack = above.lazy.compactMap({ ($0 as? UIViewController)?.navigationController }).first else { return }
            swipe = stack.interactiveContentPopGestureRecognizer
            swipe?.isEnabled = false
        }
    }
}
#endif

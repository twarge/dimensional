// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import SwiftUI

/// Another window on a document, to have it up on a second screen: File ▸
/// New Window for Document (⌥⌘N), after Horizontal's New Window for Project.
///
/// The windows are of one document. What is changed in any of them is the
/// document's, built and shown in every one; one Undo takes back the edits
/// made in all of them, and one Save writes them. Each has its own view of
/// the model, its own selection, tool, sketch, open sheet and panels, as a
/// window of its own does, and the menus act on the one in front.
///
/// The window the document opened in stays the document's own. It alone
/// keeps how the document was last looked at, keeps its exports up to date,
/// tells Spotlight its names and answers what is saved; closing it closes
/// the document, and the others with it. Closing one of the others closes
/// only that one.
@MainActor
final class ExtraWindow {
    /// 2, 3, …: what it is called after the document's name.
    let number: Int
    /// How the window it was opened from was looking at the document: the
    /// view of the model, which rows were open, which panels were up.
    let start: Start
    /// That window's model, drawn here until this one has built its own.
    private var model: DimensionalModel?

    struct Start {
        var viewpoint: Viewpoint
        var collapsedRows: Set<String>
        var expandedRows: Set<String>
        var showsInspector: Bool
        var showsValues: Bool
    }

    init(number: Int, start: Start, model: DimensionalModel?) {
        self.number = number
        self.start = start
        self.model = model
    }

    /// The model it was opened with, once: it is wanted only until the
    /// first build.
    func takeModel() -> DimensionalModel? {
        defer { model = nil }
        return model
    }

    /// The window the document is making now, for the document group's
    /// view of it to take as it is made (`DocumentWindow`).
    private static var making: (document: ObjectIdentifier, window: ExtraWindow)?

    /// What a window being made on `document` is: another window, while
    /// `DocumentWindows.open` has the document make one; otherwise nil,
    /// the document's own.
    static func claim(for document: DimensionalDocument) -> ExtraWindow? {
        guard let making, making.document == ObjectIdentifier(document) else { return nil }
        Self.making = nil
        return making.window
    }

    /// Has `make` make a window that is `window`, and says whether its
    /// view took it.
    static func make(_ window: ExtraWindow, on document: DimensionalDocument, _ make: () -> Void) -> Bool {
        making = (ObjectIdentifier(document), window)
        defer { making = nil }
        make()
        return making == nil
    }
}

/// A window of the document group's: the document's own, or another opened
/// on it, which it is told as it is made and stays.
///
/// SwiftUI asks for the view as the document makes the window, inside
/// `DocumentWindows.open`, and asks for it again only for that window; its
/// first answer is the one kept.
struct DocumentWindow: View {
    var document: DimensionalDocument
    @State private var extra: ExtraWindow?
    #if os(iOS)
    /// Light, dark or the system's: a Mac's windows have the
    /// application's appearance instead (`AppAppearance`).
    @AppStorage(Preference.appearance) private var appearance = AppAppearance.system
    #endif

    init(document: DimensionalDocument) {
        self.document = document
        _extra = State(initialValue: ExtraWindow.claim(for: document))
    }

    var body: some View {
        DocumentView(document: document, extra: extra)
            #if os(iOS)
            .preferredColorScheme(appearance.colorScheme)
            #endif
    }
}

/// Opens another window on the document in front. It is the same from one
/// update of its window to the next, so the menu that reads it is not
/// updated with the window: what the action reads, the window's session
/// and its state, it reads as they are when it is chosen.
struct NewDocumentWindow: Equatable {
    /// The window's own session, which tells one window's action from
    /// another's, of the same document or not.
    let window: ObjectIdentifier
    let open: () -> Void

    static func == (a: Self, b: Self) -> Bool { a.window == b.window }
}

extension FocusedValues {
    @Entry var newDocumentWindow: NewDocumentWindow?
}

/// File ▸ New Window for Document.
struct DocumentWindowCommands: Commands {
    @FocusedValue(\.newDocumentWindow) private var newWindow

    var body: some Commands {
        CommandGroup(after: .newItem) {
            #if os(macOS)
            Button("New Window for Document") { newWindow?.open() }
                .keyboardShortcut("n", modifiers: [.command, .option])
                .disabled(newWindow == nil)
            #endif
        }
    }
}

#if os(macOS)
extension DocumentView {
    /// Opens another window on this document, on a screen that has none of
    /// its windows yet when there is one, else beside the window in front.
    func openAnotherWindow() {
        guard document.isLoaded, let source = NSApp.keyWindow,
              let platform = source.windowController?.document as? NSDocument else {
            NSSound.beep()
            return
        }
        let start = ExtraWindow.Start(
            viewpoint: session.viewpoint,
            collapsedRows: session.collapsedRows, expandedRows: session.expandedRows,
            showsInspector: showsInspector, showsValues: session.showsValues
        )
        DocumentWindows.open(
            document, platform: platform, start: start,
            model: session.modelToKeep(for: document.contents), from: source
        )
    }
}

/// The windows a document has beyond the one it opened in.
@MainActor
enum DocumentWindows {
    /// The other windows open, with their numbers.
    private static let numbers = NSMapTable<NSWindow, NSNumber>.weakToStrongObjects()
    /// What keeps each one's number after the document's name in its title.
    private static let titles = NSMapTable<NSWindow, NSKeyValueObservation>.weakToStrongObjects()

    /// Whether a window is another on its document, not the document's own.
    static func isExtra(_ window: NSWindow?) -> Bool {
        window.map { numbers.object(forKey: $0) != nil } ?? false
    }

    static func open(
        _ document: DimensionalDocument, platform: NSDocument, start: ExtraWindow.Start,
        model: DimensionalModel?, from source: NSWindow
    ) {
        let before = platform.windowControllers
        // Counted on from the highest still open: the first is 2, the
        // document's own window being the first of them all.
        let number = (before.compactMap { $0.window.flatMap { numbers.object(forKey: $0)?.intValue } }.max() ?? 1) + 1
        let extra = ExtraWindow(number: number, start: start, model: model)
        // The document makes it as it made its own, so that it is a window
        // of the document group's: SwiftUI's, which the menus follow, and
        // the document's, whose Save, Revert, Undo and edited dot it has.
        let taken = ExtraWindow.make(extra, on: document) { platform.makeWindowControllers() }
        let made = platform.windowControllers.filter { controller in !before.contains { $0 === controller } }
        guard taken, !made.isEmpty else {
            Trace.log.error("the document made no window that took its place as another")
            made.forEach { $0.close() }
            NSSound.beep()
            return
        }
        // The document's own window takes the document with it when it
        // closes, as a document's main window does: otherwise the others
        // would keep it open after it.
        for controller in before where !isExtra(controller.window) {
            controller.shouldCloseDocument = true
        }
        for controller in made {
            guard let window = controller.window else { continue }
            numbers.setObject(NSNumber(value: number), forKey: window)
            keepNumber(number, inTitleOf: window)
            // Not opened again at the next launch: the document's own is.
            window.isRestorable = false
            controller.showWindow(nil)
            window.setFrame(frame(beside: source, of: platform, leaving: window), display: true)
        }
        Trace.log.info("opened window \(number, privacy: .public) on \(platform.displayName, privacy: .public)")
    }

    /// Calls the window by the document's name and its number, `Bracket —
    /// 2`, as the document's name changes: the document names its windows
    /// itself, after a Save As or a rename too, and its own window is the
    /// name alone.
    private static func keepNumber(_ number: Int, inTitleOf window: NSWindow) {
        let suffix = " — \(number)"
        let observation = window.observe(\.title, options: [.initial]) { window, _ in
            MainActor.assumeIsolated {
                if !window.title.isEmpty, !window.title.hasSuffix(suffix) { window.title += suffix }
            }
        }
        titles.setObject(observation, forKey: window)
    }

    /// The source window's size, in the middle of the first screen none of
    /// the document's other windows is on; on one screen, or with every
    /// screen holding one, a little down and across from the source.
    static func frame(beside source: NSWindow, of document: NSDocument, leaving window: NSWindow) -> NSRect {
        let size = source.frame.size
        let taken = Set(document.windowControllers.compactMap { $0.window }.filter { $0 !== window }
            .compactMap(\.screen).map(ObjectIdentifier.init))
        if let free = NSScreen.screens.first(where: { !taken.contains(ObjectIdentifier($0)) }) {
            let visible = free.visibleFrame
            let width = min(size.width, visible.width), height = min(size.height, visible.height)
            return NSRect(x: visible.midX - width / 2, y: visible.midY - height / 2, width: width, height: height)
        }
        var frame = source.frame.offsetBy(dx: 40, dy: -40)
        if let visible = source.screen?.visibleFrame {
            frame.origin.x = min(max(frame.minX, visible.minX), max(visible.maxX - frame.width, visible.minX))
            frame.origin.y = min(max(frame.minY, visible.minY), max(visible.maxY - frame.height, visible.minY))
        }
        return frame
    }
}
#endif

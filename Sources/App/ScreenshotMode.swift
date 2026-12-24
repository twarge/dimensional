// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import SwiftUI
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

/// Launch arguments that put Dimensional in a known state for the
/// screenshots on its web page, as `Scripts/screenshots.sh` takes them. In a
/// debug build on the Mac, the iPad and the iPhone only; with none of them
/// nothing changes.
///
///     -ScreenshotMode YES              no tips, no iCloud settings, no kept
///                                      views, and nothing typed or pointed
///                                      at elsewhere reaches the window
///     -ScreenshotView section          what the window shows once the model
///                                      is built: model, section, drawing
///                                      or study
///     -ScreenshotStyle visualized      the model drawn so: shaded,
///                                      visualized, xray or wireframe
///     -ScreenshotDrawing 'Turned Base' drawing: the drawing whose sheet is
///                                      put up, by its title
///     -ScreenshotStudy Stress          study: the study opened, by name,
///                                      solved, its results on the parts
///     -ScreenshotLook 0.6,0.45         the view's azimuth and elevation, in
///                                      radians, or a preset (isometric…)
///     -ScreenshotZoom 1.25             nearer than fitted (over 1) or further
///     -ScreenshotSection y:10:flip     section: the axis, where along it
///                                      (the middle if not given), and
///                                      whether the other half is kept
///     -ScreenshotPanel sidebar         the sidebar beside the model and the
///                                      inspector put away, where there is
///                                      not room for both, and wide enough
///                                      for the names in it
///     -ScreenshotAppearance dark       light or dark: on the Mac whatever
///                                      the system's, elsewhere what the
///                                      simulator is set to
///     -ScreenshotWindow 1440x900       (Mac) the window's size, in points
///     -ScreenshotDemo YES              (iPad, iPhone) a copy of The Widget
///                                      opened as the document browser
///                                      comes up
///
/// On the Mac the script hands the app its document, as Finder would, and
/// takes the window once it is no longer clear. On the iPad and the iPhone the
/// app leaves a file, `tmp/ScreenshotReady`, when the shot is ready to be
/// taken, since neither the browser nor a build standing still says so.
///
/// Each is a launch argument, so it lasts for that run only and is never
/// saved: the argument domain sits above the app's own settings.
enum ScreenshotMode {
    static var isOn: Bool {
        #if DEBUG && !os(visionOS)
        UserDefaults.standard.bool(forKey: "ScreenshotMode")
        #else
        false
        #endif
    }

    /// Whether a window opens with its sidebar beside the model and its
    /// inspector away, for `-ScreenshotPanel sidebar`.
    private static var showsSidebarAlone: Bool {
        isOn && UserDefaults.standard.string(forKey: "ScreenshotPanel") == "sidebar"
    }

    /// The inspector and the sidebar as a window opens with them.
    static var showsInspector: Bool { !showsSidebarAlone }
    static var columns: NavigationSplitViewVisibility { showsSidebarAlone ? .all : .automatic }
    static var sidebarWidth: CGFloat { showsSidebarAlone ? 330 : 240 }
}

#if DEBUG && !os(visionOS)
extension ScreenshotMode {
    private static func string(_ key: String) -> String? {
        isOn ? UserDefaults.standard.string(forKey: key) : nil
    }

    /// A number given as text, or in the plist's own spelling.
    private static func number(_ key: String) -> Double? {
        guard isOn else { return nil }
        switch UserDefaults.standard.object(forKey: key) {
        case let number as NSNumber: return number.doubleValue
        case let text as String: return Double(text)
        default: return nil
        }
    }

    private static func numbers(_ text: Substring?) -> [Double] {
        (text ?? "").split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
    }

    /// Called once, before the application launches.
    @MainActor
    static func start() {
        guard isOn else { return }
        #if os(macOS)
        // NSApp is not made yet: what needs it is done as it launches.
        NotificationCenter.default.addObserver(
            forName: NSApplication.willFinishLaunchingNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                switch string("ScreenshotAppearance") {
                case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
                case "light": NSApp.appearance = NSAppearance(named: .aqua)
                default: break
                }
                ignoreInput()
                drawAsActive()
            }
        }
        #else
        openDemo()
        #endif
    }

    #if os(macOS)

    /// The app is in front while it is captured, so keys typed and the
    /// pointer moved elsewhere would land in its window: an E or an Escape
    /// is a tool, and the pointer over a rail or the model lights what it
    /// is over. Only keys with Command get through, so that Quit works.
    /// (The canvas's own key monitor, `KeyCatcher`, stands aside too: it
    /// would see the keys first.)
    @MainActor
    private static func ignoreInput() {
        let input: NSEvent.EventTypeMask = [
            .keyDown, .keyUp, .mouseMoved, .mouseEntered, .mouseExited, .cursorUpdate,
            .leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDown, .rightMouseUp, .rightMouseDragged,
            .otherMouseDown, .otherMouseUp, .otherMouseDragged, .scrollWheel, .magnify, .rotate, .swipe,
            .smartMagnify, .pressure,
        ]
        NSEvent.addLocalMonitorForEvents(matching: input) { event in
            event.type == .keyDown && event.modifierFlags.contains(.command) ? event : nil
        }
    }

    /// Draws every window as the one in front of an application in front,
    /// whichever is: its traffic lights in color, what is picked in the
    /// accent color. The screenshot script takes the window by itself
    /// (`screencapture -l`), which it can while the Mac is locked, when the
    /// application cannot come to the front and would draw its window as
    /// one behind. AppKit asks these of the window and the application.
    @MainActor
    private static func drawAsActive() {
        func always(_ type: AnyClass, _ name: String) {
            guard let method = class_getInstanceMethod(type, NSSelectorFromString(name)) else { return }
            let yes: @convention(block) (AnyObject) -> Bool = { _ in true }
            method_setImplementation(method, imp_implementationWithBlock(yes))
        }
        for name in ["isKeyWindow", "isMainWindow", "_hasActiveAppearance", "_hasActiveAppearanceIgnoringKeyFocus",
                     "_hasKeyAppearance", "_hasMainAppearance"] {
            always(NSWindow.self, name)
        }
        always(NSApplication.self, "isActive")
    }
    #else
    /// What the script waits for before it takes the screen.
    private static var readyFile: URL { FileManager.default.temporaryDirectory.appending(path: "ScreenshotReady") }

    @MainActor private static var hasOpenedDemo = false

    /// With `-ScreenshotDemo`, opens a copy of The Widget in the first
    /// window, the document browser's. The copy is made in the app's
    /// temporary folder: in Documents, the Files service would notice it a
    /// while after it was opened, and have it closed and opened again.
    @MainActor
    private static func openDemo() {
        try? FileManager.default.removeItem(at: readyFile)
        guard UserDefaults.standard.bool(forKey: "ScreenshotDemo"), let bundled = DemoDocument.bundled else { return }
        let folder = FileManager.default.temporaryDirectory.appending(path: "Screenshots", directoryHint: .isDirectory)
        let copy = folder.appending(path: bundled.lastPathComponent, directoryHint: .isDirectory)
        do {
            try? FileManager.default.removeItem(at: folder)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: bundled, to: copy)
        } catch {
            NSLog("Dimensional: The Widget could not be copied for the screenshot: %@", error.localizedDescription)
            return
        }
        NotificationCenter.default.addObserver(
            forName: UIWindow.didBecomeKeyNotification, object: nil, queue: .main
        ) { notification in
            let window = notification.object as? UIWindow
            MainActor.assumeIsolated {
                guard !hasOpenedDemo, let window else { return }
                hasOpenedDemo = true
                Task { await pick(copy, in: window) }
            }
        }
    }

    /// Opens a document as a tap on it in the browser would. There is no
    /// call that opens one in a `DocumentGroup`, so the browser's delegate
    /// is told it was picked. The browser comes a moment after its window,
    /// and is given a second to settle once it is there.
    @MainActor
    private static func pick(_ url: URL, in window: UIWindow) async {
        for _ in 0..<240 {
            if let browser = window.rootViewController?.screenshotBrowser {
                try? await Task.sleep(for: .seconds(1))
                browser.delegate?.documentBrowser?(browser, didPickDocumentsAt: [url])
                return
            }
            try? await Task.sleep(for: .milliseconds(250))
        }
        NSLog("Dimensional: no document browser to open the screenshot's document in")
    }
    #endif

    @MainActor private static var isStaged = false

    /// Puts the window in the state the screenshot wants, once its model
    /// has first been built. The first window only.
    @MainActor
    static func stage(_ session: DocumentSession, document: DimensionalDocument) async {
        guard isOn, !isStaged else { return }
        guard session.hasBuilt else {
            // A section set once the model is built does not build it again
            // (`DocumentSession.rebuild` takes it for an edit that builds
            // alike): set before, the first build cuts the model.
            if string("ScreenshotView") == "section" { cut(session) }
            return
        }
        isStaged = true
        // After the window has been given its size, so that the view is
        // fitted to the canvas it will be captured with.
        try? await Task.sleep(for: .milliseconds(600))
        switch string("ScreenshotView") {
        case "section": await section(session, document: document)
        case "drawing": drawing(session, document: document)
        case "study": await study(session, document: document)
        default: look(session)
        }
        // What is opened for the shot can mark the document edited, and the
        // title says so or not as autosave and SwiftUI happen to have got
        // to it. So that every shot reads the same, the document is kept
        // unedited while the shot settles.
        await built(session, document: document)
        await ready(session)
        #if os(macOS)
        ScreenshotWindowSizer.SizingView.shown?.alphaValue = 1
        for _ in 0..<40 {
            for open in NSDocumentController.shared.documents { open.updateChangeCount(.changeCleared) }
            try? await Task.sleep(for: .milliseconds(250))
        }
        #else
        try? Data().write(to: readyFile)
        #endif
    }

    /// Puts up the sheet of the drawing `-ScreenshotDrawing` names, or of
    /// the first, as its row in the sidebar does.
    @MainActor
    private static func drawing(_ session: DocumentSession, document: DimensionalDocument) {
        let wanted = string("ScreenshotDrawing")
        guard let drawing = document.contents.drawings.first(where: { wanted == nil || $0.title == wanted }) else { return }
        session.cancelAnyTool()
        session.exitSketch()
        session.picksProjections = false
        session.openDrawing = drawing.id
    }

    /// Opens the study `-ScreenshotStudy` names, which is solved as the
    /// model is built in screenshot mode, and waits for its results; the
    /// view is the study's own unless `-ScreenshotLook` says otherwise.
    @MainActor
    private static func study(_ session: DocumentSession, document: DimensionalDocument) async {
        let wanted = string("ScreenshotStudy")
        guard let study = document.contents.features.first(where: { $0.isStudyHead && (wanted == nil || $0.label == wanted) })
        else { return }
        document.contents.openStudy(study.id)
        await built(session, document: document)
        if string("ScreenshotLook") != nil {
            // After the glide to the study's own view.
            try? await Task.sleep(for: .seconds(2))
            look(session)
        }
    }

    /// Waits until there is nothing more for the window to draw: no build,
    /// no sheet being worked out, no study being solved, and the sidebar's
    /// small pictures of the drawings made, in the shot's appearance, for
    /// as long as two seconds. (Not on an iPhone, where the sidebar is not
    /// on screen and so makes none.) The window is clear until then
    /// (`ScreenshotWindowSizer`), so that the screenshot script, which
    /// takes a picture once the window stops changing, does not take one of
    /// a window that is only waiting: the progress of a long build stands
    /// still between its pictures.
    @MainActor
    private static func ready(_ session: DocumentSession) async {
        let isDark = string("ScreenshotAppearance") == "dark"
        var quiet = 0
        for _ in 0..<480 where quiet < 8 {
            try? await Task.sleep(for: .milliseconds(250))
            let isBusy = session.isBuilding || session.isProjecting || session.solvingStudy != nil
                || session.studiesWait || session.exporter.isPreviewing
            let pictures = isDark ? session.exporter.blueprints : session.exporter.previews
            let isPictured = isPhone || session.current.drawings.isEmpty || !pictures.isEmpty
            quiet = !isBusy && isPictured ? quiet + 1 : 0
        }
    }

    /// Turns the view as `-ScreenshotLook` says and fits the model to it.
    @MainActor
    private static func look(_ session: DocumentSession) {
        if let style = string("ScreenshotStyle").flatMap(Viewpoint.DrawStyle.init(rawValue:)) {
            session.viewpoint.drawStyle = style
        }
        if let name = string("ScreenshotLook") {
            let angles = numbers(Substring(name))
            if let preset = ViewPreset(rawValue: name) {
                session.viewpoint.apply(preset)
            } else if angles.count == 2 {
                session.viewpoint.look(azimuth: Float(angles[0]), elevation: Float(angles[1]))
            }
        }
        session.fitAll()
        nearer(session)
    }

    /// Waits until the model on screen is the document's.
    @MainActor
    private static func built(_ session: DocumentSession, document: DimensionalDocument) async {
        for _ in 0..<600 {
            try? await Task.sleep(for: .milliseconds(20))
            if !session.isBuilding, session.current == document.contents { return }
        }
    }

    /// Moves the camera as much nearer as `-ScreenshotZoom` says: the
    /// viewpoint's own zoom is how much further than a fit it is.
    @MainActor
    private static func nearer(_ session: DocumentSession) {
        if let zoom = number("ScreenshotZoom"), zoom > 0 { session.viewpoint.zoom /= Float(zoom) }
    }

    /// The model cut open by the section bar.
    @MainActor
    private static func section(_ session: DocumentSession, document: DimensionalDocument) async {
        if session.section == nil { cut(session) }
        look(session)
        await built(session, document: document)
    }

    /// Puts up the section bar at `-ScreenshotSection axis[:position][:flip]`,
    /// through the middle of the model if no position is given; before the
    /// model is built, only at a position given.
    @MainActor
    private static func cut(_ session: DocumentSession) {
        let parts = (string("ScreenshotSection") ?? "x").split(separator: ":")
        let axis = parts.first.flatMap { SectionPlane.Axis(rawValue: String($0)) } ?? .x
        let position = parts.count > 1 ? Double(parts[1]) : nil
        guard position != nil || session.hasBuilt else { return }
        let middle = session.sectionRange(axis)
        session.section = SectionPlane(
            axis: axis, position: position ?? (middle.lowerBound + middle.upperBound) / 2,
            isFlipped: parts.contains("flip")
        )
    }

    #if os(macOS)
    /// The window's size for a screenshot, from `-ScreenshotWindow WxH`.
    static var windowSize: CGSize? {
        guard let text = string("ScreenshotWindow") else { return nil }
        let parts = text.lowercased().split(separator: "x").compactMap { Double($0) }
        guard parts.count == 2 else { return nil }
        return CGSize(width: parts[0], height: parts[1])
    }
    #endif
}
#endif

#if DEBUG && os(iOS)
private extension UIViewController {
    /// The document browser in this controller's hierarchy, what it
    /// presents included.
    var screenshotBrowser: UIDocumentBrowserViewController? {
        if let browser = self as? UIDocumentBrowserViewController { return browser }
        for child in children {
            if let browser = child.screenshotBrowser { return browser }
        }
        return presentedViewController?.screenshotBrowser
    }
}
#endif

extension View {
    /// Sizes and places the window for a screenshot, and brings the app to
    /// the front so that the window draws as the active one. Nothing
    /// otherwise.
    @ViewBuilder
    func screenshotWindow() -> some View {
        #if DEBUG && os(macOS)
        if let size = ScreenshotMode.windowSize {
            background(ScreenshotWindowSizer(size: size))
        } else {
            self
        }
        #else
        self
        #endif
    }
}

#if DEBUG && os(macOS)
struct ScreenshotWindowSizer: NSViewRepresentable {
    let size: CGSize

    func makeNSView(context: Context) -> NSView { SizingView(size: size) }
    func updateNSView(_ nsView: NSView, context: Context) {}

    final class SizingView: NSView {
        let size: CGSize
        /// The window, clear until the shot is ready (`ScreenshotMode.ready`).
        static weak var shown: NSWindow?

        init(size: CGSize) {
            self.size = size
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            // After SwiftUI has given the window its own size.
            DispatchQueue.main.async { [size] in
                let visible = window.screen?.visibleFrame ?? .zero
                window.isRestorable = false
                window.alphaValue = 0
                Self.shown = window
                window.setFrame(
                    NSRect(x: visible.minX + 40, y: visible.maxY - size.height - 40,
                           width: size.width, height: size.height),
                    display: true
                )
                NSApp.activate()
                window.makeKeyAndOrderFront(nil)
            }
        }
    }
}
#endif

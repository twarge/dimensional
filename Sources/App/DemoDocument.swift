// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import os
import SwiftUI
#if os(macOS)
import AppKit
#endif

/// The Widget, the document the app comes with to show what it does: an
/// assembly of a wooden base, a metal base, a turned base, a shaft and a
/// screw with its cap and handles, fastened and mated, with five drawings
/// and six studies. It is the example in the checkout (`Examples/The
/// Widget.dimensional`), kept in the application and opened from File ▸ Open The Widget Demo, or
/// from the button below the Open panel when no document is open, which on
/// the Mac is what the app shows at launch with nothing to open again.
///
/// What opens is a copy, untitled: the package is copied out of the
/// application to a folder of its own in the temporary folder and read
/// from there as a new document, named The Widget, that is saved nowhere
/// until it is saved. The copy in the application is never written to.
///
/// On iPad and iPhone the button is on the first screen, by Create
/// Document, and what it makes is a new document like that one's, named
/// and kept by the system, with The Widget in it.
enum DemoDocument {
    static let name = "The Widget"

    /// The package inside the application.
    static var bundled: URL? {
        Bundle.main.url(forResource: name, withExtension: "dimensional")
    }

    #if os(iOS)
    /// What a new document is made from when the button for the demo is what
    /// makes it. The system asks a document for no name, and a button given
    /// a file to start from does not ask for it where documents are made as
    /// `DimensionalApp` makes them (iOS 27.2).
    static let source = DocumentCreationSource(id: "demo")

    static func contents() throws -> DocumentContents {
        guard let bundled else { throw CocoaError(.fileNoSuchFile) }
        return try DocumentPackage(directory: bundled).contents()
    }
    #endif

    #if os(macOS)
    /// Opens a copy of The Widget as an untitled document, in a window of
    /// its own; the document is handed back, or nil with a beep where it
    /// cannot be read.
    @MainActor
    @discardableResult
    static func open() -> NSDocument? {
        do {
            guard let bundled else { throw CocoaError(.fileNoSuchFile) }
            let folder = FileManager.default.temporaryDirectory.appending(path: "Demo \(UUID().uuidString)", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let copy = folder.appending(path: "\(name).dimensional", directoryHint: .isDirectory)
            try FileManager.default.copyItem(at: bundled, to: copy)
            let document = try NSDocumentController.shared.duplicateDocument(withContentsOf: copy, copying: false, displayName: name)
            // Named as it is, not as a copy of something, and with nothing
            // to save until it is changed: closed untouched, it asks nothing.
            document.displayName = name
            document.updateChangeCount(.changeCleared)
            return document
        } catch {
            NSSound.beep()
            Trace.log.error("The demo document could not be opened: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// Puts a button that opens The Widget below every Open panel shown
    /// while no document is open: the panel the Mac shows at launch, and
    /// File ▸ Open from an empty app. Called once, as the app starts.
    @MainActor
    static func offerInOpenPanel() {
        // As the panel comes up, and when it is first brought in front,
        // whichever comes first: a panel shown while the app is not in
        // front is not made key.
        for name in [NSWindow.didUpdateNotification, NSWindow.didBecomeKeyNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { notification in
                // On the main queue: the panel is the main actor's.
                let panel = notification.object as? NSOpenPanel
                MainActor.assumeIsolated {
                    guard let panel, panel.isVisible, panel.accessoryView == nil,
                          NSDocumentController.shared.documents.isEmpty, bundled != nil else { return }
                    panel.accessoryView = OpenPanelAccessory(panel: panel)
                    panel.isAccessoryViewDisclosed = true
                }
            }
        }
    }
    #endif
}

#if os(macOS)
/// The button below the Open panel: it closes the panel and opens a copy
/// of The Widget.
final class OpenPanelAccessory: NSView {
    private weak var panel: NSOpenPanel?

    init(panel: NSOpenPanel) {
        self.panel = panel
        super.init(frame: NSRect(x: 0, y: 0, width: 360, height: 44))
        let button = NSButton(title: DemoDocumentCommands.title, target: nil, action: nil)
        button.target = self
        button.action = #selector(openDemo)
        button.bezelStyle = .push
        button.translatesAutoresizingMaskIntoConstraints = false
        let note = NSTextField(labelWithString: "A copy of the example assembly, with its drawings and studies.")
        note.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        note.textColor = .secondaryLabelColor
        note.translatesAutoresizingMaskIntoConstraints = false
        let row = NSStackView(views: [button, note])
        row.orientation = .horizontal
        row.spacing = 10
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.centerXAnchor.constraint(equalTo: centerXAnchor),
            row.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
            row.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 12),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    @objc private func openDemo() {
        panel?.cancel(nil)
        DispatchQueue.main.async { DemoDocument.open() }
    }
}
#endif

/// File ▸ Open The Widget Demo, below Open.
struct DemoDocumentCommands: Commands {
    static let title = "Open The Widget Demo"

    var body: some Commands {
        CommandGroup(after: .newItem) {
            #if os(macOS)
            Button(Self.title) { DemoDocument.open() }
                .disabled(DemoDocument.bundled == nil)
            #endif
        }
    }
}

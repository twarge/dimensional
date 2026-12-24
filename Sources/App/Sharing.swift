// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import CoreTransferable
import Foundation
import SwiftUI
import UniformTypeIdentifiers

/// What is let go of over the window: a file, from the Finder or Files, or
/// text, which is a row of the sidebar or a material being dragged.
///
/// One type for both, for every place that takes either. The place under
/// the pointer is the only one asked: one that takes text alone turns a
/// file away, and what is behind it, which would take the file, never
/// hears of it.
enum Dropped: Transferable {
    case file(URL)
    case text(String)

    static var transferRepresentation: some TransferRepresentation {
        // The file where it is, which is what the Finder drags.
        ProxyRepresentation(importing: { (url: URL) in Dropped.file(url) })
        // Or what is in it, which is all that Files on an iPad and some
        // applications on the Mac give.
        copy(of: .dimensionalDocument)
        copy(of: .dimensionalText)
        copy(of: .freeCADDocument)
        copy(of: UTType(filenameExtension: "fcstd") ?? .freeCADDocument)
        copy(of: .stepModel)
        copy(of: UTType(filenameExtension: "step") ?? .stepModel)
        copy(of: .png)
        copy(of: .jpeg)
        ProxyRepresentation(importing: { (text: String) in Dropped.text(text) })
    }

    /// A file handed over is there only while it is being received, so it
    /// is copied, under its own name; `DroppedFile.discard` is for when it
    /// has been read.
    private static func copy(of type: UTType) -> some TransferRepresentation<Dropped> {
        FileRepresentation(importedContentType: type) { received in
            let folder = DroppedFile.copies.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appendingPathComponent(received.file.lastPathComponent)
            try FileManager.default.copyItem(at: received.file, to: url)
            return .file(url)
        }
    }
}

/// The files a window takes in, by what they are called.
enum DroppedFile {
    /// Where the copies are that were made of files handed over.
    static let copies = FileManager.default.temporaryDirectory.appendingPathComponent("Dropped", isDirectory: true)

    /// Takes away a copy, once it has been read; a file that is where the
    /// Finder dragged it from is left alone.
    static func discard(_ url: URL) {
        let folder = url.deletingLastPathComponent()
        guard folder.deletingLastPathComponent().standardizedFileURL == copies.standardizedFileURL else { return }
        try? FileManager.default.removeItem(at: folder)
    }

    static func isPicture(_ url: URL) -> Bool {
        ["png", "jpg", "jpeg"].contains(url.pathExtension.lowercased())
    }

    static func isModel(_ url: URL) -> Bool {
        ["step", "stp", "p21", "fcstd", "cadmium", "dimensional"].contains(url.pathExtension.lowercased())
    }
}

extension [Dropped] {
    /// The files among what was dropped; a link to a page is not one.
    var files: [URL] {
        compactMap { if case let .file(url) = $0, url.isFileURL { url } else { nil } }
    }

    var texts: [String] {
        compactMap { if case let .text(text) = $0 { text } else { nil } }
    }
}

#if os(macOS)
/// Lies over a list, seen by nothing but files being dragged, and takes
/// those the window does; and has what else is dragged there reach the
/// list's own `dropDestination`.
///
/// A list on the Mac is an outline view, which SwiftUI registers for
/// whatever its rows take and which then turns away what is over no such
/// row, so the `dropDestination` on the list, which is behind it, is not
/// asked. The outline view is kept registered for nothing: the rows that
/// take something are asked as before, and everywhere else the list is.
/// That is for a list with no `onMove` or `onInsert`, which are the outline
/// view's own to answer. Clicks and scrolling go through this to the list.
struct FileDropCatcher: NSViewRepresentable {
    var take: ([URL]) -> Bool

    func makeNSView(context: Context) -> FileDropView {
        let view = FileDropView()
        view.registerForDraggedTypes([.fileURL])
        view.take = take
        return view
    }

    func updateNSView(_ view: FileDropView, context: Context) { view.take = take }
}

final class FileDropView: NSView {
    var take: (([URL]) -> Bool)?

    /// The outline view this lies over.
    private weak var list: NSTableView?

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewWillMove(toWindow new: NSWindow?) {
        super.viewWillMove(toWindow: new)
        let center = NotificationCenter.default
        if let window { center.removeObserver(self, name: NSWindow.didUpdateNotification, object: window) }
        if let new {
            center.addObserver(self, selector: #selector(windowUpdated), name: NSWindow.didUpdateNotification, object: new)
        }
    }

    /// After each event the window is sent, and so before a drag begun in
    /// it is over the list: SwiftUI registers the outline view again as its
    /// rows change.
    @objc private func windowUpdated(_ notification: Notification) {
        if list?.window !== window { list = listBeneath() }
        guard let list, !list.registeredDraggedTypes.isEmpty else { return }
        list.unregisterDraggedTypes()
    }

    /// The list is beside this, in the nearest view that holds them both.
    private func listBeneath() -> NSTableView? {
        func table(in view: NSView) -> NSTableView? {
            if let table = view as? NSTableView { return table }
            for inner in view.subviews { if let found = table(in: inner) { return found } }
            return nil
        }
        var around = superview
        while let view = around {
            if let found = table(in: view) { return found }
            around = view.superview
        }
        return nil
    }

    private func files(_ drag: any NSDraggingInfo) -> [URL] {
        let found = drag.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
        return (found as? [URL] ?? []).filter { DroppedFile.isModel($0) || DroppedFile.isPicture($0) }
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        files(sender).isEmpty ? [] : .copy
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        take?(files(sender)) ?? false
    }
}
#endif

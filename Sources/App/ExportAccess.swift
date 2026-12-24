// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation

/// Leave to write beside a document, which is where its exports go.
///
/// In the App Sandbox the application may write the document it was handed
/// and nothing else of the folder that is in. So the folder is asked for,
/// in the panel a file is opened in, the first time something is exported
/// there (`Exporter.export`, asking); what the user gave is kept, as a
/// security-scoped bookmark in the defaults, and taken up again from then
/// on, in this run and in later ones. A folder given covers the documents
/// in every folder inside it.
///
/// Outside the sandbox there is nothing to ask: a folder that cannot be
/// written to there is one the system's own error says so of.
@MainActor
enum ExportAccess {
    /// The defaults' key: the bookmarks, by the path of the folder each is of.
    private static let key = "ExportFolders"

    /// The folders taken up in this run, by path. They are held until the
    /// application quits: a document's exports are read again whenever it
    /// changes, to see whether they are out of date, and shown in the
    /// Finder long after they were written.
    private static var held: [String: URL] = [:]

    static var isSandboxed: Bool {
        #if os(macOS)
        ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil
        #else
        true
        #endif
    }

    /// The folder a document's exports are written in or under.
    static func folder(of document: URL) -> URL {
        document.deletingLastPathComponent().standardizedFileURL
    }

    /// Whether the folder `document` is in can be written to, taking up
    /// what was given before for it or for a folder it is in.
    static func reaches(_ document: URL) -> Bool {
        guard isSandboxed else { return true }
        let folder = folder(of: document)
        if canWrite(folder) { return true }
        var saved = UserDefaults.standard.dictionary(forKey: key) as? [String: Data] ?? [:]
        var reached = false
        var changed = false
        var ancestor = folder
        while !reached {
            let path = ancestor.path
            if held[path] == nil, let data = saved[path] {
                var isStale = false
                let url = try? URL(resolvingBookmarkData: data, options: resolving, relativeTo: nil, bookmarkDataIsStale: &isStale)
                if let url, url.startAccessingSecurityScopedResource() {
                    if canWrite(folder) {
                        held[path] = url
                        reached = true
                        if isStale, let fresh = bookmark(of: url) {
                            saved[path] = fresh
                            changed = true
                        }
                    } else {
                        // The folder it was given for has gone elsewhere.
                        url.stopAccessingSecurityScopedResource()
                        saved[path] = nil
                        changed = true
                    }
                } else {
                    saved[path] = nil
                    changed = true
                }
            }
            // The root has no folder it is in: asked for one, a URL gives `/..`.
            if path == "/" || path.isEmpty { break }
            ancestor = ancestor.deletingLastPathComponent()
        }
        if changed { UserDefaults.standard.set(saved, forKey: key) }
        return reached
    }

    /// Takes the folder the user gave in the panel, for `document`, and
    /// keeps it. False when it is not the folder the document is in, nor
    /// one that is in: then nothing can be written there still.
    static func take(_ given: URL, for document: URL) -> Bool {
        let scoped = given.startAccessingSecurityScopedResource()
        guard canWrite(folder(of: document)) else {
            if scoped { given.stopAccessingSecurityScopedResource() }
            return false
        }
        let path = given.standardizedFileURL.path
        held[path] = given
        if let data = bookmark(of: given) {
            var saved = UserDefaults.standard.dictionary(forKey: key) as? [String: Data] ?? [:]
            saved[path] = data
            UserDefaults.standard.set(saved, forKey: key)
        }
        return true
    }

    /// What the panel says it asks for.
    static func question(for document: URL) -> String {
        let name = document.deletingPathExtension().lastPathComponent
        return "To export “\(name)”, allow Dimensional to write in “\(folder(of: document).lastPathComponent)”, the folder it is in."
    }

    /// Why nothing was exported, where the folder was asked for and not
    /// given, and where it was not asked for: by an export nobody chose,
    /// which puts no panel up.
    static func refusal(for document: URL, asked: Bool) -> String {
        let name = folder(of: document).lastPathComponent
        return asked ? "Dimensional was not given “\(name)” to write in." : "Export needs to be allowed to write in “\(name)”."
    }

    // The sandbox answers `access` as it would the write itself.
    private static func canWrite(_ folder: URL) -> Bool {
        FileManager.default.isWritableFile(atPath: folder.path)
    }

    #if os(macOS)
    private static let resolving: URL.BookmarkResolutionOptions = .withSecurityScope
    #else
    private static let resolving: URL.BookmarkResolutionOptions = []
    #endif

    private static func bookmark(of url: URL) -> Data? {
        #if os(macOS)
        try? url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        #else
        try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        #endif
    }
}

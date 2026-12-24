// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

#if os(macOS)
import AppKit
#endif
import DimensionalCore
import Foundation

// What `dimensional mcp` says of where it is and what it can reach: which
// documents the running application has open (`documents`), why a document
// cannot be read where the system refuses it, and whether the server is
// older than what it was built from (`status`).

// MARK: The documents open

/// The documents a running Dimensional has open, for an agent to find: a
/// file for each running application, named for its process, in a folder
/// beside the one that says agents are turned off (`AgentAccess.marker`),
/// which sandboxed and unsandboxed builds both reach. Its first line is the
/// application; then a line for each document, its path (none where it is
/// not saved yet), a tab, and its name.
///
/// Written again a moment after a window comes or goes, or its document is
/// saved somewhere else; taken away as the application quits, and by the
/// server, which reads it, where the process is gone.
enum OpenDocuments {
    static var folder: URL? {
        AgentAccess.marker?.deletingLastPathComponent().appendingPathComponent("Open documents", isDirectory: true)
    }

    private static var file: URL? { folder?.appendingPathComponent("\(getpid())") }

    #if os(macOS)
    @MainActor private static var pending: Task<Void, Never>?

    /// As the application starts: its list goes as it quits.
    @MainActor static func start() {
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { _ in
            if let file { try? FileManager.default.removeItem(at: file) }
        }
    }

    /// Writes the list again, a moment from now: the document controller
    /// has a window's document only once it is up, and still has it as the
    /// window goes.
    @MainActor static func note() {
        pending?.cancel()
        pending = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            write()
        }
    }

    @MainActor private static func write() {
        guard let file else { return }
        var lines = [Bundle.main.bundleURL.path]
        for document in NSDocumentController.shared.documents {
            let path = document.fileURL?.standardizedFileURL.path ?? ""
            lines.append(path.replacingOccurrences(of: "\n", with: " ") + "\t" + document.displayName.replacingOccurrences(of: "\n", with: " "))
        }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data((lines.joined(separator: "\n") + "\n").utf8).write(to: file, options: .atomic)
    }
    #endif

    struct Listing {
        var application: String
        var process: Int32
        var documents: [(path: String?, name: String)]
    }

    /// Every running Dimensional's list: this build's, and where this
    /// process may look, those of other builds beside it (another bundle
    /// identifier, as a copy renamed for trying something has).
    static func listings() -> [Listing] {
        guard let own = folder else { return [] }
        var folders = [own]
        let named = own.deletingLastPathComponent()
        let caches = named.deletingLastPathComponent()
        if let others = try? FileManager.default.contentsOfDirectory(atPath: caches.path) {
            for other in others.sorted() where other.hasPrefix("com.twarge.app.dimensional") && other != named.lastPathComponent {
                folders.append(caches.appendingPathComponent(other).appendingPathComponent(own.lastPathComponent))
            }
        }
        var found = [Listing]()
        for folder in folders {
            guard let files = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { continue }
            for name in files {
                guard let process = Int32(name) else { continue }
                let file = folder.appendingPathComponent(name)
                // Gone without saying so: it crashed, or was stopped.
                guard kill(process, 0) == 0 || errno == EPERM else {
                    try? FileManager.default.removeItem(at: file)
                    continue
                }
                guard let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
                let lines = text.split(separator: "\n").map(String.init)
                guard let application = lines.first else { continue }
                let documents = lines.dropFirst().map { line -> (path: String?, name: String) in
                    let parts = line.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
                    let path = parts[0].isEmpty ? nil : parts[0]
                    return (path, parts.count > 1 ? parts[1] : ((path ?? "") as NSString).lastPathComponent)
                }
                found.append(Listing(application: application, process: process, documents: documents))
            }
        }
        return found
    }
}

extension MCPTools {
    func documents() throws -> [String: Any] {
        let listings = OpenDocuments.listings()
        var applications = [[String: Any]]()
        for listing in listings {
            var documents = [[String: Any]]()
            for document in listing.documents {
                var entry: [String: Any] = ["name": document.name]
                if let path = document.path {
                    entry["path"] = path
                    if let why = Self.whyUnreadable(URL(fileURLWithPath: path)) {
                        entry["readable"] = false
                        entry["why"] = why
                    } else {
                        entry["readable"] = true
                    }
                } else {
                    entry["path"] = NSNull()
                    entry["why"] = "Not saved anywhere yet: save it in the app first."
                }
                documents.append(entry)
            }
            applications.append(["application": listing.application, "process": Int(listing.process), "documents": documents])
        }
        var report: [String: Any] = ["applications": applications]
        if listings.isEmpty {
            report["note"] = """
                No Dimensional is running, or none that says what it has open: a build older than this server's \
                does not. Ask for the path, or find the document with the Finder.
                """
        }
        return report
    }

    // MARK: What cannot be read, and why

    /// Why this server cannot read the document at `url`, or nil where it
    /// can: its folder listed and its model's first byte read, without the
    /// rest of it.
    static func whyUnreadable(_ url: URL) -> String? {
        do {
            try reach(url)
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
                return "There is nothing at \(url.path): it was moved, or not saved there yet."
            }
            var model = url
            if isDirectory.boolValue {
                _ = try FileManager.default.contentsOfDirectory(atPath: url.path)
                model = url.appendingPathComponent(DocumentPackage.modelFile)
            }
            if let missing = notDownloaded(url) { return missing }
            let handle = try FileHandle(forReadingFrom: model)
            defer { try? handle.close() }
            _ = try handle.read(upToCount: 1)
            return nil
        } catch {
            return unreadable(url, error).message
        }
    }

    /// What to say of `error`, met reading the document at `url`: where it
    /// is the system's privacy settings that refuse, which, and what to do.
    static func unreadable(_ url: URL, _ error: Error) -> Failure {
        if let failure = error as? Failure { return failure }
        let error = error as NSError
        let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError
        let posix = error.domain == NSPOSIXErrorDomain ? error.code : underlying?.domain == NSPOSIXErrorDomain ? underlying?.code : nil
        let refused = (error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoPermissionError)
            || posix == Int(EPERM) || posix == Int(EACCES)
        let path = url.path
        let protected = protectedPlace(path)
        guard refused, let protected, !isSandboxed else {
            return Failure("\(url.lastPathComponent) could not be read: \(error.localizedDescription)")
        }
        let app = Bundle.main.bundleURL.path
        return Failure("""
            macOS refuses this Dimensional, \(app), access to \(protected): System Settings ▸ Privacy & Security \
            keeps that folder from any process not given it, and a server that Claude Desktop or Codex starts is \
            asked about as itself, not as the app that started it, where nobody can be asked. (This is not the \
            App Sandbox, and not iCloud: what is there is there.) To let it in, add \(app) to Privacy & \
            Security ▸ Full Disk Access (or allow it under Files & Folders where it is listed), then start the \
            server again: quit Claude Desktop and open it again, or /mcp ▸ reconnect in Claude Code. A build \
            signed ad hoc is a new app to macOS each time it is built; `make mcp` signs with your Apple \
            Development certificate, where there is one, so that what is allowed stays allowed. Or copy the \
            document out of \(protected).
            """)
    }

    /// The folder the system guards that `path` is in, as System Settings
    /// names it: iCloud Drive, and the folders of the other cloud services.
    private static func protectedPlace(_ path: String) -> String? {
        let home = getpwuid(getuid()).map { String(cString: $0.pointee.pw_dir) } ?? NSHomeDirectory()
        if path.hasPrefix(home + "/Library/Mobile Documents/") { return "iCloud Drive" }
        if path.hasPrefix(home + "/Library/CloudStorage/") { return "the cloud storage folder it is in" }
        for (folder, name) in [("Desktop", "the Desktop"), ("Documents", "Documents"), ("Downloads", "Downloads")]
        where path.hasPrefix(home + "/" + folder + "/") {
            return name
        }
        if path.hasPrefix("/Volumes/") { return "the volume it is on" }
        return nil
    }

    /// What iCloud has not brought down yet of the document at `url`,
    /// where it is in iCloud Drive: a placeholder in place of its model,
    /// or a model whose bytes are not here. Asks for it to be downloaded.
    static func notDownloaded(_ url: URL) -> String? {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return nil }
        let model = isDirectory.boolValue ? url.appendingPathComponent(DocumentPackage.modelFile) : url
        // Before macOS 14, a file iCloud has not downloaded is a hidden
        // placeholder in its place.
        let placeholder = model.deletingLastPathComponent().appendingPathComponent("." + model.lastPathComponent + ".icloud")
        var waiting = !FileManager.default.fileExists(atPath: model.path) && FileManager.default.fileExists(atPath: placeholder.path)
        if !waiting, let values = try? model.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey]),
           values.isUbiquitousItem == true, let status = values.ubiquitousItemDownloadingStatus, status != .current, status != .downloaded {
            waiting = true
        }
        guard waiting else { return nil }
        try? FileManager.default.startDownloadingUbiquitousItem(at: model)
        return """
            iCloud has not downloaded \(url.lastPathComponent) to this Mac yet (it keeps only a placeholder \
            until the document is opened). It has been asked to: try again in a moment, or open the document \
            in the app or the Finder, or turn off Optimize Mac Storage for iCloud Drive.
            """
    }
}

// MARK: How old the build is

/// Whether the server is older than what it would be built from now: the
/// source, where the build can say where that is, and the build at its own
/// path, which a client that keeps its server running for days does not
/// start again when it is built anew.
enum BuildAge {
    /// When the running build was made, as the server started: the newest
    /// of its executables. Taken at the start, before anything can replace
    /// them.
    static let running: Date? = built(Bundle.main.bundleURL)

    /// Made at the start (`MCPServer.run`).
    static func start() { _ = running }

    private static func built(_ bundle: URL) -> Date? {
        let folder = bundle.appendingPathComponent("Contents/MacOS")
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return files.compactMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }.max()
    }

    /// The checkout the build was made from: the one `make mcp` writes into
    /// its Info.plist, or the one it is in, or the one whose Xcode build
    /// folder it is in.
    static var source: URL? {
        if let written = Bundle.main.object(forInfoDictionaryKey: "DimensionalSource") as? String, !written.isEmpty {
            return URL(fileURLWithPath: written, isDirectory: true)
        }
        var folder = Bundle.main.bundleURL.deletingLastPathComponent()
        while folder.path != "/" {
            if FileManager.default.fileExists(atPath: folder.appendingPathComponent("Dimensional.xcodeproj").path),
               FileManager.default.fileExists(atPath: folder.appendingPathComponent("Sources").path) {
                return folder
            }
            // Xcode's own build folder says which project it is for.
            if let data = try? Data(contentsOf: folder.appendingPathComponent("info.plist")),
               let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
               let workspace = plist["WorkspacePath"] as? String {
                return URL(fileURLWithPath: workspace).deletingLastPathComponent()
            }
            folder = folder.deletingLastPathComponent()
        }
        return nil
    }

    struct Report {
        var running: Date?
        /// The build at the server's path, where it is newer than the one
        /// running.
        var replaced: Date?
        var source: URL?
        /// Source files changed since the running build was made, and the
        /// newest of them.
        var newer = 0
        var newest: (path: String, date: Date)?

        var isStale: Bool { replaced != nil || newer > 0 }

        /// What to do, said once.
        var advice: String? {
            if replaced != nil {
                return """
                    This server is older than the build now at its own path, which was made after it started: start \
                    the server again (quit Claude Desktop and open it again; /mcp ▸ reconnect in Claude Code; a new \
                    Codex session).
                    """ + (newer > 0 ? " The source has changed since that build too: \(rebuild)" : "")
            }
            if newer > 0 {
                return "This server is older than the source it was built from (\(newer) file\(newer == 1 ? "" : "s") changed since, the newest \(newest?.path ?? "")): what it refuses may be what the app now writes. \(rebuild)"
            }
            return nil
        }

        private var rebuild: String {
            let bundle = Bundle.main.bundleURL.path
            if bundle.hasSuffix("/build/mcp/Dimensional.app") {
                return "Build it again with `make mcp` in \(source?.path ?? "the checkout"), then start the server again."
            }
            return "Build it again (`make mcp` in \(source?.path ?? "the checkout") makes one at build/mcp), then start the server again."
        }
    }

    /// Worked out at most every half minute: it walks the source.
    @MainActor static var report: Report {
        if let last, Date().timeIntervalSince(last.at) < 30 { return last.report }
        var report = Report(running: running)
        if let running, let now = built(Bundle.main.bundleURL), now > running.addingTimeInterval(1) {
            report.replaced = now
        }
        // As the walk below names its files, through any link (/tmp is
        // /private/tmp).
        report.source = source?.resolvingSymlinksInPath()
        if let running, let source = report.source {
            for folder in ["Sources", "Kernel/src"] {
                let root = source.appendingPathComponent(folder)
                guard let walk = FileManager.default.enumerator(
                    at: root, includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey], options: [.skipsHiddenFiles]
                ) else { continue }
                while let url = walk.nextObject() as? URL {
                    guard let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey]),
                          values.isRegularFile == true, let date = values.contentModificationDate,
                          date > running.addingTimeInterval(1) else { continue }
                    report.newer += 1
                    if date > report.newest?.date ?? .distantPast {
                        report.newest = (String(url.path.dropFirst(source.path.count + 1)), date)
                    }
                }
            }
        }
        last = (Date(), report)
        return report
    }

    @MainActor private static var last: (at: Date, report: Report)?
}

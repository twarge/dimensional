// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation

/// `dimensional mcp`: the Model Context Protocol over standard input and
/// output, so that Claude (Claude Code, Claude Desktop) and Codex can read,
/// edit, check and look at a document.
///
/// What an agent edits is the document's own text, Cadmium, as a person
/// would in an editor; the tools are what the text alone does not give it:
/// whether the document reads and builds and why not (`check`), what each
/// face, edge and corner of a solid is called (`inspect`), a picture of
/// the model (`render`), and the files themselves, read and changed with a
/// revision so that nothing the application saved meanwhile is written
/// over (`read`, `edit`, `write`). See MCPTools.swift.
///
/// One JSON-RPC message a line each way. Standard output is the protocol's
/// alone: it is kept for the replies, and whatever else the process prints
/// goes to standard error, where a client logs it.
@MainActor
enum MCPServer {
    /// Protocol versions this server speaks, newest last. A client asking
    /// for one of them gets it; any other gets the newest.
    static let protocolVersions = ["2024-11-05", "2025-03-26", "2025-06-18", "2025-11-25"]

    static func run() async -> Int32 {
        // The replies' own copy of standard output, and standard output
        // itself sent to standard error from now on: a stray print would
        // otherwise end the connection.
        let replies = FileHandle(fileDescriptor: dup(STDOUT_FILENO), closeOnDealloc: true)
        dup2(STDERR_FILENO, STDOUT_FILENO)

        // When this build was made, before anything can build it again.
        BuildAge.start()
        let tools = MCPTools(defaultDocument: ProcessInfo.processInfo.environment["DIMENSIONAL_DOCUMENT"])
        func send(_ message: [String: Any]) {
            guard var data = try? JSONSerialization.data(withJSONObject: message, options: [.withoutEscapingSlashes]) else {
                return
            }
            data.append(0x0A)
            replies.write(data)
        }
        // How far a study has got, while `solve` waits for it.
        tools.notify = { send($0) }
        for await line in lines() {
            guard !line.allSatisfy(\.isWhitespace) else { continue }
            guard let reply = await answer(line, tools: tools) else { continue }
            send(reply)
        }
        // Whatever is still being solved stops with the server.
        for job in tools.studyJobs.values { job.handle.stop() }
        return 0
    }

    /// The lines of standard input, read on a thread of their own, until it
    /// is closed: which is how a client says it is done.
    private static func lines() -> AsyncStream<String> {
        AsyncStream { continuation in
            let reader = Thread {
                while let line = readLine(strippingNewline: true) { continuation.yield(line) }
                continuation.finish()
            }
            reader.stackSize = 1 << 20
            reader.start()
        }
    }

    /// The reply to one message, or nil for a notification, which has none.
    private static func answer(_ line: String, tools: MCPTools) async -> [String: Any]? {
        guard let message = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any] else {
            return failure(id: NSNull(), code: -32700, "That is not a JSON-RPC message.")
        }
        let id = message["id"]
        guard let method = message["method"] as? String else {
            // A reply to something this server asked, which it never does.
            return nil
        }
        let params = message["params"] as? [String: Any] ?? [:]
        guard let id else { return nil }

        switch method {
        case "initialize":
            // For Settings ▸ Agents to say which agents have started it.
            AgentContacts.note(params["clientInfo"] as? [String: Any])
            let asked = params["protocolVersion"] as? String
            let version = asked.flatMap { protocolVersions.contains($0) ? $0 : nil } ?? protocolVersions.last!
            return success(id: id, [
                "protocolVersion": version,
                "capabilities": ["tools": [String: Any]()],
                "serverInfo": ["name": "dimensional", "title": "Dimensional", "version": MCPTools.appVersion],
                "instructions": MCPTools.instructions,
            ])
        case "ping":
            return success(id: id, [:])
        case "tools/list":
            return success(id: id, ["tools": MCPTools.list])
        case "tools/call":
            guard let name = params["name"] as? String else {
                return failure(id: id, code: -32602, "tools/call needs the tool's name.")
            }
            let arguments = params["arguments"] as? [String: Any] ?? [:]
            guard MCPTools.names.contains(name) else {
                return failure(id: id, code: -32602, "There is no tool called \(name).")
            }
            // A client that wants to be told how far a long call has got
            // gives a token to tell it by.
            let token = (params["_meta"] as? [String: Any])?["progressToken"]
            let (content, isError) = await tools.call(name, arguments, progressToken: token)
            return success(id: id, ["content": content, "isError": isError])
        default:
            return failure(id: id, code: -32601, "This server does not answer \(method).")
        }
    }

    private static func success(id: Any, _ result: [String: Any]) -> [String: Any] {
        ["jsonrpc": "2.0", "id": id, "result": result]
    }

    private static func failure(id: Any, code: Int, _ message: String) -> [String: Any] {
        ["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message]]
    }
}

/// The switch in Settings ▸ Agents: whether `Dimensional mcp` does what an
/// agent asks of it. On until it is turned off.
///
/// The switch is the application's preference, `Preference.agentAccess`,
/// but the server that obeys it is often another build than the one whose
/// Settings turned it: the App Store build keeps its preferences in its
/// container, where no other build may read them, and every other build
/// keeps them where the App Store build may not. So off also leaves a file,
/// naming the application that turned it off, in the per-user cache folder
/// named for the application, which every build reaches (Horizontal's live
/// channel meets there too); and the server is off when its own preference
/// or that file says so. On, in any build, takes the file away.
enum AgentAccess {
    /// Why the server refuses, or none while it is on. Read at each call,
    /// so that the switch takes effect without the client starting the
    /// server again.
    static var refusal: String? {
        let defaults = UserDefaults.standard
        let here = defaults.object(forKey: Preference.agentAccess) == nil || defaults.bool(forKey: Preference.agentAccess)
        let elsewhere = marker.flatMap { try? String(contentsOf: $0, encoding: .utf8) }
        guard !here || elsewhere != nil else { return nil }
        let app = here ? (elsewhere ?? "").trimmingCharacters(in: .whitespacesAndNewlines) : Bundle.main.bundleURL.path
        return "Dimensional is turned off for agents, in Settings ▸ Agents"
            + (app.isEmpty ? "" : " of \(app)")
            + ". Until it is turned on there, only `status` answers."
    }

    /// Leaves the file or takes it away, as the switch now says.
    static func note(_ isOn: Bool) {
        guard let marker else { return }
        if isOn {
            try? FileManager.default.removeItem(at: marker)
        } else {
            try? FileManager.default.createDirectory(at: marker.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? Data((Bundle.main.bundleURL.path + "\n").utf8).write(to: marker, options: .atomic)
        }
    }

    /// As the application starts: leaves the file again if the switch is
    /// off, as something may have cleared the cache folder since. On, it
    /// leaves the file as it is, as another build may have turned it off.
    static func start() {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: Preference.agentAccess) != nil, !defaults.bool(forKey: Preference.agentAccess) {
            note(false)
        }
    }

    /// The file that says agents are turned off.
    static var marker: URL? {
        #if os(macOS)
        let length = confstr(_CS_DARWIN_USER_CACHE_DIR, nil, 0)
        guard length > 1 else { return nil }
        var buffer = [CChar](repeating: 0, count: length)
        guard confstr(_CS_DARWIN_USER_CACHE_DIR, &buffer, length) == length else { return nil }
        // `length` counts the closing NUL.
        let path = String(decoding: buffer.prefix(length - 1).map { UInt8(bitPattern: $0) }, as: UTF8.self)
        let folder = URL(fileURLWithPath: path, isDirectory: true)
        let name = Bundle.main.bundleIdentifier ?? "com.twarge.app.dimensional"
        // Sandboxed, the folder is already the application's own.
        let own = folder.lastPathComponent == name ? folder : folder.appendingPathComponent(name, isDirectory: true)
        return own.appendingPathComponent("Agents turned off")
        #else
        return nil
        #endif
    }
}

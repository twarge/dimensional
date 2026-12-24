// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
#if os(macOS)
import SwiftUI
#endif

/// What to give Claude Code, Claude Desktop and Codex so that they start
/// this Dimensional's MCP server, `Dimensional mcp`: Settings ▸ Agents
/// shows it with the path to this copy's executable filled in.
///
/// Nothing here changes another application's settings: the App Store
/// build may not write them, and a command the person runs is one they
/// can see, and undo.
enum AgentClient: String, CaseIterable, Identifiable {
    case claudeCode = "Claude Code"
    case claudeDesktop = "Claude Desktop"
    case codex = "Codex"

    var id: Self { self }

    /// The name the server goes by in each client's settings.
    static let serverName = "dimensional"

    /// What to run in Terminal, or for Claude Desktop the text of its
    /// settings file, for the executable at `executable`.
    func setup(executable: String) -> String {
        switch self {
        case .claudeCode:
            // For every folder Claude Code is started in: without a
            // scope it would be for this one alone.
            "claude mcp add --scope user \(Self.serverName) -- \(Self.shellQuoted(executable)) mcp"
        case .codex:
            "codex mcp add \(Self.serverName) -- \(Self.shellQuoted(executable)) mcp"
        case .claudeDesktop:
            """
            {
              "mcpServers": {
                "\(Self.serverName)": {
                  "command": \(Self.jsonQuoted(executable)),
                  "args": ["mcp"]
                }
              }
            }
            """
        }
    }

    /// A word for the shell as it is: quoted when it has anything a shell
    /// would read otherwise, a space above all.
    static func shellQuoted(_ word: String) -> String {
        let plain = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-./+:@%,=")
        if !word.isEmpty, word.unicodeScalars.allSatisfy(plain.contains) { return word }
        return "'" + word.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
    }

    /// A string as JSON writes it, quotes and all.
    static func jsonQuoted(_ string: String) -> String {
        let data = try? JSONSerialization.data(withJSONObject: string, options: [.fragmentsAllowed, .withoutEscapingSlashes])
        return data.flatMap { String(data: $0, encoding: .utf8) } ?? "\"\(string)\""
    }

    /// What the client calls itself when it starts the server, as
    /// `initialize` gives it (`AgentContacts`), for one that gives no title.
    static func named(_ name: String) -> String? {
        switch name {
        case "claude-code": AgentClient.claudeCode.rawValue
        case "claude-ai": AgentClient.claudeDesktop.rawValue
        case "codex-mcp-client", "codex": AgentClient.codex.rawValue
        default: nil
        }
    }
}

/// Which agents have started this Dimensional's server, and when: a file
/// for each, named for the client, in the folder the switch in Settings ▸
/// Agents leaves its own file in (`AgentAccess`), which every build of the
/// application reaches. The file's date is when the client last started
/// the server; it holds what the client calls itself, its version, and the
/// executable that answered.
enum AgentContacts {
    struct Contact: Identifiable {
        var id: String { client }
        /// As the client calls itself: its title, or its name.
        var client: String
        var version: String
        var executable: String
        var date: Date
    }

    /// The folder, beside the file that says agents are turned off.
    static var folder: URL? {
        AgentAccess.marker?.deletingLastPathComponent().appendingPathComponent("Agents connected", isDirectory: true)
    }

    /// Notes the client of an `initialize`. Never fails: the server goes
    /// on whether or not this could be written.
    static func note(_ clientInfo: [String: Any]?) {
        guard let folder, let name = clientInfo?["name"] as? String, !name.isEmpty else { return }
        let title = (clientInfo?["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? AgentClient.named(name) ?? name
        let version = clientInfo?["version"] as? String ?? ""
        let executable = Bundle.main.executablePath ?? CommandLine.arguments[0]
        let lines = [title, version, executable].map { $0.replacingOccurrences(of: "\n", with: " ") }
        // A file name of the client's name, which is only ever the
        // client's own: nothing that would make it a path.
        let file = String(name.map { $0 == "/" || $0 == ":" ? "-" : $0 }.prefix(80))
        let safe = file.hasPrefix(".") ? "-" + file.dropFirst() : file
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? Data((lines.joined(separator: "\n") + "\n").utf8).write(to: folder.appendingPathComponent(safe), options: .atomic)
    }

    /// Every client noted, the latest first.
    static func recent() -> [Contact] {
        guard let folder,
              let files = try? FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: [.contentModificationDateKey], options: .skipsHiddenFiles
              )
        else { return [] }
        let contacts: [Contact] = files.compactMap { file in
            guard let text = try? String(contentsOf: file, encoding: .utf8),
                  let date = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            else { return nil }
            let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            guard let client = lines.first, !client.isEmpty else { return nil }
            return Contact(
                client: client, version: lines.count > 1 ? lines[1] : "", executable: lines.count > 2 ? lines[2] : "", date: date
            )
        }
        return contacts.sorted { $0.date > $1.date }
    }
}

#if os(macOS)
/// Settings ▸ Agents: the switch that lets agents use Dimensional, which of
/// them have, and how to add it to each.
struct AgentSettings: View {
    @AppStorage(Preference.agentAccess) private var agentAccess = true
    @State private var client: AgentClient = .claudeCode
    @State private var copied: AgentClient?

    /// This copy's executable, which the setup names.
    private var executable: String {
        Bundle.main.executablePath ?? Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/Dimensional").path
    }

    /// Whether macOS is running this copy from where it was downloaded,
    /// under a path that changes each time it is opened.
    private var isTranslocated: Bool { executable.contains("/AppTranslocation/") }

    var body: some View {
        Form {
            Section {
                Toggle("Let Claude and Codex use Dimensional", isOn: $agentAccess)
                    .onChange(of: agentAccess) { _, isOn in AgentAccess.note(isOn) }
                TimelineView(.periodic(from: .now, by: 5)) { context in
                    contacts(at: context.date)
                }
            }
            Section("Add Dimensional to") {
                Picker("Add Dimensional to", selection: $client) {
                    ForEach(AgentClient.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                if isTranslocated {
                    Label(
                        "macOS is running this copy from where it was downloaded, at a path that changes each time it opens. Move Dimensional to the Applications folder, open it from there, and copy this again.",
                        systemImage: "exclamationmark.triangle"
                    )
                    .font(.callout)
                }
                steps
            }
        }
        .formStyle(.grouped)
        .onChange(of: client) { _, _ in copied = nil }
    }

    /// Each step for the client chosen, the one to copy with its button.
    @ViewBuilder private var steps: some View {
        let setup = client.setup(executable: executable)
        switch client {
        case .claudeCode:
            step("In Terminal:")
            copyable(setup, button: "Copy Command")
            check("Then `claude mcp list` shows dimensional ✔ Connected, and in Claude Code /mcp lists it, in any folder.")
        case .codex:
            step("In Terminal:")
            copyable(setup, button: "Copy Command")
            check("Then `codex mcp list` lists dimensional, and in Codex /mcp lists its tools.")
        case .claudeDesktop:
            step("1. In Claude, Settings ▸ Developer ▸ Edit Config shows `claude_desktop_config.json` in the Finder. Open it in a text editor.")
            step("2. If it is empty or only `{}`, put this in it. If it has more, add only what it lacks: the \"dimensional\" entry in its \"mcpServers\", or, if it has none, \"mcpServers\" inside its outer braces, with a comma between it and what is there.")
            copyable(setup, button: "Copy Settings")
            step("3. Quit Claude and open it again.")
            check("Then in a chat, + ▸ Connectors lists dimensional. If it does not, `~/Library/Logs/Claude/mcp-server-dimensional.log` says why.")
        }
    }

    private func step(_ text: LocalizedStringKey) -> some View {
        Text(text).font(.callout)
    }

    private func check(_ text: LocalizedStringKey) -> some View {
        Text(text).font(.callout).foregroundStyle(.secondary)
    }

    /// Text to copy, as it is, and the button that copies it.
    private func copyable(_ text: String, button: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: text)
                .font(.system(.callout, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
                .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 6))
            Button(copied == client ? "Copied" : button) {
                copyToPasteboard(text)
                copied = client
            }
        }
    }

    /// Which agents have started the server, and when.
    private func contacts(at now: Date) -> some View {
        let recent = AgentContacts.recent()
        let format = RelativeDateTimeFormatter()
        format.unitsStyle = .full
        let said = recent.prefix(3).map { contact in
            let when = now.timeIntervalSince(contact.date) < 60 ? "just now" : format.localizedString(for: contact.date, relativeTo: now)
            let elsewhere = contact.executable.isEmpty || contact.executable == executable ? "" : ", through another copy of Dimensional"
            return "\(contact.client) \(when)\(elsewhere)"
        }
        return Label(
            said.isEmpty ? "No agent has started Dimensional's server yet." : "Started by " + said.joined(separator: "; ") + ".",
            systemImage: said.isEmpty ? "circle.dotted" : "checkmark.circle"
        )
        .font(.callout)
        .foregroundStyle(said.isEmpty ? HierarchicalShapeStyle.secondary : .primary)
        .help(recent.prefix(3).map { "\($0.client) \($0.version): \($0.executable)" }.joined(separator: "\n"))
    }
}
#endif

# Agents

Dimensional implements the [Model Context Protocol](https://modelcontextprotocol.io). Claude Code, Claude Desktop and Codex can edit a document, check the result and inspect the rebuilt model through the same server.

See [The MCP server](../cadmium/working.md#the-mcp-server) for setup instructions and available tools.

## What it does

Run `Dimensional mcp` to start the server from the app executable. Agents edit the document's source text. The server validates the syntax, reports build failures, lists face names and renders the model.

- **Edits** fail if the source has changed since the last read or if the proposed text can't be parsed. The server checks each successful write immediately and returns the result.
- **Open documents** reload automatically if there are no unsaved changes. Otherwise, Dimensional asks which version to keep.
- **Mated components** need only approximate starting positions. `check` reports the solved positions without writing them back to the source.
- **Studies** appear in `check` results. Run `solve` to calculate them. If the requested wait expires, call it again. The app and server share [cached results](studies.md#what-is-kept).

Open **Settings ▸ Agents** to see client setup instructions with the current app path, review connection times or disable the server.

## How it works

**Finding the open documents.** Each running copy of the app writes which documents it has open to
a file in its cache folder, and `documents` reads them.

**Turning it off.** The server is often a different build from the app whose Settings turned it
off, and the App Store build's preferences are in its container, where no other build may look. So
turning it off also leaves a file in the per-user cache folder, which every build can reach. The
server is off if its own preference or that file says so. Every tool but `status` then refuses, and
says where it was turned off. `Dimensional mcp -agentAccess NO` starts one server off alone.

**Staying current.** A client keeps its server running for days. `status` says when the running
build is older than the one now at its path, or than any source file it was built from, and so does
the error for a document that does not read.

**`DIMENSIONAL_DOCUMENT`** in the server's environment names the document a tool works on when it
is given none.

## What it can reach

| Build | Reaches |
|---|---|
| Developer ID, or built from source | any document |
| App Store, which is sandboxed | its own container and iCloud Drive's Dimensional folder; it says so of any other path |

Claude Desktop and Codex start a server through a helper that makes it its own process to macOS's
privacy settings. iCloud Drive, Desktop and Documents are then refused to it until it is allowed
them, under Files & Folders or Full Disk Access. A build signed ad hoc counts as a new app each
time it is built. For that reason `make mcp` builds the server clients should be pointed at,
`build/mcp/Dimensional.app`: optimized, unsandboxed, signed with a development certificate where
there is one, and put in place only once it answers.

## Is it working?

| Client | How to tell |
|---|---|
| Claude Code | `claude mcp list` says it is connected; `/mcp` lists it |
| Codex | `codex mcp list` lists it; `/mcp` lists its tools |
| Claude Desktop | + ▸ Connectors lists it in a chat; if not, `~/Library/Logs/Claude/mcp-server-dimensional.log` says why |
| Any | asked for Dimensional's status, the agent says which copy answered |

Claude Desktop reads its servers from
`~/Library/Application Support/Claude/claude_desktop_config.json` when it starts. A plugin's local
server is not run in its chat.

## Design decisions

| Decision | Reason |
|---|---|
| Few tools, and the text is what is edited | A tool for each feature would be a second notation to learn and keep in step |
| Names of faces are copied from `inspect` | An agent that works a name out from the history gets it wrong when the history is long |
| `check` does not solve studies | Solving takes minutes, and a check follows every edit |

## How it is checked

`make mcp-check`, part of `make test`, talks to the server as a client does. It also builds every
example in the reference the server gives agents.

## Limitations

- A change from the server clears Undo in the window it appears in.

## Source files

| File | What is in it |
|---|---|
| `Sources/App/MCPServer.swift`, `MCPTools.swift` | the protocol and the tools |
| `Sources/App/MCPReference.swift` | the account of Cadmium given to agents |
| `Sources/App/MCPStudies.swift` | studies and solving |
| `Sources/App/MCPAccess.swift` | open documents, turning off, connections, the age of a build |
| `Sources/App/AgentSetup.swift` | Settings ▸ Agents |
| `Scripts/check-mcp.py`, `Scripts/build-mcp.sh` | the check and the clients' build |

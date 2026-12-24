// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation

// A face, an edge and a corner as a document's text says them, for what
// is outside the writer and hands them on: the MCP server's `inspect`
// gives each face of a solid as the text that would pick it, so an agent
// writing a fillet copies it rather than working it out.

extension FaceReference {
    /// As the text says it: `Pad.e3`, or `face(Pad.e3, Shell.inner)` with
    /// what tells it from the others.
    public var scriptText: String { ScriptName.face(self) }
}

extension EdgeReference {
    /// As the text says it: the faces it is between,
    /// `edge(Pad.e0, Pad.end)`.
    public var scriptText: String {
        "edge(\(ScriptName.face(a)), \(ScriptName.face(b))"
            + (exact ? "" : ", exact = false") + ")"
    }
}

extension VertexReference {
    /// As the text says it: the faces that meet at it,
    /// `vertex(Pad.e0, Pad.e1, Pad.end)`, and where it is when they meet at
    /// more than one.
    public var scriptText: String {
        "vertex(" + (faces.map { ScriptName.face($0) }
            + (near.map { ["near = " + ScriptNumber.lengths([$0.x, $0.y, $0.z])] } ?? [])).joined(separator: ", ") + ")"
    }
}

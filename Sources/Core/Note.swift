// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation

// A note is text kept in the document, with a place in its tree as anything
// else has: in a body, in a part or in the document, before or after
// whatever it is about. It builds nothing and changes nothing that is built.
//
// It belongs to the body, the part or the document whose braces it is in,
// and goes where that goes: copied with it, and deleted with it. A caveat
// is a note that warns: an import writes one after whatever it could not
// carry over exactly, and names it.
//
//     Pentagon = extrude(Sketch, length = 4)
//     Note = note("One of twelve pentagons.")

extension Feature {
    public struct Note: Codable, Hashable, Sendable {
        /// What it says: any text, over as many lines as it likes.
        public var text: String
        /// Whether it warns of something: `caveat(…)`, and not `note(…)`.
        public var isCaveat: Bool

        public init(_ text: String, isCaveat: Bool = false) {
            self.text = text
            self.isCaveat = isCaveat
        }
    }

    public var note: Note? {
        if case let .note(note) = kind { note } else { nil }
    }

    public var isNote: Bool { note != nil }
}

extension DocumentContents {
    /// Adds a note: in `id` where that is a part, after it and in whatever
    /// it is in where it is anything else, and at the end of the document
    /// where none is given.
    @discardableResult
    public mutating func addNote(_ text: String = "", at id: UUID? = nil, isCaveat: Bool = false) -> Feature {
        let made = add(.note(Feature.Note(text, isCaveat: isCaveat)), named: isCaveat ? "Caveat" : "Note")
        guard let id, let place = features.firstIndex(where: { $0.id == id }) else { return made }
        var note = features.removeLast()
        note.container = features[place].isPart ? id : partOf[id]
        note.inBody = bodyMembership[id].flatMap { base in feature(base).map { $0.startsSolid ? base : nil } ?? nil }
        features.insert(note, at: place + 1)
        provisional.bases[note.id] = isCaveat ? "Caveat" : "Note"
        settleNames(of: [note.id])
        return feature(note.id) ?? note
    }

    /// Adds a caveat after each feature of `said`, which gives what each
    /// says after the feature's name: what an import has to say of what
    /// it read.
    mutating func addCaveats(_ said: [UUID: String]) {
        guard !said.isEmpty else { return }
        let partOf = self.partOf, membership = bodyMembership
        let solids = Set(features.lazy.filter(\.startsSolid).map(\.id))
        var out = [Feature]()
        var names = [UUID: String]()
        for feature in features {
            out.append(feature)
            guard let text = said[feature.id] else { continue }
            // Under a name of its own until all are named, in one go.
            var note = Feature(name: UUID().uuidString, kind: .note(Feature.Note("\(feature.shortName): \(text)", isCaveat: true)))
            note.container = partOf[feature.id]
            note.inBody = membership[feature.id].flatMap { solids.contains($0) ? $0 : nil }
            names[note.id] = "Caveat"
            out.append(note)
        }
        features = out
        name(names)
    }
}

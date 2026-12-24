// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation

extension DocumentContents {
    /// Every sketch of the document in the history's order, each as the
    /// text names it from outside every part and body: `Plate.Outline`, or
    /// `Fixture.Plate.Outline` in a part.
    public var sketchNames: [(name: String, id: UUID)] {
        let names = textNames
        return features.compactMap { feature in
            guard feature.isSketch else { return nil }
            return (names.name(of: feature.id) ?? feature.shortName, feature.id)
        }
    }

    /// The sketch called `wanted`: by its whole name as the text has it,
    /// said with or without the backquotes a name that is not plain is
    /// written in, or by the end of it, `Outline` or `Plate.Outline`, where
    /// only one sketch ends so. Nil where none is called that, or the end
    /// given is the end of several.
    public func sketch(named wanted: String) -> Feature? {
        func plain(_ name: String) -> String { name.replacingOccurrences(of: "`", with: "") }
        let wanted = plain(wanted.trimmingCharacters(in: .whitespaces))
        guard !wanted.isEmpty else { return nil }
        let named = sketchNames.map { (name: plain($0.name), id: $0.id) }
        if let whole = named.first(where: { $0.name == wanted }) { return feature(whole.id) }
        let ending = named.filter { $0.name.hasSuffix("." + wanted) }
        return ending.count == 1 ? feature(ending[0].id) : nil
    }
}

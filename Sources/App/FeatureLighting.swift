// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import Foundation

/// What a feature picked in the history made of the model, lit on it.
///
/// A feature that something has been built on since is not drawn itself:
/// its solid went into the next feature's, and picked in the sidebar it lit
/// nothing. What it made is still there, though, and known: every face
/// carries the names of the features that made it (`Round.round_1`, the
/// wall `Pocket.e2`), on whatever solid it has ended up on. So a feature
/// picked lights the faces named after it, wherever they are drawn: a
/// fillet its rounds, a hole its walls, a pocket its walls and floor.
///
/// It is only how the canvas shows what is picked: nothing is picked by
/// it, and `subSelection` is as it was.
extension DocumentSession {
    /// The faces the features picked made, on the solids as they are drawn
    /// now. None while faces or edges are themselves picked, or picked for
    /// a reference, which they would be taken for; none of a body picked
    /// whole, which is lit whole; and none of a feature whose faces are
    /// all of its solid's, which is lit whole too.
    func featureLighting(in contents: DocumentContents) -> Set<DimensionalSubElement> {
        guard subSelection.isEmpty, referencePick == nil, editing == nil, !hasTool else { return [] }
        let picked = selection.subtracting(bodySelection)
        guard !picked.isEmpty else { return [] }
        // The names begin with the feature's own and a full stop.
        let prefixes = picked.compactMap { id -> String? in
            guard let feature = contents.feature(id), !feature.isSketch, !feature.isDatum, !feature.isMate else { return nil }
            return feature.name + "."
        }.sorted()
        let key = FeatureLightingKey(model: evaluation.model.id, picked: picked, prefixes: prefixes)
        if let kept = featureLit, kept.key == key { return kept.elements }
        var lit = Set<DimensionalSubElement>()
        if !prefixes.isEmpty {
            for (part, source) in evaluation.partSources {
                guard let topology = source.topology else { continue }
                var faces = [Int]()
                for (index, face) in topology.faces.enumerated()
                where face.names.contains(where: { name in prefixes.contains(where: name.hasPrefix) }) {
                    faces.append(index + 1)
                }
                // All of a solid that is picked itself: lit whole, as ever.
                if faces.count == topology.faces.count, evaluation.featureIDs[part].map(picked.contains) == true { continue }
                for number in faces { lit.insert(DimensionalSubElement(objectID: part, element: .face(number))) }
            }
        }
        featureLit = (key, lit)
        return lit
    }
}

/// What the faces lit for the features picked were worked out of.
struct FeatureLightingKey: Equatable {
    var model: UUID
    var picked: Set<UUID>
    var prefixes: [String]
}

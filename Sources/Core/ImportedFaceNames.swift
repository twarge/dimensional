// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation

extension DocumentContents {
    /// Brings up to date the names a document saved before an import's
    /// faces were named for what they are.
    ///
    /// The faces of a STEP file were once counted in the order the file
    /// held them, `Screw.face_17`, and those of a file this application
    /// wrote kept the names they were written with, `Pad.e1`, though no
    /// `Pad` need be in the document they came into. Now the first are
    /// `Screw.face_<hash>`, from the face's own shape and place, and the
    /// second `Screw.Pad.e1`. A document saved before still says the old
    /// names, in its features and on its drawings, and each is changed
    /// here for the name the same face has now: the import's text is in
    /// the document, so which face was the seventeenth is known.
    ///
    /// A name that cannot be followed is left as it was written: a count
    /// past the faces the import has, or a name several imports have and
    /// no feature. No face has a name of the old kind any more, so what
    /// uses it finds no face and says so, as it does for any face that
    /// is gone; it is never taken to be another face.
    mutating func followImportedFaceNames() {
        let imports = features.filter { if case .step = $0.kind { true } else { false } }
        guard !imports.isEmpty else { return }
        let own = Set(features.map(\.name))
        let imported = Set(imports.map(\.name))
        func isOld(_ name: String) -> Bool {
            guard let dot = name.firstIndex(of: ".") else { return false }
            let feature = String(name[..<dot])
            // A name under no feature here may be another document's, as
            // a STEP file this application wrote brought it in.
            guard imported.contains(feature) else { return !own.contains(feature) }
            let face = name[name.index(after: dot)...]
            guard face.hasPrefix("face_") else { return false }
            let count = face.dropFirst("face_".count)
            // A hash has more digits than a count of faces ever has.
            return !count.isEmpty && count.count < 12 && count.allSatisfy { $0.isASCII && $0.isNumber }
        }
        var used = [String]()
        mapFaceNames { name in
            used.append(name)
            return name
        }
        guard used.contains(where: isOld) else { return }

        var now = [String: String]()
        var brought = [String: Set<String>]()
        for feature in imports {
            // A piece of a file was never named by counting.
            guard case let .step(step) = feature.kind, step.piece == nil,
                  let names = try? Kernel.stepFaceNames(step.text, name: feature.name) else { continue }
            for (old, new) in names {
                if old.hasPrefix(feature.name + ".") {
                    now[old] = new
                } else {
                    brought[old, default: []].insert(new)
                }
            }
        }
        for (old, new) in brought where new.count == 1 && now[old] == nil {
            now[old] = new.first
        }
        mapFaceNames { isOld($0) ? now[$0] ?? $0 : $0 }
    }

    /// Every name of a face the document uses, in its features and in what
    /// its drawings measure to, put through `fix`.
    private mutating func mapFaceNames(_ fix: (String) -> String) {
        for index in features.indices { features[index].mapFaces(fix) }
        for drawing in drawings.indices {
            for dimension in drawings[drawing].dimensions.indices {
                drawings[drawing].dimensions[dimension].anchors = drawings[drawing].dimensions[dimension].anchors.map { anchor in
                    switch anchor {
                    case let .edge(edge):
                        .edge(EdgeReference(a: edge.a.mapNames(fix), b: edge.b.mapNames(fix), exact: edge.exact))
                    case let .outline(face, part):
                        .outline(face.mapNames(fix), part: part)
                    case let .vertex(corner):
                        .vertex(corner.mapNames(fix))
                    default:
                        anchor
                    }
                }
            }
        }
    }
}

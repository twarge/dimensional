// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation

// Putting a sketch that is already drawn on a flat face: Move to Face. The
// sketch is attached to the face as one drawn there would be, its geometry
// unchanged, so it lies in the face's plane from the origin dropped onto it
// with its X level (`Placement.sketchPlane`), and follows the face from then
// on. Whatever it was on before, a plane, a datum or another face, it lets
// go of.
//
// A face is found on its solid as that solid is by the time the sketch
// comes in the history (Evaluator.swift). So a face made after the sketch
// takes the sketch after it, and with it everything built from the sketch
// that came before the face, in the order they were in: what is built from
// it directly, and what lies on a face of that or reaches up to one. A face
// made from the sketch itself, or from something built from it, cannot
// carry it, and is refused.

extension DocumentContents {
    /// Attaches the sketch `id` to `face`, moving it, and what is built from
    /// it, after the feature the face is named after when that comes later.
    /// Returns why not, leaving the document as it was, when it cannot be.
    @discardableResult
    public mutating func putSketch(_ id: UUID, on face: FaceReference) -> String? {
        guard let index = features.firstIndex(where: { $0.id == id }), case var .sketch(sketch) = features[index].kind
        else { return "Only a sketch can be put on a face." }
        let label = features[index].label
        guard let source = features.firstIndex(where: { $0.name == face.source && !$0.isSketch }) else {
            return "Nothing in the history makes \(face.title)."
        }
        let built = builtOnSketch(id)
        guard !built.contains(features[source].id) else {
            return "\(face.title) is made from “\(label)”, so the sketch cannot lie on it."
        }

        sketch.attachment = Feature.Sketch.Attachment(face: face)
        sketch.datum = nil
        features[index].kind = .sketch(sketch)
        moveSketch(at: index, after: source, with: built)
        return nil
    }

    /// Attaches the sketch `id` to the datum plane `datum`, in place of
    /// the face or the plane it was on, moving it, and what is built from
    /// it, after the datum when that comes later in the history. `plane`
    /// is where the datum stands now, for the sketch to be on until it is
    /// next built. Returns why not, leaving the document as it was, when
    /// it cannot be.
    @discardableResult
    public mutating func putSketch(_ id: UUID, onDatum datum: UUID, plane: Placement? = nil) -> String? {
        guard let index = features.firstIndex(where: { $0.id == id }), case var .sketch(sketch) = features[index].kind
        else { return "Only a sketch can be put on a plane." }
        let label = features[index].label
        guard let source = features.firstIndex(where: { $0.id == datum }), let made = features[source].datum else {
            return "That is not a plane in the history."
        }
        guard made.kind == .plane else { return "\(features[source].label) is not a plane, and a sketch lies on a plane." }
        let built = builtOnSketch(id)
        guard !built.contains(datum) else {
            return "\(features[source].label) is made from “\(label)”, so the sketch cannot lie on it."
        }

        sketch.datum = Feature.DatumAttachment(datum: datum)
        sketch.attachment = nil
        if let plane { sketch.plane = plane }
        features[index].kind = .sketch(sketch)
        moveSketch(at: index, after: source, with: built)
        return nil
    }

    /// Puts the sketch at `index` after the feature at `source`, where that
    /// comes later: with it goes what is built from it before `source`,
    /// `built`, in the order it was in.
    private mutating func moveSketch(at index: Int, after source: Int, with built: Set<UUID>) {
        guard source > index else { return }
        let moving = Set(features.indices.filter { $0 == index || ($0 < source && built.contains(features[$0].id)) })
        let moved = features.indices.filter(moving.contains).map { features[$0] }
        var rest = features.indices.filter { !moving.contains($0) }.map { features[$0] }
        let sourceID = features[source].id
        guard let at = rest.firstIndex(where: { $0.id == sourceID }) else { return }
        rest.insert(contentsOf: moved, at: at + 1)
        features = rest
    }

    /// Everything whose building hangs on the sketch `id`, directly or not:
    /// what names it or something built from it, and what lies on a face
    /// of one of those or is extruded up to one, which is found on them,
    /// or is a datum made from a face, an edge or a corner of one.
    func builtOnSketch(_ id: UUID) -> Set<UUID> {
        var found = Set<UUID>()
        var names = Set<String>()
        guard let start = features.firstIndex(where: { $0.id == id }) else { return found }
        for feature in features[(start + 1)...] {
            let uses = feature.inputs.contains { $0 == id || found.contains($0) }
                || feature.attachment.map { names.contains($0.source) } == true
                || feature.faceSource.map(names.contains) == true
                || feature.datum?.references.contains { $0.source.map(names.contains) == true } == true
            if uses {
                found.insert(feature.id)
                names.insert(feature.name)
            }
        }
        return found
    }
}

// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

/// A corner of a solid, said so that it still means the same corner after
/// the history before it changes.
///
/// A corner has no name anywhere: features name the faces they make and
/// nothing else. What says which corner is meant is the faces that meet at
/// it, three or more, each as a `FaceReference`: the corner of `Pad.e0`,
/// `Pad.e1` and `Pad.end`. It moves with the faces and is gone when one
/// of them is.
///
/// The same faces can meet at more than one corner — two round faces cross
/// twice, and a name on the pieces of a face cut in two is at a corner of
/// each — so a reference also says about where the corner was, and of the
/// corners still alike the nearest is meant.
public struct VertexReference: Codable, Hashable, Sendable {
    /// The faces that meet at the corner.
    public var faces: [FaceReference]
    /// About where it was, in its solid's own coordinates.
    public var near: SIMD3<Double>?

    public init(faces: [FaceReference], near: SIMD3<Double>? = nil) {
        self.faces = faces
        self.near = near
    }

    /// What it is called where it is shown.
    public var title: String {
        "corner of " + faces.map(\.title).joined(separator: ", ")
    }

    /// Every name in it.
    var allNames: [String] { faces.flatMap(\.allNames) }

    /// Every name in it, put through `fix`.
    func mapNames(_ fix: (String) -> String) -> VertexReference {
        VertexReference(faces: faces.map { $0.mapNames(fix) }, near: near)
    }
}

extension SolidTopology {
    /// The corners `reference` means on this solid, by their numbers from
    /// 1: those at which a face meant by each of its face references
    /// meets, each reference found as any face reference is
    /// (`resolve(_:)` of a face). Where the faces meet at several and the
    /// reference says where it was, the nearest of them.
    ///
    /// A reference with a face that is gone is lost, and so is one with
    /// fewer than three faces, which says an edge or a face and no corner.
    /// A corner at which more faces meet than the reference names is still
    /// the corner: a face may have been cut in two there since.
    public func resolve(_ reference: VertexReference) -> ReferenceResolution {
        guard reference.faces.count >= 3 else { return .lost }
        var meant = [Set<Int>]()
        for face in reference.faces {
            let numbers = resolve(face).numbers
            guard !numbers.isEmpty else { return .lost }
            meant.append(Set(numbers))
        }
        var found = vertices.indices.filter { index in
            let meeting = Set(vertices[index].faces)
            return meant.allSatisfy { !$0.isDisjoint(with: meeting) }
        }
        if found.count > 1, let near = reference.near,
           let nearest = found.min(by: { simd_distance(vertices[$0].at, near) < simd_distance(vertices[$1].at, near) }) {
            found = [nearest]
        }
        return ReferenceResolution(found.map { $0 + 1 })
    }

    /// Where the corner numbered `number` is, in the solid's own
    /// coordinates.
    public func place(ofVertex number: Int) -> SIMD3<Double>? {
        vertices.indices.contains(number - 1) ? vertices[number - 1].at : nil
    }

    /// The corner numbered `number`, said so that it can be found again:
    /// the faces that meet at it, and where other corners have the same
    /// faces, where it is. Nil where fewer than three named faces meet: the
    /// tip of a cone, a seam's end, or a corner of faces with no names.
    public func reference(toVertex number: Int) -> VertexReference? {
        guard vertices.indices.contains(number - 1) else { return nil }
        let vertex = vertices[number - 1]
        var faces = [FaceReference]()
        for face in vertex.faces {
            guard let named = self.reference(toFace: face) else { continue }
            if !faces.contains(named) { faces.append(named) }
        }
        guard faces.count >= 3 else { return nil }
        var reference = VertexReference(faces: faces)
        if resolve(reference) != .one(number) { reference.near = vertex.at }
        return resolve(reference) == .one(number) ? reference : nil
    }

    /// The corner nearest `point`, in the solid's own coordinates, and no
    /// further from it than `slack`: its number, from 1.
    public func vertex(at point: SIMD3<Double>, within slack: Double) -> Int? {
        let nearest = vertices.indices.min { simd_distance(vertices[$0].at, point) < simd_distance(vertices[$1].at, point) }
        guard let nearest, simd_distance(vertices[nearest].at, point) <= slack else { return nil }
        return nearest + 1
    }
}

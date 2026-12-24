// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

/// The plane a sketch is drawn on, placed in the model.
///
/// A sketch's geometry is two-dimensional and its Placement is what puts it
/// somewhere. Drawing into one therefore means turning a click — which is a ray
/// through the scene — into the sketch's own coordinates, and that is the whole
/// of what this does.
public struct SketchPlane: Equatable, Sendable {
    public var origin: SIMD3<Float>
    /// Unit vectors: the sketch's own X and Y, in model coordinates.
    public var xAxis: SIMD3<Float>
    public var yAxis: SIMD3<Float>

    public var normal: SIMD3<Float> { simd_normalize(simd_cross(xAxis, yAxis)) }

    public init(origin: SIMD3<Float>, xAxis: SIMD3<Float>, yAxis: SIMD3<Float>) {
        self.origin = origin
        self.xAxis = xAxis
        self.yAxis = yAxis
    }

    /// Where the ray meets the plane, in the sketch's own coordinates.
    ///
    /// `nil` when the ray runs along the plane, which is what looking at a
    /// sketch edge-on means: there is no single point being pointed at.
    public func project(_ ray: DimensionalRay) -> SIMD2<Double>? {
        let normal = self.normal
        let denominator = simd_dot(ray.direction, normal)
        guard abs(denominator) > 1e-6 else { return nil }

        let distance = simd_dot(origin - ray.origin, normal) / denominator
        guard distance > 0 else { return nil }

        let point = ray.origin + ray.direction * distance - origin
        return SIMD2(Double(simd_dot(point, xAxis)), Double(simd_dot(point, yAxis)))
    }

    /// The reverse: a point in the sketch, placed in the model.
    public func place(_ point: SIMD2<Double>) -> SIMD3<Float> {
        origin + xAxis * Float(point.x) + yAxis * Float(point.y)
    }
}

extension Placement {
    /// The plane a sketch on a flat face lies in: the face's own, looked at
    /// from outside the solid.
    ///
    /// Its origin is the origin of the coordinates the face is given in,
    /// dropped onto the plane, and its X runs level. Neither depends on the
    /// face's outline, so what is drawn there stays where it was drawn when
    /// the face is cut, grows or shrinks, and moves only as the plane does.
    public static func sketchPlane(
        through point: SIMD3<Double>, normal: SIMD3<Double>
    ) -> Placement {
        let normal = simd_normalize(normal)
        let origin = normal * simd_dot(point, normal)
        let up = SIMD3<Double>(0, 0, 1)
        let x: SIMD3<Double> = abs(simd_dot(normal, up)) > 0.999
            ? SIMD3(1, 0, 0)
            : simd_normalize(simd_cross(up, normal))
        let y = simd_cross(normal, x)
        return Placement(position: origin, rotation: simd_quatd(simd_double3x3(columns: (x, y, normal))))
    }
}

// Flip Sides: a sketch put on the other side of what it lies on. FreeCAD
// does it for a sketch attached to something by its MapReversed, which
// reverses the attached frame's normal and X and keeps its Y, a half turn
// about Y, and only then puts the sketch where its attachment offset says
// in that frame turned over; so an offset out from a face is out from its
// other side, into the solid, and Across runs the other way. Here it is
// the same, so that a FreeCAD sketch flipped comes in where FreeCAD had
// it. What is drawn keeps its own coordinates, and so is mirrored on the
// model across the sketch's Y, and seen from the other side; a pad from
// it goes the other way.

extension Placement {
    /// A half turn about Y: X and Z the other way, Y as it was.
    public static let flipSides = Placement(axis: SIMD3(0, 1, 0), angle: 180)
}

extension Feature.Sketch.Attachment {
    /// Where the sketch's plane is in the face's frame (`Placement.sketchPlane`):
    /// `placement` there, or in that frame turned over when it is flipped.
    public var within: Placement {
        isFlipped ? Placement.flipSides.then(placement) : placement
    }
}

extension Feature.DatumAttachment {
    /// Where the sketch's plane is in the datum plane's frame: `placement`
    /// there, or in that frame turned over when it is flipped.
    public var within: Placement {
        isFlipped ? Placement.flipSides.then(placement) : placement
    }
}

extension Feature.Sketch {
    /// Whether it is on the other side of what it lies on: of its face or
    /// its datum plane, as that says; and on a plane of its own, whether
    /// it faces away from the origin plane it is nearest square to, as XY
    /// looked at from below does.
    public var isFlipped: Bool {
        if let attachment { return attachment.isFlipped }
        if let datum { return datum.isFlipped }
        return Self.facesAway(plane)
    }

    /// Puts it on the other side of what it lies on, or turns its own plane
    /// over about its Y, through its origin, when it lies on nothing.
    public mutating func flipSides() {
        if attachment != nil {
            attachment?.isFlipped.toggle()
        } else if datum != nil {
            datum?.isFlipped.toggle()
        } else {
            plane = plane.then(.flipSides)
        }
    }

    /// Whether `plane` faces away from the origin plane whose normal its own
    /// is nearest, XY, XZ or YZ in that order where two are as near.
    static func facesAway(_ plane: Placement) -> Bool {
        let normal = plane.zAxis
        var nearest = 0.0
        for named in ScriptPlane.allCases {
            let along = simd_dot(normal, named.placement.zAxis)
            if abs(along) > abs(nearest) + 1e-9 { nearest = along }
        }
        return nearest < 0
    }
}

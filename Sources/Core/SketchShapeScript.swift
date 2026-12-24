// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

// How a sketch's whole shapes are written: each as its one statement where
// its first piece would be, its pieces and the constraints that hold it
// left unwritten, since reading the statement makes them again. Whatever
// names one of its pieces names it as it is called, `rect_side0`, whole or
// not, so that breaking a shape changes nothing that names its pieces.

/// What `Feature.Sketch.scriptLines` writes of its shapes.
struct SketchShapeWriting {
    /// Each shape's statement, by the position of its first piece.
    var statements: [Int: String] = [:]
    /// The positions of the pieces a statement stands for.
    var hidden: Set<Int> = []
    /// The positions of the constraints a statement stands for.
    var holding: Set<Int> = []
}

extension Feature.Sketch {
    /// Which shapes are written as statements, and how.
    func shapeWriting() -> SketchShapeWriting {
        var writing = SketchShapeWriting()
        guard !shapes.isEmpty else { return writing }
        let positions = positionsByTag()
        var taken = Set<Int>()
        // Each shape that is whole and that its statement can say, by
        // where its first piece is.
        for shape in shapes {
            guard let base = base(of: shape, positions: positions), let arguments = arguments(of: shape, base: base),
                  let holding = holdingPositions(shape.kind, base: base, taken: taken) else { continue }
            taken.formUnion(holding)
            writing.holding.formUnion(holding)
            writing.hidden.formUnion(base..<base + shape.pieces.count)
            writing.statements[base] = "\(shape.name) = \(shape.kind.function)(" + arguments.joined(separator: ", ") + ")"
        }
        return writing
    }

    /// What a whole shape's statement says of it, from where its pieces
    /// are: a polygon's sides, center, radius and the turn of its first
    /// corner; a rectangle's middle, width, height and corners' radius.
    /// Nil where the statement cannot say it as it is: turned inside out,
    /// the way round no tool draws it.
    private func arguments(of shape: SketchShape, base: Int) -> [String]? {
        func point(_ p: SIMD2<Double>) -> String { ScriptNumber.lengths([p.x, p.y]) }
        var arguments: [String]
        let profile = geometry[base]
        switch shape.kind {
        case let .polygon(sides):
            let circle = geometry[base + sides]
            let corners = (0..<sides).map { geometry[base + $0].start }
            // Counter-clockwise, as the statement makes it.
            let area = corners.indices.reduce(0.0) { sum, index in
                let (a, b) = (corners[index], corners[(index + 1) % sides])
                return sum + (a.x * b.y - b.x * a.y)
            }
            guard circle.radius > 0, area > 0 else { return nil }
            arguments = ["sides = \(sides)", "center = " + point(circle.center), "radius = " + ScriptNumber.length(circle.radius)]
            let turn = ScriptNumber.text(SketchAngles.angle(of: corners[0], from: circle.center) * 180 / .pi)
            if turn != "0" { arguments.append("angle = \(turn)deg") }
        case let .rectangle(rounded):
            let (bottom, right, top, left) = (geometry[base], geometry[base + 1], geometry[base + 2], geometry[base + 3])
            let middle = geometry[base + (rounded ? 8 : 4)].start
            let size = SIMD2(right.start.x - left.start.x, top.start.y - bottom.start.y)
            guard size.x > 0, size.y > 0, bottom.end.x > bottom.start.x, right.end.y > right.start.y else { return nil }
            arguments = ["center = " + point(middle), "width = " + ScriptNumber.length(size.x),
                         "height = " + ScriptNumber.length(size.y)]
            if rounded {
                let radius = geometry[base + 4].radius
                guard radius > 0, radius < min(size.x, size.y) / 2,
                      (4..<8).allSatisfy({ geometry[base + $0].sweep < .pi }) else { return nil }
                arguments.append("radius = " + ScriptNumber.length(radius))
            }
        }
        if profile.isConstruction { arguments.append("construction = true") }
        return arguments
    }
}

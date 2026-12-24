// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

// Ordinates for what the design leaves unplaced.
//
// The dimensions a drawing has, from its history or by hand, tie places in
// the model together: a plate 40 wide ties its two sides, a hole 12 from
// the origin ties its center to the origin. Along each way a view measures,
// every edge seen square to that way and every hole's center is a place.
// Those tied to the datum, however many dimensions away, are placed
// already. Of each group tied to one another but not to the datum, the
// one nearest the datum is given a figure counted from it: that one figure
// places all of the group, whose sizes follow from what ties them. A place
// tied to nothing is a group of its own.
//
// The datum is the origin of what is drawn by default: the point its
// sketches call ORIGIN, where its part puts it. It may be the view's low
// sides instead, as the lengths of a solid with no history are counted
// from, or a point in the model.

extension Drawing {
    /// The datum the ordinates count from: where it is in the model, or
    /// nil for each view's low sides.
    func ordinateDatum(in geometry: DrawingGeometry) -> SIMD3<Double>? {
        switch ordinates.datum {
        case .corner: return nil
        case let .point(point): return point
        case .origin: return geometry.objectOrigin
        }
    }

    /// Whether `view` is given ordinates: as it says, or as the drawing
    /// does. Never an isometric view nor a detail.
    public func showsOrdinates(_ view: View) -> Bool {
        guard !view.isIsometric, view.detail == nil else { return false }
        return view.ordinates ?? ordinates.isOn
    }

    /// Adds the ordinates the dimensions already on `views` leave wanting,
    /// on the lines of the bodies drawn `sources`th (all if nil), and sets
    /// each view they go on out afresh. Gives how many it added.
    @discardableResult
    mutating func addOrdinates(on views: [View], in geometry: DrawingGeometry, sources: Set<Int>? = nil) -> Int {
        let datum = ordinateDatum(in: geometry)
        func grain(_ value: Double) -> Int64 { Int64((value * 1e3).rounded()) }

        /// Every place along each of the model's axes that the dimensions
        /// on any view tie to another, as groups.
        var groups = [Ties(), Ties(), Ties()]
        /// Which of the model's axes a view's sheet axis runs along, and
        /// where a place on the sheet is along it.
        func station(_ view: View, _ axis: Int, _ value: Double) -> (Int, Double)? {
            let frame = baseFrame(of: view)
            let way = axis == 0 ? frame.right : frame.up
            guard let index = (0..<3).first(where: { abs(way[$0]) > 1 - 1e-6 }) else { return nil }
            return (index, geometry.origin[index] + way[index] * value)
        }
        let every = self.views
        for dimension in dimensions where !dimension.isOrdinate {
            guard let view = every.first(where: { $0.id == dimension.view }),
                  case let .linear(axis, from, to)? = geometry.measure(dimension, on: view),
                  let a = station(view, axis, from.at), let b = station(view, axis, to.at)
            else { continue }
            groups[a.0].tie(grain(a.1), grain(b.1))
        }
        // A bolt circle called out places each of its holes from its middle.
        for dimension in dimensions where dimension.kind == .hole {
            guard let view = every.first(where: { $0.id == dimension.view }),
                  let measure = geometry.measure(dimension, on: view), let spec = geometry.hole(measured: measure, on: view),
                  let circle = geometry.boltCircle(of: spec, count: dimension.count)
            else { continue }
            for index in 0..<3 where abs(circle.axis[index]) < 1e-6 {
                for hole in circle.holes { groups[index].tie(grain(circle.center[index]), grain(hole[index])) }
            }
        }

        var added = 0
        for view in views where showsOrdinates(view) {
            guard let projected = geometry.bounds(of: view.id) else { continue }
            let scale = self.scale(of: view)
            // Places closer than this on the sheet are one.
            let close = grain(0.5 / scale)
            let shapes = (geometry.shapes[view.id] ?? []).filter {
                !$0.isHidden && !$0.isEcho && (sources?.contains($0.source) ?? true)
            }
            var gave = false
            for axis in 0...1 {
                let other = 1 - axis
                guard let index = station(view, axis, 0)?.0 else { continue }
                let slack = Swift.max(1e-4, (projected.high[axis] - projected.low[axis]) * 1e-4)
                var places = [(at: Int64, anchor: Dimension.Anchor, rank: Int)]()
                for shape in shapes {
                    switch shape.form {
                    case let .circle(center, _, _, _) where shape.isWholeCircle && (shape.face == 0 || shape.isBall):
                        if let place = station(view, axis, center[axis]) {
                            places.append((grain(place.1), geometry.anchor(of: shape, on: view), 1))
                        }
                    case let .line(from, to) where abs(from[axis] - to[axis]) <= slack && abs(from[other] - to[other]) > slack:
                        if let place = station(view, axis, (from[axis] + to[axis]) / 2) {
                            places.append((grain(place.1), geometry.anchor(of: shape, on: view), 2))
                        }
                    default:
                        break
                    }
                }
                guard !places.isEmpty else { continue }
                // The datum's own place: the origin's, or the view's low side.
                let datumAt: Int64
                let datumAnchor: Dimension.Anchor
                let sides: (Dimension.Side, Dimension.Side) = axis == 0 ? (.left, .right) : (.bottom, .top)
                if let datum {
                    datumAt = grain(datum[index])
                    datumAnchor = ordinates.datum == .origin ? .origin : .point(datum)
                } else {
                    guard let low = station(view, axis, projected.low[axis]) else { continue }
                    datumAt = grain(low.1)
                    datumAnchor = .side(sides.0)
                }
                var ties = groups[index]
                let home = ties.node(datumAt, within: close)
                // Holes before edges where both are at one place; the
                // place nearest the datum speaks for its group.
                places.sort { (abs($0.at - datumAt), $0.rank) < (abs($1.at - datumAt), $1.rank) }
                var placed = Set<Int64>()
                var marks = [Dimension.Anchor]()
                for place in places {
                    let group = ties.root(ties.node(place.at, within: close))
                    guard group != ties.root(home), placed.insert(group).inserted else { continue }
                    marks.append(place.anchor)
                }
                // More than a row of figures can carry: the nearest.
                if marks.count > 24 { marks = Array(marks.prefix(24)) }
                guard !marks.isEmpty else { continue }
                let kind: Dimension.Kind = axis == 0 ? .horizontal : .vertical
                let name = ["x", "y", "z"][index]
                func add(_ base: String, _ anchors: [Dimension.Anchor]) {
                    var dimension = Dimension(name: freeDimensionName(base), kind: kind, view: view.id, anchors: anchors)
                    dimension.isOrdinate = true
                    dimensions.append(dimension)
                    added += 1
                }
                add("\(name)Datum", [datumAnchor, datumAnchor])
                for mark in marks { add("\(name)Ordinate", [datumAnchor, mark]) }
                gave = true
            }
            if gave { arrangeDimensions(on: view.id, in: geometry) }
        }
        return added
    }

    /// Adds ordinates to a drawing dimensioned by hand, once: for what its
    /// own dimensions leave unplaced, on every view that shows ordinates,
    /// or on every one where none does. Gives how many it added.
    @discardableResult
    public mutating func addOrdinates(in geometry: DrawingGeometry) -> Int {
        let targets = dimensionable().filter { geometry.views[$0.id]?.isEmpty == false && !$0.isIsometric }
        let chosen = targets.filter(showsOrdinates)
        guard !chosen.isEmpty else {
            // Asked for by hand, they go wherever they can.
            let was = ordinates.isOn
            ordinates.isOn = true
            defer { ordinates.isOn = was }
            return addOrdinates(on: targets, in: geometry)
        }
        return addOrdinates(on: chosen, in: geometry)
    }
}

/// Places along one of the model's axes, by thousandths of a millimeter,
/// and which are tied together: a union of each pair tied.
struct Ties {
    private var up = [Int64: Int64]()
    private var keys = [Int64]()

    /// The place itself, or one already known within `close` of it.
    mutating func node(_ at: Int64, within close: Int64 = 0) -> Int64 {
        if up[at] != nil { return at }
        if let near = keys.min(by: { abs($0 - at) < abs($1 - at) }), abs(near - at) <= close { return near }
        up[at] = at
        keys.append(at)
        return at
    }

    func root(_ at: Int64) -> Int64 {
        var at = at
        while let next = up[at], next != at { at = next }
        return at
    }

    mutating func tie(_ a: Int64, _ b: Int64) {
        let first = root(node(a, within: 2)), second = root(node(b, within: 2))
        if first != second { up[second] = first }
    }
}

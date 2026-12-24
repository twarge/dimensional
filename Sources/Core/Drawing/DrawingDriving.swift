// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

// Changing the model from a drawing's dimension.
//
// A size a sheet says can be typed over where one number of the history
// gives it: a sketch's dimension, a sweep's length, a hole's diameter, the
// size that sets a bolt circle. Which number that is, is worked out from
// what the dimension shows each time it is asked, and nothing is kept that
// says so: a dimension a drawing made for itself knows the driver it was
// made from, and one made by hand is matched to a driver by where it
// measures, the way two sizes are told to be one when a drawing dimensions
// itself (`Drawing.givenKey`).
//
// Where no one number gives the size it cannot be typed over, and why is
// said: it is read from the part's lines, or it says two numbers that are
// alike, or it is a sketch's reference dimension, which only measures, or
// its number follows a calculation. The one calculation a size
// is written through is a named value and nothing more, where the value is
// a plain number: then the value is what changes, and everything else
// worked out from it follows.
//
// The edit is to the history alone. The drawing is not touched, and so
// goes on dimensioning itself.

/// One of the sizes a dimension says. Most say one; a hole's callout says
/// its bore, how deep, what is at its mouth and the circle it is set on.
public struct DimensionFigure: Hashable, Sendable {
    /// Which of a dimension's sizes.
    public enum Part: String, Hashable, CaseIterable, Sendable {
        /// The size itself: a length, a radius, an angle, a hole's bore.
        case size
        case depth, threadDepth
        case counterboreDiameter, counterboreDepth
        case countersinkDiameter, countersinkAngle
        case boltCircle

        public var title: String {
            switch self {
            case .size: "Size"
            case .depth: "Depth"
            case .threadDepth: "Thread Depth"
            case .counterboreDiameter: "Counterbore"
            case .counterboreDepth: "Counterbore Depth"
            case .countersinkDiameter: "Countersink"
            case .countersinkAngle: "Countersink Angle"
            case .boltCircle: "Bolt Circle"
            }
        }
    }

    /// The number of the history a size gives, and what the size is of
    /// it: `factor` times the number and `offset` more. 2 for a diameter
    /// kept as a radius, −1 for a distance kept below zero, and −1 from
    /// 180 for an angle whose figures stand on its other side.
    public struct Number: Hashable, Sendable {
        public var place: ValueReport.Place
        public var factor: Double
        public var offset: Double

        public init(_ place: ValueReport.Place, factor: Double = 1, offset: Double = 0) {
            self.place = place
            self.factor = factor
            self.offset = offset
        }
    }

    public var part: Part
    /// The size as the sheet says it: millimeters, or degrees.
    public var value: Double
    public var isAngle = false
    /// What the history says it may be out by, in the same unit.
    public var tolerance: SizeTolerance?
    /// The number it gives, where one number of the history does and can
    /// be set from the sheet.
    public var number: Number?
    /// Why it cannot be typed over, where it cannot.
    public var reason: String?
    /// The feature whose number it is, or that it would be: what the
    /// history shows for it.
    public var feature: UUID?
    /// What that feature is called.
    public var label: String?
    /// The named value that typing over it changes, where its number is
    /// no more than that value.
    public var valueName: String?

    public init(part: Part = .size, value: Double, isAngle: Bool = false) {
        self.part = part
        self.value = value
        self.isAngle = isAngle
    }

    /// Whether typing over it changes the model.
    public var drives: Bool { number != nil }
}

extension Drawing.Figures {
    /// The unit a size is typed in on a drawing written so: degrees for an
    /// angle, and the drawing's unit for a length.
    public func unit(of figure: DimensionFigure) -> String {
        figure.isAngle ? "°" : units.symbol
    }

    /// How many millimeters, or degrees, one of that unit is.
    public func scale(of figure: DimensionFigure) -> Double {
        figure.isAngle ? 1 : units.millimeters
    }

    /// What a field opened over a size says: the whole of the number, not
    /// rounded to the places the sheet shows (.394 is not the 10 mm it
    /// stands for), and after it what the history says it may be out by,
    /// where that is written after the number and not what the number's
    /// calculation comes to.
    public func entryText(of figure: DimensionFigure) -> String {
        let scale = scale(of: figure)
        var text = Self.whole(figure.value / scale)
        if let tolerance = figure.tolerance?.written { text += " " + tolerance.scaled(by: 1 / scale).text(Self.whole) }
        return text
    }

    /// A number in as few places as say it to within what a part could
    /// ever be made to.
    public static func whole(_ value: Double) -> String {
        for places in 0...10 {
            let text = String(format: "%.\(places)f", value)
            if let read = Double(text), abs(read - value) <= 5e-9 { return text == "-0" ? "0" : text }
        }
        return String(format: "%.10f", value)
    }
}

extension Drawing {
    static func grain(_ value: Double) -> Int64 { Int64((value * 1e3).rounded()) }

    /// What `givenKey` would call the size a dimension measures on `view`,
    /// where it is of a kind a driver gives: a length along one of the
    /// model's axes, or a circle seen square on. Nil for anything else.
    func placeKey(of measure: DimensionMeasure, on view: View, in geometry: DrawingGeometry) -> String? {
        let frame = baseFrame(of: view)
        /// A place across or up the view as the model has it: which of the
        /// model's axes that is, and how far along it.
        func station(_ axis: Int, _ value: Double) -> (Int, Int64)? {
            let way = axis == 0 ? frame.right : frame.up
            guard let index = (0..<3).first(where: { abs(way[$0]) > 1 - 1e-6 }) else { return nil }
            return (index, Self.grain(geometry.origin[index] + way[index] * value))
        }
        switch measure {
        case let .linear(axis, from, to):
            guard let (index, a) = station(axis, from.at), let (_, b) = station(axis, to.at) else { return nil }
            return "l\(index):\(Swift.min(a, b)):\(Swift.max(a, b))"
        case let .radial(center, radius, _, _, _, _):
            guard let (a, x) = station(0, center.x), let (b, y) = station(1, center.y) else { return nil }
            return a < b ? "o\(a)\(b):\(x):\(y):\(Self.grain(radius))" : "o\(b)\(a):\(y):\(x):\(Self.grain(radius))"
        case .aligned, .angular:
            return nil
        }
    }

    /// The angle a dimension between two lines says, in degrees: of the
    /// two the lines make, the one its figures stand in, as it is drawn.
    func angleSaid(
        by dimension: Dimension, vertex: SIMD2<Double>, _ a: (SIMD2<Double>, SIMD2<Double>),
        _ b: (SIMD2<Double>, SIMD2<Double>), on view: View
    ) -> Double {
        let toward = dimension.labelOffset - vertex * scale(of: view)
        func way(_ line: (SIMD2<Double>, SIMD2<Double>)) -> SIMD2<Double> {
            let along = simd_normalize(line.1 - line.0)
            return simd_dot(along, toward) >= 0 ? along : -along
        }
        let first = way(a), second = way(b)
        var turn = atan2(second.y, second.x) - atan2(first.y, first.x)
        if turn > .pi { turn -= 2 * .pi }
        if turn < -.pi { turn += 2 * .pi }
        return abs(turn) * 180 / .pi
    }
}

extension DocumentContents {
    /// The sizes `dimension` of `drawing` says, each with the number of
    /// the history it gives or why it gives none that can be set from the
    /// sheet. `geometry` is the drawing's lines as last worked out. None
    /// for a dimension with nothing left to measure.
    public func figures(
        of dimension: Drawing.Dimension, on drawing: Drawing, in geometry: DrawingGeometry
    ) -> [DimensionFigure] {
        guard let view = drawing.view(dimension.view), let measure = geometry.measure(dimension, on: view) else { return [] }
        let drivers = geometry.allSizes
        if dimension.kind == .hole, let spec = geometry.hole(measured: measure, on: view) {
            var found = holeFigures(of: spec, by: drivers)
            if let circle = geometry.boltCircle(of: spec, count: dimension.count) {
                found.append(boltCircleFigure(of: circle, by: drivers))
            }
            return found
        }

        var figure = DimensionFigure(value: measure.value)
        if case let .angular(vertex, a, b) = measure {
            figure.isAngle = true
            figure.value = drawing.angleSaid(by: dimension, vertex: vertex, a, b, on: view)
        }
        // The driver it was made from; or, for one made by hand, the one
        // that gives the size it measures.
        var found = dimension.driver.map { id in drivers.filter { $0.id == id } } ?? []
        if found.isEmpty, let key = drawing.placeKey(of: measure, on: view, in: geometry) {
            found = drivers.filter { Drawing.givenKey(of: $0, grain: Drawing.grain) == key }
        }
        // A sketch's reference dimension, where nothing that drives gives
        // the size: it is worked out from the sizes that do.
        if found.isEmpty {
            let references = geometry.allReferences
            var measured = dimension.driver.flatMap { id in references.first { $0.id == id } }
            if measured == nil, let key = drawing.placeKey(of: measure, on: view, in: geometry) {
                measured = references.first { Drawing.givenKey(of: $0, grain: Drawing.grain) == key }
            }
            if let measured {
                figure.feature = measured.feature
                figure.label = measured.label
                figure.reason = "It is a reference dimension of \(measured.label): it measures what the sketch's other "
                    + "dimensions hold, and drives nothing. Change those in the model."
                return [figure]
            }
        }
        // And the others it speaks for, said once with it: "2× R2".
        let others = dimension.alike ?? []
        found += drivers.filter { others.contains($0.id) }
        return [given(
            figure, by: found, alike: !others.isEmpty,
            none: "No number of the history gives this size: it is measured from the part's lines."
        )]
    }

    /// The size of `dimension` that is `part`, when it says one.
    public func figure(
        _ part: DimensionFigure.Part = .size, of dimension: Drawing.Dimension, on drawing: Drawing,
        in geometry: DrawingGeometry
    ) -> DimensionFigure? {
        figures(of: dimension, on: drawing, in: geometry).first { $0.part == part }
    }

    // MARK: Which number

    private static func close(_ a: Double, _ b: Double) -> Bool { abs(a - b) <= 1e-6 * Swift.max(1, abs(a), abs(b)) }

    /// Whether a size measured from a view's lines is a number of the
    /// history: lines are as good as the kernel draws them, an arc's
    /// radius to a few parts in a million, and no better.
    private static func measures(_ measured: Double, _ kept: Double) -> Bool {
        abs(measured - kept) <= 1e-4 * Swift.max(1, abs(measured), abs(kept))
    }

    /// A number of the history, in the unit its field shows.
    public func number(at place: ValueReport.Place) -> Double? {
        switch place {
        case let .number(id, key):
            return feature(id)?.number(key)?.value
        case let .dimension(id, position):
            guard case let .sketch(sketch)? = feature(id)?.kind, sketch.constraints.indices.contains(position) else { return nil }
            return sketch.constraints[position].displayValue
        }
    }

    /// `figure` as the one of `drivers` that gives it does: with the
    /// reason, where none does or more than one. `alike` where several
    /// are sizes alike said once, and not one size given more than once.
    private func given(
        _ figure: DimensionFigure, by drivers: [DrawingDriver], alike: Bool = false, none: String
    ) -> DimensionFigure {
        var figure = figure
        // One number that two drivers say is one number.
        var distinct = [DrawingDriver]()
        for driver in drivers where driver.source == nil || !distinct.contains(where: { $0.source?.place == driver.source?.place }) {
            distinct.append(driver)
        }
        guard let driver = distinct.first else {
            figure.reason = none
            return figure
        }
        figure.feature = driver.feature
        figure.label = driver.label
        guard distinct.count == 1 else {
            var labels = [String]()
            for label in distinct.map(\.label) where !labels.contains(label) { labels.append(label) }
            let within = labels.joined(separator: " and ")
            figure.reason = alike
                ? "It says \(distinct.count) numbers of the history that are alike, in \(within). Change each of them in the model."
                : "More than one number of the history gives this size, in \(within). Change them in the model."
            return figure
        }
        guard let source = driver.source else {
            figure.reason = "\(driver.label) stands where its part puts it. Move it in the model."
            return figure
        }
        // What the sheet says of the number: itself, or a diameter of a
        // radius, or the angle on the other side of the one kept.
        var factor = source.factor, offset = source.offset
        let shown = driver.value
        if Self.measures(figure.value, shown) {
            figure.tolerance = driver.tolerance
        } else if !figure.isAngle, Self.measures(figure.value, 2 * shown) {
            factor *= 2
            offset *= 2
            figure.tolerance = driver.tolerance?.scaled(by: 2)
        } else if !figure.isAngle, Self.measures(2 * figure.value, shown) {
            factor /= 2
            offset /= 2
            figure.tolerance = driver.tolerance?.scaled(by: 0.5)
        } else if figure.isAngle, Self.measures(figure.value, 180 - shown) {
            factor = -factor
            offset = 180 - offset
            figure.tolerance = driver.tolerance
        } else {
            figure.reason = "The sheet does not show this number as the model keeps it. Change it in the model."
            return figure
        }
        return settled(figure, at: source.place, factor: factor, offset: offset)
    }

    /// `figure` as giving the number at `place`, if the document keeps
    /// that number as the sheet says it and nothing stands in the way of
    /// setting it: with the reason, where something does.
    private func settled(
        _ figure: DimensionFigure, at place: ValueReport.Place, factor: Double, offset: Double = 0
    ) -> DimensionFigure {
        var figure = figure
        guard let kept = number(at: place) else {
            figure.reason = "The number this size gave is no longer in the history."
            return figure
        }
        guard Self.measures(figure.value, factor * kept + offset) else {
            figure.reason = "The sheet does not show this number as the model keeps it. Change it in the model."
            return figure
        }
        // The number itself, and not what the part's lines measure it as.
        figure.value = factor * kept + offset
        if let calculation = calculation(at: place) {
            let within = figure.label.map { ", in \($0)" } ?? ""
            guard let name = calculation.value else {
                figure.reason = "It follows a calculation\(within): = \(calculation.text). Change the calculation in the model."
                return figure
            }
            // Only where the size is the value itself: half a value, or a
            // value taken from 180, is a calculation of it.
            guard abs(abs(factor) - 1) < 1e-12, offset == 0 else {
                figure.reason = "It is worked out from \(name)\(within), and is not \(name) itself. Change \(name) in the document's values."
                return figure
            }
            figure.valueName = name
        }
        figure.number = .init(place, factor: factor, offset: offset)
        return figure
    }

    // MARK: A hole's callout

    /// The sizes a hole's callout says, by what drilled the hole: a Hole
    /// feature, whose numbers they are, or a circle cut through, whose
    /// sketch sizes it.
    private func holeFigures(of spec: HoleSpec, by drivers: [DrawingDriver]) -> [DimensionFigure] {
        let makers = Set(spec.faces.compactMap { $0.split(separator: ".").first.map(String.init) })
        // The Hole features among what made it, of the bodies the drawing
        // has the history of.
        let drilled = makers.sorted().compactMap { maker -> Feature? in
            guard let feature = features.first(where: { $0.name == maker }), case .hole = feature.kind,
                  drivers.contains(where: { $0.feature == feature.id })
            else { return nil }
            return feature
        }
        return spec.calloutFigures(size: { _ in "" }, angle: { _ in "" }).map { said in
            var figure = DimensionFigure(part: said.part, value: said.value, isAngle: said.part == .countersinkAngle)
            if drilled.count > 1 {
                figure.feature = drilled[0].id
                figure.label = drilled[0].label
                figure.reason = "More than one Hole drilled it: \(drilled.map(\.label).joined(separator: " and ")). Change them in the model."
                return figure
            }
            if let feature = drilled.first, case let .hole(hole) = feature.kind { return drilledFigure(figure, hole, feature) }
            return cutFigure(figure, spec, makers: makers, by: drivers)
        }
    }

    /// A size of a hole a Hole feature drilled: the feature's own number.
    private func drilledFigure(_ figure: DimensionFigure, _ hole: Feature.Hole, _ feature: Feature) -> DimensionFigure {
        var figure = figure
        figure.feature = feature.id
        figure.label = feature.label
        let key: String
        switch figure.part {
        case .size:
            // Sized by what it is for, the size is not a number to set.
            if let standard = hole.standardDiameter, abs(standard - hole.diameter) < 1e-9 {
                let by = hole.takes.map { "what it is \($0.title)" }
                    ?? hole.clearance.map { "the \($0.size.replacingOccurrences(of: "x", with: "×")) screw it clears" }
                    ?? hole.thread.map { "its thread, \($0.size.replacingOccurrences(of: "x", with: "×"))" } ?? "what it is for"
                figure.reason = "\(feature.label) is sized by \(by). Change that in the model."
                return figure
            }
            key = "diameter"
        case .depth: key = "depth"
        case .threadDepth:
            figure.reason = "How deep its thread goes is set in \(feature.label), in the model."
            return figure
        case .counterboreDiameter: key = "counterboreDiameter"
        case .counterboreDepth: key = "counterboreDepth"
        case .countersinkDiameter: key = "countersinkDiameter"
        case .countersinkAngle: key = "countersinkAngle"
        case .boltCircle: return figure
        }
        figure.tolerance = feature.tolerances[key]
        return settled(figure, at: .number(feature: feature.id, key: key), factor: 1)
    }

    /// A size of a hole that is a circle cut through or into the part: the
    /// circle's dimension in its sketch, and the cut's length.
    private func cutFigure(
        _ figure: DimensionFigure, _ spec: HoleSpec, makers: Set<String>, by drivers: [DrawingDriver]
    ) -> DimensionFigure {
        /// Whether a driver is of what cut this hole: its faces are the cut's.
        func isOfMakers(_ driver: DrawingDriver) -> Bool {
            driver.ends.contains { end in
                end.faces.contains { face in face.split(separator: ".").first.map { makers.contains(String($0)) } ?? false }
            }
        }
        switch figure.part {
        case .size:
            let round = drivers.filter { driver in
                guard case let .radial(axis, radius, _) = driver.measure, simd_length(axis) > 0, isOfMakers(driver) else { return false }
                return abs(abs(simd_dot(simd_normalize(axis), spec.way)) - 1) < 1e-6 && Self.measures(spec.diameter / 2, radius)
            }
            return given(figure, by: round, alike: true, none: "No number of the history sizes this hole. Change what cut it in the model.")
        case .depth:
            let deep = drivers.filter { driver in
                guard case let .length(along) = driver.measure, makers.contains(where: { driver.id == "\($0)/length" }) else { return false }
                return abs(abs(simd_dot(along, spec.way)) - 1) < 1e-6 && Self.measures(figure.value, driver.value)
            }
            return given(figure, by: deep, none: "How deep it goes follows from what cut it. Change that in the model.")
        default:
            var figure = figure
            figure.reason = "What is at its mouth was cut on its own. Change that in the model."
            return figure
        }
    }

    /// The diameter of a bolt circle: twice the one size that puts a hole
    /// as far out from the middle as the circle is round, or the diameter
    /// of the circle the holes were drawn on in their sketch.
    private func boltCircleFigure(of circle: BoltCircle, by drivers: [DrawingDriver]) -> DimensionFigure {
        let figure = DimensionFigure(part: .boltCircle, value: circle.diameter)
        let none = "No one number of the history says how far out its holes are set. Change their sketch in the model."
        let givers = drivers.filter { circle.gives($0) }
        if !givers.isEmpty { return given(figure, by: givers, none: none) }
        var guides = guideCircles(of: circle)
        guard let guide = guides.first else { return given(figure, by: [], none: none) }
        var found = figure
        found.feature = guide.feature.id
        found.label = guide.feature.label
        guides.removeFirst()
        guard guides.isEmpty else {
            found.reason = "More than one number of the history gives this size, in \(guide.feature.label). Change them in the model."
            return found
        }
        found.tolerance = guide.tolerance
        return settled(found, at: guide.place, factor: guide.factor)
    }

    /// The construction circles a sketch's Circular Pattern has its holes
    /// drawn on: about the pattern's center, as big round as the bolt
    /// circle, a hole the pattern repeats held to it, and its size given
    /// by a dimension. Each with that dimension and what the bolt circle's
    /// diameter is of it.
    private func guideCircles(
        of circle: BoltCircle
    ) -> [(feature: Feature, place: ValueReport.Place, factor: Double, tolerance: SizeTolerance?)] {
        // A sketch's pattern is known as `bolts/p0`.
        let names = circle.id.split(separator: "/").map(String.init)
        guard names.count == 2, let drawn = features.first(where: { $0.name == names[0] }),
              case let .sketch(sketch) = drawn.kind,
              let pattern = sketch.patterns.first(where: { $0.name == names[1] }),
              case let .circular(circular) = pattern.kind
        else { return [] }
        let geometry = sketch.geometry
        let center: SIMD2<Double>
        switch circular.center {
        case .origin:
            center = .zero
        case let .point(tag, point):
            guard let at = geometry.first(where: { $0.tag == tag })?.location(of: point) else { return [] }
            center = at
        }
        let sources = Set(sketch.pieces(repeatedBy: pattern.id))
        var found = [(feature: Feature, place: ValueReport.Place, factor: Double, tolerance: SizeTolerance?)]()
        for (position, constraint) in sketch.constraints.enumerated()
        where constraint.isDriving && (constraint.type == "Radius" || constraint.type == "Diameter") {
            guard let guide = constraint.elements.first?.geometry, let piece = geometry.piece(at: guide), piece.isConstruction,
                  piece.kind == .circle || piece.kind == .arc, simd_distance(piece.center, center) < 1e-6,
                  Self.measures(circle.radius, piece.radius)
            else { continue }
            // Something the pattern repeats is held to it.
            let holds = sketch.constraints.contains { other in
                let pieces = other.elements.map(\.geometry)
                return other.id != constraint.id && pieces.contains(guide) && pieces.contains { index in
                    geometry.piece(at: index).map { sources.contains($0.tag) } ?? false
                }
            }
            guard holds else { continue }
            let isDiameter = constraint.type == "Diameter"
            found.append((
                drawn, .dimension(sketch: drawn.id, constraint: position), isDiameter ? 1 : 2,
                constraint.displayTolerance?.scaled(by: isDiameter ? 1 : 2)
            ))
        }
        return found
    }

    // MARK: Setting it

    /// Sets the number `figure` gives so that the size comes to `value`,
    /// in millimeters or degrees, and may be out by `tolerance`; with
    /// `formula`, the number follows that calculation from here on.
    ///
    /// Throws, changing nothing, where the size gives no number that can
    /// be set, the value is none a size can have, or the sketch cannot be
    /// drawn with it.
    ///
    /// Only the number is set. Whoever makes the edit then works the
    /// document's values out since before it (`resolveValues(since:)`), as
    /// every edit does: that is what writes the number into the named
    /// value it follows, and has everything else that follows the value
    /// follow.
    public mutating func drive(
        _ figure: DimensionFigure, to value: Double, tolerance: SizeTolerance? = nil, formula: String? = nil
    ) throws {
        guard let number = figure.number else {
            throw Calculator.Failure(message: figure.reason ?? "This size cannot be changed from the drawing.")
        }
        guard value.isFinite, value >= 0 else {
            throw Calculator.Failure(message: "A size on a drawing is not less than nothing.")
        }
        if let name = figure.valueName, formula != nil {
            throw Calculator.Failure(message: "It gives \(name). Type a number, which \(name) is then set to.")
        }
        let kept = (value - number.offset) / number.factor
        let out = tolerance?.scaled(by: 1 / abs(number.factor))
        // Typed as it stood, to the places a field shows, it is as it was.
        let isNew = !Self.close(value, figure.value)
        var changed = self
        guard let index = changed.features.firstIndex(where: { $0.id == number.place.feature }) else {
            throw Calculator.Failure(message: "The number this size gave is no longer in the history.")
        }
        switch number.place {
        case let .number(_, key):
            guard changed.features[index].number(key) != nil else {
                throw Calculator.Failure(message: "The number this size gave is no longer in the history.")
            }
            // Where something stands may be zero; how big it is may not.
            if !key.hasPrefix("placementPosition"), value <= 1e-9 {
                throw Calculator.Failure(message: "A size has to be more than zero.")
            }
            if isNew { changed.features[index].setNumber(key, to: kept) }
            changed.features[index].tolerances[key] = out
            if figure.valueName == nil { changed.features[index].formulas[key] = formula }
        case let .dimension(_, position):
            guard case var .sketch(sketch) = changed.features[index].kind, sketch.constraints.indices.contains(position) else {
                throw Calculator.Failure(message: "The number this size gave is no longer in the history.")
            }
            let constraint = sketch.constraints[position]
            let datum = constraint.datum(fromDisplay: kept)
            if !constraint.isAngle, !["DistanceX", "DistanceY"].contains(constraint.type), datum <= 0 {
                throw Calculator.Failure(message: "A dimension has to be more than zero.")
            }
            if isNew {
                do {
                    try sketch.setDatum(datum, constraint: position)
                } catch {
                    throw Calculator.Failure(
                        message: "\(changed.features[index].label) cannot be drawn with that size: its other constraints do not allow it."
                    )
                }
            }
            if figure.valueName == nil { sketch.setFormula(formula, constraint: constraint.id) }
            sketch.setTolerance(constraint.tolerance(fromDisplay: out), constraint: constraint.id)
            changed.features[index].kind = .sketch(sketch)
        }
        // Through a named value, the value has to take it: tried here, so
        // that a calculation is never dropped without a word.
        if let name = figure.valueName, isNew {
            var trial = changed
            trial.resolveValues(since: self)
            guard let now = trial.number(at: number.place), Self.close(now, kept),
                  trial.calculation(at: number.place)?.value == name
            else { throw Calculator.Failure(message: "\(name) could not be set to that. Change it in the document's values.") }
        }
        self = changed
    }

    /// Types `text` over `figure`, on a drawing that writes its lengths as
    /// `figures`: a number in the drawing's unit, or anything that comes
    /// to one, and after it `± 0.1` for what it may be out by; `= ` and a
    /// calculation to have the number follow that from here on. Typed as
    /// the field opened (`Figures.entryText`), nothing changes.
    ///
    /// Throws as `drive(_:to:)` does, and where what was typed comes to no
    /// number.
    public mutating func drive(_ figure: DimensionFigure, typing text: String, in figures: Drawing.Figures) throws {
        let typed = text.trimmingCharacters(in: .whitespaces)
        guard typed != figures.entryText(of: figure) else { return }
        guard figure.drives else {
            throw Calculator.Failure(message: figure.reason ?? "This size cannot be changed from the drawing.")
        }
        let entry = figure.isAngle
            ? try self.entry(typed, unit: figures.unit(of: figure), for: figure.feature)
            : try self.entry(typed, length: figures.units, for: figure.feature)
        try drive(figure, to: entry.value, tolerance: entry.tolerance, formula: entry.formula)
    }
}

// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

// A section made by pointing at the sheet: a line drawn across a view says
// where the model is cut, and the side the section is then dragged out to
// says which way it looks and where it goes. What the pointer's two places
// make of that is worked out here, away from the window, where it can be
// tested; `DrawingSheetView` only says where the pointer is.

/// A place on a view that a line drawn on the sheet catches on: an end of
/// an edge, its middle, or the center of a circle.
public struct SheetReference: Hashable, Sendable {
    public enum Kind: String, Sendable {
        case corner, middle, center

        public var title: String {
            switch self {
            case .corner: "Corner"
            case .middle: "Middle"
            case .center: "Center"
            }
        }
    }

    public var view: UUID
    public var kind: Kind
    /// On the sheet, in millimeters from its bottom left corner.
    public var position: SIMD2<Double>

    public init(view: UUID, kind: Kind, position: SIMD2<Double>) {
        self.view = view
        self.kind = kind
        self.position = position
    }
}

extension Drawing {
    /// A cutting line drawn on a view and not yet made a section of: the
    /// plane it stands for, and the line that marks it.
    public struct SectionLine: Hashable, Sendable {
        /// The view it is drawn on.
        public var parent: UUID
        /// The plane, in the model, as `View.Section` has it.
        public var axis: SectionPlane.Axis
        public var position: Double
        /// How far it is turned from square to that axis, in degrees.
        public var tilt = 0.0
        /// The ends of the line on the sheet: across the whole view and a
        /// little past it, as the section's own cutting line will be.
        public var from: SIMD2<Double>
        public var to: SIMD2<Double>
        /// The way the plane faces on the sheet, square to the line and
        /// one millimeter long.
        public var across: SIMD2<Double>
        /// What its ends were caught on, if anything, and so what it runs
        /// through.
        public var caught: [SheetReference] = []

        public var middle: SIMD2<Double> { (from + to) / 2 }
    }

    /// Where a section dragged out from its cutting line goes, and which
    /// way it looks.
    public struct SectionPlacement: Hashable, Sendable {
        public var isFlipped: Bool
        /// The middle of the section view, on the sheet.
        public var position: SIMD2<Double>
        /// The side of the line it was dragged to: along the line's
        /// `across`, or against it.
        public var side: Double
    }

    /// The way a model axis points on a view's sheet, or nil where it
    /// points at the viewer and so shows as no direction at all.
    func across(_ axis: SectionPlane.Axis, on view: View) -> SIMD2<Double>? {
        var unit = SIMD3<Double>.zero
        unit[axis.index] = 1
        let frame = baseFrame(of: view)
        let across = SIMD2(simd_dot(frame.right, unit), simd_dot(frame.up, unit))
        return simd_length(across) > 0.5 ? simd_normalize(across) : nil
    }

    /// The way a section's plane faces on the sheet of the view it was cut
    /// on: its axis there, turned by its tilt.
    func across(_ section: View.Section, on parent: View) -> SIMD2<Double>? {
        guard let square = across(section.axis, on: parent) else { return nil }
        let turn = section.tilt * .pi / 180
        return SIMD2(square.x * cos(turn) - square.y * sin(turn), square.x * sin(turn) + square.y * cos(turn))
    }

    /// The turn a view's model is given before it is drawn: a sloped
    /// section's, that stands its plane square.
    func turn(of view: View) -> simd_quatd? {
        guard let section = view.section, let parent = self.view(section.parent) else { return nil }
        return section.turn(seenThrough: baseFrame(of: parent))
    }

    /// How far a sloped section is turned on the sheet from the standard
    /// view that looks at its face, in radians counterclockwise: by what
    /// brings the cutting line, as the section shows it, to lie the way it
    /// does on the view it was cut on.
    ///
    /// That is the plane's tilt, and with it whatever the standard view is
    /// already out by. Cut on Front, a section square to X is the view
    /// from the right, which shows the line upright as Front does. Cut on
    /// Top, the same view shows the line level where Top shows it upright,
    /// a quarter turn out; square to its axis such a section is left as
    /// the standard view it is, and sloped it is turned the whole way.
    func turnOnSheet(_ section: View.Section, on parent: View) -> Double {
        guard section.tilt != 0 else { return 0 }
        var unit = SIMD3<Double>.zero
        unit[section.axis.index] = 1
        // The cutting line before the plane was sloped, in the model.
        let line = simd_cross(simd_normalize(baseFrame(of: parent).toward), unit)
        let square = orientation.apply(projection(of: section).frame)
        let seen = atan2(simd_dot(line, square.up), simd_dot(line, square.right))
        let drawn = atan2(simd_dot(line, baseFrame(of: parent).up), simd_dot(line, baseFrame(of: parent).right))
        // A line has no direction: the nearer of the two ways round.
        var out = (drawn - seen).remainder(dividingBy: 2 * .pi)
        if abs(out) > 0.75 * .pi { out -= out.sign == .minus ? -Double.pi : Double.pi }
        return section.tilt * .pi / 180 + out
    }

    /// The frame a view's model is seen through. A sloped section looks
    /// square at its sloped plane, and is turned on the sheet so that it
    /// lies along its cutting line (`turnOnSheet`).
    public func frame(of view: View) -> DrawingFrame {
        // A detail looks as the view it is drawn from does.
        if let detail = view.detail, let parent = self.view(detail.parent), parent.detail == nil {
            return frame(of: parent)
        }
        guard let section = view.section, section.tilt != 0, let parent = self.view(section.parent) else {
            return baseFrame(of: view)
        }
        let lean = simd_quatd(angle: section.tilt * .pi / 180, axis: simd_normalize(baseFrame(of: parent).toward))
        let base = baseFrame(of: view)
        let right = lean.act(base.right), up = lean.act(base.up)
        let angle = turnOnSheet(section, on: parent)
        return DrawingFrame(right: right * cos(angle) - up * sin(angle), up: right * sin(angle) + up * cos(angle))
    }

    /// That frame as the turned model of `turn(of:)` is seen through it.
    func turnedFrame(of view: View) -> DrawingFrame {
        let frame = frame(of: view)
        guard let turn = turn(of: view) else { return frame }
        return DrawingFrame(right: turn.act(frame.right), up: turn.act(frame.up))
    }

    /// The places a line drawn on the sheet catches on: on every view that
    /// can be cut, the ends and middle of each straight edge and the center
    /// of each circle. Edges that are hidden count where the view draws them.
    public func references(in geometry: DrawingGeometry) -> [SheetReference] {
        var out = [SheetReference]()
        var seen = Set<[Int]>()
        for (number, view) in views.enumerated() where !sectionAxes(of: view.id).isEmpty {
            guard let shapes = geometry.shapes[view.id] else { continue }
            let scale = self.scale(of: view)
            let showsHidden = self.showsHidden(in: view)
            let maps = breakMaps(of: view, in: geometry)
            func add(_ kind: SheetReference.Kind, _ point: SIMD2<Double>) {
                // Where the view's breaks have moved it to; nowhere where
                // they leave it out.
                guard let moved = maps.forward(point) else { return }
                let place = view.position + moved * scale
                // One of each kind at a place, however many edges meet there.
                let key = [number, kind == .middle ? 1 : kind == .center ? 2 : 0,
                           Int((place.x * 1000).rounded()), Int((place.y * 1000).rounded())]
                if seen.insert(key).inserted { out.append(SheetReference(view: view.id, kind: kind, position: place)) }
            }
            for shape in shapes {
                switch shape.form {
                case let .line(from, to):
                    guard !shape.isHidden || showsHidden else { continue }
                    add(.corner, from)
                    add(.corner, to)
                    add(.middle, (from + to) / 2)
                case let .circle(center, _, _, _):
                    add(.center, center)
                case .other:
                    break
                }
            }
        }
        return out
    }

    /// The nearest of those places to `point`, no further off than `reach`
    /// on the sheet.
    public func reference(
        near point: SIMD2<Double>, within reach: Double, in geometry: DrawingGeometry
    ) -> SheetReference? {
        var best: SheetReference?
        var nearest = reach
        for reference in references(in: geometry) {
            let distance = simd_distance(reference.position, point)
            if distance <= nearest {
                nearest = distance
                best = reference
            }
        }
        return best
    }

    /// The room a view's lines take on the sheet.
    private func box(of view: View, in geometry: DrawingGeometry) -> SheetDrawing.Extent? {
        guard let projected = shown(view, in: geometry), !projected.isEmpty else { return nil }
        let scale = self.scale(of: view)
        return SheetDrawing.Extent(low: view.position + projected.low * scale, high: view.position + projected.high * scale)
    }

    /// The view a line from `start` to `end` is meant for: the one either
    /// end is on, or else the nearest that can be cut.
    private func cuttable(from start: SIMD2<Double>, to end: SIMD2<Double>, in geometry: DrawingGeometry) -> View? {
        let candidates = views.filter { !sectionAxes(of: $0.id).isEmpty }.compactMap { view in
            box(of: view, in: geometry).map { (view, $0) }
        }
        for point in [start, end, (start + end) / 2] {
            if let hit = candidates.first(where: { $0.1.contains(point) }) { return hit.0 }
        }
        let middle = (start + end) / 2
        func distance(_ box: SheetDrawing.Extent) -> Double {
            simd_length(simd_max(simd_max(box.low - middle, middle - box.high), .zero))
        }
        return candidates.min { distance($0.1) < distance($1.1) }?.0
    }

    /// The cutting line a stroke from `start` to `end` on the sheet makes.
    ///
    /// Each end is caught by a corner, a middle or a center within `reach`
    /// of it. Caught at both ends, the line runs through both, at whatever
    /// slope that is. Otherwise it runs through the end that was caught, or
    /// through where it began, and its slope is brought to the nearest
    /// fifteen degrees, upright and level among them; a line that comes
    /// out upright or level and was caught by nothing has its plane put at
    /// a whole `step` along its axis. `snaps` false turns all of that off.
    /// The plane is square to whichever of the model's axes the line is
    /// nearer square to, and tilted from it by the line's slope. Nil where
    /// there is no view to cut, or the stroke has no length to tell its
    /// direction by.
    public func sectionLine(
        from start: SIMD2<Double>, to end: SIMD2<Double>, in geometry: DrawingGeometry,
        reach: Double = 2, step: Double? = nil, snaps: Bool = true
    ) -> SectionLine? {
        let first = snaps ? reference(near: start, within: reach, in: geometry) : nil
        var second = snaps ? reference(near: end, within: reach, in: geometry) : nil
        // A line is drawn on one view: the one it was begun on.
        if let first, let other = second, other.view != first.view { second = nil }
        let a = first?.position ?? start, b = second?.position ?? end
        let stroke = b - a
        guard simd_length(stroke) > 1e-6 else { return nil }
        let parent: View? = if let on = first?.view ?? second?.view { view(on) } else { cuttable(from: a, to: b, in: geometry) }
        guard let parent, let projected = shown(parent, in: geometry), !projected.isEmpty else { return nil }
        let maps = breakMaps(of: parent, in: geometry)

        var slope = atan2(stroke.y, stroke.x)
        if snaps, first == nil || second == nil {
            let notch = Double.pi / 12
            slope = (slope / notch).rounded() * notch
        }
        // Square to the line, one way or the other.
        let normal = SIMD2(sin(slope), -cos(slope))
        // The axis the plane is nearest square to on this view, and how
        // far it is turned from it.
        var found: (axis: SectionPlane.Axis, square: SIMD2<Double>, match: Double)?
        for axis in sectionAxes(of: parent.id) {
            guard let square = across(axis, on: parent) else { continue }
            let match = abs(simd_dot(square, normal))
            if match > (found?.match ?? 0) + 1e-9 { found = (axis, square, match) }
        }
        guard let (axis, square, _) = found else { return nil }
        var across = simd_dot(square, normal) < 0 ? -normal : normal
        var tilt = atan2(square.x * across.y - square.y * across.x, simd_dot(square, across)) * 180 / .pi
        tilt = (tilt * 1e6).rounded() / 1e6
        if abs(tilt) < 1e-6 { tilt = 0 }
        // The way it faces is what its tilt, as it will be kept, makes it:
        // the section set down is then exactly in line with its line.
        let turn = tilt * .pi / 180
        across = SIMD2(square.x * cos(turn) - square.y * sin(turn), square.x * sin(turn) + square.y * cos(turn))

        let scale = self.scale(of: parent)
        let section = View.Section(parent: parent.id, axis: axis, position: 0, tilt: tilt)
        let facing = section.normal(seenThrough: baseFrame(of: parent))
        let middle = simd_dot(facing, geometry.origin)
        let through = first != nil ? a : second != nil ? b : a
        // Through the view's breaks to where it is across the view whole.
        var offset = simd_dot(maps.unbroken((through - parent.position) / scale), across)
        if snaps, tilt == 0, first == nil, second == nil, let step, step > 0 {
            offset = ((middle + offset) / step).rounded() * step - middle
        } else if snaps {
            // A center is fitted to a circle's facets, and is out by less
            // than anything drawn: the plane is put at the micron.
            offset = ((middle + offset) * 1e6).rounded() / 1e6 - middle
        }
        // A plane clear of the model cuts nothing: no further than the
        // corners of the box round it.
        let half = simd_dot(abs(facing), geometry.high - geometry.low) / 2
        offset = Swift.min(Swift.max(offset, -half), half)

        // Across the whole view and a little past it, as `cuttingLine` draws it.
        let along = SIMD2(-across.y, across.x)
        let corners = [projected.low, projected.high, SIMD2(projected.low.x, projected.high.y), SIMD2(projected.high.x, projected.low.y)]
            .map { simd_dot($0, along) }
        // On a broken view, where its place across the view has been moved to.
        var center = maps.clamped(across * offset)
        center -= along * simd_dot(center, along)
        let base = parent.position + center * scale
        var line = SectionLine(
            parent: parent.id, axis: axis, position: middle + offset, tilt: tilt,
            from: base + along * ((corners.min() ?? 0) * scale - 8), to: base + along * ((corners.max() ?? 0) * scale + 8),
            across: across
        )
        // What it runs through.
        for reference in [first, second].compactMap({ $0 })
        where abs(simd_dot(reference.position - base, across)) < 1e-5 {
            line.caught.append(reference)
        }
        return line
    }

    /// Where the section of `line` goes when it is dragged out to `point`,
    /// and which way it looks.
    ///
    /// The section stays in line with the view it was cut on: its middle
    /// follows the pointer across the cutting line and not along it. The
    /// side of the line it is dragged to says which way it looks, by the
    /// drawing's angle of projection: in third angle a view goes on the side
    /// it is seen from, in first angle on the far side. Nil with the pointer
    /// on the line itself, where there is no side yet.
    public func sectionPlacement(of line: SectionLine, toward point: SIMD2<Double>) -> SectionPlacement? {
        guard let parent = view(line.parent) else { return nil }
        let distance = simd_dot(point - line.middle, line.across)
        guard abs(distance) > 1e-6 else { return nil }
        let side: Double = distance > 0 ? 1 : -1
        // Unflipped, a section is looked at from further along its axis.
        let viewer = angle == .third ? side : -side
        let position = parent.position + line.across * simd_dot(point - parent.position, line.across)
        return SectionPlacement(isFlipped: viewer < 0, position: position, side: side)
    }

    /// The room that section will take on the sheet, near enough to show
    /// where it is going before it is cut.
    public func sectionRoom(
        of line: SectionLine, placed placement: SectionPlacement, in geometry: DrawingGeometry
    ) -> SheetDrawing.Extent {
        let section = View.Section(
            parent: line.parent, axis: line.axis, position: line.position, isFlipped: placement.isFlipped, tilt: line.tilt
        )
        let scale = view(line.parent).map { self.scale(of: $0) } ?? self.scale
        // Turned on the sheet with its line, it takes the room of the
        // box round it turned.
        let square = size(of: projection(of: section), extents: geometry.extents) * scale / 2
        let turn = view(line.parent).map { turnOnSheet(section, on: $0) } ?? 0
        let half = SIMD2(
            abs(cos(turn)) * square.x + abs(sin(turn)) * square.y, abs(sin(turn)) * square.x + abs(cos(turn)) * square.y
        )
        return SheetDrawing.Extent(low: placement.position - half, high: placement.position + half)
    }

    /// Makes the section of `line`, dragged out to `point`.
    @discardableResult
    public mutating func addSection(along line: SectionLine, toward point: SIMD2<Double>) -> View? {
        guard let placement = sectionPlacement(of: line, toward: point) else { return nil }
        return addSection(
            of: line.parent, axis: line.axis, position: line.position, isFlipped: placement.isFlipped, tilt: line.tilt,
            at: placement.position
        )
    }

    /// The name the next section or detail will be given.
    public var nextSectionName: String {
        let taken = Set(views.map(\.name))
        for scalar in UInt8(ascii: "A")...UInt8(ascii: "Z") {
            let letter = String(UnicodeScalar(scalar))
            if !taken.contains(letter) { return letter }
        }
        return "Z"
    }

    /// Where a section being moved to `position` comes to rest: back in
    /// line with the view it was cut on, when it is within `reach` of that,
    /// and where it was put otherwise. Any other view rests where it is put.
    public func settled(view id: UUID, at position: SIMD2<Double>, within reach: Double) -> SIMD2<Double> {
        guard let view = view(id), let section = view.section, let parent = self.view(section.parent),
              let across = across(section, on: parent)
        else { return position }
        let along = SIMD2(-across.y, across.x)
        let off = simd_dot(position - parent.position, along)
        return abs(off) <= reach ? position - along * off : position
    }

    /// Whether a section that stands out of line with the view it was cut
    /// on comes back into line when it is moved to `position`: what
    /// `move(view:to:freely:within:)` makes of it through `settled`, said
    /// as yes or no, for telling the hand. One that is in line already is
    /// carried along its row and never left it, so it does not.
    public func settles(view id: UUID, at position: SIMD2<Double>, within reach: Double) -> Bool {
        guard let view = view(id), let section = view.section, let parent = self.view(section.parent),
              let across = across(section, on: parent)
        else { return false }
        let along = SIMD2(-across.y, across.x)
        guard abs(simd_dot(view.position - parent.position, along)) >= 1e-6 else { return false }
        return abs(simd_dot(position - parent.position, along)) <= reach
    }
}

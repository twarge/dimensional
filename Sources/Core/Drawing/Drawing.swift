// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

// A drawing: a sheet of paper with views of some of the document's solids
// laid out on it, the way FreeCAD's TechDraw has them.
//
// A drawing holds no geometry. It says which features to look at, from
// where, at what scale and where on the sheet each view goes; the lines are
// worked out from the model as it is each time the sheet is shown or
// exported, so that a drawing follows its model without being told to.
//
// It is saved with the document, as a text file of its own in the package:
// see DrawingScript.swift.

/// One of the standard directions to look at a model from.
///
/// The model is Z-up and Front looks along +Y, as FreeCAD has it and as the
/// canvas's own Front does, so that a view on the sheet is the view of the
/// same name in the window.
public enum DrawingProjection: String, CaseIterable, Codable, Identifiable, Sendable {
    case front, top, right, left, bottom, rear, isometric

    public var id: String { rawValue }
    public var title: String { rawValue.capitalized }

    /// Where the sheet's right and up point in the model.
    public var frame: DrawingFrame {
        switch self {
        case .front: DrawingFrame(right: SIMD3(1, 0, 0), up: SIMD3(0, 0, 1))
        case .rear: DrawingFrame(right: SIMD3(-1, 0, 0), up: SIMD3(0, 0, 1))
        case .right: DrawingFrame(right: SIMD3(0, 1, 0), up: SIMD3(0, 0, 1))
        case .left: DrawingFrame(right: SIMD3(0, -1, 0), up: SIMD3(0, 0, 1))
        case .top: DrawingFrame(right: SIMD3(1, 0, 0), up: SIMD3(0, 1, 0))
        case .bottom: DrawingFrame(right: SIMD3(1, 0, 0), up: SIMD3(0, -1, 0))
        case .isometric:
            // From in front, to the right and above: the three faces Front,
            // Right and Top show are the three it shows.
            DrawingFrame(toward: SIMD3(1, -1, 1), up: SIMD3(0, 0, 1))
        }
    }

    /// Where the view goes about Front on the sheet, in steps of one view
    /// across and up. Third angle puts each view on the side it is seen
    /// from; first angle puts it on the far side, as if the part had been
    /// rolled over onto the paper.
    public func step(_ angle: Drawing.Angle) -> SIMD2<Double> {
        let third: SIMD2<Double> = switch self {
        case .front: SIMD2(0, 0)
        case .top: SIMD2(0, 1)
        case .bottom: SIMD2(0, -1)
        case .right: SIMD2(1, 0)
        case .left: SIMD2(-1, 0)
        case .rear: SIMD2(2, 0)
        case .isometric: SIMD2(1, 1)
        }
        if self == .isometric || self == .front { return third }
        // The rear view stays at the end of the row, on whichever side the
        // row now runs to.
        return angle == .third ? third : -third
    }
}

/// How a view looks at the model: the directions in the model that the
/// sheet's right and up are. What points at the viewer follows from them.
public struct DrawingFrame: Hashable, Sendable {
    public var right: SIMD3<Double>
    public var up: SIMD3<Double>
    public var toward: SIMD3<Double> { simd_cross(right, up) }

    public init(right: SIMD3<Double>, up: SIMD3<Double>) {
        self.right = right
        self.up = up
    }

    /// Looking from `toward`, with `up` as near to up the sheet as it can be.
    public init(toward: SIMD3<Double>, up: SIMD3<Double>) {
        let toward = simd_normalize(toward)
        let right = simd_normalize(simd_cross(up, toward))
        self.right = right
        self.up = simd_cross(toward, right)
    }

    /// A point of the model on the view, in millimeters of the model from
    /// `origin`, and how near the viewer it is.
    public func project(_ point: SIMD3<Double>, from origin: SIMD3<Double>) -> SIMD3<Double> {
        let offset = point - origin
        return SIMD3(simd_dot(offset, right), simd_dot(offset, up), simd_dot(offset, toward))
    }
}

/// What an isometric picture of something covers on a sheet, measured a
/// mesh at a time so that each part is gone over once, away from the main
/// thread, and those drawn are put together when a drawing of them is
/// made. A new sheet is laid out by it (`DocumentContents.addDrawing`).
public struct PictureExtent: Sendable {
    /// Through the frame of the picture a new drawing has
    /// (`Drawing.standardPicture`), from the model's origin.
    var low = SIMD2<Double>(repeating: .greatestFiniteMagnitude)
    var high = SIMD2<Double>(repeating: -.greatestFiniteMagnitude)
    var box = DimensionalBounds()

    /// The box round what it was worked out of.
    public var bounds: DimensionalBounds { box }

    public init() {}

    public init(of mesh: DimensionalMesh) {
        self.init(of: mesh, placedBy: nil)
    }

    /// Of `mesh` where `placement` puts it, worked out as it would be of
    /// the mesh moved there.
    public init(of mesh: DimensionalMesh, placedBy placement: simd_float4x4?) {
        let frame = Drawing.standardPicture.frame
        let right = SIMD3<Float>(frame.right), up = SIMD3<Float>(frame.up)
        var low = SIMD2<Float>(repeating: .greatestFiniteMagnitude), high = -low
        for vertex in mesh.vertices {
            var position = vertex.position
            if let placement {
                let moved = placement * SIMD4(position, 1)
                position = SIMD3(moved.x, moved.y, moved.z)
            }
            let flat = SIMD2(simd_dot(position, right), simd_dot(position, up))
            low = simd_min(low, flat)
            high = simd_max(high, flat)
            box.expand(to: position)
        }
        guard !box.isEmpty else { return }
        self.low = SIMD2<Double>(low)
        self.high = SIMD2<Double>(high)
    }

    public mutating func add(_ other: PictureExtent) {
        guard !other.box.isEmpty else { return }
        low = simd_min(low, other.low)
        high = simd_max(high, other.high)
        box.expand(to: other.box.min)
        box.expand(to: other.box.max)
    }

    /// What the picture covers about its place on the sheet, which is
    /// where the middle of the box round it all is seen: nil of nothing.
    public var outline: SheetDrawing.Extent? {
        guard !box.isEmpty else { return nil }
        let middle = Drawing.standardPicture.frame.project(SIMD3<Double>(box.center), from: .zero)
        let at = SIMD2(middle.x, middle.y)
        return SheetDrawing.Extent(low: low - at, high: high - at)
    }
}

/// How a drawing has the part turned, in quarter turns: which of the
/// model's directions Front shows to the right and which up. The model
/// itself never moves; each view looks at it through its standard frame
/// turned by this (`apply`), so that turning the part on the sheet makes
/// a different face its Front and every other view follows.
public struct DrawingOrientation: Codable, Hashable, Sendable {
    /// The model's directions Front's right and up are: each one of the
    /// six axis directions, square to the other.
    public var right: SIMD3<Double>
    public var up: SIMD3<Double>
    public var toward: SIMD3<Double> { simd_cross(right, up) }

    public init(right: SIMD3<Double>, up: SIMD3<Double>) {
        // Adding zero makes a negative zero a plain one, which is
        // written as 0.
        self.right = right + SIMD3(repeating: 0)
        self.up = up + SIMD3(repeating: 0)
    }

    /// As the model is: Front looks along +Y with X to the right and Z up.
    public static let standard = DrawingOrientation(right: SIMD3(1, 0, 0), up: SIMD3(0, 0, 1))

    public var isStandard: Bool { self == .standard }

    /// A quarter turn of the part, as Front sees it.
    public enum Turn: String, CaseIterable, Identifiable, Sendable {
        /// Tipped back about the sheet's across: the face at the front goes to the top.
        case up
        /// Tipped forward: the face at the front goes to the bottom.
        case down
        /// About the sheet's up: the face at the front goes to the left.
        case left
        /// The face at the front goes to the right.
        case right
        /// About the line of sight, counterclockwise as Front sees it.
        case counterclockwise
        /// About the line of sight, clockwise.
        case clockwise

        public var id: String { rawValue }

        public var title: String {
            switch self {
            case .up: "Turn Up"
            case .down: "Turn Down"
            case .left: "Turn Left"
            case .right: "Turn Right"
            case .counterclockwise: "Turn Counterclockwise"
            case .clockwise: "Turn Clockwise"
            }
        }
    }

    /// Turned a quarter turn more. The part turns, so Front's frame turns
    /// the other way about the same axis: tipped up, what faced the viewer
    /// now faces up, and so on.
    public func turned(_ turn: Turn) -> DrawingOrientation {
        let toward = self.toward
        return switch turn {
        case .up: DrawingOrientation(right: right, up: toward)
        case .down: DrawingOrientation(right: right, up: -toward)
        case .right: DrawingOrientation(right: toward, up: up)
        case .left: DrawingOrientation(right: -toward, up: up)
        case .counterclockwise: DrawingOrientation(right: -up, up: right)
        case .clockwise: DrawingOrientation(right: up, up: -right)
        }
    }

    /// A direction of the part as turned, where the standard views have
    /// their axes, as the model's own direction.
    public func apply(_ direction: SIMD3<Double>) -> SIMD3<Double> {
        // Standard X is Front's right, Z its up, and Y away from the viewer.
        right * direction.x - toward * direction.y + up * direction.z
    }

    /// A direction of the model as the turned part has it: `apply` undone.
    public func unapply(_ direction: SIMD3<Double>) -> SIMD3<Double> {
        SIMD3(simd_dot(direction, right), -simd_dot(direction, toward), simd_dot(direction, up))
    }

    /// A standard frame as it looks at the model with the part turned.
    public func apply(_ frame: DrawingFrame) -> DrawingFrame {
        DrawingFrame(right: apply(frame.right), up: apply(frame.up))
    }

    /// The model's extents along X, Y and Z, as the turned part has them
    /// along the standard views' axes.
    public func extents(_ extents: SIMD3<Double>) -> SIMD3<Double> {
        SIMD3(simd_dot(abs(right), extents), simd_dot(abs(toward), extents), simd_dot(abs(up), extents))
    }

    /// Whether it is a quarter-turn orientation at all: two axis directions
    /// square to each other.
    public var isValid: Bool {
        func isAxis(_ v: SIMD3<Double>) -> Bool {
            v.x.magnitude + v.y.magnitude + v.z.magnitude == 1 && [v.x, v.y, v.z].allSatisfy { [0, 1, -1].contains($0) }
        }
        return isAxis(right) && isAxis(up) && simd_dot(right, up) == 0
    }
}

/// A sheet of paper.
public struct DrawingSheet: Codable, Hashable, Sendable {
    public enum Size: String, CaseIterable, Codable, Identifiable, Sendable {
        case A4, A3, A2, A1, A0
        /// ANSI's, in inches: A is US Letter.
        case A, B, C, D, E

        public var id: String { rawValue }

        public var isISO: Bool {
            switch self {
            case .A4, .A3, .A2, .A1, .A0: true
            default: false
            }
        }

        public var title: String { isISO ? "ISO \(rawValue)" : "ANSI \(rawValue)" }

        /// The long side and the short, in millimeters.
        public var sides: SIMD2<Double> {
            switch self {
            case .A4: SIMD2(297, 210)
            case .A3: SIMD2(420, 297)
            case .A2: SIMD2(594, 420)
            case .A1: SIMD2(841, 594)
            case .A0: SIMD2(1189, 841)
            case .A: SIMD2(279.4, 215.9)
            case .B: SIMD2(431.8, 279.4)
            case .C: SIMD2(558.8, 431.8)
            case .D: SIMD2(863.6, 558.8)
            case .E: SIMD2(1117.6, 863.6)
            }
        }
    }

    public var size = Size.A3
    public var isPortrait = false

    public init(size: Size = .A3, isPortrait: Bool = false) {
        self.size = size
        self.isPortrait = isPortrait
    }

    /// Width and height in millimeters.
    public var extent: SIMD2<Double> {
        isPortrait ? SIMD2(size.sides.y, size.sides.x) : size.sides
    }

    /// How far in from the paper's edge the frame is drawn.
    public static let margin = 10.0
}

public struct Drawing: Identifiable, Codable, Hashable, Sendable {
    /// Which side of Front the other views fold out to.
    public enum Angle: String, CaseIterable, Codable, Identifiable, Sendable {
        case first, third

        public var id: String { rawValue }
        public var title: String { self == .first ? "First Angle" : "Third Angle" }
    }

    /// A view on the sheet.
    public struct View: Identifiable, Codable, Hashable, Sendable {
        public enum Kind: Codable, Hashable, Sendable {
            case projection(DrawingProjection)
            case section(Section)
            case detail(Detail)
            case flat(Flat)
        }

        /// A sheet-metal body laid flat and seen square on, from the side
        /// of the face it is laid flat from: its flat pattern, the blank a
        /// fabricator cuts before bending it, with a line where each bend
        /// goes and what each bend is (see DrawingFlat.swift).
        ///
        /// It is worked out from the bent body each time the sheet is
        /// drawn, as an `unfold` of it would lay it, whether or not the
        /// document has one; and stands on the sheet where it is put, as a
        /// section does, apart from the views about Front.
        public struct Flat: Codable, Hashable, Sendable {
            /// How each bend is said: by a note on its line, or by a
            /// number there and a table beside the view; or not at all,
            /// its line alone.
            public enum Bends: String, CaseIterable, Codable, Identifiable, Sendable {
                case notes, table, lines

                public var id: String { rawValue }
                public var title: String {
                    switch self {
                    case .notes: "Notes"
                    case .table: "Table"
                    case .lines: "Lines Only"
                    }
                }
            }

            /// The body laid flat, by the feature at its end: nil for the
            /// first of what the drawing is of that is sheet metal.
            public var body: UUID?
            /// The flat face that stays where it is and is looked at: nil
            /// for the one an `unfold` of the body lays it flat from, or
            /// where there is none, the end of its sheet.
            public var face: FaceReference?
            /// How far through the thickness, from the inside of a bend,
            /// the line lies that neither stretches nor shrinks: nil for
            /// what an `unfold` of the body says, or 0.5 where there is none.
            public var kFactor: Double?
            public var bends = Bends.notes
            /// Whether each bend's extent is drawn either side of its line:
            /// where the bend leaves the flat and where it meets the next.
            public var showsTangents = false

            /// The K-factor a sheet is laid flat at where nothing says.
            public static let standardKFactor = 0.5

            public init(body: UUID? = nil) {
                self.body = body
            }
        }

        /// A small part of another view drawn larger: a circle on `parent`,
        /// marked with the detail's letter, and what is inside it drawn
        /// again at the detail's own scale, cut off at the circle.
        ///
        /// It is of the parent's lines and not a view of the model of its
        /// own, so it looks the way the parent does: cut where the parent
        /// is a section, and turned as the parent is turned.
        public struct Detail: Codable, Hashable, Sendable {
            /// The view the circle is drawn on.
            public var parent: UUID
            /// The middle of the circle, as a place in the model: what the
            /// parent shows there. A place in the model, and not on the
            /// sheet, so that the circle stays on the part where it was put
            /// whatever else the model and the sheet do.
            public var center: SIMD3<Double>
            /// How far the circle reaches, in the model's millimeters.
            public var radius: Double

            public init(parent: UUID, center: SIMD3<Double>, radius: Double) {
                self.parent = parent
                self.center = center
                self.radius = radius
            }
        }

        /// The model cut open at a plane and looked at square on, the cut
        /// faces hatched. The plane is marked on `parent` as a line with an
        /// arrow at each end pointing the way the section looks.
        public struct Section: Codable, Hashable, Sendable {
            /// The view the cutting line is drawn on.
            public var parent: UUID
            /// The plane, in the model: square to an axis, at a place along
            /// it. What `SectionPlane` is in the window, and cut the same way.
            public var axis: SectionPlane.Axis
            public var position: Double
            /// Looked at from below the plane along its axis, not from above.
            public var isFlipped = false
            /// How far the plane is turned from square to its axis, in
            /// degrees: about the line of sight of the view it was cut on,
            /// counterclockwise as that view sees it, so that its cutting line
            /// slopes by as much. `position` is then how far the plane is
            /// from the model's own origin along the way it faces, which is
            /// what it is along the axis when the plane is square to it.
            public var tilt = 0.0

            public init(
                parent: UUID, axis: SectionPlane.Axis, position: Double, isFlipped: Bool = false, tilt: Double = 0
            ) {
                self.parent = parent
                self.axis = axis
                self.position = position
                self.isFlipped = isFlipped
                self.tilt = tilt
            }

            /// The way the plane faces in the model, seen from a view that
            /// looks through `frame`: its axis, turned by `tilt` about that
            /// view's line of sight.
            public func normal(seenThrough frame: DrawingFrame) -> SIMD3<Double> {
                var unit = SIMD3<Double>.zero
                unit[axis.index] = 1
                guard tilt != 0 else { return unit }
                return simd_quatd(angle: tilt * .pi / 180, axis: simd_normalize(frame.toward)).act(unit)
            }

            /// The turn that stands a sloped plane square to its axis: what
            /// the model is given before it is cut, so that the cut is the
            /// same square cut every section is. Nil for a plane that is
            /// square already.
            public func turn(seenThrough frame: DrawingFrame) -> simd_quatd? {
                tilt == 0 ? nil : simd_quatd(angle: -tilt * .pi / 180, axis: simd_normalize(frame.toward))
            }

            public var plane: SectionPlane {
                SectionPlane(axis: axis, position: position, isFlipped: isFlipped)
            }

            /// Slopes the plane to `tilt`, about the point of its cutting
            /// line nearest `pivot`: the line turns where it is, and does
            /// not swing about the model's origin.
            public mutating func slope(to tilt: Double, about pivot: SIMD3<Double>, seenThrough frame: DrawingFrame) {
                let before = normal(seenThrough: frame)
                let foot = pivot + before * (position - simd_dot(before, pivot))
                self.tilt = tilt
                position = simd_dot(normal(seenThrough: frame), foot)
            }

            /// The standard view that looks at the cut face.
            public var projection: DrawingProjection {
                switch (axis, isFlipped) {
                case (.x, false): .right
                case (.x, true): .left
                case (.y, false): .rear
                case (.y, true): .front
                case (.z, false): .top
                case (.z, true): .bottom
                }
            }
        }

        public var id: UUID
        /// What the drawing's text calls it: `front`, or a section's letter.
        public var name: String
        public var kind: Kind
        /// Where on the sheet the middle of what it shows goes, in
        /// millimeters from the sheet's bottom left corner.
        public var position: SIMD2<Double>
        /// Whether it stands where it was put. A standard view or a
        /// picture of the part that was not is put where it goes about
        /// Front each time the sheet is drawn (`Drawing.arrange`), and so
        /// follows the model as it grows and shrinks; its `position` is
        /// where it was last put, and its text says none.
        public var isPlaced = true
        /// Its own scale, where it is not the drawing's.
        public var scale: Double?
        /// Whether its hidden lines are drawn, where that is not as the
        /// drawing has it.
        public var showsHidden: Bool?
        /// Whether the decals on the faces it looks at are drawn, where
        /// that is not as the drawing has it.
        public var showsDecals: Bool?
        /// Whether it is given ordinates for what the design leaves
        /// unplaced, where that is not as the drawing has it.
        public var ordinates: Bool?
        /// Which picture of the part an isometric view is, where it is
        /// not the isometric one.
        public var pictorial: Pictorial?
        /// Whether the part is shaded behind its lines, where that is not
        /// as the drawing has it.
        public var showsShading: Bool?

        public init(
            id: UUID = UUID(), name: String, kind: Kind, position: SIMD2<Double> = .zero,
            scale: Double? = nil, showsHidden: Bool? = nil
        ) {
            self.id = id
            self.name = name
            self.kind = kind
            self.position = position
            self.scale = scale
            self.showsHidden = showsHidden
        }

        /// The way it looks at the model. A detail looks as its parent
        /// does, which only the drawing knows: see `Drawing.frame(of:)`.
        public var frame: DrawingFrame {
            switch kind {
            case .projection(.isometric): (pictorial ?? .isometric).frame
            case let .projection(projection): projection.frame
            case let .section(section): section.projection.frame
            case .detail: DrawingProjection.front.frame
            // As the face it looks at faces, which only its lines know:
            // see `DrawingGeometry.frames`.
            case .flat: DrawingProjection.top.frame
            }
        }

        public var projection: DrawingProjection? {
            if case let .projection(projection) = kind { projection } else { nil }
        }

        public var section: Section? {
            if case let .section(section) = kind { section } else { nil }
        }

        public var detail: Detail? {
            if case let .detail(detail) = kind { detail } else { nil }
        }

        public var flat: Flat? {
            if case let .flat(flat) = kind { flat } else { nil }
        }

        /// The view a section was cut on, or a detail drawn from.
        public var parent: UUID? { section?.parent ?? detail?.parent }

        public var isIsometric: Bool { projection == .isometric }
    }

    /// The pictures of a part a view can be: the part turned and tipped so
    /// that three of its sides show at once, each drawn to its own
    /// shortening. All three look from in front, to the right and above,
    /// as the isometric does.
    ///
    /// A view that says none is an isometric, as every picture was before
    /// there were the others; a new drawing's is `standardPicture`.
    public enum Pictorial: String, CaseIterable, Codable, Identifiable, Sendable {
        /// The three sides alike: each axis as short as the others.
        case isometric
        /// Two alike and the third, running back, half as long: the front
        /// nearly square on (the 7° and 42° of ISO 5456-3).
        case dimetric
        /// All three different: turned less than the isometric and tipped
        /// less, so that the front shows most and the top least.
        case trimetric

        public var id: String { rawValue }
        public var title: String { rawValue.capitalized }

        /// How far the part is turned about the upright, and how far it is
        /// tipped toward the eye, in radians.
        var angles: (turn: Double, tip: Double) {
            switch self {
            case .isometric: (.pi / 4, atan(0.5.squareRoot()))
            // Up and across full length, back half: sin²(turn) = 1/8, sin(tip) = 1/3.
            case .dimetric: (asin(0.125.squareRoot()), asin(1.0 / 3))
            case .trimetric: (25 * .pi / 180, 30 * .pi / 180)
            }
        }

        public var frame: DrawingFrame {
            let (turn, tip) = angles
            return DrawingFrame(toward: SIMD3(sin(turn) * cos(tip), -cos(turn) * cos(tip), sin(tip)), up: SIMD3(0, 0, 1))
        }
    }

    /// A measurement written on a view.
    ///
    /// It holds what it measures between and where its number sits, and not
    /// the number: that is read from the view each time the sheet is drawn,
    /// so that a dimension says what the model is and never what it was.
    public struct Dimension: Identifiable, Codable, Hashable, Sendable {
        public enum Kind: String, CaseIterable, Codable, Sendable {
            /// Between two things, straight from the one to the other, or
            /// the length of one edge.
            case distance
            /// Across the sheet, or up it, whichever way the things lie.
            case horizontal, vertical
            /// Of an edge that is a circle or part of one.
            case radius, diameter
            /// Between two straight edges.
            case angle
            /// A hole's callout: its count, sizes, depths and thread, on a
            /// leader to its rim where it is seen as a circle, or to its
            /// side in a section (see `HoleSpec`).
            case hole
        }

        /// A side of what the view shows, as the sheet has it.
        public enum Side: String, CaseIterable, Codable, Sendable {
            case left, right, bottom, top
        }

        /// One of the things a dimension measures between.
        public enum Anchor: Codable, Hashable, Sendable {
            /// An edge, by the faces it joins (`Pad.e1` and `Pad.top`), as
            /// a fillet names its edges, so that it holds on through a
            /// rebuild. A straight edge seen square on is a place across the
            /// sheet or up it, and a circle is its center.
            case edge(EdgeReference)
            /// The outermost of everything the view shows on one side: what
            /// an overall size is measured to.
            case side(Side)
            /// The outline of a round face, a ball's or a ring's, by the
            /// face's name: a circle on the sheet, though no edge is there.
            /// `part` is which of the face's outlines on the view, from 0:
            /// a ring has an outer and an inner, or its tube's two ends.
            case outline(FaceReference, part: Int = 0)
            /// An edge or a round face's outline by its number on a body,
            /// for what has no name to go by: the edges of an imported
            /// solid. The number holds for as long as the body is cut the
            /// same way. `at` is where it was in the model when it was
            /// picked, which is what finds it again once the body has been
            /// brought in afresh or rebuilt and numbers its edges anew.
            case numbered(feature: UUID, edge: Int, at: SIMD3<Double>? = nil)
            case numberedOutline(feature: UUID, face: Int, part: Int = 0, at: SIMD3<Double>? = nil)
            /// A corner of a body, by the faces that meet at it, three or
            /// more: the corner of `Pad.e0`, `Pad.e1` and `Pad.end`. It is
            /// where those faces now meet, so it follows the model as an
            /// edge by its faces does, and is lost when one of them is gone.
            case vertex(VertexReference)
            /// A place in the model, for a drawing written by hand to
            /// measure to where nothing is. It stays where it is whatever
            /// the model does; a corner that should follow the model is a
            /// `vertex`.
            case point(SIMD3<Double>)
            /// The origin of what is drawn, where its part puts it: the
            /// point its sketches call ORIGIN. It follows the part as it
            /// is moved.
            case origin
            /// A bend line of a flat view, by the bend's number, from 1 in
            /// the order the history makes the bends.
            case bend(Int)
        }

        public var id = UUID()
        public var name: String
        public var kind: Kind
        /// The view it is drawn on.
        public var view: UUID
        public var anchors: [Anchor]
        /// A point its line goes through, where its number sits: in
        /// millimeters on the sheet from the middle of its view.
        public var labelOffset: SIMD2<Double> = .zero
        /// How many alike it speaks for: 4 writes "4×" before the size of
        /// one hole of four.
        public var count = 1
        /// Written as a place along a scale and not as a length between
        /// arrows: the figure stands at the end of a line out from what is
        /// measured, and says how far that is from the first of `anchors`.
        public var isOrdinate = false
        /// A reference dimension, written in brackets: it says a size
        /// that other dimensions already hold, for whoever reads the
        /// sheet, and nothing is made or checked to it. One a drawing
        /// makes from a sketch's reference dimension is this.
        public var isReference = false
        /// How far over and under the size the part may be made: what the
        /// model says of the number that gives the size, written after it
        /// there with `±`. Worked out as the sheet is drawn
        /// (`Drawing.toleranced`) and not saved: a drawing says no
        /// tolerance of its own.
        public var tolerance: Tolerance?
        /// The class of fit, as "H7", written after the size.
        public var fit = ""
        /// The angle of a chamfer whose distance back this is, in degrees,
        /// written after the size: "1.6 × 45°".
        public var chamferAngle: Double?
        /// The number of the history it gives, when it gives one: the
        /// `DrawingDriver.id` it was made from. Nil for one measured from
        /// what a view shows.
        public var driver: String?
        /// The document's named value it gives, `plate width`, when the
        /// number it was made from is no more than that name. Like
        /// `driver`, worked out as it is made and not saved.
        public var valueName: String?
        /// The other numbers of the history it speaks for, where sizes
        /// alike on a view are said once: "2× ⌀8" of two sketches' holes.
        /// Their `DrawingDriver.id`s; like `driver`, worked out as it is
        /// made and not saved.
        public var alike: [String]?

        /// What a size may be out by: `upper` over and `lower` under, each
        /// as a length and not a signed one. The same as a sketch's
        /// dimensions and a feature's lengths keep, which an automatic
        /// dimension is given.
        public typealias Tolerance = SizeTolerance

        public init(
            name: String, kind: Kind, view: UUID, anchors: [Anchor], labelOffset: SIMD2<Double> = .zero, count: Int = 1
        ) {
            self.name = name
            self.kind = kind
            self.view = view
            self.anchors = anchors
            self.labelOffset = labelOffset
            self.count = count
        }
    }

    /// Words on the sheet.
    public struct Note: Identifiable, Codable, Hashable, Sendable {
        public var id = UUID()
        public var text: String
        /// Where its first line starts, in millimeters from the sheet's
        /// bottom left corner.
        public var position: SIMD2<Double>
        /// The height of its letters, in millimeters.
        public var height = 3.5

        public init(text: String, position: SIMD2<Double>, height: Double = 3.5) {
            self.text = text
            self.position = position
            self.height = height
        }
    }

    /// A stretch of the model left out of some of the views, so that a long
    /// part can be drawn at a scale it would not fit the sheet at: the
    /// pieces either side are closed up to the drawing's `breakGap` apart,
    /// with a break line at each side of the gap.
    ///
    /// It is a stretch of the model and not of the sheet, so that it stays
    /// on the part where it was put and means the same in every view that
    /// lists it: views in line with one another are shortened alike and
    /// stay in line. What is measured across it is still the model's own
    /// length.
    public struct Break: Identifiable, Codable, Hashable, Sendable {
        /// How its lines are drawn.
        public enum Style: String, CaseIterable, Codable, Identifiable, Sendable {
            /// A gentle S, the line turning once in its middle.
            case curve
            /// A straight line with one Z in its middle.
            case zigzag
            /// A straight line jagged along its length.
            case smallZigzag
            case straight
            /// As if drawn freehand.
            case jagged

            public var id: String { rawValue }
            public var title: String {
                switch self {
                case .curve: "Curve"
                case .zigzag: "Zigzag"
                case .smallZigzag: "Small Zigzag"
                case .straight: "Straight"
                case .jagged: "Jagged"
                }
            }
        }

        public var id = UUID()
        /// The axis of the model the stretch runs along: x leaves out a
        /// length of x.
        public var axis: SectionPlane.Axis
        /// Where the stretch starts and stops along `axis`, in the model,
        /// `from` below `to`.
        public var from: Double
        public var to: Double
        /// The views it shortens, each one whose sheet shows `axis`.
        public var views: [UUID]
        public var style = Style.curve

        public init(axis: SectionPlane.Axis, from: Double, to: Double, views: [UUID], style: Style = .curve) {
            self.axis = axis
            self.from = Swift.min(from, to)
            self.to = Swift.max(from, to)
            self.views = views
            self.style = style
        }
    }

    public var id: UUID
    /// What the document's text calls it, and its file in the package.
    public var name: String
    /// What the title block says it is a drawing of: one line.
    public var title: String { didSet { if !title.isOneLine { title = title.oneLine } } }
    public var sheet = DrawingSheet()
    /// Millimeters on the sheet to one of the model: 0.5 is 1:2.
    public var scale = 1.0
    /// Whether the scale is the largest standard one the views fit the
    /// sheet at, worked out each time the sheet is drawn (`arrange`),
    /// rather than one chosen for it: as a drawing has it until it is
    /// given one. `scale` is then the one it last had.
    public var scalesToFit = false
    public var angle = Angle.third
    public var showsHidden = true
    /// Whether a view shows the decals on the faces it looks at. Off until
    /// asked for: a drawing is of the part's shape, and a picture on it is
    /// in the way of the lines more often than it is wanted.
    public var showsDecals = false
    /// Whether a view shades the part behind its lines: its faces in
    /// their own color, lit and lightened so that the lines and the
    /// figures still read over them (see `DrawingShading`). Off until
    /// asked for, on the sheet or on one view of it.
    public var showsShading = false
    /// How lengths are set out when the views are dimensioned without
    /// being told how.
    public var scheme = Scheme.baseline
    /// Whether the drawing dimensions itself. While it does, `dimensions`
    /// is empty and nothing of them is saved: they are worked out from what
    /// the views show each time the sheet is drawn, and so follow the
    /// model. Moving one, changing it, taking it off or adding one by hand
    /// ends that, and they become the drawing's own from then on.
    public var isAutomatic = false
    /// Whether a dimension that gives one of the document's named values
    /// says the name: nowhere, small under its figures, or in their place.
    public var valueNames = ValueNames.none
    /// Whether a drawing that dimensions itself adds ordinates for what
    /// its dimensions leave unplaced, and what they count from.
    public var ordinates = Ordinates()
    /// What a drawing that dimensions itself gives its dimensions from.
    public var dimensionsFrom = DimensionSource.history
    /// The unit its dimensions are said in, and the places after the
    /// point: see `Figures`. The document's unit unless the drawing says
    /// another (`units = in`): it is written only where it differs, and
    /// follows the document's when that changes (`setLengthUnit`).
    public var units = LengthUnit.millimeter
    /// The places after the point, where not the unit's usual ones.
    public var decimals: Int?
    /// How its dimensions write a length.
    public var figures: Figures { Figures(units: units, places: decimals) }

    /// How a drawing writes the figures of a length, as ISO 129 and ASME
    /// Y14.5 have it: in a metric unit to `places`, the zeros after the
    /// point dropped ("6.6", "12"); in inches, or feet or yards, to
    /// `places`, the zeros kept and none before the point (".250",
    /// "1.500"). An angle is in degrees whichever it is. The model is in
    /// millimeters whichever it is: an inch drawing says the same lengths
    /// in inches, for a shop that works in them.
    public struct Figures: Hashable, Sendable {
        public var units = LengthUnit.millimeter
        public var places: Int?
        public init(units: LengthUnit = .millimeter, places: Int? = nil) {
            self.units = units
            self.places = places
        }

        /// Whether its lengths are written as ASME Y14.5 writes inches.
        public var isInch: Bool { units.isImperial }

        /// A length of the model, in millimeters, as the drawing says it.
        public func length(_ millimeters: Double) -> String {
            let places = max(0, min(self.places ?? units.usualPlaces, 6))
            if isInch { return Inches.decimal(millimeters, places: places, per: units.millimeters) }
            var text = String(format: "%.\(places)f", units.length(millimeters))
            if text.contains(".") {
                while text.hasSuffix("0") { text.removeLast() }
                if text.hasSuffix(".") { text.removeLast() }
            }
            return text == "-0" ? "0" : text
        }

        /// An angle in degrees, with no zeros after it.
        public func angle(_ degrees: Double) -> String { Drawing.lengthText(degrees) }
    }
    public enum DimensionSource: String, CaseIterable, Codable, Identifiable, Sendable {
        /// The numbers the history drives each body by, and the lines of
        /// a body with none.
        case history
        /// The lines alone, for every body: as drawings were dimensioned
        /// before they knew the history.
        case shapes

        public var id: String { rawValue }
        public var title: String { self == .history ? "Design Intent" : "Lines Only" }
    }

    public struct Ordinates: Codable, Hashable, Sendable {
        public enum Datum: Codable, Hashable, Sendable {
            /// The origin of what is drawn, where its part puts it.
            case origin
            /// Each view's low sides, as a solid with no history is
            /// dimensioned from.
            case corner
            /// A point in the model.
            case point(SIMD3<Double>)
        }

        public var isOn = false
        public var datum = Datum.origin

        public init(isOn: Bool = false, datum: Datum = .origin) {
            self.isOn = isOn
            self.datum = datum
        }
    }

    public enum ValueNames: String, CaseIterable, Codable, Identifiable, Sendable {
        case none
        /// The figures, and the name small under them.
        case under
        /// The name alone, where the figures would be.
        case only

        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .none: "Off"
            case .under: "Under the Size"
            case .only: "In Place of the Size"
            }
        }
    }

    /// How the part is turned on the sheet, so that the face wanted is its
    /// Front: every view looks through its standard frame turned by this.
    public var orientation = DrawingOrientation.standard

    public enum Scheme: String, CaseIterable, Codable, Identifiable, Sendable {
        /// Each from the one side: an error in one does not add to the next.
        case baseline
        /// Each from the one before, in a row, and the overall size.
        case chain
        /// Each a figure at the end of its own line, counted from zero
        /// at the one side: the least ink where there are many.
        case ordinate

        public var id: String { rawValue }
        public var title: String { rawValue.capitalized }
    }
    /// The bodies and parts drawn: any feature of a body stands for the
    /// body as it ends up, and a part for everything in it.
    public var sources: [UUID] = []
    /// Whether it draws everything in the document, whatever is added to
    /// it later, in place of `sources`: a drawing whose `of` is left out.
    /// One whose sources have all gone draws nothing, not everything.
    public var drawsEverything = false
    public var views: [View] = []
    public var dimensions: [Dimension] = []
    public var notes: [Note] = []
    /// Stretches of the model left out of the views that list them, the
    /// pieces either side closed up to `breakGap` apart: a long part
    /// drawn short. See DrawingBreaks.swift.
    public var breaks: [Break] = []
    /// How far apart the two lines of every break stand on the sheet, in
    /// millimeters.
    public var breakGap = Drawing.defaultBreakGap
    public static let defaultBreakGap = 6.0
    /// Whether a dimension across a break wears a small S in its line, to
    /// say that it is longer than it is drawn.
    public var marksBrokenDimensions = true
    /// What else the title block says, by what it is: `author`, `number`,
    /// `revision`, `date`. A date is kept as written, so that the same
    /// drawing always makes the same sheet.
    public var fields: [String: String] = [:]

    public init(id: UUID = UUID(), name: String, title: String? = nil) {
        self.id = id
        self.name = name
        self.title = title?.oneLine ?? name
    }

    /// Follows features that were given other names, in what its
    /// dimensions measure between: an edge's two faces and a round face's
    /// outline. What is said by a body is `mapBodies`'s.
    mutating func follow(_ now: (String) -> String) {
        for index in dimensions.indices {
            dimensions[index].anchors = dimensions[index].anchors.map { anchor in
                switch anchor {
                case var .edge(reference):
                    reference.a = reference.a.mapNames(now)
                    reference.b = reference.b.mapNames(now)
                    return .edge(reference)
                case let .outline(face, part):
                    return .outline(face.mapNames(now), part: part)
                case let .vertex(corner):
                    return .vertex(corner.mapNames(now))
                case .numbered, .numberedOutline, .side, .point, .origin, .bend:
                    return anchor
                }
            }
        }
    }

    /// Has what it draws, what each flat view lays flat, and the bodies
    /// whose edges and outlines its dimensions number follow the bodies'
    /// features as `map` says they are now known.
    mutating func mapBodies(_ map: (UUID) -> UUID) {
        sources = sources.map(map)
        for index in views.indices {
            guard case var .flat(flat) = views[index].kind, let body = flat.body else { continue }
            flat.body = map(body)
            views[index].kind = .flat(flat)
        }
        for index in dimensions.indices {
            dimensions[index].anchors = dimensions[index].anchors.map { anchor in
                switch anchor {
                case let .numbered(feature, edge, at):
                    .numbered(feature: map(feature), edge: edge, at: at)
                case let .numberedOutline(feature, face, part, at):
                    .numberedOutline(feature: map(feature), face: face, part: part, at: at)
                default: anchor
                }
            }
        }
    }

    public func view(_ id: UUID?) -> View? {
        guard let id else { return nil }
        return views.first { $0.id == id }
    }

    public func view(showing projection: DrawingProjection) -> View? {
        views.first { $0.projection == projection }
    }

    /// The view another is drawn as, in what it does not say for itself:
    /// the view a section was cut on or a detail drawn from, and for a
    /// standard view Front, which the others are projections of. Front
    /// has none, and is drawn as the sheet says.
    public func parent(of view: View) -> View? {
        if let parent = view.parent { return self.view(parent) }
        guard let projection = view.projection, projection != .front else { return nil }
        return self.view(showing: .front)
    }

    /// What a view is drawn with: its own where it says, or else its
    /// parent's, and the sheet's where none of them does.
    private func setting<Value>(of view: View, _ own: (View) -> Value?) -> Value? {
        var view = view
        // A section of a view, and a detail of that: never deeper.
        for _ in 0..<4 {
            if let value = own(view) { return value }
            guard let parent = parent(of: view) else { return nil }
            view = parent
        }
        return nil
    }

    public func scale(of view: View) -> Double { setting(of: view, \.scale) ?? scale }
    public func showsHidden(in view: View) -> Bool { setting(of: view, \.showsHidden) ?? showsHidden }
    public func showsDecals(in view: View) -> Bool { setting(of: view, \.showsDecals) ?? showsDecals }
    public func showsShading(in view: View) -> Bool { setting(of: view, \.showsShading) ?? showsShading }

    /// The scales a drawing is usually made at, largest first.
    public static let standardScales: [Double] = [
        50, 20, 10, 5, 4, 3, 2, 1, 0.5, 0.25, 0.2, 0.1, 0.05, 0.04, 0.02, 0.01, 0.005, 0.002, 0.001,
    ]

    /// "1:2", "5:1", or the number itself for a scale that is neither.
    public static func scaleText(_ scale: Double) -> String {
        guard scale > 0 else { return "1:1" }
        if scale >= 1, abs(scale - scale.rounded()) < 1e-9 { return "\(Int(scale.rounded())):1" }
        let inverse = 1 / scale
        if abs(inverse - inverse.rounded()) < 1e-9 { return "1:\(Int(inverse.rounded()))" }
        return ScriptNumber.text(scale)
    }

    /// The scale "1:2" or "0.5" means.
    public static func scale(fromText text: String) -> Double? {
        let parts = text.split(separator: ":").map { Double($0.trimmingCharacters(in: .whitespaces)) }
        if parts.count == 2, let over = parts[0], let under = parts[1], over > 0, under > 0 { return over / under }
        if parts.count == 1, let scale = parts[0], scale > 0 { return scale }
        return nil
    }
}

// MARK: Laying views out

extension Drawing {
    /// The room between neighboring views of a group, on the sheet.
    public static let gap = 20.0

    /// How much room a box of `extents` takes up seen from a standard
    /// direction, in the model's own millimeters.
    public static func size(of projection: DrawingProjection, extents: SIMD3<Double>) -> SIMD2<Double> {
        switch projection {
        case .front, .rear: SIMD2(extents.x, extents.z)
        case .right, .left: SIMD2(extents.y, extents.z)
        case .top, .bottom: SIMD2(extents.x, extents.y)
        // A picture there is not yet: the one it would be.
        case .isometric: pictorialSize(extents, through: standardPicture.frame)
        }
    }

    /// The picture of the part a new drawing has, and a picture added to
    /// one: the dimetric, whose front is nearly square on, so that the
    /// part reads as it does in the view beside it and takes less of the
    /// sheet's height than an isometric of it.
    public static let standardPicture = Pictorial.dimetric

    /// The picture a view is, or one not there yet would be.
    func pictorial(of shown: View?) -> Pictorial {
        shown.map { $0.pictorial ?? .isometric } ?? Self.standardPicture
    }

    /// What a standard view is called on this sheet: the picture by the
    /// picture it is, or would be.
    public func title(of projection: DrawingProjection) -> String {
        projection == .isometric ? pictorial(of: view(showing: .isometric)).title : projection.title
    }

    /// How much room the model takes up seen from a standard direction, the
    /// part turned as the drawing has it. `extents` are the model's own.
    public func size(of projection: DrawingProjection, extents: SIMD3<Double>) -> SIMD2<Double> {
        Self.size(of: projection, extents: orientation.extents(extents))
    }

    /// How much room the model takes up in a view there is, or one there
    /// would be: a picture of the part is as wide as the picture it is.
    public func size(of projection: DrawingProjection, as shown: View?, extents: SIMD3<Double>) -> SIMD2<Double> {
        guard projection == .isometric else { return size(of: projection, extents: extents) }
        return Self.pictorialSize(orientation.extents(extents), through: pictorial(of: shown).frame)
    }

    /// `fittingScale` for the part as the drawing has it turned, and its
    /// picture the one it is.
    public func fittingScale(extents: SIMD3<Double>, picture: SheetDrawing.Extent? = nil) -> Double {
        Self.fittingScale(
            extents: orientation.extents(extents), on: sheet, picture: picture, as: pictorial(of: view(showing: .isometric))
        )
    }

    /// What a view of the model covers about its place on the sheet, in
    /// the model's units: half its size each way, but for a picture of
    /// the part whose lines have been measured. A box seen cornerwise
    /// covers a good deal more than most parts in it do, a post on a
    /// plate above all, and the picture is put by what it covers.
    func outline(
        of projection: DrawingProjection, as shown: View?, extents: SIMD3<Double>, picture: SheetDrawing.Extent?
    ) -> SheetDrawing.Extent {
        if projection == .isometric, let picture { return picture }
        let half = size(of: projection, as: shown, extents: extents) / 2
        return SheetDrawing.Extent(low: -half, high: half)
    }

    /// The frame a view looks through before a sloped section leans it
    /// (`frame(of:)`): its standard frame, the part turned as the drawing
    /// has it.
    public func baseFrame(of view: View) -> DrawingFrame {
        switch view.kind {
        case .projection: orientation.apply(view.frame)
        case let .section(section): orientation.apply(projection(of: section).frame)
        case .detail: orientation.apply(DrawingProjection.front.frame)
        // Square on to the face it is laid flat from, whichever way the
        // drawing has the part turned.
        case .flat: view.frame
        }
    }

    /// The standard view that looks at a section's cut face, the part
    /// turned as the drawing has it.
    public func projection(of section: View.Section) -> DrawingProjection {
        var unit = SIMD3<Double>.zero
        unit[section.axis.index] = section.isFlipped ? -1 : 1
        let seen = orientation.unapply(unit)
        let squares: [DrawingProjection] = [.front, .rear, .right, .left, .top, .bottom]
        return squares.first { simd_dot($0.frame.toward, seen) > 0.5 } ?? section.projection
    }

    /// Turns the part a quarter turn on the sheet. The views look at it
    /// afresh, the scale is chosen again to fit, and the standard views go
    /// back about Front in the middle of the sheet. A section whose view now
    /// looks straight at its plane is moved to a view that shows the plane
    /// edge on, or taken off where none does. `extents` are the model's own.
    public mutating func turn(_ turn: DrawingOrientation.Turn, extents: SIMD3<Double>) {
        orientation = orientation.turned(turn)
        for section in views where section.section != nil {
            guard let cut = section.section, let parent = view(cut.parent), views.contains(where: { $0.id == section.id })
            else { continue }
            if abs(baseFrame(of: parent).toward[cut.axis.index]) < 0.5 { continue }
            let showing = views.filter {
                $0.projection != nil && !$0.isIsometric && abs(baseFrame(of: $0).toward[cut.axis.index]) < 0.5
            }
            if let new = showing.first(where: { $0.projection == .front }) ?? showing.first,
               let index = views.firstIndex(where: { $0.id == section.id }) {
                var moved = cut
                moved.parent = new.id
                views[index].kind = .section(moved)
            } else {
                remove(view: section.id)
            }
        }
        scale = fittingScale(extents: extents)
        // Laid out as a new drawing is, from Front in the middle of the
        // sheet, so that a view kept inside the frame is kept the same way.
        if let front = view(showing: .front) {
            let shift = sheet.extent / 2 - front.position
            for index in views.indices { views[index].position += shift }
        }
        rearrange(extents: extents, inFrame: false)
        center(extents: extents)
        rearrange(extents: extents)
    }

    /// Moves every view together so that the standard views as a group sit
    /// in the middle of the room the frame leaves, a little high: the title
    /// block has the bottom. It is the views that are measured from that
    /// are put in the middle, with the room for their dimensions alike on
    /// both sides; a picture of the part goes where that leaves it, inside
    /// the frame. A view that would stand over the title block with less
    /// than the room its dimensions want between them is moved clear of it
    /// with the rest: to the left, or up where the sheet has not the room
    /// on the left, as far as leaves them all inside the frame. `picture`
    /// is what the picture of the part covers, where that is known
    /// (`outline`).
    public mutating func center(extents: SIMD3<Double>, picture: SheetDrawing.Extent? = nil) {
        var rooms = [(room: SheetDrawing.Extent, isPicture: Bool)]()
        for view in views {
            guard let projection = view.projection else { continue }
            let own = outline(of: projection, as: view, extents: extents, picture: picture)
            let scale = scale(of: view)
            rooms.append((.init(low: view.position + own.low * scale, high: view.position + own.high * scale), view.isIsometric))
        }
        func bounds(_ rooms: [SheetDrawing.Extent]) -> SheetDrawing.Extent? {
            guard let first = rooms.first else { return nil }
            return .init(low: rooms.reduce(first.low) { simd_min($0, $1.low) }, high: rooms.reduce(first.high) { simd_max($0, $1.high) })
        }
        guard let all = bounds(rooms.map(\.room)) else { return }
        let measured = bounds(rooms.filter { !$0.isPicture }.map(\.room)) ?? all
        var shift = sheet.extent / 2 + SIMD2(0, 8) - measured.middle
        // All of it inside the frame, the picture as well, where it fits.
        let inset = DrawingSheet.margin + 5
        for axis in 0...1 {
            let low = all.low[axis] + shift[axis], high = all.high[axis] + shift[axis]
            if high - low > sheet.extent[axis] - 2 * inset {
                shift[axis] += sheet.extent[axis] / 2 - (low + high) / 2
            } else if low < inset {
                shift[axis] += inset - low
            } else if high > sheet.extent[axis] - inset {
                shift[axis] -= high - (sheet.extent[axis] - inset)
            }
        }

        // Off the title block: three rows of dimensions under a view, or
        // beside it, are what a part commonly wants.
        let block = titleBlockExtent
        let rows = Self.firstStand + 2 * Self.nextStand + Self.figureHeight + 3
        var over = SIMD2<Double>.zero
        for (room, isPicture) in rooms where !isPicture {
            let moved = SheetDrawing.Extent(low: room.low + shift, high: room.high + shift)
            guard moved.high.x > block.low.x - 3, moved.low.y < block.high.y + rows else { continue }
            over = simd_max(over, SIMD2(moved.high.x - (block.low.x - 3), block.high.y + rows - moved.low.y))
        }
        if over != .zero {
            // To the left before up: what is above Front wants the room
            // over it as much.
            if all.low.x + shift.x - over.x >= inset {
                shift.x -= over.x
            } else if all.high.y + shift.y + over.y <= sheet.extent.y - inset {
                shift.y += over.y
            }
        }
        for index in views.indices { views[index].position += shift }
    }

    /// Where a projection goes by default: about Front, clear of it by a
    /// gap, on the side its angle of projection puts it. `extents` are the
    /// model's own, along X, Y and Z. A picture of the part is kept inside
    /// the frame unless `inFrame` is false, which is for views about to be
    /// moved together to where they all fit; and is put by what it covers
    /// (`picture`, about its place and in the model's units), where that
    /// is known, in place of the box round it.
    public func defaultPosition(
        of projection: DrawingProjection, extents: SIMD3<Double>, inFrame: Bool = true,
        picture: SheetDrawing.Extent? = nil
    ) -> SIMD2<Double> {
        let anchor = view(showing: .front)?.position ?? sheet.extent / 2
        // Each as long as its breaks leave it, at its own scale, the part
        // turned as the drawing has it.
        func room(_ projection: DrawingProjection, as shown: View?) -> SIMD2<Double> {
            self.size(of: projection, as: shown, extents: shownExtents(of: shown, extents: extents))
                * (shown.map { scale(of: $0) } ?? scale)
        }
        let front = room(.front, as: view(showing: .front))
        let own = room(projection, as: view(showing: projection))
        let side = room(.right, as: view(showing: .right) ?? view(showing: .left))
        if projection == .isometric {
            // In the corner the other views leave: cornerwise from Front,
            // clear of it by a gap each way, which is beside the view
            // above or below Front and above or below the one beside it.
            // The room is there whether or not it is used, and a picture
            // put past the views would take more of the sheet from them.
            let corner = pictureCorner
            let shown = view(showing: .isometric)
            let scale = shown.map { self.scale(of: $0) } ?? self.scale
            let covered = outline(of: .isometric, as: shown, extents: shownExtents(of: shown, extents: extents), picture: picture)
            let near = SIMD2(
                corner.x > 0 ? covered.low.x : covered.high.x, corner.y > 0 ? covered.low.y : covered.high.y
            ) * scale
            let wanted = anchor + corner * (front / 2 + SIMD2(repeating: Self.gap)) - near
            guard inFrame else { return wanted }
            // And inside the frame, where the sheet has the room.
            let inset = SIMD2(repeating: DrawingSheet.margin + 5)
            let low = inset - covered.low * scale, high = sheet.extent - inset - covered.high * scale
            return SIMD2(
                corner.x > 0 ? min(wanted.x, max(high.x, anchor.x)) : max(wanted.x, min(low.x, anchor.x)),
                corner.y > 0 ? min(wanted.y, max(high.y, anchor.y)) : max(wanted.y, min(low.y, anchor.y))
            )
        }
        let step = projection.step(angle)
        var offset = SIMD2<Double>.zero
        if step.x != 0 {
            offset.x = front.x / 2 + Self.gap + own.x / 2
            // The rear view lies past the side view.
            if abs(step.x) > 1 { offset.x += side.x + Self.gap }
            offset.x *= step.x > 0 ? 1 : -1
        }
        if step.y != 0 { offset.y = (front.y / 2 + Self.gap + own.y / 2) * (step.y > 0 ? 1 : -1) }
        return anchor + offset
    }

    /// Which corner about Front a picture of the part goes in, as steps
    /// across and up: the one with a view on both sides of it, where the
    /// views leave a gap. Top and Right leave it above and to the right in
    /// third angle, and below and to the left in first, where they are on
    /// the other sides of Front; and where the views there are leave no
    /// such corner, or more than one, it is that one of those there are.
    var pictureCorner: SIMD2<Double> {
        let steps = views.compactMap(\.projection).filter { $0 != .isometric && $0 != .front }.map { $0.step(angle) }
        func taken(_ corner: SIMD2<Double>) -> Int {
            (steps.contains { $0.y == 0 && $0.x * corner.x > 0 } ? 1 : 0) + (steps.contains { $0.x == 0 && $0.y * corner.y > 0 } ? 1 : 0)
        }
        let own: SIMD2<Double> = angle == .third ? SIMD2(1, 1) : SIMD2(-1, -1)
        var best = own
        for corner in [SIMD2(-own.x, own.y), SIMD2(own.x, -own.y), -own] where taken(corner) > taken(best) { best = corner }
        return best
    }

    /// How much room a box of `extents` takes up in a picture of it.
    static func pictorialSize(_ extents: SIMD3<Double>, through frame: DrawingFrame) -> SIMD2<Double> {
        var low = SIMD2<Double>(repeating: .greatestFiniteMagnitude), high = -low
        for corner in 0..<8 {
            let point = SIMD3(
                corner & 1 == 0 ? -extents.x : extents.x, corner & 2 == 0 ? -extents.y : extents.y,
                corner & 4 == 0 ? -extents.z : extents.z
            ) / 2
            let flat = frame.project(point, from: .zero)
            low = simd_min(low, SIMD2(flat.x, flat.y))
            high = simd_max(high, SIMD2(flat.x, flat.y))
        }
        return high - low
    }

    /// The largest standard scale at which Front, with a view beside it and
    /// one above or below, and a picture of the part in the corner those
    /// two leave, fit inside the frame with room about them for a row of
    /// dimensions. The picture is taken to cover the box round the part
    /// seen as it shows it, unless what it does cover is known (`picture`).
    public static func fittingScale(
        extents: SIMD3<Double>, on sheet: DrawingSheet, picture: SheetDrawing.Extent? = nil,
        as pictorial: Pictorial = standardPicture
    ) -> Double {
        // The title block takes the bottom of the sheet's right-hand side.
        let room = sheet.extent - SIMD2(repeating: 2 * DrawingSheet.margin + 20)
        let iso = picture?.size ?? pictorialSize(extents, through: pictorial.frame)
        // A row of dimensions: out to its line, and its figures over it.
        let row = firstStand + figureHeight + 1
        for scale in standardScales {
            // Two across and two up: Front, and whichever is the larger of
            // the view beside or above it and the picture in their corner.
            let width = (extents.x + max(extents.y, iso.x)) * scale + gap + 2 * row
            let height = (extents.z + max(extents.y, iso.y)) * scale + gap + row
            if width <= room.x, height <= room.y { return scale }
        }
        return standardScales.last ?? 1
    }

    /// Adds a standard view, where it goes by default. Nil if it is there
    /// already.
    @discardableResult
    public mutating func add(
        _ projection: DrawingProjection, extents: SIMD3<Double>, inFrame: Bool = true, picture: SheetDrawing.Extent? = nil
    ) -> View? {
        guard view(showing: projection) == nil else { return nil }
        // A picture is named for the picture it is.
        let isPicture = projection == .isometric
        var view = View(
            name: freeViewName(isPicture ? Self.standardPicture.rawValue : projection.rawValue), kind: .projection(projection)
        )
        view.position = defaultPosition(of: projection, extents: extents, inFrame: inFrame, picture: picture)
        // Where it goes, and not where anyone put it: it goes on going there.
        view.isPlaced = false
        // Shown small and without its hidden lines, it is a picture of the
        // part and not something to measure from.
        if isPicture {
            view.showsHidden = false
            view.pictorial = Self.standardPicture == .isometric ? nil : Self.standardPicture
        }
        views.append(view)
        return view
    }

    /// Adds a section of `parent`, cut square to `axis`, beside the views
    /// there are. Nil where the plane would lie in the parent's own sheet,
    /// which leaves no line to mark it by.
    @discardableResult
    public mutating func addSection(
        of parent: UUID, axis: SectionPlane.Axis, position: Double, isFlipped: Bool = false, tilt: Double = 0,
        at place: SIMD2<Double>? = nil
    ) -> View? {
        guard let parentView = view(parent), !parentView.isIsometric, parentView.section == nil,
              parentView.detail == nil, abs(baseFrame(of: parentView).toward[axis.index]) < 0.5
        else { return nil }
        var view = View(
            name: nextSectionName,
            kind: .section(View.Section(parent: parent, axis: axis, position: position, isFlipped: isFlipped, tilt: tilt))
        )
        view.position = place ?? parentView.position
        // Put by hand beside the views, it keeps them where they are.
        keepLayout()
        views.append(view)
        return view
    }

    /// Adds a detail of `parent`: the circle about `center`, a place in
    /// the model, `radius` across in the model, drawn larger at `scale`
    /// (by default `detailScale(of:radius:)`) at `place` on the sheet.
    /// Nil where there is no such view, or it is a detail itself.
    @discardableResult
    public mutating func addDetail(
        of parent: UUID, center: SIMD3<Double>, radius: Double, scale: Double? = nil, at place: SIMD2<Double>? = nil
    ) -> View? {
        guard let parentView = view(parent), parentView.detail == nil, radius > 0 else { return nil }
        var view = View(name: nextSectionName, kind: .detail(View.Detail(parent: parent, center: center, radius: radius)))
        view.scale = scale ?? detailScale(of: parentView, radius: radius)
        view.position = place ?? parentView.position
        // Put by hand beside the views, it keeps them where they are.
        keepLayout()
        views.append(view)
        return view
    }

    /// The scale a detail of `parent` is drawn at unless told otherwise: a
    /// standard scale at least twice the parent's, as large as brings the
    /// circle to about 50 mm across on the sheet, up to five times it.
    public func detailScale(of parent: View, radius: Double) -> Double {
        let least = scale(of: parent) * 2
        let wanted = Swift.min(Swift.max(50 / (2 * Swift.max(radius, 1e-6)), least), least * 2.5)
        return Self.standardScales.filter { $0 >= least * (1 - 1e-9) && $0 <= wanted * (1 + 1e-9) }.max() ?? least
    }

    /// Takes a view off the sheet, and with it the sections cut on it, the
    /// details drawn from it, and whatever was measured on any of them.
    public mutating func remove(view id: UUID) {
        var gone: Set<UUID> = [id]
        var grew = true
        while grew {
            grew = false
            for view in views where !gone.contains(view.id) {
                if let parent = view.parent, gone.contains(parent) {
                    gone.insert(view.id)
                    grew = true
                }
            }
        }
        views.removeAll { gone.contains($0.id) }
        dimensions.removeAll { gone.contains($0.view) }
        // A break shortens what views are left, and goes with the last.
        for index in breaks.indices { breaks[index].views.removeAll { gone.contains($0) } }
        breaks.removeAll { $0.views.isEmpty }
    }

    /// Moves a view to `position`, and what is lined up with it along with
    /// it. Front carries the whole group; a view beside Front slides along
    /// the row and one above along the column, so that the group stays a
    /// group; an isometric view goes anywhere.
    ///
    /// A section in line with the view it was cut on stays in line with it:
    /// across its cutting line it moves alone, and along the line it
    /// carries its row, the view it was cut on and every view level with
    /// that one. (Where the line slopes there is no row to keep, and every
    /// view goes.) One that is out of line goes anywhere, and comes back
    /// into line when it is brought within `reach` of it. `freely` moves a
    /// section alone, wherever it is.
    public mutating func move(view id: UUID, to position: SIMD2<Double>, freely: Bool = false, within reach: Double = 0) {
        guard let index = views.firstIndex(where: { $0.id == id }) else { return }
        let delta = position - views[index].position
        if !freely, let section = views[index].section, let parent = view(section.parent),
           let across = across(section, on: parent) {
            let along = SIMD2(-across.y, across.x)
            guard abs(simd_dot(views[index].position - parent.position, along)) < 1e-6 else {
                views[index].position = settled(view: id, at: position, within: reach)
                return
            }
            let carried = along * simd_dot(delta, along)
            for other in views.indices
            where section.tilt != 0 || abs(simd_dot(views[other].position - parent.position, along)) < 1e-6 {
                views[other].position += carried
            }
            views[index].position += delta - carried
            return
        }
        switch views[index].kind {
        case .projection(.front):
            for other in views.indices { views[other].position += delta }
        case let .projection(projection) where projection != .isometric:
            let step = projection.step(angle)
            views[index].position += SIMD2(step.x != 0 ? delta.x : 0, step.y != 0 ? delta.y : 0)
        default:
            views[index].position = position
        }
    }

    /// A name no view has: `base`, or `base 2`, `base 3` and so on.
    func freeViewName(_ base: String) -> String {
        let taken = Set(views.map(\.name))
        if !taken.contains(base) { return base }
        var number = 2
        while taken.contains("\(base) \(number)") { number += 1 }
        return "\(base) \(number)"
    }
}

// MARK: In a document

extension DocumentContents {
    public func drawing(_ id: UUID?) -> Drawing? {
        guard let id else { return nil }
        return drawings.first { $0.id == id }
    }

    /// The features a drawing draws: the last feature of each body it
    /// names, and of each body in each part it names, or of every body
    /// in the document for one that draws everything, in the order of the
    /// history. A feature that is gone is passed over.
    public func bodies(drawnBy drawing: Drawing) -> [UUID] {
        var wanted = Set<UUID>()
        let bodies = self.bodies
        var tipOf = [UUID: UUID]()
        for body in bodies {
            for id in body.features { tipOf[id] = body.tip }
        }
        // An instance is drawn as itself: what it shows, where it shows it.
        func take(_ members: some Sequence<UUID>) {
            for member in members {
                if self.feature(member)?.showsAgain == true {
                    wanted.insert(member)
                } else if let tip = tipOf[member] {
                    wanted.insert(tip)
                }
            }
        }
        // Everything is every body and instance, and not the parts that
        // hold them, nor a study's marks.
        if drawing.drawsEverything {
            take(features.lazy.filter { !$0.isPart && !$0.isStudy && !$0.isOptical }.map(\.id))
        }
        for source in drawing.sources where !drawing.drawsEverything {
            guard let feature = feature(source) else { continue }
            if feature.isPart {
                take(members(of: source))
            } else if feature.showsAgain {
                wanted.insert(source)
            } else if let tip = tipOf[source] {
                wanted.insert(tip)
            }
        }
        // What a boolean used up is in the boolean's solid, not beside it.
        var used = Set<UUID>()
        for feature in features where !feature.isSuppressed {
            for input in feature.tools { used.insert(input) }
        }
        return features.map(\.id).filter { wanted.contains($0) && !used.contains($0) }
    }

    /// What a drawing of the whole document is of, named as the drawing
    /// names them: its one top-level part where that holds every solid,
    /// for a drawing that keeps up with what goes into the part; nil where
    /// there is anything else, for a drawing of everything.
    /// `solids` are the features drawn on the canvas.
    public func wholeDrawingSources(solids: Set<UUID>) -> [UUID]? {
        let partOf = self.partOf
        var tops = Set<UUID>()
        // A study's fixtures, loads and heat are drawn on the canvas, as
        // marks, and are no solid.
        for solid in solids where feature(solid).map({ !$0.isStudy && !$0.isOptical }) ?? false {
            var at = solid
            var steps = 0
            while let up = partOf[at], steps < features.count {
                at = up
                steps += 1
            }
            tops.insert(at)
        }
        guard tops.count == 1, let top = tops.first, feature(top)?.isPart == true else { return nil }
        return [top]
    }

    /// Adds a drawing of `sources` under a free name, ticked to be exported,
    /// with the standard views asked for laid out about the middle of the
    /// sheet at a scale that fits. `extents` are the sources' own, along X, Y and Z, and
    /// `picture` what an isometric picture of them covers about its
    /// middle (`PictureExtent`), where that has been measured: the sheet
    /// is then laid out by it, and not by the box round them.
    @discardableResult
    public mutating func addDrawing(
        of sources: [UUID], projections: [DrawingProjection] = [.front, .top, .right, .isometric],
        sheet: DrawingSheet = DrawingSheet(), extents: SIMD3<Double>, title: String? = nil, date: String? = nil,
        picture: SheetDrawing.Extent? = nil, everything: Bool = false
    ) -> Drawing {
        var drawing = Drawing(name: freeName("Drawing"))
        drawing.drawsEverything = everything
        // A new drawing dimensions itself, until a dimension is changed.
        drawing.isAutomatic = true
        drawing.title = title ?? sources.first.flatMap { feature($0) }.map { $0.bodyName ?? $0.label } ?? drawing.name
        drawing.sheet = sheet
        drawing.sources = everything ? [] : sources
        // ISO sheets are read first angle and ANSI ones third, by custom.
        drawing.angle = sheet.size.isISO ? .first : .third
        // Its scale and the places of its views are worked out whenever it
        // is drawn, until someone chooses them (`arrange`); here, as they
        // are now.
        drawing.scalesToFit = true
        drawing.scale = Drawing.fittingScale(extents: extents, on: sheet, picture: picture)
        if let date { drawing.fields["date"] = date }
        var front = Drawing.View(name: "front", kind: .projection(.front), position: sheet.extent / 2)
        front.isPlaced = false
        drawing.views.append(front)
        // Each where it goes about Front; then the group as a whole in the
        // middle of the room the frame leaves, a little high, the title
        // block having the bottom; and only then is a picture that still
        // reaches past the frame brought inside it.
        for projection in projections where projection != .front {
            drawing.add(projection, extents: extents, inFrame: false, picture: picture)
        }
        drawing.center(extents: extents, picture: picture)
        if projections.contains(.front) { drawing.rearrange(extents: extents, picture: picture) }
        if !projections.contains(.front) { drawing.views.removeFirst() }
        drawings.append(drawing)
        // A new drawing is one the document exports, until its box in the
        // Export sidebar is cleared.
        exports.drawings.insert(drawing.name)
        return drawing
    }

    /// Follows bodies whose features have gone, by what `map` says is left
    /// of each, and lets go of those that nothing is left of: a drawing
    /// draws what is left of what it named, and loses the dimensions to
    /// edges that only had numbers on a body that is gone.
    mutating func pruneDrawings(_ map: (UUID) -> UUID) {
        guard !drawings.isEmpty else { return }
        let present = Set(features.map(\.id))
        for index in drawings.indices {
            drawings[index].mapBodies(map)
            drawings[index].dimensions.removeAll { dimension in
                dimension.anchors.contains { anchor in
                    switch anchor {
                    case let .numbered(body, _, _), let .numberedOutline(body, _, _, _): !present.contains(body)
                    default: false
                    }
                }
            }
            drawings[index].sources.removeAll { !present.contains($0) }
            // A flat pattern of what is gone is of the first sheet metal left.
            for view in drawings[index].views.indices {
                guard case var .flat(flat) = drawings[index].views[view].kind, let body = flat.body, !present.contains(body)
                else { continue }
                flat.body = nil
                drawings[index].views[view].kind = .flat(flat)
            }
        }
    }
}

extension LengthUnit {
    /// How many places after the point a drawing says a length to unless
    /// it says otherwise: the hundredth of a millimeter, the thousandth of
    /// an inch, and about as fine in the others.
    public var usualPlaces: Int {
        switch self {
        case .millimeter: 2
        case .centimeter: 3
        case .meter: 5
        case .inch: 3
        case .foot, .yard: 4
        }
    }

    /// What a drawing's title block says it is in: INCH, as ASME has it,
    /// or the unit's symbol.
    public var sheetWord: String { self == .inch ? "INCH" : isImperial ? symbol.uppercased() : symbol }
}

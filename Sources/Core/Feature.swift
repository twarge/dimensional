// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

/// Where something sits: a position, and a turn about an axis through it.
/// The same three things FreeCAD's Placement shows, so an imported one reads
/// the same here.
public struct Placement: Codable, Hashable, Sendable {
    public var position: SIMD3<Double>
    public var axis: SIMD3<Double>
    /// Degrees, right-handed about `axis`.
    public var angle: Double

    public static let identity = Placement()

    public init(
        position: SIMD3<Double> = .zero, axis: SIMD3<Double> = SIMD3(0, 0, 1), angle: Double = 0
    ) {
        self.position = position
        self.axis = axis
        self.angle = angle
    }

    /// From a rotation as a quaternion, as FreeCAD stores one.
    public init(position: SIMD3<Double>, rotation: simd_quatd) {
        let q = simd_normalize(rotation)
        let angle = 2 * acos(Swift.max(-1, Swift.min(1, q.real)))
        let length = simd_length(q.imag)
        self.position = position
        self.axis = length > 1e-12 ? q.imag / length : SIMD3(0, 0, 1)
        self.angle = length > 1e-12 ? angle * 180 / .pi : 0
    }

    public var rotation: simd_quatd {
        let length = simd_length(axis)
        guard length > 1e-12, angle != 0 else { return simd_quatd(ix: 0, iy: 0, iz: 0, r: 1) }
        return simd_quatd(angle: angle * .pi / 180, axis: axis / length)
    }

    public var isIdentity: Bool {
        simd_length(position) < 1e-12 && simd_length(rotation.imag) < 1e-12
    }

    /// This placement applied after `inner`: where something `inner` puts
    /// in a frame ends up when this places the frame.
    public func then(_ inner: Placement) -> Placement {
        Placement(position: place(inner.position), rotation: rotation * inner.rotation)
    }

    public var xAxis: SIMD3<Double> { rotation.act(SIMD3(1, 0, 0)) }
    public var yAxis: SIMD3<Double> { rotation.act(SIMD3(0, 1, 0)) }
    public var zAxis: SIMD3<Double> { rotation.act(SIMD3(0, 0, 1)) }

    /// A point given in this placement's own coordinates, in the document's.
    public func place(_ point: SIMD3<Double>) -> SIMD3<Double> {
        position + rotation.act(point)
    }

    /// The same turn about a point given in this placement's own
    /// coordinates: where a solid's corner is from its middle, or its
    /// middle from its corner.
    public func moved(by offset: SIMD3<Double>) -> Placement {
        Placement(position: place(offset), axis: axis, angle: angle)
    }

    /// What undoes it: where the document's coordinates are in its own.
    public var inverse: Placement {
        let back = rotation.inverse
        return Placement(position: -back.act(position), rotation: back)
    }

    /// The same placement as text that is the same whenever it is, for a
    /// cache to be keyed on.
    var key: String {
        let turn = rotation.vector
        return "\(position.x),\(position.y),\(position.z);\(turn.x),\(turn.y),\(turn.z),\(turn.w)"
    }

    /// The kernel's frame: an origin, a normal and the direction of x.
    var frame: [String: Any] {
        ["o": position.array, "z": zAxis.array, "x": xAxis.array]
    }
}

extension SIMD3 where Scalar == Double {
    var array: [Double] { [x, y, z] }
}

extension SIMD2 where Scalar == Double {
    var array: [Double] { [x, y] }
}

/// One piece of a sketch's outline, in the sketch's own coordinates.
public struct SketchSegment: Codable, Hashable, Sendable {
    public enum Shape: Codable, Hashable, Sendable {
        case line(from: SIMD2<Double>, to: SIMD2<Double>)
        /// From angle `start` (radians), counter-clockwise through `sweep`
        /// when it is positive.
        case arc(center: SIMD2<Double>, radius: Double, start: Double, sweep: Double)
        case circle(center: SIMD2<Double>, radius: Double)
        /// A whole ellipse, its long axis turned `rotation` from X.
        case ellipse(center: SIMD2<Double>, major: Double, minor: Double, rotation: Double)
        /// The smooth curve through the points, closed on itself or not.
        case spline(through: [SIMD2<Double>], closed: Bool)
        /// A B-spline said by its poles.
        case bspline(SketchBSpline)
    }

    /// Its number in the sketch, the piece's tag, which it is told from
    /// the others by.
    public var id: Int
    public var shape: Shape
    /// What the faces swept from it are named after (`pad.rim`): the
    /// piece's name, so it must not change when other segments come and go.
    public var name: String

    /// `name` left out is `e` and its number, as for the outlines the app
    /// makes itself, a thread's or a fastener's.
    public init(id: Int, name: String? = nil, shape: Shape) {
        self.id = id
        self.shape = shape
        self.name = name ?? "e\(id)"
    }

    var kernel: [String: Any] {
        switch shape {
        case let .line(from, to):
            ["t": "line", "a": from.array, "b": to.array, "n": name]
        case let .arc(center, radius, start, sweep):
            ["t": "arc", "c": center.array, "r": radius, "start": start, "sweep": sweep, "n": name]
        case let .circle(center, radius):
            ["t": "circle", "c": center.array, "r": radius, "n": name]
        case let .ellipse(center, major, minor, rotation):
            ["t": "ellipse", "c": center.array, "major": major, "minor": minor, "rotation": rotation, "n": name]
        case let .spline(points, closed):
            ["t": "spline", "p": points.map(\.array), "closed": closed, "n": name]
        case let .bspline(curve):
            curve.kernelForm.merging(["t": "bspline", "n": name]) { $1 }
        }
    }

    /// Points along it, close enough together to draw.
    public func polyline() -> [SIMD2<Double>] {
        switch shape {
        case let .line(from, to):
            return [from, to]
        case let .arc(center, radius, start, sweep):
            let steps = Swift.max(2, Int((abs(sweep) / (.pi / 24)).rounded(.up)))
            return (0...steps).map { step in
                let angle = start + sweep * Double(step) / Double(steps)
                return center + radius * SIMD2(cos(angle), sin(angle))
            }
        case let .circle(center, radius):
            return (0...64).map { step in
                let angle = 2 * Double.pi * Double(step) / 64
                return center + radius * SIMD2(cos(angle), sin(angle))
            }
        case let .ellipse(center, major, minor, rotation):
            return SketchGeometry.ellipse(center: center, majorRadius: major, minorRadius: minor, rotation: rotation)
                .polyline()
        case let .spline(points, closed):
            return Kernel.splinePolyline(through: points, closed: closed)
        case let .bspline(curve):
            return curve.polyline()
        }
    }
}

/// An edge, said the way the kernel takes one: where the faces carrying two
/// names meet. Names come from history rather than from counting, so the
/// reference still means the same edge after an earlier feature changes.
public struct EdgeReference: Codable, Hashable, Sendable {
    public var a: FaceReference
    public var b: FaceReference
    /// Only where the faces carrying the names themselves meet, rather than
    /// wherever their surfaces do.
    public var exact: Bool

    public init(a: FaceReference, b: FaceReference, exact: Bool = true) {
        self.a = a
        self.b = b
        self.exact = exact
    }

    public init(a: String, b: String, exact: Bool = true) {
        self.init(a: FaceReference(a), b: FaceReference(b), exact: exact)
    }

    public var title: String { "\(a.title) × \(b.title)" }
    /// Two names and no more, which the kernel finds the edge by itself.
    var isPlain: Bool { a.isPlain && b.isPlain }
    var kernel: [String: Any] { ["a": a.name, "b": b.name, "exact": exact] }
}

/// What a swept or turned sketch does to the solid it is built on.
public enum SolidOperation: String, Codable, CaseIterable, Identifiable, Sendable {
    /// A solid of its own.
    case new
    case add
    case cut
    // None keeps only what it meets: that is the sweep made a solid of
    // its own, of a length, and the body intersected with it.

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .new: "New Solid"
        case .add: "Add"
        case .cut: "Cut"
        }
    }

    var kernelName: String? {
        switch self {
        case .new: nil
        case .add: "union"
        case .cut: "difference"
        }
    }
}

public enum BooleanOperation: String, Codable, CaseIterable, Identifiable, Sendable {
    case union, cut, intersect

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .union: "Union"
        case .cut: "Cut"
        case .intersect: "Intersection"
        }
    }

    var kernelName: String {
        switch self {
        case .union: "union"
        case .cut: "difference"
        case .intersect: "intersection"
        }
    }
}

/// One step of a document's history.
///
/// A document is a list of these in the order they are built. Each makes a
/// solid (or a sketch), most of them from the solids earlier ones made, which
/// they name by id. A solid something later is built from is that later
/// feature's raw material and is not drawn; what is left over is the model.
public struct Feature: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    /// The name its faces carry in the kernel (`name.face`): unique in the
    /// document, with no full stop in it. What it is called is that less
    /// the mark and the number that may tell it from another called the
    /// same elsewhere, `Extrude` for `Extrude~2` (`shortName`). Changed
    /// with `DocumentContents.rename`, which has whatever refers to its
    /// faces follow. See NameScopes.swift.
    public var name: String
    /// What it is shown as: its name, but for a fastener still under the
    /// name the app gave it, which is shown as what it is, "M4×12 ISO 4762
    /// ×4" (`automaticLabel`).
    public var label: String { isNamed ? shortName : automaticLabel ?? shortName }
    /// What a fastener is, worked out from the document as it is and never
    /// written (`DocumentContents.nameFasteners`). Nil for anything else.
    public var automaticLabel: String?
    /// Whether it goes by its name: whether somebody named it, where what
    /// it is would be shown otherwise.
    public var isNamed: Bool {
        automaticLabel == nil || !Fastener.featureNames.contains(DocumentContents.numberedBase(shortName))
    }
    public var kind: Kind
    /// Left out of the build: a feature with a solid to build on passes that
    /// solid through untouched.
    public var isSuppressed = false
    public var isHidden = false
    /// For a sketch: drawn even once something is built from it, which
    /// otherwise uses it up and leaves it undrawn (`isDrawn(used:)`).
    public var isShown = false
    public var color: SIMD3<Float>?
    /// How much of what is behind it its surface hides, from 0 to 1; nil for
    /// what its material's does, which is all of it but for glass. Like its
    /// color, it is how the solid is shown and not what it is made of, and
    /// it is its own: what is built onto the solid is not shown through. A
    /// part FreeCAD shows see-through is imported with it.
    public var opacity: Double?
    /// What its solid is made of, and with it everything built onto that
    /// solid from here on.
    public var material: PartMaterial?
    /// How well its surface radiates heat, from 0 to 1, and with it that of
    /// everything built onto its solid from here on; nil for what its
    /// material's bare surface does.
    public var emissivity: Double?
    /// W/(m²·K) its surfaces lose to the air beside them, where a thermal
    /// study convects from the parts, and with it that of everything built
    /// onto its solid from here on; nil for the study's own. 0 passes none.
    public var film: Double?
    /// On the first feature of a body: what the body is called. A body is
    /// not a thing of its own — it is that feature and everything since built
    /// onto its solid — so its name lives where it starts.
    public var bodyName: String? { didSet { if bodyName?.isOneLine == false { bodyName = bodyName?.oneLine } } }
    /// Also on the first feature of a body: where the body stands in the
    /// part it is in, or in the document, as FreeCAD's Body Placement says.
    /// Everything in the body, its features and the sketches they are made
    /// from, is given in the body's own coordinates and drawn where this
    /// puts them (see `frames`). Nil where the body is at its part's origin.
    public var bodyPlacement: Placement?
    /// Also on the first feature of a body: the body's own named values,
    /// in Calcium, which what is built in it is worked out in before the
    /// values of its part and the document's. Nil where it has none.
    public var bodyValues: String?
    /// The body it is in, by that body's first feature, where it is in one
    /// by being said to be rather than by what is made of it: a sketch or
    /// a datum written in a body's braces, or a solid made there and left
    /// apart (`union = false`). What a body is built up of needs none: it
    /// is in the body by being built onto it. One that names what is no
    /// longer the start of a body says nothing. See `bodyMembership`.
    public var inBody: UUID?
    /// The study it is solved in, for a fixture, a load or heat: the study
    /// whose braces it is written in. See `keepConditionsInStudies`.
    public var inStudy: UUID?
    /// The part it is in, when it is in one: a feature that is a `.part`.
    /// A body is in the part its first feature is in, and a part may be in
    /// another.
    public var container: UUID?
    /// The expressions kept behind its numbers, by the name of the field
    /// (see `formulaKey`): `=25.4/2` typed into Length is here as `25.4/2`
    /// while the length itself is 12.7.
    public var formulas: [String: String] = [:]
    /// How far over and under its numbers the part may be made, by the
    /// same names as `formulas`: `5 ± 0.1` typed into Length is here as
    /// `length`. In each number's own unit; a drawing writes it after the
    /// size it gives.
    public var tolerances: [String: SizeTolerance] = [:]

    /// What a field titled `title` keeps its expression under: "Bottom
    /// Radius" is `bottomRadius`.
    public static func formulaKey(_ title: String) -> String {
        let words = title.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        return words.enumerated().map { index, word in
            index == 0 ? word.lowercased() : word.prefix(1).uppercased() + word.dropFirst().lowercased()
        }.joined()
    }

    public init(id: UUID = UUID(), name: String, kind: Kind) {
        self.id = id
        self.name = name
        self.kind = kind
    }

    public enum Kind: Codable, Hashable, Sendable {
        case box(Box)
        case cylinder(Cylinder)
        case sphere(Sphere)
        case cone(Cone)
        case torus(Torus)
        case wedge(Wedge)
        case ellipsoid(Ellipsoid)
        /// A tetrahedron, an octahedron, a dodecahedron or an icosahedron:
        /// see Polyhedron.swift.
        case polyhedron(Polyhedron)
        case fastener(Fastener)
        case sketch(Sketch)
        // Held out of line: an extrusion says more than any other kind, and
        // inline it would be the size of every feature, which the frames
        // that hold features while a history is planned are made of.
        indirect case extrude(Extrude)
        case revolve(Revolve)
        case helix(Helix)
        case hole(Hole)
        case thread(Thread)
        case boolean(Boolean)
        case fillet(Blend)
        case chamfer(Blend)
        case shell(Shell)
        case defeature(Defeature)
        case offset(Offset)
        case thicken(Thicken)
        case moveFaces(MoveFaces)
        case fullRound(FullRound)
        case draft(Draft)
        case surface(Surface)
        case sweep(Sweep)
        case loft(Loft)
        case move(Move)
        case binder(Binder)
        case mirror(Mirror)
        case mirrored(Mirrored)
        case linearPattern(LinearPattern)
        case polarPattern(PolarPattern)
        case scaledPattern(ScaledPattern)
        case step(StepImport)
        /// A solid of flat faces read from a file of triangles: see MeshImport.swift.
        case mesh(MeshImport)
        case sheet(Sheet)
        case bend(Bend)
        case unfold(Unfold)
        case source(LightSource)
        case detector(Detector)
        case lens(Lens)
        case cylinderLens(CylinderLens)
        case thermal(ThermalStudy)
        case heat(Heat)
        case structural(Structural)
        case decal(Decal)
        /// Text about something, or about the document: see Note.swift.
        case note(Note)
        /// A body with nothing made in it yet: see `EmptyBody`.
        case emptyBody(EmptyBody)
        case part(Part)
        case instance(Instance)
        /// A plane, an axis or a point to build on: see Datum.swift.
        case datum(Datum)
        /// One thing held to another: see Mate.swift.
        case mate(Mate)
    }

    /// A body or a part shown again somewhere else, as FreeCAD's Link
    /// does: the same solids, not copies of them, so that it builds nothing
    /// and follows whatever is done to what it shows.
    public struct Instance: Codable, Hashable, Sendable {
        /// What it shows: a feature of a body, which stands for the body
        /// as it ends up; a part, for everything in it; or another
        /// instance, for what that one shows.
        public var of: UUID
        /// Where it puts what it shows, in the part the instance is in.
        /// It takes the place of where the thing shown stands itself: a
        /// body is shown as it was built, wherever the body has since
        /// been put, and what is in a part as the part has it. Unless it is
        /// `isRelative`: then it is a move from where the thing shown
        /// stands.
        public var placement = Placement.identity
        /// Whether `placement` starts from where the part or the instance
        /// it shows stands itself, and so follows that when it is moved,
        /// as FreeCAD's link does with Link Transform on: the thing is put
        /// where it stands, and then moved by `placement`. Otherwise
        /// `placement` is where it is in the part the instance is in,
        /// whatever becomes of the original. It makes no difference to an
        /// instance of a body, which is shown as it was built either way.
        public var isRelative = false
        /// Values of what it shows that this one showing of it changes, by
        /// name, each as the expression it was given as: the instance then
        /// shows a copy built with them (see `variants`).
        public var overrides: [String: String] = [:]

        public init(of: UUID, placement: Placement = .identity, isRelative: Bool = false) {
            self.of = of
            self.placement = placement
            self.isRelative = isRelative
        }

        /// Where it puts what it shows in the part the instance is in, all
        /// told: `placement`, and for a relative one where the thing shown
        /// stands itself before that. `feature` finds a feature by its id.
        public func standing(_ feature: (UUID) -> Feature?) -> Placement {
            isRelative ? placement.then(Self.own(of, feature)) : placement
        }

        /// Where a thing an instance shows stands itself in the part it is
        /// in: a part by its placement, an instance where it puts what it
        /// shows. A body's own place is nothing to an instance of it,
        /// which shows the body as it was built: none is relative to it.
        public static func own(_ id: UUID, _ feature: (UUID) -> Feature?, depth: Int = 0) -> Placement {
            guard depth < 64, let shown = feature(id) else { return .identity }
            switch shown.kind {
            case let .part(part):
                return part.placement
            case let .instance(inner):
                return inner.isRelative ? inner.placement.then(own(inner.of, feature, depth: depth + 1)) : inner.placement
            default:
                return .identity
            }
        }

        /// Whether being relative means anything for it: it shows a part
        /// or another instance.
        public func canBeRelative(_ feature: (UUID) -> Feature?) -> Bool {
            feature(of).map { $0.isPart || $0.isInstance } ?? false
        }
    }

    /// Something that holds bodies and other parts, as FreeCAD's Part does:
    /// a way of keeping an assembly's pieces together, to name, fold away,
    /// show or hide and move as one. It builds nothing itself.
    public struct Part: Codable, Hashable, Sendable {
        /// Where it stands in the part it is in, or in the document: what
        /// is in it is given in its coordinates, and is drawn, measured and
        /// exported where this puts them. Moving it builds nothing again.
        public var placement = Placement.identity
        /// Named values of its own, as Calcium text: what is in the part
        /// sees them before the document's, and a name defined again here
        /// is this one for everything in it. See Values.swift.
        public var values = ""

        public init(placement: Placement = .identity) {
            self.placement = placement
        }
    }

    // Every primitive is placed by its middle: a new one is about the
    // origin, turning it turns it where it is, and a size changed grows it
    // evenly both ways. FreeCAD places a box by a corner and a cylinder or
    // a cone by the middle of its base, which an import allows for
    // (`cornered`, `based`).

    /// A box about its placement: its length along the placement's X, its
    /// width along Y and its height along Z, half of each either side.
    public struct Box: Codable, Hashable, Sendable {
        public var placement = Placement.identity
        public var length = 10.0
        public var width = 10.0
        public var height = 10.0
        public init() {}

        /// Its corner of least X, Y and Z, turned as it is: the frame the
        /// kernel builds it on, and where FreeCAD places it.
        public var corner: Placement {
            get { placement.moved(by: SIMD3(-length / 2, -width / 2, -height / 2)) }
            set { placement = newValue.moved(by: SIMD3(length / 2, width / 2, height / 2)) }
        }
    }

    /// A cylinder about its placement: round the placement's Z, half its
    /// height above and half below.
    public struct Cylinder: Codable, Hashable, Sendable {
        public var placement = Placement.identity
        public var radius = 5.0
        public var height = 10.0
        public init() {}

        /// The middle of its lower end, turned as it is: the frame the
        /// kernel builds it on, and where FreeCAD places it.
        public var base: Placement {
            get { placement.moved(by: SIMD3(0, 0, -height / 2)) }
            set { placement = newValue.moved(by: SIMD3(0, 0, height / 2)) }
        }
    }

    public struct Sphere: Codable, Hashable, Sendable {
        public var placement = Placement.identity
        public var radius = 5.0
        public init() {}
    }

    /// A cone about its placement: round the placement's Z, half its
    /// height above and half below.
    public struct Cone: Codable, Hashable, Sendable {
        public var placement = Placement.identity
        public var bottomRadius = 5.0
        public var topRadius = 2.0
        public var height = 10.0
        public init() {}

        /// The middle of its lower end, turned as it is: the frame the
        /// kernel builds it on, and where FreeCAD places it.
        public var base: Placement {
            get { placement.moved(by: SIMD3(0, 0, -height / 2)) }
            set { placement = newValue.moved(by: SIMD3(0, 0, height / 2)) }
        }
    }

    public struct Torus: Codable, Hashable, Sendable {
        public var placement = Placement.identity
        public var majorRadius = 10.0
        public var minorRadius = 2.0
        public init() {}
    }

    /// The solid between two rectangles across its X and Z, a base at
    /// `yMin` and a top at `yMax`, each corner of one joined straight to
    /// the same corner of the other: a ramp, a wedge or, with its top
    /// closed to a point, a pyramid. FreeCAD's Wedge, whose bounds are
    /// from 0 to 10 with a top from 2 to 8 where these are not given; a new
    /// one here is the same size about its placement.
    public struct Wedge: Codable, Hashable, Sendable {
        public var placement = Placement.identity
        /// The base, from (`xMin`, `zMin`) to (`xMax`, `zMax`) at `yMin`.
        public var xMin = -5.0
        public var yMin = -5.0
        public var zMin = -5.0
        public var xMax = 5.0
        public var yMax = 5.0
        public var zMax = 5.0
        /// The top, from (`x2Min`, `z2Min`) to (`x2Max`, `z2Max`) at
        /// `yMax`. It may close to a line, or to a point.
        public var x2Min = -3.0
        public var z2Min = -3.0
        public var x2Max = 3.0
        public var z2Max = 3.0
        public init() {}
    }

    /// A sphere stretched along its axes: its semi-axes along its X, Y and
    /// Z. FreeCAD's Ellipsoid.
    public struct Ellipsoid: Codable, Hashable, Sendable {
        public var placement = Placement.identity
        public var xRadius = 4.0
        public var yRadius = 4.0
        public var zRadius = 2.0
        public init() {}
    }

    public struct Sketch: Codable, Hashable, Sendable {
        /// A flat face a sketch lies on, and goes on lying on when the solid
        /// changes: see `attachment`.
        public struct Attachment: Codable, Hashable, Sendable {
            /// The face (`Pad.end`).
            public var face: FaceReference
            /// Where the sketch's plane is in the face's own frame, the one
            /// `Placement.sketchPlane` gives the face: nowhere else, unless
            /// the sketch is held off the face or was drawn from another
            /// origin, as an imported one is.
            public var placement = Placement.identity
            /// Whether it is on the other side of the face: turned over
            /// about its own Y before `placement`, so that its normal and
            /// its X run the other way, as FreeCAD's Flip Sides
            /// (`MapReversed`) turns a sketch over (see `within`).
            public var isFlipped = false

            public init(face: FaceReference, offset: Double = 0) {
                self.face = face
                self.offset = offset
            }

            public init(face: FaceReference, placement: Placement) {
                self.face = face
                self.placement = placement
            }

            /// How far out from the face the sketch's plane is.
            public var offset: Double {
                get { placement.position.z }
                set { placement.position.z = newValue }
            }

            /// The name of the feature the face is named after.
            public var source: String { face.source }
        }

        /// The sketch's plane: its origin, with x and y in the plane. For an
        /// attached sketch this is where it was last known to be, and what it
        /// falls back to when detached; where it is now is worked out from
        /// the face each time the history is built (`Evaluation.State.plane`).
        public var plane = Placement.identity
        /// The face it is attached to, when it is. The plane is then the
        /// face's, on what the solid of the feature the face is named after
        /// has become by the time the sketch comes in the history (see
        /// `Placement.sketchPlane`), so the sketch follows the face.
        public var attachment: Attachment?
        /// The datum plane it lies on, when it lies on one, which it then
        /// follows as one attached to a face follows the face.
        public var datum: DatumAttachment?
        /// Everything drawn in it, where the solver last left it. Changed
        /// through the methods in SketchEditing.swift, which keep positions,
        /// tags and the constraints that name them in step.
        public internal(set) var geometry: [SketchGeometry] = []
        public internal(set) var constraints: [SketchConstraint] = []
        /// The tag the next piece takes: never one a deleted piece had, so a
        /// face named after that piece is not mistaken for a new one's.
        var nextTag = 0
        /// Its mirrors and patterns, in the order they are worked out: a
        /// later one can repeat an earlier one's copies. Changed through
        /// the methods in SketchPattern.swift, which keep the copies in step.
        public internal(set) var patterns: [SketchPattern] = []
        /// The number the next operation takes, never one a deleted one had.
        var nextPattern = 0
        /// The shapes it was given as one, and still has whole: a polygon,
        /// a rectangle. Kept by the methods in SketchShape.swift, and let go
        /// of by an edit that breaks one.
        public internal(set) var shapes: [SketchShape] = []
        /// The number a shape drawn next is named with, `rect3`.
        var nextShape = 0

        public init() {}

        /// The profile: what a pad sweeps. Construction geometry and loose
        /// points guide the sketch and stay behind.
        public var segments: [SketchSegment] {
            geometry.compactMap { piece in
                guard !piece.isConstruction else { return nil }
                switch piece.kind {
                case .line:
                    return SketchSegment(id: piece.tag, name: piece.name, shape: .line(from: piece.start, to: piece.end))
                case .circle:
                    return SketchSegment(id: piece.tag, name: piece.name, shape: .circle(center: piece.center, radius: piece.radius))
                case .arc:
                    return SketchSegment(id: piece.tag, name: piece.name, shape: .arc(
                        center: piece.center, radius: piece.radius, start: piece.startAngle, sweep: piece.sweep
                    ))
                case .ellipse:
                    return SketchSegment(id: piece.tag, name: piece.name, shape: .ellipse(
                        center: piece.center, major: piece.radius, minor: piece.minorRadius, rotation: piece.startAngle
                    ))
                case .spline:
                    // Held to an equation, the curve the equation says.
                    if let curve = piece.equationCurve {
                        return SketchSegment(id: piece.tag, name: piece.name, shape: .bspline(curve))
                    }
                    guard piece.points.count >= (piece.isClosed ? 3 : 2) else { return nil }
                    return SketchSegment(id: piece.tag, name: piece.name, shape: .spline(through: piece.points, closed: piece.isClosed))
                case .bspline:
                    guard let curve = piece.bspline, curve.problem == nil else { return nil }
                    return SketchSegment(id: piece.tag, name: piece.name, shape: .bspline(curve))
                case .point, .other:
                    return nil
                }
            }
        }
    }

    public struct Extrude: Codable, Hashable, Sendable {
        /// A plane an extrusion starts at: a point of it and its normal.
        public struct StartPlane: Codable, Hashable, Sendable {
            public var origin: SIMD3<Double>
            public var normal: SIMD3<Double>

            public init(origin: SIMD3<Double>, normal: SIMD3<Double>) {
                self.origin = origin
                self.normal = normal
            }
        }

        public enum Extent: Codable, Hashable, Sendable {
            case length(Double)
            /// Far enough to pass right through the solid it works on.
            case throughAll
            /// Up to a flat face, by its name (`Pad.end`): on the solid the
            /// extrusion is added to or cut from, and for a solid of its
            /// own, on what the solid of the feature the face is named
            /// after has become by then.
            case toFace(FaceReference)
            /// Up to the face of the solid it works on that the line
            /// through the middle of its outline meets first, ahead of the
            /// sketch: FreeCAD's Up to first.
            case toFirst
            /// Up to the last face that line meets: FreeCAD's Up to last.
            case toLast
            /// Up to the solid it works on itself, whatever faces it has
            /// there, flat or not, one or several: until the sweep first
            /// crosses the solid's boundary, into it for what is joined to
            /// it and out of its material for a cut. FreeCAD's Up to shape,
            /// of the body. Not for a second side.
            case toShape
            /// Up to a plane that is no face of a solid: a datum plane
            /// (`endDatum`, or `behindDatum` for a second side), or a plane
            /// given outright (`endPlane`, `behindPlane`). It may be tilted
            /// to the sketch, and the end is tilted as it is. As FreeCAD's
            /// Up to face goes up to a datum plane.
            case toPlane

            /// Up to a face, named or found, a plane, or the solid itself,
            /// rather than a length of its own.
            public var isUpTo: Bool {
                switch self {
                case .toFace, .toFirst, .toLast, .toShape, .toPlane: true
                case .length, .throughAll: false
                }
            }

            /// Whether it ends at one face, which an offset is measured from.
            public var takesOffset: Bool { isUpTo && self != .toShape }
        }

        public var sketch: UUID
        public var extent = Extent.length(10)
        /// How far it also runs behind the sketch plane.
        public var lengthBehind = 0.0
        /// What its second side goes to, the other way from where it
        /// starts, where that is not the length `lengthBehind`: through the
        /// solid it works on, or up to a face of it, found or named, as
        /// FreeCAD's Type2 has it. Nil for the length, and never a length
        /// itself. Not with `isSymmetric`.
        public var extentBehind: Extent?
        /// The second side up to a face: how far beneath the face it ends,
        /// as `offset` is for the first side.
        public var offsetBehind = 0.0
        /// The plane of the face its second side goes up to, in the
        /// document's coordinates: what the face came to when it was last
        /// built, as `startPlane` is of the face it starts at. Not kept.
        /// Of a second side up to a plane (`.toPlane`), what `behindDatum`
        /// came to, or the plane given outright, which is kept.
        public var behindPlane: StartPlane?
        /// The datum plane its second side goes up to, where that is
        /// `.toPlane`.
        public var behindDatum: UUID?
        /// The datum plane it goes up to, where its extent is `.toPlane`.
        public var endDatum: UUID?
        /// The plane it goes up to, where its extent is `.toPlane`, in the
        /// document's coordinates: what `endDatum` came to when it was last
        /// built, or a plane given outright.
        public var endPlane: StartPlane?
        /// Half to each side of the sketch plane.
        public var isSymmetric = false
        /// Against the sketch's normal rather than along it.
        public var isReversed = false
        public var operation = SolidOperation.new
        public var target: UUID?
        /// Degrees its sides lean out from square as they leave the sketch
        /// plane: positive widens it, negative narrows it. A hole in the
        /// outline leans the same way, and widens with it. Square to the
        /// sketch, with a length.
        public var taper = 0.0
        /// The same behind the sketch plane, for `lengthBehind`. Symmetric,
        /// both halves take `taper`.
        public var taperBehind = 0.0
        /// The way it runs, in the document's coordinates, where that is not
        /// square to the sketch; nil for the sketch's normal. `isReversed`
        /// turns it round.
        public var direction: SIMD3<Double>?
        /// Its lengths measured along `direction` rather than square to the
        /// sketch.
        public var isLengthAlongDirection = false
        /// A datum axis, or plane whose normal, it runs along in place of
        /// `direction`.
        public var directionDatum: UUID?
        /// Up to a face: how far beneath the face it ends, into the solid the
        /// face bounds, or out of it when negative.
        public var offset = 0.0
        /// How far on from where it starts the sweep begins, the way it
        /// runs: ahead of the sketch's plane, or of the face or plane it
        /// starts at, and behind it when negative. Every length of its is
        /// from there, and `isReversed` turns this round with them.
        public var startOffset = 0.0
        /// A flat face it starts at in place of its sketch's plane, by its
        /// name (`Plate.end`): looked for on what the solid of the feature
        /// it is named after has become by then, which is left as it is.
        /// Parallel to the sketch, that is a height the sweep starts at;
        /// tilted to it, both ends of the sweep are tilted as the face is.
        public var startFace: FaceReference?
        /// A datum plane it starts at, as it does at `startFace`.
        public var startDatum: UUID?
        /// The plane it starts at, in the document's coordinates: what
        /// `startFace` or `startDatum` came to when it was last built, or a
        /// plane given outright. Nil for the sketch's own.
        public var startPlane: StartPlane?
        /// The regions of the sketch it uses (`SketchRegions`); none for the
        /// whole sketch.
        public var regions: [SketchRegionID] = []

        public init(sketch: UUID) { self.sketch = sketch }

        /// Whether it has a second side, the other way from where it starts.
        public var isTwoSided: Bool { !isSymmetric && (lengthBehind != 0 || extentBehind != nil) }

        /// Its second side as one extent: its own, or the length behind.
        public var secondExtent: Extent { extentBehind ?? .length(lengthBehind) }

        /// Starts at its sketch's plane again, its offset kept.
        public mutating func startAtSketch() {
            startFace = nil
            startDatum = nil
            startPlane = nil
        }
    }

    public struct Revolve: Codable, Hashable, Sendable {
        public enum Axis: Codable, Hashable, Sendable {
            case sketchX
            case sketchY
            /// A line in the document's coordinates. It lies in the sketch
            /// plane, or the kernel refuses it.
            case line(origin: SIMD3<Double>, direction: SIMD3<Double>)
            /// A datum axis, by its feature.
            case datum(UUID)
        }

        /// What it turns up to in place of an angle.
        public enum UpTo: Codable, Hashable, Sendable {
            /// A flat face whose plane holds the axis, by its name: on the
            /// solid it is added to or cut from, and for a solid of its own,
            /// on what the solid of the feature the face is named after has
            /// become by then.
            case face(FaceReference)
            /// Until it first meets the solid it works on, going into it; cut
            /// from it, until it first comes out of it. FreeCAD's Up to first.
            case first
            /// Until it comes out of that solid for the last time within a
            /// turn. FreeCAD's Up to last.
            case last
        }

        public var sketch: UUID
        public var axis = Axis.sketchY
        /// Degrees.
        public var angle = 360.0
        /// Degrees it also turns the other way, back from the sketch: the
        /// second side. Symmetric, or up to a face, it has none.
        public var angleBehind = 0.0
        /// Up to a face, named or found, in place of `angle`.
        public var upTo: UpTo?
        public var isSymmetric = false
        public var isReversed = false
        public var operation = SolidOperation.new
        public var target: UUID?
        /// The regions of the sketch it uses (`SketchRegions`); none for the
        /// whole sketch.
        public var regions: [SketchRegionID] = []

        public init(sketch: UUID) { self.sketch = sketch }
    }

    /// A sketch's closed outlines screwed about an axis: turned round it and
    /// carried along it at once, as a thread or a spring is. The sketch's
    /// plane holds the axis, with the outlines to one side of it and clear
    /// of themselves a turn on. PartDesign's Helix.
    public struct Helix: Codable, Hashable, Sendable {
        public var sketch: UUID
        /// The line it turns about, as a revolution's.
        public var axis = Revolve.Axis.sketchY
        /// How far it rises along the axis in one turn.
        public var pitch = 10.0
        /// How many turns, which need not be whole.
        public var turns = 3.0
        /// Turned left-handed about the way it rises rather than
        /// right-handed.
        public var isLeftHanded = false
        /// Rising against the axis rather than along it, turning the same
        /// way about the way it rises.
        public var isReversed = false
        /// How far the profile moves out from the axis each turn, in where
        /// negative: a conical spring's coil, or with no pitch a flat
        /// spiral's.
        public var growth = 0.0
        public var operation = SolidOperation.new
        public var target: UUID?
        /// The regions of the sketch it uses (`SketchRegions`); none for the
        /// whole sketch.
        public var regions: [SketchRegionID] = []

        public init(sketch: UUID) { self.sketch = sketch }

        /// How far it rises in all.
        public var height: Double { pitch * turns }
    }

    /// A drilled hole at the center of each circle and arc of a sketch and
    /// at each of its points: round, of its own diameter, cut into the solid
    /// against the sketch's normal, square to the sketch, with a counterbore
    /// or a countersink at its mouth and the drill's point at its end, as
    /// FreeCAD's Hole is.
    public struct Hole: Codable, Hashable, Sendable {
        /// What is at the mouth of the hole, on the sketch's plane or where
        /// it goes into the solid (`startsAtEntry`).
        public enum Mouth: Codable, Hashable, Sendable {
            case plain
            /// A wider round step, `depth` deep.
            case counterbore(diameter: Double, depth: Double)
            /// A cone down to the hole from `diameter`, `angle` degrees
            /// between its sides.
            case countersink(diameter: Double, angle: Double)
            /// A counterbore whose floor is a countersink down to the hole.
            case counterdrill(diameter: Double, depth: Double, angle: Double)
        }

        public var sketch: UUID
        public var target: UUID
        public var diameter = 5.0
        /// How deep its side goes from its mouth, to where the point begins; nil for right through the solid, with a flat end.
        public var depth: Double? = 10
        /// Degrees between the sides of the drill's point at its end; nil
        /// for a flat end. Its tip is where a point of that angle ends on a
        /// hole of the whole diameter, tapered or not, as FreeCAD's is.
        public var point: Double?
        /// Its depth is said to its point's tip, as FreeCAD's DrillForDepth
        /// says it, rather than to where the point begins: only how it is
        /// said, `depth` being to where it begins all the same
        /// (`saidDepth`).
        public var isDepthToTip = false
        public var mouth = Mouth.plain
        /// Degrees its side leans in from square as it goes deeper: FreeCAD's
        /// TaperedAngle taken from 90.
        public var taper = 0.0
        /// Drilled along the sketch's normal rather than against it.
        public var isReversed = false
        /// Each hole's mouth is where it goes into the solid, rather than on
        /// the sketch's plane: what a hole carried on from another body is
        /// measured from, its sketch being up on that body.
        public var startsAtEntry = false
        /// The thread tapped in it, which is not cut: the hole is cut at
        /// `diameter`, its tap drill, and a drawing says the thread.
        public var thread: HoleThread?
        /// Of a clearance hole: the screw it is drilled to let through,
        /// which sizes it (`standardDiameter`). Nil for a tapped hole or a
        /// plain drilled one.
        public var clearance: Clearance?
        /// Of a hole made for what is pressed, melted or slid into it rather
        /// than for a screw to go through or be threaded into: a pin, an
        /// insert, a shoulder screw's shoulder, a ring in a bore. What it
        /// takes sizes it (`standardDiameter`), and says what it is for, as
        /// its diameter alone could not: a 5 mm pin's hole is drilled at an
        /// M6 tap drill's diameter.
        public var takes: Takes?

        /// A fastener's standard and size, which a hole is made to take.
        public struct Takes: Codable, Hashable, Sendable {
            /// "ISO8734".
            public var standard: String
            /// "6".
            public var size: String

            public init(standard: String, size: String) {
                self.standard = standard
                self.size = size
            }

            /// Its standard and size from the catalog, if there is a
            /// table for them.
            public var resolved: (FastenerStandard, FastenerStandard.Size)? {
                guard let found = FastenerCatalog.standard(standard), let row = found.size(size) else { return nil }
                return (found, row)
            }

            /// "⌀6 for an ISO 8734 dowel pin".
            public var title: String {
                guard let (found, row) = resolved else { return "for \(standard) \(size)" }
                return "for \(row.name.hasPrefix("M") || found.isInch ? row.name : "⌀" + row.name) \(found.code) \(found.noun.lowercased())"
            }
        }

        /// The screw a clearance hole is for, and how much room it leaves.
        public struct Clearance: Codable, Hashable, Sendable {
            /// The screw's thread, as a thread's size is written: "M6x1", "1/4-20 UNC".
            public var size: String
            public var fit = ClearanceClass.medium

            public init(size: String, fit: ClearanceClass = .medium) {
                self.size = size
                self.fit = fit
            }
        }

        public init(sketch: UUID, target: UUID) {
            self.sketch = sketch
            self.target = target
        }

        /// How long its drill's point is, from where it begins to its tip:
        /// a point of its angle on the whole diameter. None for a flat end.
        public var pointLength: Double {
            guard let point, point > 0, point < 180 else { return 0 }
            return diameter / 2 / tan(point / 2 * .pi / 180)
        }

        /// Its depth as it is said: to its point's tip where it is said so,
        /// and otherwise to where the point begins. Nil right through.
        public var saidDepth: Double? {
            depth.map { isDepthToTip ? $0 + pointLength : $0 }
        }

        /// Its thread as deep as it is cut: a tapped one's depth worked out
        /// from the hole's, as a drawing calls it out.
        public var threadAsCut: HoleThread? {
            thread.map { thread in
                var cut = thread
                cut.depth = thread.length(inHoleOf: saidDepth)
                cut.isTapped = false
                return cut
            }
        }

        /// Its half-section from the axis out, as (distance from the axis,
        /// depth below the sketch's plane), going round from the axis at the
        /// mouth: the outline turned about the axis to make it, `through`
        /// deep where it goes right through.
        public func section(through: Double) throws -> [SIMD2<Double>] {
            let radius = diameter / 2
            guard radius > 0 else { throw KernelError("Its diameter is not more than zero.") }
            let lean = tan(taper * .pi / 180)
            let length = depth ?? through
            guard length > 0 else { throw KernelError("Its depth is not more than zero.") }
            /// The side's distance from the axis at a depth.
            func side(_ at: Double) -> Double { radius - at * lean }
            guard side(length) > 1e-9 else { throw KernelError("Its taper closes it before its depth.") }
            var points = [SIMD2(0, 0.0)]
            func step(_ wide: Double, _ deep: Double) throws {
                guard wide > radius + 1e-9 else {
                    throw KernelError("Its counterbore or countersink is not wider than the hole.")
                }
                guard deep < length - 1e-9 else {
                    throw KernelError("Its counterbore or countersink goes deeper than the hole.")
                }
            }
            func sink(from wide: Double, at top: Double, angle: Double) throws -> Double {
                guard angle > 0, angle < 180 else { throw KernelError("Its countersink's angle is not between 0° and 180°.") }
                let fall = tan(angle / 2 * .pi / 180) - lean
                guard fall > 1e-9 else { throw KernelError("Its countersink does not close on its side.") }
                return top + (wide - side(top)) / fall
            }
            switch mouth {
            case .plain:
                points.append(SIMD2(radius, 0))
            case let .counterbore(wide, deep):
                try step(wide / 2, deep)
                points += [SIMD2(wide / 2, 0), SIMD2(wide / 2, deep), SIMD2(side(deep), deep)]
            case let .countersink(wide, angle):
                let bottom = try sink(from: wide / 2, at: 0, angle: angle)
                try step(wide / 2, bottom)
                points += [SIMD2(wide / 2, 0), SIMD2(side(bottom), bottom)]
            case let .counterdrill(wide, deep, angle):
                try step(wide / 2, deep)
                let bottom = try sink(from: wide / 2, at: deep, angle: angle)
                try step(wide / 2, bottom)
                points += [SIMD2(wide / 2, 0), SIMD2(wide / 2, deep), SIMD2(side(bottom), bottom)]
            }
            points.append(SIMD2(side(length), length))
            if let point, depth != nil {
                guard point > 0, point < 180 else { throw KernelError("Its point's angle is not between 0° and 180°.") }
                points.append(SIMD2(0, length + radius / tan(point / 2 * .pi / 180)))
            } else {
                points.append(SIMD2(0, length))
            }
            return points
        }
    }

    public struct Boolean: Codable, Hashable, Sendable {
        public var operation: BooleanOperation
        public var target: UUID
        public var tools: [UUID]

        public init(operation: BooleanOperation, target: UUID, tools: [UUID]) {
            self.operation = operation
            self.target = target
            self.tools = tools
        }
    }

    /// A fillet or a chamfer: `size` is the radius or the setback.
    public struct Blend: Codable, Hashable, Sendable {
        public var target: UUID
        public var edges: [EdgeReference]
        /// Faces taken whole: every edge round each of them, those between
        /// two of them too, as the face stands on the solid when the blend
        /// is built. So a face that gains a side has that edge taken as
        /// well, which a list of the edges it had would not. Taken besides
        /// `edges`; each of these edges' first face is the face named here.
        public var faces: [FaceReference] = []
        /// A fillet's radius; a chamfer's distance back from each edge on
        /// its first face (`a`), and on its second as well unless one of
        /// the two below says otherwise.
        public var size = 1.0
        /// A chamfer's distance back on each edge's second face (`b`),
        /// where it differs from that on the first. Not for a fillet.
        public var secondSize: Double?
        /// A chamfer whose bevel leaves each edge's first face at this
        /// angle to it, in degrees, rather than at a second distance: as
        /// far back on the second face as that takes it. Not for a fillet.
        public var angle: Double?
        /// Each edge's own size, in the order of `edges`, where they are not
        /// all `size`: a fillet's radius, a chamfer's distance on both faces.
        public var sizes: [Double]?
        /// Of one edge: the size at its end, running evenly from `size` at
        /// its start. A chamfer's second face runs from `secondSize` to
        /// `endSecondSize`, where it has them.
        public var endSize: Double?
        public var endSecondSize: Double?
        /// A fillet whose section is a conic set back `size` from the edge
        /// on each face, rather than a circle: 0.5 a parabola, less an
        /// ellipse, more a hyperbola. Between 0 and 1.
        public var rho: Double?
        /// A fillet whose section bends smoothly into each face, set back as
        /// a circle of `size` would be and bending at this radius at its
        /// middle: curvature-continuous, as a G2 blend is.
        public var middleRadius: Double?
        /// Of a fillet of the three edges at a corner of three square
        /// faces: each round held whole until this far from the corner, and
        /// the corner between them a patch tangent to them all, rather than
        /// the ball's corner the rounds would meet in.
        public var setback: Double?

        public init(target: UUID, edges: [EdgeReference] = [], faces: [FaceReference] = [], size: Double = 1) {
            self.target = target
            self.edges = edges
            self.faces = faces
            self.size = size
        }
    }

    /// Faces taken off a solid, the gap they leave closed by the faces
    /// round it, each run on along its own surface until they meet: a
    /// pocket filled, a boss or a fillet gone. PartDesign's Defeaturing.
    public struct Defeature: Codable, Hashable, Sendable {
        public var target: UUID
        public var faces: [FaceReference]

        public init(target: UUID, faces: [FaceReference]) {
            self.target = target
            self.faces = faces
        }
    }

    /// A whole solid grown by `distance` all round, each convex edge rounded
    /// as it grows; or shrunk where `distance` is negative, each concave
    /// edge rounded. Part's Offset.
    public struct Offset: Codable, Hashable, Sendable {
        public var target: UUID
        public var distance = 1.0

        public init(target: UUID, distance: Double = 1) {
            self.target = target
            self.distance = distance
        }
    }

    /// The slab some of a solid's faces sweep as they move out along their
    /// normals by `thickness` (in where it is negative): a solid of its own,
    /// beside the solid, which it leaves as it is. Part's Thickness of faces.
    public struct Thicken: Codable, Hashable, Sendable {
        public var target: UUID
        public var faces: [FaceReference]
        public var thickness = 1.0

        public init(target: UUID, faces: [FaceReference], thickness: Double = 1) {
            self.target = target
            self.faces = faces
            self.thickness = thickness
        }
    }

    /// Some of a solid's faces moved out along their normals by `distance`,
    /// in where it is negative, the faces round them following: a face
    /// pushed or pulled, as direct modeling does.
    public struct MoveFaces: Codable, Hashable, Sendable {
        public var target: UUID
        public var faces: [FaceReference]
        public var distance = 1.0

        public init(target: UUID, faces: [FaceReference], distance: Double = 1) {
            self.target = target
            self.faces = faces
            self.distance = distance
        }
    }

    /// The middle of three faces, the one between the other two, replaced
    /// by a round tangent to all three: a rib's or a wall's end made a half
    /// round. The faces are picked in any order; the middle is the one that
    /// meets both the others.
    public struct FullRound: Codable, Hashable, Sendable {
        public var target: UUID
        public var faces: [FaceReference]

        public init(target: UUID, faces: [FaceReference]) {
            self.target = target
            self.faces = faces
        }
    }

    /// A solid hollowed out, leaving a wall. PartDesign's Thickness.
    public struct Shell: Codable, Hashable, Sendable {
        public var target: UUID
        /// The faces taken away, which open the hollow. With none the
        /// hollow is closed in.
        public var faces: [FaceReference]
        public var thickness = 1.0
        /// The wall is added outside the solid rather than left inside it.
        public var isOutward = false
        /// The wall is the same thickness all round: round inside each
        /// concave edge of an inward wall, and round outside each convex
        /// edge and corner of an outward one.
        public var isRounded = false

        public init(target: UUID, faces: [FaceReference], thickness: Double = 1) {
            self.target = target
            self.faces = faces
            self.thickness = thickness
        }
    }

    /// How some of a solid's faces are finished, or with no faces named,
    /// all of them. The solid itself is left as it is.
    public struct Surface: Codable, Hashable, Sendable {
        public var target: UUID
        /// The faces finished; none means every face.
        public var faces: [FaceReference]
        public var finish: SurfaceFinish

        public init(target: UUID, faces: [FaceReference] = [], finish: SurfaceFinish = SurfaceFinish()) {
            self.target = target
            self.faces = faces
            self.finish = finish
        }
    }

    /// Faces tilted so that the part comes out of a mold: each turns about
    /// the line where it meets the neutral plane, the plane through `origin`
    /// square to `pull`. PartDesign's Draft.
    public struct Draft: Codable, Hashable, Sendable {
        public var target: UUID
        /// The faces tilted.
        public var faces: [FaceReference]
        /// Degrees. Positive narrows the part along `pull`.
        public var angle = 3.0
        public var origin = SIMD3<Double>.zero
        /// The way the part leaves the mold.
        public var pull = SIMD3<Double>(0, 0, 1)
        /// The plane is a parting line, where a two-piece mold opens: each
        /// face is split where it crosses it and each piece tilted away from
        /// it, so the part narrows both ways from the line.
        public var isParted = false

        public init(target: UUID, faces: [FaceReference], angle: Double = 3) {
            self.target = target
            self.faces = faces
            self.angle = angle
        }
    }

    /// A sketch's closed outlines carried along another sketch's lines,
    /// arcs and splines, kept square to them. The path starts on the
    /// profile's plane and leaves it square. PartDesign's Pipe.
    public struct Sweep: Codable, Hashable, Sendable {
        public var profile: UUID
        public var path: UUID
        public var operation = SolidOperation.new
        public var target: UUID?
        /// The regions of the profile it uses (`SketchRegions`); none for the
        /// whole profile.
        public var regions: [SketchRegionID] = []
        /// Degrees the profile turns about the path by its end, evenly with
        /// length along it: along a path without corners.
        public var twist = 0.0

        public init(profile: UUID, path: UUID) {
            self.profile = profile
            self.path = path
        }
    }

    /// A solid through two or more sketches in order, each one closed
    /// outline on a plane of its own. PartDesign's Loft.
    public struct Loft: Codable, Hashable, Sendable {
        public var sections: [UUID]
        /// Straight from each section to the next, rather than smoothly
        /// through them all.
        public var isRuled = false
        public var operation = SolidOperation.new
        public var target: UUID?
        /// A point past the last section that it runs on to, where every
        /// side meets: a cone or a pyramid's tip. In the coordinates the
        /// feature is given in.
        public var apex: SIMD3<Double>?
        /// Two convex sections on parallel planes joined by straight lines,
        /// into the hull of the two, so that each side unrolls flat: what
        /// sheet is bent into, or a transition duct.
        public var isDevelopable = false

        public init(sections: [UUID]) { self.sections = sections }
    }

    /// How a move or a binder carries a solid, as its statement says it,
    /// and written back as it was said: a turn, `axis` and `angle` about
    /// `about`, the origin where it says none, and then a slide, `by`; or a
    /// slide that puts `from` on `to`, after a turn about `from`. Where it
    /// puts the solid, `placement`, is worked out from that.
    public struct Motion: Codable, Hashable, Sendable {
        public var by = SIMD3<Double>.zero
        public var axis = SIMD3<Double>(0, 0, 1)
        /// Degrees, right-handed about `axis`.
        public var angle = 0.0
        public var about: SIMD3<Double>?
        /// Both or neither: then `by` and `about` are not said.
        public var from: SIMD3<Double>?
        public var to: SIMD3<Double>?

        public init() {}

        /// A turn about the origin, then a slide, that comes to `placement`.
        public init(_ placement: Placement) {
            axis = placement.axis
            angle = placement.angle
            by = placement.position
        }

        public var turns: Bool { angle != 0 && simd_length(axis) > 1e-12 }

        var turn: Placement { Placement(axis: axis, angle: angle) }

        public var placement: Placement {
            get {
                let turn = turn
                if let from, let to { return Placement(position: to - turn.rotation.act(from), axis: axis, angle: angle) }
                let about = about ?? .zero
                return Placement(position: about - turn.rotation.act(about) + by, axis: axis, angle: angle)
            }
            set { set(newValue, about: from ?? about) }
        }

        /// Comes to `placement` by a turn about `point`, the origin for
        /// nil, and a slide; or, where it puts `from` on `to`, by keeping
        /// `from` and moving `to`.
        public mutating func set(_ placement: Placement, about point: SIMD3<Double>?) {
            axis = placement.axis
            angle = placement.angle
            let turn = turn
            if let from, to != nil {
                to = placement.position + turn.rotation.act(from)
                return
            }
            about = turns ? point : nil
            let center = about ?? .zero
            by = placement.position - center + turn.rotation.act(center)
        }
    }

    public struct Move: Codable, Hashable, Sendable {
        public var target: UUID
        public var motion: Motion

        public init(target: UUID, motion: Motion) {
            self.target = target
            self.motion = motion
        }

        /// A turn about the origin, then a slide.
        public init(target: UUID, placement: Placement) {
            self.init(target: target, motion: Motion(placement))
        }

        public var placement: Placement {
            get { motion.placement }
            set { motion.placement = newValue }
        }
    }

    /// What another feature made, referred to from somewhere else and
    /// placed there, as PartDesign's ShapeBinder and SubShapeBinder bring
    /// in geometry from another body: a sketch, which a feature here can
    /// sweep as though it were drawn where the binder puts it, or a solid,
    /// whose faces a feature here can go up to.
    ///
    /// It follows what it refers to and uses none of it up: the source
    /// stays where it is in its own body, and the binder makes no solid
    /// that is drawn. A source from another part is brought across first,
    /// as any feature's input is, and then moved by `placement`, which is
    /// given in the binder's own coordinates.
    public struct Binder: Codable, Hashable, Sendable {
        public var source: UUID
        public var motion = Motion()

        public init(source: UUID, placement: Placement = .identity) {
            self.source = source
            self.motion = Motion(placement)
        }

        public init(source: UUID, motion: Motion) {
            self.source = source
            self.motion = motion
        }

        public var placement: Placement {
            get { motion.placement }
            set { motion.placement = newValue }
        }

        /// What each face of a binder's solid is called as well as its
        /// own name, after the binder: `Binder.bound`. A face named so
        /// first is on the binder's solid, whatever the feature that refers
        /// to it builds on.
        public static let face = "bound"

        /// The sketch `id` stands for, as `lookup` finds features: a
        /// sketch, or a binder of one, where the binder puts it. Nil for
        /// anything else.
        public static func sketch(_ id: UUID, lookup: (UUID) -> Feature?) -> Sketch? {
            var id = id
            var placements = [Placement]()
            for _ in 0..<64 {
                switch lookup(id)?.kind {
                case var .sketch(sketch)?:
                    for placement in placements.reversed() { sketch.plane = placement.then(sketch.plane) }
                    return sketch
                case let .binder(binder)?:
                    placements.append(binder.placement)
                    id = binder.source
                default:
                    return nil
                }
            }
            return nil
        }
    }

    /// The mirror image in the plane through `origin` square to `normal`.
    public struct Mirror: Codable, Hashable, Sendable {
        public var target: UUID
        public var origin = SIMD3<Double>.zero
        public var normal = SIMD3<Double>(1, 0, 0)
        /// A datum plane it mirrors in, in place of `origin` and `normal`.
        public var planeDatum: UUID?
        /// The image of the body `target` is in, as that body ends up,
        /// standing beside it in its part rather than in its braces, the
        /// body left as it is (PatternBodies.swift).
        public var isApart = false

        public init(target: UUID) { self.target = target }
    }

    /// Earlier pads, pockets, revolutions or grooves done again on the other
    /// side of a plane: what each one swept is mirrored and joined to, or cut
    /// from, `target` as the original was. PartDesign's Mirrored.
    public struct Mirrored: Codable, Hashable, Sendable {
        public var target: UUID
        /// The features repeated, in the order they are applied.
        public var sources: [UUID]
        public var origin = SIMD3<Double>.zero
        public var normal = SIMD3<Double>(1, 0, 0)
        /// A datum plane it mirrors in, in place of `origin` and `normal`.
        public var planeDatum: UUID?
        /// The whole solid it is on is repeated, rather than features of
        /// it, and `sources` is empty. FreeCAD's "Whole shape".
        public var isWholeSolid = false

        public init(target: UUID, sources: [UUID]) {
            self.target = target
            self.sources = sources
        }
    }

    /// Earlier pads, pockets, revolutions or grooves done again at even
    /// steps along a line, and optionally along a second line too, which
    /// makes a grid. PartDesign's LinearPattern.
    public struct LinearPattern: Codable, Hashable, Sendable {
        /// Copies in a row: which way, how far apart, and how many
        /// counting the original.
        public struct Run: Codable, Hashable, Sendable {
            public var direction: SIMD3<Double>
            public var spacing: Double
            public var count: Int
            /// How far each copy after the first is from the one before
            /// it, in order, where they are not all `spacing`; one it does
            /// not reach is `spacing`.
            public var spacings: [Double]?
            /// A datum axis, or plane whose normal, it runs along in place
            /// of `direction`.
            public var directionDatum: UUID?

            public init(direction: SIMD3<Double> = SIMD3(1, 0, 0), spacing: Double = 10, count: Int = 2) {
                self.direction = direction
                self.spacing = spacing
                self.count = count
            }
        }

        public var target: UUID
        public var sources: [UUID]
        public var first = Run()
        public var second: Run?
        /// The whole solid it is on is repeated, rather than features of
        /// it, and `sources` is empty. FreeCAD's "Whole shape".
        public var isWholeSolid = false
        /// A pattern of bodies: of the body `target` is in, as that body
        /// ends up, standing beside it in its part rather than in its
        /// braces. Its solid is the copies alone, and the body is left as
        /// it is, so that with it suppressed only the body is there. Of the
        /// whole solid only (PatternBodies.swift).
        public var isApart = false

        public init(target: UUID, sources: [UUID]) {
            self.target = target
            self.sources = sources
        }
    }

    /// Earlier pads, pockets, revolutions or grooves done again at even
    /// angles about an axis. PartDesign's PolarPattern.
    public struct PolarPattern: Codable, Hashable, Sendable {
        public var target: UUID
        public var sources: [UUID]
        public var origin = SIMD3<Double>.zero
        public var axis = SIMD3<Double>(0, 0, 1)
        /// A datum axis it turns about, in place of `origin` and `axis`.
        public var axisDatum: UUID?
        /// Something of the model it turns about — a round face, an edge, a
        /// piece of a sketch — in place of `origin` and `axis`, which are
        /// then what it was last found to be (PatternAxis.swift).
        public var axisReference: AxisReference?
        /// It turns the other way about the datum axis or what it names.
        public var isReversed = false
        /// Degrees the copies are spread over, as a sketch's circular pattern
        /// says it: a whole turn is shared out among them all, and anything
        /// less has a copy at each end (`step`).
        public var angle = 360.0
        /// How many, counting the original.
        public var count = 4
        /// Degrees from each copy after the first to the one before it, in
        /// order, where they are not all `step`; one it does not reach is
        /// `step`.
        public var angles: [Double]?

        /// Degrees from one copy to the next.
        public var step: Double { Self.step(over: angle, count: count) }

        /// Degrees from one copy to the next, of `count` spread over
        /// `angle`: a whole turn shared out among them all, anything else
        /// with a copy at each end.
        public static func step(over angle: Double, count: Int) -> Double {
            if abs(abs(angle) - 360) < 1e-9 { return angle / Double(Swift.max(count, 1)) }
            return count > 1 ? angle / Double(count - 1) : 0
        }

        /// The angle that `count` copies `step` degrees apart are spread
        /// over: a whole turn where they share one out, and otherwise from
        /// the first to the last. Copies whose last would lie on the first
        /// a whole turn on are not told from those that share the turn.
        public static func angle(ofStep step: Double, count: Int) -> Double {
            if abs(abs(step) * Double(count) - 360) < 1e-6 { return step < 0 ? -360 : 360 }
            return step * Double(Swift.max(count - 1, 0))
        }
        /// The whole solid it is on is repeated, rather than features of
        /// it, and `sources` is empty. FreeCAD's "Whole shape".
        public var isWholeSolid = false
        /// A pattern of bodies: of the body `target` is in, as that body
        /// ends up, standing beside it in its part rather than in its
        /// braces. Its solid is the copies alone, and the body is left as
        /// it is, so that with it suppressed only the body is there. Of the
        /// whole solid only (PatternBodies.swift).
        public var isApart = false

        public init(target: UUID, sources: [UUID]) {
            self.target = target
            self.sources = sources
        }
    }

    /// Earlier features done again, each copy larger than the last about
    /// its own center of mass, or the copies a pattern made, made larger in
    /// runs. PartDesign's Scaled.
    ///
    /// Of features, the copies are the features grown by even steps from
    /// the original's size to `factor` times it, `count` of them counting
    /// the original, each about the center of mass of what the first
    /// feature adds or takes away. Of a pattern — one of `sources`, and the
    /// only one — the pattern's originals and copies, in the order it made
    /// them, are shared into `count` runs, and each in the k-th run is
    /// grown by the k-th factor about its own center of mass, as a
    /// MultiTransform does with a Scaled after another transformation;
    /// `target` is then what that pattern was built on, not the pattern.
    public struct ScaledPattern: Codable, Hashable, Sendable {
        public var target: UUID
        public var sources: [UUID]
        /// How many times larger the last is than the original.
        public var factor = 2.0
        /// How many, counting the original.
        public var count = 2
        /// The whole solid it is on is repeated, about its own center of
        /// mass, rather than features of it, and `sources` is empty.
        public var isWholeSolid = false
        /// A pattern of bodies: of the body `target` is in, as that body
        /// ends up, standing beside it in its part rather than in its
        /// braces. Its solid is the copies alone, and the body is left as
        /// it is, so that with it suppressed only the body is there. Of the
        /// whole solid only (PatternBodies.swift).
        public var isApart = false

        public init(target: UUID, sources: [UUID]) {
            self.target = target
            self.sources = sources
        }

        /// How much larger the copy `index`, from 0 for the original, of
        /// `count` is.
        public func scale(_ index: Int) -> Double {
            count < 2 ? 1 : 1 + Double(index) * (factor - 1) / Double(count - 1)
        }
    }

    /// Somewhere light comes from, for following it through the model: a
    /// point that sends a cone of rays, a beam of parallel ones, or a
    /// bar's wide and narrow fan, as a laser diode's stripe sends it, along
    /// the Z of where it is placed.
    public struct LightSource: Codable, Hashable, Sendable {
        public enum Shape: String, CaseIterable, Codable, Sendable, Identifiable {
            case point, beam, bar

            public var id: String { rawValue }
            public var title: String {
                switch self {
                case .point: "Point"
                case .beam: "Beam"
                case .bar: "Bar"
                }
            }
        }

        /// How its rays are spread through its light. Each carries as much
        /// of it as any other, whichever it is.
        public enum Pattern: String, CaseIterable, Codable, Sendable, Identifiable {
            /// In rings about the middle, and a bar's in a grid.
            case regular
            /// Scattered with neither gaps nor clumps.
            case even
            /// Each by chance, as light itself falls (`seed`).
            case random

            public var id: String { rawValue }
            public var title: String {
                switch self {
                case .regular: "Regular"
                case .even: "Even"
                case .random: "Random"
                }
            }
        }

        /// The most rays a field gives it: more are traced where a document
        /// says so.
        public static let mostRays = 20_000
        /// `slowOrder` of a single mode, and of the many of a wide stripe.
        public static let singleMode = 2.0, multimode = 4.0
        public static let slowOrders = 2.0...20.0
        /// The most stripes a field gives a bar.
        public static let mostEmitters = 1000

        public var placement = Placement.identity
        public var shape = Shape.point
        /// For a point: the angle between the middle of its cone and the
        /// edge, in degrees.
        public var halfAngle = 10.0
        /// For a point: whether its cone is opened just wide enough to fill
        /// the first lens on its axis, in place of `halfAngle`.
        public var fillsLens = false
        /// For a beam: its radius.
        public var radius = 5.0
        /// For a bar: how wide its light is across its fast axis, the X of
        /// where it is placed, in degrees. The full width at half the
        /// maximum of a Gaussian, as a datasheet gives a far field.
        public var fastAngle = 30.0
        /// For a bar: the same across its slow axis, the Y.
        public var slowAngle = 8.0
        /// For a bar: how flat-topped its light is across its slow axis, the
        /// order of a super-Gaussian of that width. 2 is the Gaussian of a
        /// single mode. A wide stripe shines in many modes at once, whose
        /// light together is even across the middle and steep at its sides:
        /// about 4, and more the nearer it comes to a top hat.
        public var slowOrder = LightSource.multimode
        /// For a bar: how wide the stripe its light leaves is, along its
        /// slow axis: 0 is a point. Its light is even along it.
        public var stripe = 0.0
        /// For a bar: how many stripes stand in a row along its slow axis,
        /// the row's middle where it is placed, and how far each is from the
        /// next, middle to middle.
        public var emitters = 1
        public var pitch = 0.5
        /// How many rays to send at each wavelength, at least.
        public var rays = 127
        public var pattern = Pattern.regular
        /// Which of the random patterns: the same one gives the same rays.
        public var seed = 1
        /// In nanometers, the first being the one figures are quoted at.
        /// 587.6 is the yellow helium line glass is quoted at; 486.1 and
        /// 656.3, the blue and red hydrogen lines, bound what the eye sees
        /// best and show a lens's color.
        public var wavelengths = [587.6]
        /// The refractive index of what the parts stand in: air, near enough 1.
        public var surroundingIndex = 1.0
        public init() {}

        /// The wavelength figures are quoted at: the first.
        public var wavelength: Double {
            get { wavelengths.first ?? 587.6 }
            set { if wavelengths.isEmpty { wavelengths = [newValue] } else { wavelengths[0] = newValue } }
        }
    }

    /// A flat rectangle that catches light: its middle where it is placed,
    /// facing along its Z. It is not a solid and stops nothing but the rays.
    public struct Detector: Codable, Hashable, Sendable {
        public var placement = Placement.identity
        public var width = 20.0
        public var height = 20.0
        /// Whether it moves itself along the way it faces to where the spot
        /// is smallest: to the first-order image, then to the least RMS
        /// radius of the rays traced.
        public var followsFocus = false
        public init() {}
    }

    /// One face of a lens, as a data sheet gives it: how far it stands along
    /// the axis from its vertex at a height h,
    ///
    ///     z = h²/R / (1 + √(1 − (1 + k) h²/R²)) + A₄h⁴ + A₆h⁶ + … + A₁₆h¹⁶
    ///
    /// with R the radius, k the conic constant and A the aspheric terms: a
    /// sphere where the last two are nothing. In a cylinder lens the same
    /// curve is drawn across it and swept along it.
    public struct LensFace: Codable, Hashable, Sendable {
        /// Of its curve at the vertex, positive where its center is past
        /// the face along the axis; 0 is flat.
        public var radius = 0.0
        /// 0 is a circle, −1 a parabola, less a hyperbola, and between them
        /// or above an ellipse.
        public var conic = 0.0
        /// What h⁴, h⁶ and so on are times, in millimeters: at most
        /// `mostTerms`.
        public var aspheric: [Double] = []

        /// As far as h¹⁶, which is as far as data sheets go.
        public static let mostTerms = 7

        /// What a term is called: `Front Term 4` is what h⁴ is times.
        public static func termTitle(_ face: String, _ index: Int) -> String { "\(face) Term \(2 * index + 4)" }

        public init(radius: Double = 0, conic: Double = 0, aspheric: [Double] = []) {
            self.radius = radius
            self.conic = conic
            self.aspheric = aspheric
        }
    }

    /// A round lens with a spherical or aspheric face at each end: its front vertex
    /// where it is placed, its axis along the Z of that, light meant to
    /// come along +Z. A radius is positive when its center of curvature is
    /// ahead of the face (+Z), so a biconvex lens has a positive front and a
    /// negative back; 0 is flat. Of N-BK7 unless it says otherwise.
    public struct Lens: Codable, Hashable, Sendable {
        public var placement = Placement.identity
        public var front = LensFace(radius: 51.5)
        public var back = LensFace(radius: -51.5)
        /// Along the axis, vertex to vertex.
        public var thickness = 5.3
        public var diameter = 25.4
        public init() {}
    }

    /// A lens curved one way only: a block of glass whose faces along the
    /// light are flat or parts of cylinders, so that it focuses to a line.
    /// Its front face's middle is where it is placed and its axis along the
    /// Z of that, its radii signed as a `Lens`'s are. Of N-BK7 unless it
    /// says otherwise.
    public struct CylinderLens: Codable, Hashable, Sendable {
        /// Which of its own axes its cylinders run along. It bends light
        /// across the other.
        public enum Along: String, CaseIterable, Codable, Sendable, Identifiable {
            case x = "X", y = "Y"

            public var id: String { rawValue }
        }

        public var placement = Placement.identity
        public var front = LensFace()
        public var back = LensFace()
        /// Along the light, through the middle.
        public var thickness = 4.0
        /// Across the curve.
        public var height = 10.0
        /// Along the cylinder.
        public var length = 12.0
        public var along = Along.y
        public init() {}

        /// The one there is to begin with: flat to the light, and convex behind.
        public static var planoConvex: Self {
            var lens = Self()
            lens.back.radius = -20
            return lens
        }
    }

    /// A sheet to bend: a sketch's closed outlines given a thickness. It is
    /// a plate and nothing more to the kernel; what makes it sheet metal is
    /// what is done to it next.
    public struct Sheet: Codable, Hashable, Sendable {
        public var sketch: UUID
        public var thickness = 1.0
        /// Against the sketch's normal rather than along it.
        public var isReversed = false
        /// Half to each side of the sketch plane.
        public var isSymmetric = false

        public init(sketch: UUID, thickness: Double = 1) {
            self.sketch = sketch
            self.thickness = thickness
        }
    }

    /// A flange bent up along an edge of a sheet: a bend, and past it a
    /// flat wall.
    public struct Bend: Codable, Hashable, Sendable {
        /// Where the bend starts against the edge, as the SheetMetal
        /// add-on's Bend Type says.
        public enum Position: String, CaseIterable, Codable, Sendable, Identifiable {
            /// At the edge: the whole of the bend is outside the sheet.
            case outside
            /// Set back by the thickness and the radius: a wall at a right
            /// angle has its outer face where the edge was.
            case inside
            /// Set back by the radius: a wall at a right angle has its inner
            /// face where the edge was, and its thickness outside.
            case thicknessOutside
            /// Past the edge by `offset`, over a strip of sheet added for it,
            /// or back from it where that is negative.
            case offset

            public var id: String { rawValue }
            public var title: String {
                switch self {
                case .outside: "Material Outside"
                case .inside: "Material Inside"
                case .thicknessOutside: "Thickness Outside"
                case .offset: "Offset"
                }
            }
            /// What the kernel calls it.
            var kernel: String { self == .thicknessOutside ? "thickness_outside" : rawValue }
        }

        /// What a wall's length is measured to, as the add-on's Length Spec
        /// says. Each but the leg takes in some of the bend.
        public enum LengthTo: String, CaseIterable, Codable, Sendable, Identifiable {
            /// The flat of the wall alone.
            case leg
            /// Where the outer faces of the sheet and the wall would meet.
            case outerSharp
            /// Where their inner faces would meet.
            case innerSharp
            /// The outside of the bend: the radius and the thickness past
            /// the leg from a right angle on, and the outer sharp below.
            case tangent

            public var id: String { rawValue }
            public var title: String {
                switch self {
                case .leg: "Leg"
                case .outerSharp: "Outer Sharp"
                case .innerSharp: "Inner Sharp"
                case .tangent: "Tangent"
                }
            }
            /// What the kernel calls it.
            var kernel: String {
                switch self {
                case .leg: "leg"
                case .outerSharp: "outer_sharp"
                case .innerSharp: "inner_sharp"
                case .tangent: "tangent"
                }
            }
        }

        /// How a relief ends, deepest into the sheet, as the add-on's
        /// Relief Type says.
        public enum ReliefShape: String, CaseIterable, Codable, Sendable, Identifiable {
            /// Square across.
            case rectangle
            /// A half circle as wide as the relief, or where it is too
            /// shallow for one, the arc through its corners.
            case round

            public var id: String { rawValue }
            public var title: String { self == .rectangle ? "Rectangle" : "Round" }
        }

        public var target: UUID
        /// Where the sheet's face meets the face that is its thickness.
        public var edge: EdgeReference
        /// Degrees. The flange comes up on the side of the sheet's face the
        /// edge is on; a negative angle bends it down on the other.
        public var angle = 90.0
        /// Of the inside of the bend. With none the bend is sharp: a wedge
        /// of the sheet's thickness round the line its inside comes to.
        public var radius = 1.0
        /// Of the flat wall past the bend, measured to what `lengthTo` says.
        public var length = 10.0
        public var lengthTo = LengthTo.leg
        /// Where the bend starts against the edge.
        public var position = Position.outside
        /// With the position `.offset`: how far past the edge the bend
        /// starts, or back from it where negative.
        public var offset = 0.0
        /// How far in from each end of the edge the bend starts. The ends
        /// are in the order the edge runs counterclockwise round the sheet's
        /// face, seen from outside.
        public var gapStart = 0.0
        public var gapEnd = 0.0
        /// How far past each end of the bend the wall runs.
        public var extendStart = 0.0
        public var extendEnd = 0.0
        /// The slot cut into the sheet beside each end of the bend, in its
        /// gap, where the gap is wider than `reliefLeastGap`: as wide along
        /// the edge as `reliefWidth`, out from the bend's end, and as deep
        /// into the sheet as `reliefDepth`, from where the bend starts. With
        /// no width or no depth there is none. Set back from the edge, the
        /// sheet is also cut back past the bend by as much as a relief is
        /// wide, as the add-on cuts it.
        public var reliefShape = ReliefShape.rectangle
        public var reliefWidth = 0.0
        public var reliefDepth = 0.0
        /// Where set, the relief's width and depth are each this many times
        /// the sheet's thickness instead.
        public var reliefFactor: Double?
        public var reliefLeastGap = 1.0
        /// Degrees: how far each end of the wall's flat is turned in from
        /// square to the edge, about its corner at the bend, so that the wall
        /// narrows as it runs out (or widens, where negative); no more than
        /// 80. The bend stays square.
        public var miterStart = 0.0
        public var miterEnd = 0.0

        public init(target: UUID, edge: EdgeReference) {
            self.target = target
            self.edge = edge
        }
    }

    /// A bent sheet laid flat: a solid of its own, beside the sheet, which
    /// it measures and leaves as it is.
    public struct Unfold: Codable, Hashable, Sendable {
        /// The flat face that stays where it is. The sheet is the solid
        /// the face is on.
        public var face: FaceReference
        /// How far through the thickness, from the inside of a bend, the
        /// line lies that neither stretches nor shrinks.
        public var kFactor = 0.5

        public init(face: FaceReference, kFactor: Double = 0.5) {
            self.face = face
            self.kFactor = kFactor
        }
    }

    /// Solids read from a STEP file, which the document then carries.
    public struct StepImport: Codable, Hashable, Sendable {
        public var text: String
        /// The solid this one is in place of, when it is a shape that stands
        /// in for a feature that could not be rebuilt: what that feature
        /// changed. It is used up as the feature would have used it, and is
        /// not built from: the shape stands whether or not that built.
        public var replacing: UUID?
        /// The one solid of the file it is, where the file is several and
        /// each is a feature of its own: what `Kernel.stepPieces` tells it
        /// from the others by. Nil for every solid of the file.
        public var piece: String?
        /// The sketches the feature it stands in for was made from, where
        /// it is one: listed under it, so that they can be found and opened,
        /// as they would be under the feature. Not built from.
        public var madeFrom: [UUID] = []
        public init(text: String, replacing: UUID? = nil, piece: String? = nil, madeFrom: [UUID] = []) {
            self.text = text
            self.replacing = replacing
            self.piece = piece
            self.madeFrom = madeFrom
        }
    }
}

extension Feature {
    public var isSketch: Bool {
        if case .sketch = kind { true } else { false }
    }

    /// Whether it is drawn, by what it says of itself: not hidden, and,
    /// where something is built from it (`used`), a sketch kept shown. A
    /// solid built on is in what was built from it, and is not drawn again.
    public func isDrawn(used: Bool) -> Bool {
        !isHidden && (!used || (isSketch && isShown))
    }

    /// A binder: what another feature made, referred to here, which is no
    /// solid of its own to draw or build on.
    /// A Mirrored or a pattern: features done again, whose copies a later
    /// pattern can repeat in turn.
    public var isPattern: Bool {
        switch kind {
        case .mirrored, .linearPattern, .polarPattern, .scaledPattern: true
        default: false
        }
    }

    public var isBinder: Bool {
        if case .binder = kind { true } else { false }
    }

    /// A body with nothing made in it yet. It is a body all the same: it is
    /// listed, named and made active as one, and a sketch is drawn in it
    /// (`inBody`). It builds nothing. The first solid made for it is the
    /// body from then on, and this is gone (`DocumentContents.fillEmptyBodies`):
    /// a body with a solid is its first solid and what is built onto that,
    /// as it always was.
    public struct EmptyBody: Codable, Hashable, Sendable {
        public init() {}
    }

    public var isEmptyBody: Bool {
        if case .emptyBody = kind { true } else { false }
    }

    /// A part: what holds bodies and other parts, and is no solid.
    public var isPart: Bool {
        if case .part = kind { true } else { false }
    }

    /// An instance: a body or a part shown again, and no solid of its own.
    public var isInstance: Bool {
        if case .instance = kind { true } else { false }
    }

    /// A lens, round or cylindrical: glass unless it says otherwise.
    public var isLens: Bool {
        switch kind {
        case .lens, .cylinderLens: true
        default: false
        }
    }

    /// A light source or a detector: something for following light with,
    /// which makes no solid.
    public var isOptical: Bool {
        switch kind {
        case .source, .detector: true
        default: false
        }
    }

    /// Whether what it names by a feature is that feature's whole body, as
    /// the body ends up: a study and what it is solved with, a decal, an
    /// instance. It builds onto none of it.
    var isOfWholeBodies: Bool { isStudy || isDecal || isInstance }

    /// The one solid it changes, which a suppressed feature passes through.
    public var target: UUID? {
        switch kind {
        case let .extrude(extrude): extrude.operation == .new ? nil : extrude.target
        case let .revolve(revolve): revolve.operation == .new ? nil : revolve.target
        case let .helix(helix): helix.operation == .new ? nil : helix.target
        case let .hole(hole): hole.target
        case let .thread(thread): thread.target
        case let .boolean(boolean): boolean.target
        case let .fillet(blend), let .chamfer(blend): blend.target
        case let .shell(shell): shell.target
        case let .defeature(defeature): defeature.target
        case let .offset(offset): offset.target
        case let .moveFaces(moveFaces): moveFaces.target
        case let .fullRound(fullRound): fullRound.target
        case let .draft(draft): draft.target
        case let .surface(surface): surface.target
        case let .sweep(sweep): sweep.operation == .new ? nil : sweep.target
        case let .loft(loft): loft.operation == .new ? nil : loft.target
        case let .move(move): move.target
        // A pattern of bodies builds onto nothing: it stands beside the
        // body it repeats (`repeatedBody`).
        case let .mirror(mirror): mirror.isApart ? nil : mirror.target
        case let .mirrored(mirrored): mirrored.target
        case let .linearPattern(pattern): pattern.isApart ? nil : pattern.target
        case let .polarPattern(pattern): pattern.isApart ? nil : pattern.target
        case let .scaledPattern(pattern): pattern.isApart ? nil : pattern.target
        case let .step(step): step.replacing
        case let .bend(bend): bend.target
        default: nil
        }
    }

    /// As it is with a solid of its own to start, built onto nothing: nil
    /// for what cannot be, which changes a solid or takes from one.
    public var startsOwnSolid: Feature? {
        var own = self
        switch kind {
        case var .extrude(extrude):
            guard extrude.operation != .cut else { return nil }
            extrude.operation = .new
            extrude.target = nil
            own.kind = .extrude(extrude)
        case var .revolve(revolve):
            guard revolve.operation != .cut else { return nil }
            revolve.operation = .new
            revolve.target = nil
            own.kind = .revolve(revolve)
        case var .helix(helix):
            guard helix.operation != .cut else { return nil }
            helix.operation = .new
            helix.target = nil
            own.kind = .helix(helix)
        case var .sweep(sweep):
            guard sweep.operation != .cut else { return nil }
            sweep.operation = .new
            sweep.target = nil
            own.kind = .sweep(sweep)
        case var .loft(loft):
            guard loft.operation != .cut else { return nil }
            loft.operation = .new
            loft.target = nil
            own.kind = .loft(loft)
        default:
            guard target == nil else { return nil }
        }
        return own
    }

    /// The sketches a solid is swept from: its profile, its path, its
    /// sections.
    public var profileSketches: [UUID] {
        switch kind {
        case let .extrude(extrude): [extrude.sketch]
        case let .revolve(revolve): [revolve.sketch]
        case let .helix(helix): [helix.sketch]
        case let .sweep(sweep): [sweep.profile, sweep.path]
        case let .loft(loft): loft.sections
        case let .sheet(sheet): [sheet.sketch]
        default: []
        }
    }

    /// The sketch a profile feature sweeps and the regions of it it uses;
    /// nil for any other feature.
    public var profile: (sketch: UUID, regions: [SketchRegionID])? {
        switch kind {
        case let .extrude(extrude): (extrude.sketch, extrude.regions)
        case let .revolve(revolve): (revolve.sketch, revolve.regions)
        case let .helix(helix): (helix.sketch, helix.regions)
        case let .sweep(sweep): (sweep.profile, sweep.regions)
        default: nil
        }
    }

    /// Every earlier feature it is built from, the datums it uses last.
    public var inputs: [UUID] { builtFrom + datumInputs }

    /// Every earlier feature it is built from but the datums it uses.
    private var builtFrom: [UUID] {
        switch kind {
        case let .extrude(extrude): [extrude.sketch] + (target.map { [$0] } ?? [])
        case let .revolve(revolve): [revolve.sketch] + (target.map { [$0] } ?? [])
        case let .helix(helix): [helix.sketch] + (target.map { [$0] } ?? [])
        case let .hole(hole): [hole.sketch, hole.target]
        case let .sweep(sweep): [sweep.profile, sweep.path] + (target.map { [$0] } ?? [])
        case let .loft(loft): loft.sections + (target.map { [$0] } ?? [])
        case let .boolean(boolean): [boolean.target] + boolean.tools
        case let .mirrored(mirrored): [mirrored.target] + mirrored.sources
        // A pattern of bodies reads the body as it ends up and leaves it
        // as it is (`repeatedBody`): it is built from none of it.
        case let .linearPattern(pattern): (pattern.isApart ? [] : [pattern.target]) + pattern.sources
        case let .polarPattern(pattern): (pattern.isApart ? [] : [pattern.target]) + pattern.sources
        case let .scaledPattern(pattern): (pattern.isApart ? [] : [pattern.target]) + pattern.sources
        case let .sheet(sheet): [sheet.sketch]
        case let .binder(binder): [binder.source]
        // Built from the solid, which it leaves as it is.
        case let .thicken(thicken): [thicken.target]
        default: target.map { [$0] } ?? []
        }
    }

    /// The name of a feature whose solid it measures to without building on
    /// it: for an extrusion up to a face that makes a solid of its own, the
    /// feature the face is named after. The evaluator follows that solid
    /// through what has been done to it since, and leaves it in the model.
    public var faceSource: String? {
        // A fastener sits on an edge of a solid that stays, or in the
        // holes a Hole feature drilled in one.
        if case let .fastener(fastener) = kind { return fastener.seat?.solid ?? fastener.holes?.hole }
        // A sheet laid flat is measured from the sheet, which stays.
        if case let .unfold(unfold) = kind { return unfold.face.name.contains(".") ? unfold.face.source : nil }
        // A face of a binder's solid is on that solid, whatever the feature
        // builds on.
        if case let .revolve(revolve) = kind {
            guard case let .face(face) = revolve.upTo, face.name.contains("."),
                  revolve.operation == .new || face.isBound
            else { return nil }
            return face.source
        }
        guard case let .extrude(extrude) = kind, case let .toFace(face) = extrude.extent, face.name.contains("."),
              extrude.operation == .new || face.isBound
        else { return nil }
        return face.source
    }

    /// The name of the feature the face an extrusion starts at is named
    /// after: its solid is looked at where it has got to by then, as a
    /// sketch's face is, and left as it is.
    public var startSource: String? {
        guard case let .extrude(extrude) = kind, let face = extrude.startFace, face.name.contains(".") else { return nil }
        return face.source
    }

    /// The name of the feature the face an extrusion's second side goes up
    /// to is named after: found as the face it starts at is.
    public var behindSource: String? {
        guard case let .extrude(extrude) = kind, case let .toFace(face)? = extrude.extentBehind,
              face.name.contains(".") else { return nil }
        return face.source
    }

    /// The face a sketch is attached to, when this is one that is.
    public var attachment: Sketch.Attachment? {
        guard case let .sketch(sketch) = kind else { return nil }
        return sketch.attachment
    }

    /// What it uses up other than the solid it changes: a sketch, a
    /// boolean's tools. Not the features a pattern repeats, which stay where
    /// they are in their body.
    public var tools: [UUID] {
        switch kind {
        case .mirror, .mirrored, .linearPattern, .polarPattern, .scaledPattern, .binder, .thicken: return []
        // A stored shape is built from nothing, but has what the feature it
        // stands in for was made from under it all the same.
        case let .step(step): return step.madeFrom
        default: return builtFrom.filter { $0 != target }
        }
    }

    public var kindTitle: String {
        switch kind {
        case .box: "Box"
        case .cylinder: "Cylinder"
        case .sphere: "Sphere"
        case .cone: "Cone"
        case .torus: "Torus"
        case .wedge: "Wedge"
        case .ellipsoid: "Ellipsoid"
        case let .polyhedron(solid): solid.shape.title
        case let .fastener(fastener): (try? fastener.resolved().0.noun) ?? "Fastener"
        case .sketch: "Sketch"
        case let .extrude(extrude): extrude.operation == .cut ? "Pocket" : "Pad"
        case let .revolve(revolve): revolve.operation == .cut ? "Groove" : "Revolution"
        case let .helix(helix): helix.operation == .cut ? "Subtractive Helix" : "Helix"
        case .hole: "Hole"
        case .thread: "Thread"
        case let .boolean(boolean): boolean.operation.title
        case .fillet: "Fillet"
        case .chamfer: "Chamfer"
        case .shell: "Shell"
        case .defeature: "Defeature"
        case .offset: "Offset"
        case .thicken: "Thicken"
        case .moveFaces: "Move Faces"
        case .fullRound: "Full Round"
        case .draft: "Draft"
        case .surface: "Surface Finish"
        case .sweep: "Sweep"
        case .loft: "Loft"
        case .move: "Move"
        case .binder: "Binder"
        case .mirror: "Mirror"
        case .mirrored: "Mirrored"
        case .linearPattern: "Linear Pattern"
        case .polarPattern: "Circular Pattern"
        case .scaledPattern: "Scaled Pattern"
        case .step: "STEP Import"
        case let .mesh(mesh): "\(mesh.format.title) Import"
        case .sheet: "Sheet"
        case .bend: "Bend"
        case .unfold: "Unfold"
        case .source: "Light Source"
        case .detector: "Detector"
        case .lens: "Lens"
        case .cylinderLens: "Cylinder Lens"
        case .thermal: "Thermal Study"
        case .heat: "Heat"
        case let .structural(structural): structural.title
        case .decal: "Decal"
        case let .note(note): note.isCaveat ? "Caveat" : "Note"
        case .emptyBody: "Body"
        case .part: "Part"
        case .instance: "Instance"
        case let .datum(datum): datum.kind.title
        case let .mate(mate): mate.kind.isBetweenTwo ? "\(mate.kind.title) Mate" : mate.kind.title
        }
    }

    /// What it is drawn with in the list of features and the menus: a
    /// system symbol, or one of Dimensional's own (Symbol.swift).
    public var symbolName: Symbol {
        switch kind {
        case .box: "cube"
        case .cylinder: "cylinder"
        case .sphere: .sphere
        case .cone: "cone"
        case .torus: "torus"
        case .wedge: .wedge
        case .ellipsoid: .ellipsoid
        case let .polyhedron(solid): Symbol(catalog: solid.shape.rawValue)
        case let .fastener(fastener): fastener.symbol
        case .sketch: .sketch
        case let .extrude(extrude): extrude.operation == .cut ? .pocket : .pad
        case let .revolve(revolve): revolve.operation == .cut ? .groove : .revolution
        case .helix: .helix
        case .hole: .hole
        case .thread: .helix
        case let .boolean(boolean): boolean.operation.symbol
        case .fillet: .fillet
        case .chamfer: .chamfer
        case .shell: .shell
        case .defeature: "eraser"
        case .offset: "square.on.square.dashed"
        case .thicken: "square.stack.3d.up"
        case .moveFaces: "arrow.up.and.down.square"
        case .fullRound: "rectangle.roundedtop"
        case .draft: .draft
        case .surface: .surfaceFinish
        case .sweep: .sweep
        case .loft: .loft
        case .move: "move.3d"
        case .binder: "link"
        case .mirror: .mirror
        case .mirrored: .mirrored
        case .linearPattern: .linearPattern
        case .polarPattern: .polarPattern
        case .scaledPattern: "arrow.up.left.and.arrow.down.right"
        case .step: .stepImport
        case .mesh: "cube.transparent"
        case .sheet: .sheet
        case .bend: .bend
        case .unfold: .unfold
        case .source: "rays"
        case .detector: "viewfinder"
        case .lens: .lens
        case .cylinderLens: .cylinderLens
        case .thermal: "thermometer.medium"
        case .heat: "flame"
        case let .structural(structural): structural.symbol
        case .decal: .decal
        case let .note(note): note.isCaveat ? "exclamationmark.triangle" : "note.text"
        case .emptyBody: .body
        case .part: .part
        case .instance: .instance
        case let .datum(datum): datum.symbolName
        case let .mate(mate): mate.kind.symbolName
        }
    }
}

/// A Dimensional document as it is saved: the history, and nothing derived from it.
public struct DocumentContents: Hashable, Sendable {
    /// The version of the text of Script/, which is Cadmium's: see
    /// `Cadmium.version`. A document that says a later one was saved by a
    /// newer Dimensional, and is not read.
    public static let currentFormat = Cadmium.version

    public var format = DocumentContents.currentFormat
    /// The unit its lengths are written and shown in: a number written
    /// without a unit is one of these, in every file of its text and in
    /// every field. The model is kept in millimeters whichever it is, and
    /// a calculation is worked out in them (see `Calculator.entry`), so
    /// changing it changes how the document is written and shown and
    /// nothing it makes. Changed with `setLengthUnit`.
    public internal(set) var lengthUnit = LengthUnit.millimeter
    public var features: [Feature] = []
    /// Sheets with views of the model on them: see Drawing/Drawing.swift.
    public var drawings: [Drawing] = []
    /// Named values, as Calcium text: `peg diameter = 5 mm`, a line each,
    /// with whatever is written around them. See Values.swift.
    public var values = ""
    /// What the document exports, and when: said in its text, `export(step)`
    /// and the like. See Exports.swift.
    public var exports = ExportSettings()
    /// Its bills of materials, and what is said of the items they count:
    /// said in its text too. See BillOfMaterials.swift.
    public var boms = BOMSettings()
    /// The materials of its own, which the app has not got: each a file
    /// in the package's `Materials` folder. Changed with `setMaterials`,
    /// which keeps the solids made of them as they are. See
    /// DocumentMaterial.swift.
    public internal(set) var materials: [DocumentMaterial] = []
    /// Which file of the package each thing was read from, where that is
    /// not where its kind is put: see `DocumentLayout`.
    public var layout = DocumentLayout()
    /// The names of features and drawings deleted while the document has
    /// been open. None is given out again: a fillet that names `Pocket.e1`
    /// must not find a face on some later pocket that happened to be
    /// called `Pocket` too. They are not saved; what a saved document
    /// keeps out of use is the names it still refers to (`referredNames`).
    public var retired: Set<String> = []
    /// The features named where they were made, which may be named again
    /// for where they are written: see `settleNames`.
    public var provisional = ProvisionalNames()

    public init(features: [Feature] = []) {
        self.features = features
        nameFasteners()
    }

    /// Writes and shows the document in `unit` from here on. Nothing it
    /// makes moves or changes size: its numbers are written again in the
    /// new unit, and every calculation and value stays as it is written,
    /// meaning what it did. A drawing in the document's unit, which says
    /// none of its own, follows it; one in another keeps that.
    public mutating func setLengthUnit(_ unit: LengthUnit) {
        guard unit != lengthUnit else { return }
        for index in drawings.indices where drawings[index].units == lengthUnit {
            drawings[index].units = unit
        }
        lengthUnit = unit
    }

    /// The document as one file of text, in UTF-8, with its imports inside
    /// it. A document is saved as a package of files: see `DocumentPackage`.
    public func encoded() throws -> Data {
        Data(script.utf8)
    }

    public init(data: Data) throws {
        guard let text = String(data: data, encoding: .utf8) else {
            throw KernelError("The document is not text.")
        }
        self = try DocumentContents(script: text)
    }

    public func feature(_ id: UUID?) -> Feature? {
        guard let id else { return nil }
        return features.first { $0.id == id }
    }

    /// The names in use, of features and of drawings.
    public var names: Set<String> {
        Set(features.map(\.name)).union(drawings.map(\.name))
    }

    /// The features that faces are named after wherever the document
    /// refers to a face: `Pocket` for a fillet's `Pocket.e1`. One that is
    /// no longer a feature is a reference left behind, and its name is
    /// not free while the reference is there.
    public var referredNames: Set<String> {
        Set(referredFaces.compactMap { face in face.firstIndex(of: ".").map { String(face[..<$0]) } })
    }

    /// Every face name the document refers to, as it is kept: `Pocket.e1`,
    /// in its features and in the dimensions of its drawings.
    var referredFaces: [String] {
        var found = [String]()
        for feature in features { found += feature.faceReferences }
        for drawing in drawings {
            for anchor in drawing.dimensions.flatMap(\.anchors) {
                switch anchor {
                case let .edge(edge): found += edge.a.allNames + edge.b.allNames
                case let .outline(face, _): found += face.allNames
                case let .vertex(vertex): found += vertex.allNames
                default: break
                }
            }
        }
        return found
    }

    /// Keeps the name of a deleted piece of a sketch out of use for as long
    /// as anything refers to it, as `referredNames` does a feature's: a
    /// chamfer left naming `Pad.e4` once the circle it was swept from is
    /// gone is told its edge is gone, rather than finding one on the next
    /// circle drawn. While a document is open a sketch gives no deleted
    /// piece's number again (`Feature.Sketch.nextTag`); that number is not
    /// saved, so a document read again gives none that is still referred
    /// to: not one a face swept from the sketch is named by, nor one a
    /// region of it or a pattern turning about it names.
    mutating func keepReferredPiecesOutOfUse() {
        let byID = Dictionary(features.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        /// The sketch a feature sweeps, through the binders it may be read through.
        func sketch(_ id: UUID) -> UUID? {
            var id = id
            for _ in 0..<64 {
                switch byID[id]?.kind {
                case .sketch?: return id
                case let .binder(binder)?: id = binder.source
                default: return nil
                }
            }
            return nil
        }
        var highest = [UUID: Int]()
        func note(_ number: Int, in sketch: UUID?) {
            guard let sketch else { return }
            highest[sketch] = max(highest[sketch] ?? -1, number)
        }
        var sweptFrom = [String: [UUID]]()
        for feature in features {
            sweptFrom[feature.name] = feature.profileSketches.compactMap(sketch)
            if let profile = feature.profile {
                for region in profile.regions {
                    region.names.compactMap(ScriptReader.drawnNumber).forEach { note($0, in: sketch(profile.sketch)) }
                }
            }
            if case let .polarPattern(pattern) = feature.kind, case let .sketch(id, piece)? = pattern.axisReference,
               let number = ScriptReader.drawnNumber(piece) {
                note(number, in: sketch(id))
            }
        }
        for face in referredFaces {
            guard let dot = face.lastIndex(of: "."), let sketches = sweptFrom[String(face[..<dot])] else { continue }
            guard let number = ScriptReader.drawnNumber(face[face.index(after: dot)...]) else { continue }
            for id in sketches { note(number, in: id) }
        }
        for index in features.indices {
            guard case var .sketch(sketch) = features[index].kind, let number = highest[features[index].id],
                  sketch.nextTag <= number else { continue }
            sketch.nextTag = number + 1
            features[index].kind = .sketch(sketch)
        }
    }

    /// A name nothing in the document is called, wherever it is written:
    /// no feature or drawing has it, none had it that was deleted while
    /// the document has been open, and no face is still referred to by it.
    /// `base`, or `base` with the first free number from 2: `Drawing 2`.
    ///
    /// A feature is named for where it is written, which may be `base`
    /// though another body has one (`freeName(_:in:_:apartFrom:)`); this is
    /// for a drawing, and for a feature not yet put anywhere.
    public func freeName(_ base: String) -> String {
        let kept = retired.union(referredNames)
        let taken = names.union(features.map(\.shortName)).union(kept).union(kept.map(Feature.shortName))
        return Self.numbered(base) { taken.contains($0) }
    }

    /// Retires every name `before` had in use that is in use no longer, so
    /// that nothing made later is given it. Undo, which puts the whole
    /// document back, brings the name back with its feature.
    public mutating func retireNames(goneSince before: DocumentContents) {
        retired.formUnion(before.names.union(before.retired).subtracting(names))
    }

    /// The features built, directly or not, from `id`.
    public func dependents(of id: UUID) -> Set<UUID> {
        var found = Set<UUID>()
        for feature in features where !found.contains(feature.id) {
            // A pattern of bodies is of the body it names, whose solid it
            // reads without being built from it.
            if feature.inputs.contains(where: { $0 == id || found.contains($0) })
                || feature.repeatedBody.map({ $0 == id || found.contains($0) }) == true {
                found.insert(feature.id)
            }
        }
        return found
    }
}

/// A file opened as a document: its history, and for an import what was said
/// about each thing in it.
public struct OpenedDocument: Sendable {
    public var contents: DocumentContents
    public var report: [FCStdImport.Entry] = []
    /// One line about an import, for the window to show.
    public var summary: String?
}

extension DocumentContents {
    /// Hides `ids`, or shows them if they are all hidden already. `used`
    /// are those something is built from: a sketch among them is as good
    /// as hidden until it is kept shown (`Feature.isShown`), and is hidden
    /// again by no longer being.
    public mutating func toggleShown(_ ids: Set<UUID>, used: Set<UUID>) {
        let chosen = features.indices.filter { ids.contains(features[$0].id) }
        func isUsedSketch(_ feature: Feature) -> Bool { feature.isSketch && used.contains(feature.id) }
        let shows = chosen.allSatisfy { !features[$0].isDrawn(used: isUsedSketch(features[$0])) }
        for index in chosen {
            if isUsedSketch(features[index]) {
                features[index].isShown = shows
                if shows { features[index].isHidden = false }
            } else {
                features[index].isHidden = !shows
            }
        }
    }
}

extension DocumentContents {
    /// Reads any file Dimensional opens: its own documents as they are, a FreeCAD
    /// document translated, a STEP file as one feature that carries it.
    public static func open(_ data: Data, fileExtension: String, name: String) throws -> OpenedDocument {
        switch fileExtension.lowercased() {
        case "fcstd":
            let imported = try FCStdImport(data: data)
            // A part's statements together, as a document made here has
            // them. Only once the import is done: its sketches are put on
            // their faces last, by where each comes in FreeCAD's order.
            return OpenedDocument(
                contents: imported.contents.inBodyOrder().inPartOrder(), report: imported.report, summary: imported.summary
            )
        case "step", "stp", "p21":
            guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
                throw KernelError("The STEP file is not text.")
            }
            return OpenedDocument(contents: stepImport(text, name: name), summary: "Imported from STEP.")
        case "stl", "obj", "3mf":
            guard let format = MeshFileFormat(fileExtension: fileExtension) else { fallthrough }
            // Read once now, so that a file that is no solid is said at
            // once rather than as a feature that does not build.
            let mesh = try MeshTriangles.read(data, as: format)
            let faces = try MeshFaces(mesh, scale: mesh.unit ?? 1)
            var contents = DocumentContents()
            contents.add(.mesh(Feature.MeshImport(data: data, format: format)), named: name.isEmpty ? "Import" : name)
            return OpenedDocument(
                contents: contents,
                summary: "Imported from \(format.title): \(mesh.triangles.count.formatted()) triangles, \(faces.faces.count.formatted()) faces."
            )
        default:
            return OpenedDocument(contents: try DocumentContents(data: data))
        }
    }
}

extension DocumentContents {
    /// STEP `text` as a document, `name` being what the file is called: a
    /// part of that name holding a feature for each solid of the file, as
    /// another system shows an assembly, each named for its part of it and
    /// drawn in its own color. A file of one solid, or one that does not
    /// read, is one feature that carries the whole of it.
    static func stepImport(_ text: String, name: String) -> DocumentContents {
        var contents = DocumentContents()
        let pieces = (try? Kernel.stepPieces(text)) ?? []
        guard pieces.count > 1 else {
            contents.add(.step(Feature.StepImport(text: text)), named: name.isEmpty ? "Import" : name)
            return contents
        }
        let part = contents.add(.part(Feature.Part()), named: name.isEmpty ? "Import" : name)
        for (index, piece) in pieces.enumerated() {
            let label = piece.label ?? "\(name) \(index + 1)"
            contents.add(.step(Feature.StepImport(text: text, piece: piece.piece)), named: label)
            contents.features[contents.features.count - 1].container = part.id
        }
        return contents
    }
}

// MARK: Editing

extension DocumentContents {
    /// Adds a feature at the end of the history, called `base`, or that
    /// with a number where something beside it is called it.
    @discardableResult
    public mutating func add(_ kind: Feature.Kind, named base: String) -> Feature {
        let name = Self.kernelName(freeName(Feature.cleanName(base)), taken: names)
        var feature = Feature(name: name, kind: kind)
        // What is made from something in a part, and not onto a solid, is
        // in that part with it: a pad that starts a body is in its
        // sketch's coordinates. What is built onto a solid is where the
        // solid is, and says nothing of its own.
        if feature.target == nil, let first = feature.inputs.first, let home = partOf[first] {
            feature.container = home
        }
        features.append(feature)
        // Named for the body or the part it is written in, as far as that
        // is known yet, and again once whoever made it has put it there.
        provisional.bases[feature.id] = base
        settleNames(of: [feature.id])
        return features[features.count - 1]
    }

    /// Puts into the part `part` what this history has that `before` had
    /// not and that starts something of its own: a sketch, a primitive, an
    /// import, a light. In the part's coordinates, as it was given. What
    /// already says where it is, or follows what it is built from, is left;
    /// so is a part, which is put where it is wanted when it is made, and
    /// an instance, which is put beside what it shows: one of the active
    /// part itself is beside that part, not in it, where it would be
    /// showing what it is in.
    public mutating func adopt(into part: UUID?, since before: DocumentContents) {
        guard let part, feature(part)?.isPart == true else { return }
        let old = Set(before.features.map(\.id))
        let partOf = self.partOf
        for index in features.indices where !old.contains(features[index].id) {
            let feature = features[index]
            guard feature.container == nil, partOf[feature.id] == nil, feature.inputs.isEmpty else { continue }
            switch feature.kind {
            case .part, .instance, .thermal, .heat, .structural, .decal: continue
            default: features[index].container = part
            }
        }
    }

    /// Takes features out of the history.
    ///
    /// One that changes a solid — a fillet, a pocket, a move — comes out of
    /// the chain: whatever was built on it is built on the solid before it
    /// instead. One that makes something from nothing takes with it everything
    /// built from it, since that would have nothing left to work on.
    public mutating func remove(_ ids: Set<UUID>) {
        let before = self
        // A study takes with it what it is solved with, which is written
        // in its braces.
        let ids = ids.union(conditions(deletedWith: ids))
        defer { retireNames(goneSince: before) }
        // Where each part that is going was itself, followed out through
        // any others going with it.
        var homes = [UUID: UUID]()
        for feature in features where feature.isPart && ids.contains(feature.id) {
            var home = feature.container
            while let next = home, ids.contains(next) { home = self.feature(next)?.container }
            if let home { homes[feature.id] = home }
        }
        // What is in a part that is going stays where it stands, in
        // whatever part that one was in.
        let partOf = self.partOf
        for part in features.filter({ $0.isPart && ids.contains($0.id) }).map(\.id) {
            var outer = partOf[part]
            while let next = outer, ids.contains(next) { outer = partOf[next] }
            let held = Set(features.lazy.filter { partOf[$0.id] == part && !ids.contains($0.id) }.map(\.id))
            if !held.isEmpty { move(held, into: outer) }
        }
        // What is built on a datum that goes lets go of it rather than
        // going with it.
        letGoOfDatums(ids)
        var doomed = Set<UUID>()
        var rewired = [UUID: UUID]()
        for feature in features where ids.contains(feature.id) {
            doomed.insert(feature.id)
            if let target = feature.target {
                rewired[feature.id] = target
            } else {
                doomed.formUnion(dependents(of: feature.id))
            }
        }
        // A mate holds nothing without both its ends: one that names a
        // thing or an instance that is going, or a face of a solid that
        // is, goes with it. A face of something only taken out of its
        // solid's history is looked for on what is left.
        let gone = doomed.subtracting(rewired.keys)
        let goneNames = Set(features.lazy.filter { gone.contains($0.id) }.map(\.name))
        for feature in features {
            guard let mate = feature.mate else { continue }
            if mate.things.contains(where: gone.contains) || mate.sources.contains(where: goneNames.contains) {
                doomed.insert(feature.id)
            }
        }
        func resolve(_ id: UUID) -> UUID {
            var current = id
            while let next = rewired[current] { current = next }
            return current
        }
        features.removeAll { doomed.contains($0.id) && rewired[$0.id] == nil }
        features.removeAll { rewired[$0.id] != nil }
        for index in features.indices where !features[index].isOfWholeBodies {
            features[index].replaceInputs(resolve)
        }
        // What was in a part that has gone is in whatever that part was in.
        let parts = Set(features.lazy.filter(\.isPart).map(\.id))
        for index in features.indices {
            guard let container = features[index].container, !parts.contains(container) else { continue }
            features[index].container = homes[container].flatMap { parts.contains($0) ? $0 : nil }
        }
        // A boolean left with a solid as its own tool has nothing to do.
        features.removeAll { feature in
            if case let .boolean(boolean) = feature.kind { return boolean.tools.isEmpty }
            return false
        }
        let left = Set(features.map(\.id))
        // What is said of a body whole stays on the body while anything of
        // it is left, whichever of its features it was said by.
        let chains = Dictionary(before.bodies.flatMap { body in body.features.map { ($0, body.features) } }) { first, _ in first }
        func resolveBody(_ id: UUID) -> UUID {
            guard !left.contains(id), let chain = chains[id], let at = chain.firstIndex(of: id) else { return id }
            return chain[..<at].last(where: left.contains) ?? chain[at...].first(where: left.contains) ?? id
        }
        for index in features.indices where features[index].isOfWholeBodies {
            features[index].replaceInputs(resolveBody)
        }
        // A fixture or a load is on what is left of what it was on, and a
        // study of what is left of the parts it was of: of everything
        // again, where none of them is.
        for index in features.indices {
            switch features[index].kind {
            case var .structural(.study(study)) where !study.parts.isEmpty:
                study.parts.removeAll { !left.contains($0) }
                features[index].kind = .structural(.study(study))
            case var .thermal(study) where !study.parts.isEmpty:
                study.parts.removeAll { !left.contains($0) }
                features[index].kind = .thermal(study)
            case var .heat(heat) where heat.on.contains(where: { left.contains($0.part) }):
                heat.on.removeAll { !left.contains($0.part) }
                features[index].kind = .heat(heat)
            default: break
            }
        }
        features.removeAll { feature in
            // A decal whose solid has gone has nothing to be on.
            if case let .decal(decal) = feature.kind { return !left.contains(decal.on) }
            // Nor a note in a body that has gone, which goes with it.
            if feature.isNote, let body = feature.inBody { return !left.contains(body) }
            // Nor heat, a fixture or a load none of whose parts is left
            // anything to act on, nor a contact one of whose two has gone.
            if case let .heat(heat) = feature.kind { return !heat.on.isEmpty && !heat.parts.contains(where: left.contains) }
            if case let .structural(structural) = feature.kind, structural.isOnParts {
                if case .contact = structural { return !structural.parts.allSatisfy(left.contains) }
                return !structural.parts.isEmpty && !structural.parts.contains(where: left.contains)
            }
            return false
        }
        for index in features.indices {
            guard case var .structural(structural) = features[index].kind, !structural.on.isEmpty else { continue }
            structural.on.removeAll { !left.contains($0.part) }
            features[index].kind = .structural(structural)
        }
        // Nor an instance of what has gone anything to show, nor then an
        // instance of that one.
        while true {
            let left = Set(features.map(\.id))
            let before = features.count
            features.removeAll { feature in
                if case let .instance(instance) = feature.kind { return !left.contains(instance.of) }
                // Nor a pattern of a body that has gone anything to repeat.
                if let body = feature.repeatedBody { return !left.contains(body) }
                return false
            }
            if features.count == before { break }
        }
        pruneDrawings(resolveBody)
    }

    /// Adds another document's history after this one's, renaming whatever
    /// would share a name, in the features and in the edges that refer to
    /// their faces.
    public mutating func merge(_ other: DocumentContents) {
        var renamed = [String: String]()
        var remapped = [UUID: UUID]()
        var incoming = other.features
        // The kernel's names are each one feature's: one that comes in
        // under a name taken here keeps what it is called and has another
        // number (`Extrude~2`). What it is called is settled below, for
        // where it comes to be written.
        var taken = Set(features.map(\.name)).union(retired).union(referredNames)
        for index in incoming.indices {
            let old = incoming[index].name
            let new = taken.contains(old) ? Self.kernelName(incoming[index].shortName, taken: taken) : old
            taken.insert(new)
            if new != old {
                renamed[old] = new
                incoming[index].name = new
            }
            // Ids are fresh per import, but the same file imported twice is not.
            if features.contains(where: { $0.id == incoming[index].id }) {
                let fresh = UUID()
                let stale = incoming[index].id
                incoming[index].id = fresh
                remapped[stale] = fresh
                for later in incoming.indices { incoming[later].replaceInputs { $0 == stale ? fresh : $0 } }
            }
        }
        let fix = Self.following(renamed: renamed, in: &incoming)
        features.append(contentsOf: incoming)
        // What it had retired stays retired here, for what came in may
        // still refer to it.
        retired.formUnion(other.retired)
        // Its drawings come with it, of the features as they are now known.
        for var drawing in other.drawings {
            drawing.name = freeName(drawing.name)
            if drawings.contains(where: { $0.id == drawing.id }) { drawing.id = UUID() }
            drawing.mapBodies { remapped[$0] ?? $0 }
            // And what its dimensions measure between, which is named by
            // the features too.
            drawing.follow(fix)
            drawings.append(drawing)
        }
        // What came in is called what it was, unless something written
        // beside it is: then it has the next number there.
        for feature in incoming {
            provisional.bases[feature.id] = Self.numberedBase(feature.shortName)
            provisional.kept.insert(feature.id)
        }
        settleNames(of: Set(incoming.map(\.id)))
        // Its values come with it, after this one's, when none of their
        // names is defined here already. When one is, the two would mean
        // different things by it, so what came in keeps its numbers and
        // lets the calculations on them go.
        guard !other.values.isEmpty else { return }
        if values.isEmpty {
            values = other.values
            return
        }
        let here = Set(valueReport().scopes[.document]?.names.map(\.name) ?? [])
        let there = other.valueReport().scopes[.document]?.names.map(\.name) ?? []
        if here.isDisjoint(with: there) {
            values += (values.hasSuffix("\n") ? "\n" : "\n\n") + other.values
            return
        }
        for index in features.indices.suffix(incoming.count) {
            features[index].formulas = [:]
            if case var .sketch(sketch) = features[index].kind {
                for position in sketch.constraints.indices { sketch.constraints[position].formula = nil }
                features[index].kind = .sketch(sketch)
            }
        }
    }
}

extension Feature {
    mutating func replaceInputs(_ map: (UUID) -> UUID) {
        inBody = inBody.map(map)
        inStudy = inStudy.map(map)
        switch kind {
        case var .extrude(extrude):
            extrude.sketch = map(extrude.sketch)
            extrude.target = extrude.target.map(map)
            kind = .extrude(extrude)
        case var .revolve(revolve):
            revolve.sketch = map(revolve.sketch)
            revolve.target = revolve.target.map(map)
            kind = .revolve(revolve)
        case var .helix(helix):
            helix.sketch = map(helix.sketch)
            helix.target = helix.target.map(map)
            kind = .helix(helix)
        case var .boolean(boolean):
            boolean.target = map(boolean.target)
            boolean.tools = boolean.tools.map(map).filter { $0 != boolean.target }
            kind = .boolean(boolean)
        case var .fillet(blend):
            blend.target = map(blend.target)
            kind = .fillet(blend)
        case var .chamfer(blend):
            blend.target = map(blend.target)
            kind = .chamfer(blend)
        case var .shell(shell):
            shell.target = map(shell.target)
            kind = .shell(shell)
        case var .defeature(defeature):
            defeature.target = map(defeature.target)
            kind = .defeature(defeature)
        case var .offset(offset):
            offset.target = map(offset.target)
            kind = .offset(offset)
        case var .thicken(thicken):
            thicken.target = map(thicken.target)
            kind = .thicken(thicken)
        case var .moveFaces(moveFaces):
            moveFaces.target = map(moveFaces.target)
            kind = .moveFaces(moveFaces)
        case var .fullRound(fullRound):
            fullRound.target = map(fullRound.target)
            kind = .fullRound(fullRound)
        case var .draft(draft):
            draft.target = map(draft.target)
            kind = .draft(draft)
        case var .surface(surface):
            surface.target = map(surface.target)
            kind = .surface(surface)
        case var .thread(thread):
            thread.target = map(thread.target)
            kind = .thread(thread)
        case var .sweep(sweep):
            sweep.profile = map(sweep.profile)
            sweep.path = map(sweep.path)
            sweep.target = sweep.target.map(map)
            kind = .sweep(sweep)
        case var .hole(hole):
            hole.sketch = map(hole.sketch)
            hole.target = map(hole.target)
            kind = .hole(hole)
        case var .loft(loft):
            loft.sections = loft.sections.map(map)
            loft.target = loft.target.map(map)
            kind = .loft(loft)
        case var .move(move):
            move.target = map(move.target)
            kind = .move(move)
        case var .binder(binder):
            binder.source = map(binder.source)
            kind = .binder(binder)
        case var .mirror(mirror):
            mirror.target = map(mirror.target)
            kind = .mirror(mirror)
        case var .mirrored(mirrored):
            mirrored.target = map(mirrored.target)
            mirrored.sources = mirrored.sources.map(map)
            kind = .mirrored(mirrored)
        case var .linearPattern(pattern):
            pattern.target = map(pattern.target)
            pattern.sources = pattern.sources.map(map)
            kind = .linearPattern(pattern)
        case var .polarPattern(pattern):
            pattern.target = map(pattern.target)
            pattern.sources = pattern.sources.map(map)
            kind = .polarPattern(pattern)
        case var .scaledPattern(pattern):
            pattern.target = map(pattern.target)
            pattern.sources = pattern.sources.map(map)
            kind = .scaledPattern(pattern)
        case var .sheet(sheet):
            sheet.sketch = map(sheet.sketch)
            kind = .sheet(sheet)
        case var .bend(bend):
            bend.target = map(bend.target)
            kind = .bend(bend)
        case var .heat(heat):
            heat.on = heat.on.map { Loaded(part: map($0.part), faces: $0.faces) }
            kind = .heat(heat)
        case var .thermal(study) where !study.parts.isEmpty:
            study.parts = study.parts.map(map)
            kind = .thermal(study)
        case let .structural(structural):
            kind = .structural(structural.mapping(part: map, face: { $0 }))
        case var .decal(decal):
            decal.on = map(decal.on)
            kind = .decal(decal)
        case var .instance(instance):
            instance.of = map(instance.of)
            kind = .instance(instance)
        case var .mate(mate):
            mate = mate.mappingReferences { $0.mapping { map($0) } ?? $0 }
            kind = .mate(mate)
        default:
            break
        }
        mapDatumInputs { map($0) }
    }

    /// Follows features that were renamed, in the face names it uses: the
    /// edges of a blend, the faces of a shell or a draft, the face an
    /// extrusion stops at, a decal is on or a sketch is attached to.
    mutating func renameFaces(_ renamed: [String: String]) {
        mapFaces { name in
            guard let dot = name.firstIndex(of: "."), let new = renamed[String(name[..<dot])] else { return name }
            return new + name[dot...]
        }
    }

    /// The face names it uses, as written.
    var faceReferences: [String] {
        var found = [String]()
        var copy = self
        copy.mapFaces { name in
            found.append(name)
            return name
        }
        return found
    }

    /// Every face name it uses, put through `fix`.
    mutating func mapFaces(_ fix: (String) -> String) {
        mapFaceReferences { $0.mapNames(fix) }
    }

    /// Every reference to a face it holds, put through `fix`.
    mutating func mapFaceReferences(_ fix: (FaceReference) -> FaceReference) {
        func fixed(_ blend: Blend) -> Blend {
            var blend = blend
            blend.edges = blend.edges.map { EdgeReference(a: fix($0.a), b: fix($0.b), exact: $0.exact) }
            blend.faces = blend.faces.map(fix)
            return blend
        }
        switch kind {
        case let .fillet(blend): kind = .fillet(fixed(blend))
        case let .chamfer(blend): kind = .chamfer(fixed(blend))
        case var .shell(shell):
            shell.faces = shell.faces.map(fix)
            kind = .shell(shell)
        case var .defeature(defeature):
            defeature.faces = defeature.faces.map(fix)
            kind = .defeature(defeature)
        case var .thicken(thicken):
            thicken.faces = thicken.faces.map(fix)
            kind = .thicken(thicken)
        case var .moveFaces(moveFaces):
            moveFaces.faces = moveFaces.faces.map(fix)
            kind = .moveFaces(moveFaces)
        case var .fullRound(fullRound):
            fullRound.faces = fullRound.faces.map(fix)
            kind = .fullRound(fullRound)
        case var .draft(draft):
            draft.faces = draft.faces.map(fix)
            kind = .draft(draft)
        case var .surface(surface):
            surface.faces = surface.faces.map(fix)
            kind = .surface(surface)
        case var .thread(thread):
            thread.face = fix(thread.face)
            kind = .thread(thread)
        case var .extrude(extrude):
            if case let .toFace(face) = extrude.extent { extrude.extent = .toFace(fix(face)) }
            extrude.startFace = extrude.startFace.map(fix)
            if case let .toFace(face)? = extrude.extentBehind { extrude.extentBehind = .toFace(fix(face)) }
            kind = .extrude(extrude)
        case var .revolve(revolve):
            if case let .face(face) = revolve.upTo {
                revolve.upTo = .face(fix(face))
                kind = .revolve(revolve)
            }
        case var .decal(decal):
            decal.face = fix(decal.face)
            kind = .decal(decal)
        case var .polarPattern(pattern):
            if let reference = pattern.axisReference {
                pattern.axisReference = reference.mapFaces(fix)
                kind = .polarPattern(pattern)
            }
        case var .heat(heat) where !heat.faces.isEmpty:
            heat.on = heat.on.map { Loaded(part: $0.part, faces: $0.faces.map(fix)) }
            kind = .heat(heat)
        case let .structural(structural):
            kind = .structural(structural.mapping(part: { $0 }, face: fix))
        case var .bend(bend):
            bend.edge = EdgeReference(a: fix(bend.edge.a), b: fix(bend.edge.b), exact: bend.edge.exact)
            kind = .bend(bend)
        case var .fastener(fastener):
            if var seat = fastener.seat {
                seat.edge = EdgeReference(a: fix(seat.edge.a), b: fix(seat.edge.b), exact: seat.edge.exact)
                // The solid by name, as a face's source is: renamed with
                // the faces named after it.
                seat.solid = fix(FaceReference("\(seat.solid).seat")).source
                fastener.seat = seat
                kind = .fastener(fastener)
            }
            if var holes = fastener.holes {
                holes.hole = fix(FaceReference("\(holes.hole).seat")).source
                fastener.holes = holes
                kind = .fastener(fastener)
            }
        case var .unfold(unfold):
            unfold.face = fix(unfold.face)
            kind = .unfold(unfold)
        case var .sketch(sketch):
            if let face = sketch.attachment?.face { sketch.attachment?.face = fix(face) }
            // And what its projections are of.
            for index in sketch.geometry.indices {
                sketch.geometry[index].projection = sketch.geometry[index].projection?.mapFaces(fix)
            }
            kind = .sketch(sketch)
        case var .datum(datum):
            datum.references = datum.references.map { reference in
                switch reference {
                case let .face(face): .face(fix(face))
                case let .edge(edge): .edge(EdgeReference(a: fix(edge.a), b: fix(edge.b), exact: edge.exact))
                case let .vertex(vertex): .vertex(VertexReference(faces: vertex.faces.map(fix), near: vertex.near))
                case .datum, .origin: reference
                }
            }
            kind = .datum(datum)
        case var .mate(mate):
            mate = mate.mappingReferences { $0.mappingFaces(fix) }
            kind = .mate(mate)
        default: break
        }
    }
}

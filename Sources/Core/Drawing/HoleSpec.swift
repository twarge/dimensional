// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

// A hole, as a drawing calls it out.
//
// Whatever made a hole — a Hole feature, a pocket of a circle, a revolved
// cut, a cylinder taken away, an import — the kernel finds it from its faces
// (`Kernel.holes`): a run of round faces about one axis with the material
// outside, read from the mouth down as a half-section, the same shape of
// section a Hole feature is turned from (`Feature.Hole.section`). That
// section is read here as what a machinist is told: the bore and how deep,
// or right through; a counterbore, countersink or counterdrill at its
// mouth; a taper; and the thread, where the history says there is one.
//
// A callout says it in the order ASME Y14.5 gives, one line each: how many
// alike and the bore (or the thread, with its drill under it), then what is
// at the mouth. Depth (↧) is to the end of the full diameter: the drill's
// point is not in it, as a Hole feature's depth is not.

/// A hole as the kernel found it in a solid.
public struct HoleStack: Decodable, Equatable, Sendable {
    /// Where its axis meets its mouth, and the way into the part.
    public var origin: SIMD3<Double>
    public var dir: SIMD3<Double>
    /// From the axis at the mouth round its outline and back to the axis:
    /// each corner its distance from the axis and its depth below the mouth.
    public var section: [SIMD2<Double>]
    /// "through", "flat" or "point".
    public var end: String
    /// The mouth lies square to the axis, so its depth can be given.
    public var flatMouth: Bool
    /// Every level of it goes the whole way round.
    public var whole: Bool
    /// Its faces, by their place in the solid's topology, from 1, and their
    /// names.
    public var faces: [Int]
    public var names: [String]
}

/// A hole as a drawing calls it out.
public struct HoleSpec: Hashable, Sendable {
    public enum End: Hashable, Sendable {
        /// Open at the far end.
        case through
        /// Square across at its depth.
        case flat
        /// A drill's point past its depth, of this many degrees.
        case point(angle: Double)
    }

    /// The bore across where it starts below whatever is at the mouth: the
    /// tap drill where it is threaded.
    public var diameter: Double
    /// How deep the bore goes from the mouth, to the end of its full
    /// diameter; nil right through, or where the mouth is not flat and a
    /// depth would be from nowhere.
    public var depth: Double?
    public var end: End
    public var mouth: Feature.Hole.Mouth = .plain
    /// Degrees the side leans in from square as it goes deeper.
    public var taper = 0.0
    public var thread: HoleThread?
    /// Whether its counterbore is a spotface: a flat seat cut into a face
    /// that is not flat and square to it, a casting's or a curved one's,
    /// which ASME calls out "⌴SF" and measures the hole's depth from.
    public var isSpotface = false
    /// How far the bore goes from the mouth to its far end, right through
    /// or not, where the mouth is flat; from the spotface where it has one.
    public var reach: Double?
    /// Where its axis meets the mouth, and the unit way into the part, in
    /// the model where it is drawn.
    public var origin: SIMD3<Double>
    public var way: SIMD3<Double>
    /// The names of its faces.
    public var faces: [String] = []
    /// Its faces by their place in the solid's topology.
    public var places: [Int] = []

    public init(diameter: Double, depth: Double?, end: End, origin: SIMD3<Double> = .zero, way: SIMD3<Double> = SIMD3(0, 0, -1)) {
        self.diameter = diameter
        self.depth = depth
        self.end = end
        self.origin = origin
        self.way = way
    }

    /// The hole a section of it describes, or nil where it is none of the
    /// kinds a callout can say: a groove inside a bore, a step outwards.
    public init?(section: [SIMD2<Double>], end said: String, flatMouth: Bool = true) {
        let close = 1e-6
        guard section.count >= 3, abs(section[0].x) < close, abs(section[0].y) < close else { return nil }
        var corners = Array(section.dropFirst())
        guard let last = corners.last, abs(last.x) < close else { return nil }
        var end: End
        let bottom: Double
        switch said {
        case "point":
            // The last corner before the apex is where the point begins.
            corners.removeLast()
            guard let start = corners.last, start.x > close, last.y > start.y + close else { return nil }
            end = .point(angle: 2 * atan(start.x / (last.y - start.y)) * 180 / .pi)
            bottom = start.y
        case "flat", "through":
            corners.removeLast()
            guard let start = corners.last, abs(start.y - last.y) < close else { return nil }
            end = said == "flat" ? .flat : .through
            bottom = start.y
        default:
            return nil
        }
        // What is left runs from the mouth to where the bore ends.
        guard corners.count >= 2, corners.allSatisfy({ $0.x > close }), abs(corners[0].y) < close else { return nil }
        // Depths only grow, and the outline only narrows.
        for (a, b) in zip(corners, corners.dropFirst()) where b.y < a.y - close || b.x > a.x + close {
            return nil
        }
        func degrees(_ wide: Double, _ narrow: Double, _ deep: Double) -> Double { 2 * atan((wide - narrow) / deep) * 180 / .pi }
        let bore: (top: SIMD2<Double>, bottom: SIMD2<Double>)
        var mouth = Feature.Hole.Mouth.plain
        switch corners.count {
        case 2:
            bore = (corners[0], corners[1])
        case 3:
            // A cone at the mouth down to the bore.
            guard corners[1].y > close else { return nil }
            mouth = .countersink(diameter: corners[0].x * 2, angle: degrees(corners[0].x, corners[1].x, corners[1].y))
            bore = (corners[1], corners[2])
        case 4:
            let (a, b, c, d) = (corners[0], corners[1], corners[2], corners[3])
            guard abs(a.x - b.x) < close, b.y > close else { return nil }
            if abs(b.y - c.y) < close {
                mouth = .counterbore(diameter: a.x * 2, depth: b.y)
            } else {
                // Its floor a cone down to the bore.
                mouth = .counterdrill(diameter: a.x * 2, depth: b.y, angle: degrees(b.x, c.x, c.y - b.y))
            }
            bore = (c, d)
        default:
            return nil
        }
        let length = bore.bottom.y - bore.top.y
        guard length > close, bore.top.x > close else { return nil }
        let lean = atan((bore.top.x - bore.bottom.x) / length) * 180 / .pi
        // A taper is from the hole's own diameter at the mouth's plane, as
        // Feature.Hole's is; a straight bore is its diameter throughout.
        let diameter = abs(lean) < 1e-6 ? bore.top.x * 2 : (bore.top.x + bore.top.y * tan(lean * .pi / 180)) * 2
        // A point's angle is the one that ends where it does on a hole of
        // the whole diameter, tapered or not, as Feature.Hole's is.
        if case .point = end { end = .point(angle: 2 * atan(diameter / 2 / (last.y - bottom)) * 180 / .pi) }
        // A counterbore into a face that is not flat is a spotface, and the
        // hole is as deep as it goes below the seat it leaves.
        let spotface = !flatMouth && corners.count == 4 && { if case .counterbore = mouth { true } else { false } }()
        let floor = spotface ? corners[1].y : 0
        let reach: Double? = flatMouth || spotface ? bottom - floor : nil
        self.init(diameter: diameter, depth: end == .through ? nil : reach, end: end)
        self.reach = reach
        self.isSpotface = spotface
        self.mouth = mouth
        self.taper = abs(lean) < 1e-6 ? 0 : lean
    }

    /// The hole the kernel found, where it is one a callout can say.
    public init?(_ stack: HoleStack) {
        guard stack.whole, simd_length(stack.dir) > 1e-12,
              var spec = HoleSpec(section: stack.section, end: stack.end, flatMouth: stack.flatMouth)
        else { return nil }
        spec.origin = stack.origin
        spec.way = simd_normalize(stack.dir)
        spec.faces = stack.names
        spec.places = stack.faces
        self = spec
    }

    /// The same hole put elsewhere in the model.
    public func placed(by placement: Placement) -> HoleSpec {
        var moved = self
        moved.origin = placement.place(origin)
        moved.way = placement.rotation.act(way)
        return moved
    }

    /// How far in from the mouth its bore begins: below a counterbore or
    /// a countersink, or at the mouth.
    public var boreStart: Double {
        switch mouth {
        case .plain: return 0
        case let .counterbore(_, depth): return depth
        case let .countersink(wide, angle): return (wide - diameter) / 2 / tan(angle / 2 * .pi / 180)
        case let .counterdrill(wide, depth, angle): return depth + (wide - diameter) / 2 / tan(angle / 2 * .pi / 180)
        }
    }

    /// The widest it is at its mouth: what a view looking into it sees as
    /// its outermost circle.
    public var mouthDiameter: Double {
        switch mouth {
        case .plain: diameter
        case let .counterbore(wide, _), let .countersink(wide, _), let .counterdrill(wide, _, _): wide
        }
    }

    /// Every diameter a view looking along it sees as a circle, widest
    /// first: the mouth's, the bore's, and the bore's at its far end where
    /// it tapers.
    public var circles: [Double] {
        var found = [mouthDiameter]
        if diameter < mouthDiameter - 1e-9 { found.append(diameter) }
        if taper != 0 {
            let far = diameter - 2 * (depth ?? 0) * tan(taper * .pi / 180)
            if far > 1e-9, abs(far - diameter) > 1e-9 { found.append(far) }
        }
        return found
    }

    /// Whether it reads the same from either end: a plain straight hole
    /// right through, which a view sees the same from the far side.
    public var isSymmetric: Bool { end == .through && mouth == .plain && taper == 0 }

    /// What two holes must share to be called out as one: every size and
    /// the thread, to a thousandth of a millimeter or degree.
    public var key: String {
        func g(_ value: Double) -> Int64 { Int64((value * 1e3).rounded()) }
        var parts = ["d\(g(diameter))", "t\(g(taper))"]
        parts.append(depth.map { "z\(g($0))" } ?? "z-")
        switch end {
        case .through: parts.append("thru")
        case .flat: parts.append("flat")
        case .point: parts.append("point")
        }
        switch mouth {
        case .plain: break
        case let .counterbore(d, z): parts.append(isSpotface ? "sf\(g(d))" : "cb\(g(d)):\(g(z))")
        case let .countersink(d, a): parts.append("cs\(g(d)):\(g(a))")
        case let .counterdrill(d, z, a): parts.append("cd\(g(d)):\(g(z)):\(g(a))")
        }
        if let thread { parts.append("th:\(thread.designation):\(thread.depth.map { "\(g($0))" } ?? "-")") }
        return parts.joined(separator: ",")
    }

    /// The callout, a line each, for `count` alike: "4× ⌀6.6 THRU" over
    /// "⌴ ⌀11 ↧6.8", its lengths as `figures` writes them, and `fit` said
    /// after the bore's size: a class of fit or a tolerance.
    public func callout(count: Int, figures: Drawing.Figures, fit: String = "") -> [String] {
        callout(count: count, size: figures.length, angle: figures.angle, inches: figures.isInch, fit: fit)
    }

    /// The same, `size` writing a length as the drawing writes it and
    /// `angle` an angle in degrees; `inches` where the drawing is in
    /// inches already, which says an inch thread's depths once.
    public func callout(
        count: Int, size: (Double) -> String = Drawing.lengthText, angle: (Double) -> String = Drawing.lengthText,
        inches drawnInInches: Bool = false, fit: String = ""
    ) -> [String] {
        let many = count > 1 ? "\(count)× " : ""
        let after = fit.isEmpty ? "" : " " + fit
        var lines = [String]()
        let deep = depth.map { " ↧" + size($0) } ?? (end == .through ? " THRU" : "")
        if let thread {
            // The thread first, as deep as it goes; then the drill it is
            // tapped from, where the hole stops short.
            // A Unified (inch) thread's depths are said in inches too, in
            // brackets after the millimeters, as ASME dual dimensions are;
            // once, on a drawing in inches.
            let inches = thread.isUnified && !drawnInInches
            func deeply(_ value: Double) -> String {
                " ↧" + size(value) + (inches ? " [" + HoleThread.inchText(value) + "]" : "")
            }
            let deep = depth.map(deeply) ?? (end == .through ? " THRU" : "")
            let threadDeep = thread.depth.map(deeply) ?? deep
            lines.append(many + thread.designation + threadDeep)
            if end != .through { lines.append("⌀" + size(diameter) + after + deep) }
        } else {
            let lean = taper == 0 ? "" : " ⌲ " + angle(taper) + "°"
            lines.append(many + "⌀" + size(diameter) + after + lean + deep)
        }
        switch mouth {
        case .plain: break
        case let .counterbore(wide, _) where isSpotface:
            // As deep as it takes to clean up, as a spotface given no depth
            // is (ASME Y14.5); the hole's depth is from it.
            lines.append("⌴SF ⌀" + size(wide))
        case let .counterbore(wide, z): lines.append("⌴ ⌀" + size(wide) + " ↧" + size(z))
        case let .countersink(wide, sides): lines.append("⌵ ⌀" + size(wide) + " × " + angle(sides) + "°")
        case let .counterdrill(wide, z, sides): lines.append("⌀" + size(wide) + " ↧" + size(z) + " × " + angle(sides) + "°")
        }
        return lines
    }
}

/// One of the sizes a hole's callout says, and where in it: on which of
/// its lines, after which mark.
struct CalloutFigure {
    var part: DimensionFigure.Part
    /// Millimeters, or degrees.
    var value: Double
    var line: Int
    /// What stands before its figures on the line: "⌀", "↧", "× ".
    var mark: String
    /// The figures, as the drawing writes them.
    var text: String
}

extension HoleSpec {
    /// The sizes `callout` says, each on the line it is said on: the bore
    /// and how deep, how deep the thread, and what is at the mouth. The
    /// thread itself is a name and not a size, and a taper is left to the
    /// model. `size` and `angle` write them as the drawing does.
    func calloutFigures(size: (Double) -> String, angle: (Double) -> String) -> [CalloutFigure] {
        var found = [CalloutFigure]()
        func length(_ part: DimensionFigure.Part, _ value: Double, _ line: Int, _ mark: String) {
            found.append(CalloutFigure(part: part, value: value, line: line, mark: mark, text: size(value)))
        }
        var lines = 1
        if let thread {
            // The thread, as deep as it goes; then the drill it is tapped
            // from, where the hole stops short.
            if let deep = thread.depth { length(.threadDepth, deep, 0, "↧") }
            if end != .through {
                length(.size, diameter, 1, "⌀")
                if let depth { length(.depth, depth, 1, "↧") }
                lines = 2
            } else if thread.depth == nil, let depth {
                length(.depth, depth, 0, "↧")
            }
        } else {
            length(.size, diameter, 0, "⌀")
            if let depth { length(.depth, depth, 0, "↧") }
        }
        switch mouth {
        case .plain:
            break
        case let .counterbore(wide, _) where isSpotface:
            length(.counterboreDiameter, wide, lines, "⌀")
        case let .counterbore(wide, deep):
            length(.counterboreDiameter, wide, lines, "⌀")
            length(.counterboreDepth, deep, lines, "↧")
        case let .countersink(wide, sides):
            length(.countersinkDiameter, wide, lines, "⌀")
            found.append(CalloutFigure(part: .countersinkAngle, value: sides, line: lines, mark: "× ", text: angle(sides)))
        case let .counterdrill(wide, deep, sides):
            length(.counterboreDiameter, wide, lines, "⌀")
            length(.counterboreDepth, deep, lines, "↧")
            found.append(CalloutFigure(part: .countersinkAngle, value: sides, line: lines, mark: "× ", text: angle(sides)))
        }
        return found
    }
}

extension DocumentContents {
    /// The holes `found` in the solid of `id` as a drawing calls them out,
    /// put where `placement` stands the solid: each with the thread the
    /// history gives it, where it gives one.
    ///
    /// A thread comes from the Hole feature that drilled the hole, or from
    /// a screw seated in it that is wider than its bore, which only a
    /// thread could hold. It is never guessed from a diameter: a ⌀5 hole
    /// may be tapped M6 or be a loose M4 clearance.
    ///
    /// A hole right through, the same at both ends, is found from either
    /// end, and a thread that goes only part of the way down it goes from
    /// the end its Hole feature drilled it from: the hole is turned to
    /// start there, by the plane of the feature's sketch, as solved in
    /// `planes` where it is.
    public func holeSpecs(
        of id: UUID, found: [HoleStack], placement: Placement?, threads: [UUID: ThreadFace] = [:],
        planes: [UUID: Placement] = [:]
    ) -> [HoleSpec] {
        var specs = found.compactMap(HoleSpec.init)
        guard !specs.isEmpty else { return [] }
        // Threads that Thread features put in bores, by the same.
        if !threads.isEmpty {
            for index in specs.indices where specs[index].thread == nil {
                specs[index].thread = boreThread(of: specs[index], found: threads)
            }
        }
        // Threads the Hole features give, by the names of their faces.
        for feature in features where !feature.isSuppressed {
            guard case let .hole(hole) = feature.kind, let thread = hole.threadAsCut else { continue }
            let prefix = feature.name + "."
            // The way it drilled: against its sketch's normal, or along it.
            var into: SIMD3<Double>?
            if thread.depth != nil, let drawn = self.feature(hole.sketch), case let .sketch(sketch) = drawn.kind {
                into = (hole.isReversed ? 1.0 : -1.0) * (planes[hole.sketch] ?? sketch.plane).zAxis
            }
            for index in specs.indices where specs[index].thread == nil
                && specs[index].faces.contains(where: { $0.hasPrefix(prefix) })
                && abs(specs[index].diameter - hole.diameter) < 1e-6 {
                specs[index].thread = thread
                if let into, specs[index].isSymmetric, let reach = specs[index].reach,
                   simd_dot(specs[index].way, into) < 0 {
                    specs[index].origin += specs[index].way * reach
                    specs[index].way = -specs[index].way
                }
            }
        }
        if let placement { specs = specs.map { $0.placed(by: placement) } }
        // Screws seated in them.
        let frames = self.frames
        for feature in features where !feature.isSuppressed {
            guard case let .fastener(fastener) = feature.kind, let seat = fastener.seat,
                  let (standard, row) = try? fastener.resolved(), standard.shape.hasLength
            else { continue }
            let names = Set(seat.edge.a.names + seat.edge.b.names)
            let at = (frames[feature.id] ?? .identity).place(fastener.placement.position)
            // The hole it is in: one its edge is of, the nearest of those
            // whose axis it stands on.
            var best: (index: Int, distance: Double)?
            for (index, spec) in specs.enumerated() where spec.thread == nil && !names.isDisjoint(with: spec.faces) {
                let off = at - spec.origin
                let distance = simd_length(off - spec.way * simd_dot(off, spec.way))
                guard distance < spec.mouthDiameter / 2 + 1e-6, distance < best?.distance ?? .infinity else { continue }
                best = (index, distance)
            }
            guard let best, row.diameter > specs[best.index].diameter + 1e-6 else { continue }
            let size = ThreadSize.metricCoarse(diameter: row.diameter, pitch: row.pitch)
            specs[best.index].thread = HoleThread(size: size.name, tolerance: size.nutClass)
        }
        return specs
    }
}

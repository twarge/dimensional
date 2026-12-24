// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

// How each shape of fastener is built, in the frame Fasteners.swift says:
// turned from a half-section about its axis where it is round, a hexagon or
// another outline swept along the axis where it is not, and its drive cut
// out of its head. The Fasteners workbench builds them the same way
// (FsFunctions/FSmake*.py), and its recesses as its screw_maker.py does: a
// Torx recess from ISO 10664's A, B and Re, a Phillips one as ISO 4757's
// cone cut to its cross.

extension Feature.Fastener {
    /// One step of building it: a kernel operation and how it is combined
    /// with what the steps before it made. An operation that holds others
    /// in `of` is those combined by its `op` ("union", "intersection") into
    /// one solid: a tool shaped by more than one call.
    typealias Step = (combine: String?, operation: [String: Any])

    /// The solid `steps` make: the first, and each after it cut from it
    /// ("difference") or joined to it ("union").
    static func solid(of steps: [Step]) throws -> KernelSolid {
        guard let first = steps.first else { throw KernelError("It has nothing to build.") }
        var made = try run(first.operation)
        for step in steps.dropFirst() {
            made = try Kernel.run(["op": step.combine ?? "union"], inputs: [made, try run(step.operation)])
        }
        return made
    }

    private static func run(_ operation: [String: Any]) throws -> KernelSolid {
        guard let parts = operation["of"] as? [[String: Any]], let first = parts.first else { return try Kernel.run(operation) }
        var made = try run(first)
        for part in parts.dropFirst() {
            made = try Kernel.run(["op": operation["op"] ?? "union"], inputs: [made, try run(part)])
        }
        return made
    }

    /// The kernel calls that build it, in its own frame put where
    /// `placement` says: the first makes the solid, and each after it is
    /// cut from it ("difference") or joined to it ("union").
    func operations(name: String, placement: Placement) throws -> [Step] {
        let (standard, row) = try resolved()
        let r = row.diameter / 2
        guard r > 0 else { throw KernelError("\(standard.code) \(row.name) has no size.") }
        let shape = standard.shape
        if shape.hasLength {
            guard length > 0 else { throw KernelError("Its length is not more than zero.") }
        }
        let make = FastenerMaker(name: name, placement: placement, pitch: row.pitch, isLeftHanded: isLeftHanded)
        let pitch = row.pitch
        // A threaded end's chamfer, down to about the thread's root; a
        // plain pin's, a tenth of it.
        let chamfer = pitch > 0 ? min(0.6134 * pitch, r * 0.5) : min(0.1 * row.diameter, r * 0.5)
        // An ISO metric thread (ISO 68-1): H = 0.866P, cut 5H/8 deep, its
        // sides 60° apart.
        let depth = 5.0 / 8 * 0.8660254 * pitch
        // Bored to the thread's minor diameter, as an internal thread is
        // drawn (and FreeCAD's is); modeled, the groove is cut out from
        // it to the major.
        let bore = r - depth
        let k = row.height
        let w = row.width

        /// The thread outside it from `bottom` up to `top`, where it is
        /// modeled.
        func outside(from bottom: Double, to top: Double) -> [Step] {
            guard isThreadModeled, pitch > 0,
                  let cut = make.groove(point: r - depth, open: r, root: pitch / 4, from: bottom, to: top) else { return [] }
            return [("difference", cut)]
        }
        /// The thread inside its bore from `bottom` up to `top`, where it
        /// is modeled.
        func inside(from bottom: Double, to top: Double) -> [Step] {
            guard isThreadModeled, pitch > 0,
                  let cut = make.groove(point: r, open: bore, root: pitch / 8, from: bottom, to: top) else { return [] }
            return [("difference", cut)]
        }
        /// Its drive, cut into a head whose top is at `top`.
        func drive(top: Double) -> [Step] {
            make.recess(standard.drive, row, top: top, across: w).map { [("difference", $0)] } ?? []
        }
        // A wood screw's point: a cone its standard's length, which the
        // shank runs straight down to.
        let wood = standard.wood
        let lead = wood.map { Swift.min($0.point * row.diameter, length / 2) } ?? chamfer
        /// A shank from under the head down to `end`, as points of a
        /// half-section: chamfered at its end, or a wood screw's pointed.
        func shank(to end: Double) -> [SIMD2<Double>] {
            if wood != nil { return [SIMD2(r, -(end - lead)), SIMD2(0, -end)] }
            return [SIMD2(r, -(end - chamfer)), SIMD2(r - chamfer, -end), SIMD2(0, -end)]
        }
        /// A wood screw's thread from `bottom` up to `top`, where it is
        /// modeled: the groove between its ridges cut down to its core
        /// d3, its flanks 60° apart as DIN 7998's are and the workbench's
        /// (makeDin7998Thread), its crest left an eighth of a pitch flat so
        /// that the cut is clean, as it runs out to the point.
        func woodThread(from bottom: Double, to top: Double) -> [Step] {
            guard isThreadModeled, pitch > 0, let core = row["d3"], core < row.diameter else { return [] }
            let root = 7.0 / 8 * pitch - 2 * (r - core / 2) * tan(Double.pi / 6)
            guard root > 0, let cut = make.groove(point: core / 2, open: r, root: root, from: bottom, to: top) else { return [] }
            return [("difference", cut)]
        }
        let screwThread = wood != nil
            ? woodThread(from: -length - pitch, to: threadTop(standard, row))
            : outside(from: -length - pitch, to: threadTop(standard, row))

        switch shape {
        case .cylinderHead:
            let head = w / 2
            guard head > r, k > 0 else { throw KernelError("Its head is no wider than its shank.") }
            var points = [SIMD2(0, k)]
            var arcs = [Int: SketchSegment.Shape]()
            // A slotted pan head's top is rounded at its edge.
            if let rf = row["rf"], rf > 0, rf < min(head - r, k) {
                points += [SIMD2(head - rf, k), SIMD2(head, k - rf)]
                arcs[1] = FastenerMaker.arc(center: SIMD2(head - rf, k - rf), from: points[1], to: points[2])
            } else {
                points.append(SIMD2(head, k))
            }
            points += [SIMD2(head, 0), SIMD2(r, 0)] + shank(to: length)
            return [(nil, make.turned(points, arcs: arcs))] + drive(top: k) + screwThread
        case .hexHead:
            guard w / 2 > r else { throw KernelError("Its hexagon is no wider than its shank.") }
            let body = make.turned([SIMD2(0, 0), SIMD2(r, 0)] + shank(to: length))
            return [(nil, body), ("union", make.hexagon(across: w, from: 0, to: k))] + screwThread
        case .flangeHead:
            guard w / 2 > r else { throw KernelError("Its hexagon is no wider than its shank.") }
            let (inner, top, flange) = make.flange(across: w, row: row, height: k)
            let body = make.turned([SIMD2(0, top), SIMD2(inner, top)] + flange + [SIMD2(r, 0)] + shank(to: length))
            return [(nil, body), ("union", make.hexagon(across: w, from: 0, to: k))] + screwThread
        case .buttonHead:
            // The dome as a spherical cap from the head's rim, or its
            // collar's top, to its top.
            let head = w / 2
            var points = Array(shank(to: length).reversed()) + [SIMD2(r, 0)]
            var base = 0.0
            if let dc = row["dc"], let c = row["c"], dc / 2 > head, c < k {
                points += [SIMD2(dc / 2, 0), SIMD2(dc / 2, c)]
                base = c
            }
            guard head > r, k > base else { throw KernelError("Its head is no wider than its shank.") }
            points += [SIMD2(head, base), SIMD2(0, k)]
            let rise = k - base
            let sphere = (head * head + rise * rise) / (2 * rise)
            let dome = FastenerMaker.arc(center: SIMD2(0, k - sphere), from: SIMD2(head, base), to: SIMD2(0, k))
            return [(nil, make.turned(points, arcs: [points.count - 2: dome]))] + drive(top: k) + screwThread
        case .panHead:
            // A dome of radius rf down from the top to the head's side.
            let head = w / 2
            guard head > r, k > 0 else { throw KernelError("Its head is no wider than its shank.") }
            let rf = row["rf"] ?? head * 2
            let crown = rf > head ? rf - (rf * rf - head * head).squareRoot() : k / 2
            let side = Swift.max(k - crown, k * 0.2)
            let rise = k - side
            let sphere = (head * head + rise * rise) / (2 * rise)
            let points = [SIMD2(0, k), SIMD2(head, side), SIMD2(head, 0), SIMD2(r, 0)] + shank(to: length)
            let dome = FastenerMaker.arc(center: SIMD2(0, k - sphere), from: points[0], to: points[1])
            return [(nil, make.turned(points, arcs: [0: dome]))] + drive(top: k) + screwThread
        case .countersunk, .raisedCountersunk:
            let head = w / 2
            guard length > k + lead else { throw KernelError("It is no longer than its head.") }
            // The head's real rim, straight down to where it meets the
            // cone from the theoretical diameter.
            let land = Swift.min(row.head.map { $0 / 2 } ?? head, head)
            let rim: [SIMD2<Double>] = land < head - 1e-9 ? [SIMD2(land, 0), SIMD2(land, -(head - land))] : [SIMD2(head, 0)]
            // A raised head's top is a dome f high over the rim.
            var raise = 0.0
            if shape == .raisedCountersunk {
                if let f = row["f"] {
                    raise = f
                } else if let rf = row["rf"], rf > land {
                    raise = rf - (rf * rf - land * land).squareRoot()
                }
            }
            if raise > 1e-6 {
                let sphere = (land * land + raise * raise) / (2 * raise)
                let points = [SIMD2(0, raise)] + rim + [SIMD2(r, -k)] + shank(to: length)
                let dome = FastenerMaker.arc(center: SIMD2(0, raise - sphere), from: points[0], to: points[1])
                return [(nil, make.turned(points, arcs: [0: dome]))] + drive(top: raise) + screwThread
            }
            let body = make.turned([SIMD2(0, 0)] + rim + [SIMD2(r, -k)] + shank(to: length))
            return [(nil, body)] + drive(top: 0) + screwThread
        case .setScrew:
            // Chamfered at its top, down to its point.
            let top = r - Swift.min(row["df"] ?? r * 1.6, 2 * r) / 2
            let point = Swift.min(row["dp"] ?? r, 2 * r) / 2
            let dog = standard.point == .dog ? row["z"] ?? r : 0
            guard length > top + (r - point) + dog + row.driveDepth * 0.5 else {
                throw KernelError("It is too short for its point.")
            }
            var points = [SIMD2(0, 0), SIMD2(r - top, 0), SIMD2(r, -top)]
            switch standard.point ?? .flat {
            case .flat, .cone:
                points += [SIMD2(r, -(length - (r - point))), SIMD2(point, -length), SIMD2(0, -length)]
            case .dog:
                points += [SIMD2(r, -(length - dog - (r - point))), SIMD2(point, -(length - dog)), SIMD2(point, -length), SIMD2(0, -length)]
            case .cup:
                // A cone cut back into the flat, 118° across.
                points += [SIMD2(r, -(length - (r - point))), SIMD2(point, -length), SIMD2(0, -(length - point * 0.6))]
            }
            return [(nil, make.turned(points))] + drive(top: 0) + outside(from: -length - pitch, to: -pitch)
        case .shoulder:
            // The head, the ground shoulder `length` long, and the thread
            // below it.
            let head = w / 2
            let shoulder = (row["d1"] ?? row.diameter * 1.25) / 2
            let thread = row.threadLength ?? row.diameter * 1.5
            guard head > shoulder, shoulder > r else { throw KernelError("Its head, shoulder and thread are not each narrower than the last.") }
            let end = length + thread
            let points = [
                SIMD2(0, k), SIMD2(head, k), SIMD2(head, 0), SIMD2(shoulder, 0), SIMD2(shoulder, -length), SIMD2(r, -length),
            ] + shank(to: end)
            return [(nil, make.turned(points))] + drive(top: k) + outside(from: -end - pitch, to: -(length + 0.15 * thread))
        case .threadedRod, .dowelPin:
            // A pin's ends are chamfered c along it at 15°, as the
            // workbench draws them; a rod's as a screw's tip is.
            let end = shape == .dowelPin ? Swift.min(row["c"] ?? chamfer, length / 2.5) : chamfer
            let across = shape == .dowelPin ? Swift.min(end * tan(15 * Double.pi / 180), r * 0.5) : end
            guard length > 2 * end else { throw KernelError("It is no longer than its chamfers.") }
            let points = [
                SIMD2(0, 0), SIMD2(r - across, 0), SIMD2(r, -end), SIMD2(r, -(length - end)), SIMD2(r - across, -length), SIMD2(0, -length),
            ]
            return [(nil, make.turned(points))] + outside(from: -length - pitch, to: pitch)
        case .springPin:
            // Rolled to the hole it is in, its wall s thick, split along
            // its length.
            let wall = Swift.min(row["s"] ?? row.diameter * 0.1, r * 0.8)
            let lead = Swift.min(row["a"] ?? wall, length / 3)
            let inner = r - wall
            let points = [
                SIMD2(inner, 0), SIMD2(r - wall / 2, 0), SIMD2(r, -lead), SIMD2(r, -(length - lead)),
                SIMD2(r - wall / 2, -length), SIMD2(inner, -length),
            ]
            let slot = 2 * asin(Swift.min(0.5 * Swift.max(0.15 * row.diameter, wall) / r, 0.9))
            return [(nil, make.turned(points, angle: 2 * .pi - slot, start: slot / 2))]
        case .hexNut:
            guard w / 2 > r else { throw KernelError("Its hexagon is no wider than its thread.") }
            return [
                (nil, make.hexagon(across: w, from: 0, to: k)),
                ("difference", make.cylinder(radius: bore, from: -1, to: k + 1)),
            ] + inside(from: -pitch, to: k + pitch)
        case .lockNut:
            // Its hexagon m high, and above it the collar the nylon is in.
            guard w / 2 > r else { throw KernelError("Its hexagon is no wider than its thread.") }
            let hex = Swift.min(row["m"] ?? k * 0.75, k)
            let collar = Swift.min(row["dw"] ?? w * 0.9, w * 0.98) / 2
            let edge = Swift.min(0.3, (k - hex) / 3)
            var steps: [Step] = [(nil, make.hexagon(across: w, from: 0, to: hex))]
            if k > hex + 1e-6 {
                let top = make.turned([SIMD2(0, hex / 2), SIMD2(collar, hex / 2), SIMD2(collar, k - edge), SIMD2(collar - edge, k), SIMD2(0, k)])
                steps.append(("union", top))
            }
            return steps + [("difference", make.cylinder(radius: bore, from: -1, to: k + 1))] + inside(from: -pitch, to: k + pitch)
        case .flangeNut:
            guard w / 2 > r else { throw KernelError("Its hexagon is no wider than its thread.") }
            let (inner, top, flange) = make.flange(across: w, row: row, height: k)
            let disc = make.turned([SIMD2(0, top), SIMD2(inner, top)] + flange + [SIMD2(0, 0)])
            return [
                (nil, make.hexagon(across: w, from: 0, to: k)), ("union", disc),
                ("difference", make.cylinder(radius: bore, from: -1, to: k + 1)),
            ] + inside(from: -pitch, to: k + pitch)
        case .washer:
            guard w > row.bore, row.bore > 0 else { throw KernelError("Its bore is not inside it.") }
            return [(nil, make.turned([SIMD2(row.bore / 2, 0), SIMD2(w / 2, 0), SIMD2(w / 2, k), SIMD2(row.bore / 2, k)]))]
        case .lockWasher:
            guard w > row.bore, row.bore > 0 else { throw KernelError("Its bore is not inside it.") }
            let ring = make.turned([SIMD2(row.bore / 2, 0), SIMD2(w / 2, 0), SIMD2(w / 2, k), SIMD2(row.bore / 2, k)])
            // Split across, on +X, as wide as it is thick.
            let split = make.rectangle(x: row.bore / 2 - 0.5...w / 2 + 0.5, y: -k / 2...k / 2, from: -1, to: k + 1)
            return [(nil, ring), ("difference", split)]
        case .heatInsert:
            // Its knurled bands, round here, either side of a plain one,
            // and a lead-in at its bottom.
            let across = w / 2, plain = (row["C"] ?? w * 0.85) / 2
            guard plain > bore, k > 0 else { throw KernelError("Its bore is not inside it.") }
            let points = [
                SIMD2(bore, 0), SIMD2(across, 0), SIMD2(across, -0.4 * k), SIMD2(plain, -0.4 * k), SIMD2(plain, -0.55 * k),
                SIMD2(across, -0.55 * k), SIMD2(across, -0.85 * k), SIMD2(plain, -k), SIMD2(bore, -k),
            ]
            return [(nil, make.turned(points))] + inside(from: -k - pitch, to: pitch)
        case .pressNut:
            // Its head on the face, and its shank pressed into the hole.
            let head = w / 2, shank = (row["C"] ?? w * 0.65) / 2, sunk = row["a"] ?? 1
            guard head > shank, shank > bore, k > 0 else { throw KernelError("Its head, shank and bore are not each narrower than the last.") }
            let edge = Swift.min(0.2, k / 4)
            let points = [
                SIMD2(bore, -sunk), SIMD2(shank, -sunk), SIMD2(shank, 0), SIMD2(head, 0), SIMD2(head, k - edge), SIMD2(head - edge, k),
                SIMD2(bore, k),
            ]
            return [(nil, make.turned(points))] + inside(from: -sunk - pitch, to: k + pitch)
        case .pressStandoff:
            // Its thin hexagon head pressed flush into the face, and its
            // barrel C across down through the sheet and `length` on,
            // threaded through, as the workbench draws it.
            let barrel = (row["C"] ?? w * 0.85) / 2, head = Swift.max(w / 10, 0.3)
            guard barrel > bore, w / 2 > bore, length > head else { throw KernelError("Its bore is not inside it.") }
            return [
                (nil, make.hexagon(across: w, from: -head, to: 0)),
                ("union", make.cylinder(radius: barrel, from: -length, to: -head / 2)),
                ("difference", make.cylinder(radius: bore, from: -length - 1, to: 1)),
            ] + inside(from: -length - pitch, to: pitch)
        case .pressStud:
            // Its thin head H across pressed flush into the face, a groove
            // under it the sheet flows into, and its thread `length` from
            // its top, as the workbench draws it.
            let head = w / 2, flat = 0.15 * w
            let groove = 0.8 + 0.125 * row.diameter, start = 0.8 + 0.2 * row.diameter
            guard head > r, length > start + chamfer + 0.2 else { throw KernelError("It is no longer than its head.") }
            let points = [
                SIMD2(0, 0), SIMD2(head, 0), SIMD2(head, -flat), SIMD2(r, -flat), SIMD2(r, -groove),
                SIMD2(0.9 * r, -(groove + start) / 2), SIMD2(r, -start),
            ] + shank(to: length)
            return [(nil, make.turned(points))] + outside(from: -length - pitch, to: -start)
        case .pcbStandoff:
            // Its hexagon standing `length` off the face, threaded inside
            // at its top, and its threaded end down the hole.
            let male = row["thread"] ?? row.diameter * 1.5
            let into = Swift.min(length - 0.5, male)
            guard w / 2 > r, into > 0 else { throw KernelError("It is too short for its thread.") }
            let end = make.turned([SIMD2(0, 0.5), SIMD2(r, 0.5)] + shank(to: male))
            return [
                (nil, make.hexagon(across: w, from: 0, to: length)), ("union", end),
                ("difference", make.cylinder(radius: bore, from: length - into, to: length + 1)),
            ] + outside(from: -male - pitch, to: -pitch) + inside(from: length - into, to: length + pitch)
        case .externalRing, .internalRing:
            // In its groove, `b` wide at its back, its lugs `a` wide either
            // side of the split on +X, each with its hole for the pliers.
            let back = row["b"] ?? row.diameter * 0.1
            let lug = Swift.max(row["a"] ?? back * 2, back)
            let hole = Swift.min(row["d5"] ?? lug * 0.4, lug * 0.6) / 2
            let groove = (row["d2"] ?? row.diameter * (shape == .externalRing ? 0.95 : 1.05)) / 2
            guard k > 0, back > 0, groove > back else { throw KernelError("It has no size.") }
            let (inner, outer) = shape == .externalRing ? (groove, groove + back) : (groove - back, groove)
            let lugs = shape == .externalRing ? groove...groove + lug : groove - lug...groove
            let gap = Swift.max(0.1 * groove, 0.3), wide = Swift.max(hole + 0.3, 0.3 * lug)
            let middle = (lugs.lowerBound + lugs.upperBound) / 2
            var steps: [Step] = [(nil, make.ring(outer: outer, inner: inner, from: 0, to: k))]
            for side in [1.0, -1.0] {
                let span = side > 0 ? gap...gap + 2 * wide : -(gap + 2 * wide)...(-gap)
                steps.append(("union", make.rectangle(x: lugs, y: span, from: 0, to: k)))
            }
            steps.append(("difference", make.rectangle(x: lugs.lowerBound - back - 1...lugs.upperBound + 1, y: -gap...gap, from: -1, to: k + 1)))
            for side in [1.0, -1.0] {
                steps.append(("difference", make.cylinder(radius: hole, at: SIMD2(middle, side * (gap + wide)), from: -1, to: k + 1)))
            }
            return steps
        case .eClip:
            // A ring round the groove, open on +X, narrower there than the
            // groove so that it snaps on.
            let outer = w / 2, opening = Swift.min(row["a"] ?? r, 2 * r * 0.95)
            guard outer > r, k > 0 else { throw KernelError("It is no wider than its groove.") }
            return [
                (nil, make.ring(outer: outer, inner: r, from: 0, to: k)),
                ("difference", make.rectangle(x: 0...outer + 1, y: -opening / 2...opening / 2, from: -1, to: k + 1)),
            ]
        }
    }
}

/// What builds the pieces of a fastener in its own frame, put where
/// `placement` says.
struct FastenerMaker {
    let name: String
    let placement: Placement
    let pitch: Double
    let isLeftHanded: Bool

    /// The plane of a half-section turned `start` about Z from the frame's
    /// XZ: the sketch's x along the turned X, its y along Z.
    private func plane(turned start: Double = 0) -> Placement {
        Placement(
            position: placement.position,
            rotation: placement.rotation * simd_quatd(angle: start, axis: SIMD3(0, 0, 1)) * simd_quatd(angle: .pi / 2, axis: SIMD3(1, 0, 0))
        )
    }

    func segments(_ points: [SIMD2<Double>], arcs: [Int: SketchSegment.Shape] = [:], first: Int = 1) -> [[String: Any]] {
        points.indices.map { index in
            let next = points[(index + 1) % points.count]
            return SketchSegment(id: first + index, shape: arcs[index] ?? .line(from: points[index], to: next)).kernel
        }
    }

    /// The arc about `center` from `a` to `b`, the short way round.
    static func arc(center c: SIMD2<Double>, from a: SIMD2<Double>, to b: SIMD2<Double>) -> SketchSegment.Shape {
        let start = atan2(a.y - c.y, a.x - c.x), end = atan2(b.y - c.y, b.x - c.x)
        var sweep = end - start
        while sweep <= -.pi { sweep += 2 * .pi }
        while sweep > .pi { sweep -= 2 * .pi }
        let radius = simd_length(a - c)
        return sweep >= 0
            ? .arc(center: c, radius: radius, start: start, sweep: sweep)
            : .arc(center: c, radius: radius, start: end, sweep: -sweep)
    }

    /// A half-section in the frame's XZ, from the axis out and back, turned
    /// about Z: all the way round, or `angle` of the way from `start`.
    func turned(_ points: [SIMD2<Double>], arcs: [Int: SketchSegment.Shape] = [:], angle: Double = 2 * .pi, start: Double = 0) -> [String: Any] {
        [
            "op": "revolve", "segments": segments(points, arcs: arcs), "frame": plane(turned: start).frame,
            "origin": placement.position.array, "dir": placement.zAxis.array, "angle": angle, "name": name,
        ]
    }

    /// Outlines on the frame's XY swept along Z from `bottom` to `top`.
    func prism(_ outline: [[String: Any]], from bottom: Double, to top: Double) -> [String: Any] {
        let frame = Placement(position: placement.place(SIMD3(0, 0, bottom)), rotation: placement.rotation)
        return ["op": "extrude", "segments": outline, "frame": frame.frame, "from": 0.0, "to": top - bottom, "name": name]
    }

    /// A hexagon `across` its flats about Z, a corner on +X, from `bottom` to `top`.
    func hexagon(across: Double, from bottom: Double, to top: Double) -> [String: Any] {
        let corner = across / sqrt(3)
        let corners = (0..<6).map { index -> SIMD2<Double> in
            let angle = Double(index) * .pi / 3
            return SIMD2(corner * cos(angle), corner * sin(angle))
        }
        return prism(segments(corners, first: 100), from: bottom, to: top)
    }

    func rectangle(x: ClosedRange<Double>, y: ClosedRange<Double>, from bottom: Double, to top: Double) -> [String: Any] {
        let corners = [
            SIMD2(x.lowerBound, y.lowerBound), SIMD2(x.upperBound, y.lowerBound), SIMD2(x.upperBound, y.upperBound),
            SIMD2(x.lowerBound, y.upperBound),
        ]
        return prism(segments(corners, first: 200), from: bottom, to: top)
    }

    func cylinder(radius: Double, at center: SIMD2<Double> = .zero, from bottom: Double, to top: Double) -> [String: Any] {
        prism([SketchSegment(id: 300, shape: .circle(center: center, radius: radius)).kernel], from: bottom, to: top)
    }

    func ring(outer: Double, inner: Double, from bottom: Double, to top: Double) -> [String: Any] {
        prism([
            SketchSegment(id: 301, shape: .circle(center: .zero, radius: outer)).kernel,
            SketchSegment(id: 302, shape: .circle(center: .zero, radius: inner)).kernel,
        ], from: bottom, to: top)
    }

    /// A flange under a hexagon `across` its flats, as the half-section's
    /// points from the top of its cone out and down to the axis's side of
    /// its bottom: dc across, its rim c high, its top rising 25° in to
    /// where the hexagon stands on it.
    func flange(across: Double, row: FastenerStandard.Size, height: Double) -> (inner: Double, top: Double, points: [SIMD2<Double>]) {
        let rim = (row["dc"] ?? across * 1.4) / 2, edge = row["c"] ?? across * 0.1
        let inner = 0.4 * across
        let top = Swift.min(edge + (rim - inner) * tan(25 * Double.pi / 180), height * 0.8)
        return (inner, top, [SIMD2(rim, Swift.min(edge, top)), SIMD2(rim, 0)])
    }

    /// The thread's groove screwed from `bottom` up to `top`: 60° flanks
    /// from a flat `root` wide at `point` from the axis, opening towards
    /// `open` (outside a screw's thread, inside a nut's), a little past it
    /// so that it cuts clean: ISO 68-1's basic profile, whose root is P/4
    /// across at a screw's minor diameter and P/8 at a nut's major.
    func groove(point: Double, open: Double, root: Double, from bottom: Double, to top: Double) -> [String: Any]? {
        guard pitch > 0, top - bottom > pitch / 2 else { return nil }
        let mouth = open + (open > point ? 1 : -1) * 0.1 * pitch
        let half = root / 2 + abs(mouth - point) * tan(Double.pi / 6)
        let profile = [
            SIMD2(point, bottom + root / 2), SIMD2(mouth, bottom + half),
            SIMD2(mouth, bottom - half), SIMD2(point, bottom - root / 2),
        ]
        let ordered = mouth > point ? profile : Array(profile.reversed())
        return [
            "op": "helix", "segments": segments(ordered), "frame": plane().frame,
            "origin": placement.position.array, "dir": placement.zAxis.array, "pitch": pitch,
            "turns": (top - bottom) / pitch, "left": isLeftHanded, "name": name,
        ]
    }

    /// What `drive` cuts out of a head `across` wide whose top is at `top`;
    /// nil for no drive, or one its table does not say.
    func recess(_ drive: FastenerStandard.Drive, _ row: FastenerStandard.Size, top: Double, across: Double) -> [String: Any]? {
        switch drive {
        case .none:
            return nil
        case .hexSocket:
            guard row.drive > 0, row.driveDepth > 0 else { return nil }
            return hexagon(across: row.drive, from: top - row.driveDepth, to: top + 1)
        case .slot:
            guard row.drive > 0, row.driveDepth > 0 else { return nil }
            let reach = across / 2 + 1
            return rectangle(x: -reach...reach, y: -row.drive / 2...row.drive / 2, from: top - row.driveDepth, to: top + 1)
        case .hexalobular:
            guard let size = row.recess, let lobes = FastenerCatalog.torx[size], row.driveDepth > 0 else { return nil }
            return prism(hexalobular(lobes), from: top - row.driveDepth, to: top + 1)
        case .cross:
            guard let number = row.recess, let cross = FastenerCatalog.phillips[number], row.drive > cross.g else { return nil }
            return phillips(cross, across: row.drive, top: top)
        }
    }

    /// The outline of a Torx recess (ISO 10664): six lobes Re round with
    /// their tips A across, between them six hollows down to B across, each
    /// meeting the next tangent, as the workbench draws it.
    private func hexalobular(_ size: (a: Double, b: Double, re: Double)) -> [[String: Any]] {
        let (a, b, re) = size
        let root3 = sqrt(3.0)
        let ri = -((b + root3 * (2 * re - a)) * b + (a - 4 * re) * a) / (4 * b - 2 * root3 * a + (4 * root3 - 8) * re)
        let beta = acos(a / (4 * ri + 4 * re) - (2 * re) / (4 * ri + 4 * re)) - .pi / 6
        func turned(_ p: SIMD2<Double>, _ angle: Double) -> SIMD2<Double> {
            SIMD2(p.x * cos(angle) - p.y * sin(angle), p.x * sin(angle) + p.y * cos(angle))
        }
        var shapes = [SketchSegment.Shape]()
        for lobe in 0..<6 {
            let angle = Double(lobe) * .pi / 3
            let tip = turned(SIMD2(a / 2 - re, 0), angle)
            let open = .pi / 2 - beta
            shapes.append(.arc(center: tip, radius: re, start: angle - open, sweep: 2 * open))
            // The hollow on to the next lobe.
            let end = tip + re * SIMD2(cos(angle + open), sin(angle + open))
            let next = turned(SIMD2(a / 2 - re, 0), angle + .pi / 3) + re * SIMD2(cos(angle + .pi / 3 - open), sin(angle + .pi / 3 - open))
            let hollow = turned(SIMD2(b / 2 + ri, 0), angle + .pi / 6)
            shapes.append(Self.arc(center: hollow, from: end, to: next))
        }
        return shapes.enumerated().map { SketchSegment(id: 400 + $0.offset, shape: $0.element).kernel }
    }

    /// A Phillips (type H) recess `across` wide at the top (ISO 4757's m):
    /// the cone its driver fits, its sides 26.5° from the axis down to g
    /// across and then 28° to its point, cut to the cross of its wings and
    /// the core between them.
    private func phillips(_ cross: (b: Double, g: Double), across m: Double, top: Double) -> [String: Any] {
        let wing = 26.5 * Double.pi / 180, point = 28 * Double.pi / 180
        let down = (m - cross.g) / 2 / tan(wing)
        let deepest = down + cross.g / 2 * tan(point)
        let above = m / 4
        let rim = m / 2 + above * tan(wing)
        let cone = turned([SIMD2(0, top + above), SIMD2(rim, top + above), SIMD2(cross.g / 2, top - down), SIMD2(0, top - deepest)])
        let w = cross.b / 2, reach = rim + 1
        let corners = [
            SIMD2(reach, -w), SIMD2(reach, w), SIMD2(w, w), SIMD2(w, reach), SIMD2(-w, reach), SIMD2(-w, w),
            SIMD2(-reach, w), SIMD2(-reach, -w), SIMD2(-w, -w), SIMD2(-w, -reach), SIMD2(w, -reach), SIMD2(w, -w),
        ]
        let wings = prism(segments(corners, first: 500), from: top - deepest - 1, to: top + above + 1)
        let core = cylinder(radius: cross.g / 2, from: top - deepest - 1, to: top + above + 1)
        return ["op": "intersection", "of": [cone, ["op": "union", "of": [wings, core]] as [String: Any]]]
    }
}

extension FastenerCatalog {
    /// Torx (hexalobular) recesses, ISO 10664: A across the lobes' tips, B
    /// across the hollows between them, Re the lobes' radius, as the
    /// workbench's FsData/iso10664def.csv has them.
    static let torx: [String: (a: Double, b: Double, re: Double)] = [
        "T6": (1.75, 1.205, 0.14), "T8": (2.4, 1.67, 0.2), "T10": (2.8, 1.98, 0.24), "T15": (3.35, 2.35, 0.28),
        "T20": (3.95, 2.75, 0.32), "T25": (4.5, 3.16, 0.39), "T30": (5.6, 3.95, 0.46), "T40": (6.75, 4.76, 0.56),
        "T45": (7.93, 5.55, 0.59), "T50": (8.95, 6.36, 0.78), "T55": (11.35, 7.92, 0.77), "T60": (13.45, 9.48, 1.07),
        "T70": (15.7, 11.08, 1.2), "T80": (17.75, 12.64, 1.53), "T90": (20.2, 14.22, 1.54), "T100": (22.4, 15.81, 1.73),
    ]

    /// Phillips (cross, type H) recesses by number, ISO 4757: b, how wide
    /// each wing is, and g, across the cone where its point begins, as the
    /// workbench's FsData/iso4757def.csv has them.
    static let phillips: [String: (b: Double, g: Double)] = [
        "0": (0.61, 0.81), "1": (0.97, 1.27), "2": (1.47, 2.29), "3": (2.41, 3.81), "4": (3.48, 5.08),
    ]
}

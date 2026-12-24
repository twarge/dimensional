// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

// A feature's numbers by name: what a formula kept behind one of them is
// worked out into. A number's name is the argument its feature's statement
// writes it as, `majorRadius`, `lengthBehind`, `instances`, which is
// where its formula is written: `radius = var 30 <= holes / 2`
// (ScriptFormulas.swift). The inspector's fields keep their formulas under
// the same names (`Feature.formulaKey` of the field's name, which is its
// title unless it says another: Ring Radius is named Major Radius).
//
// Only a number that is one of several in an argument has a name that is
// not the argument's, and says where it is, `at:`: one of a list, as where a
// thing stands is `position[0]`, or of an object, `counterbore.depth`.

/// One of a feature's numbers.
public struct FeatureNumber {
    /// What its formula is kept under: `length`, `placementPositionX`.
    public var key: String
    /// The unit it is shown and typed in: "mm", "°", or "" for a plain
    /// number.
    public var unit: String
    public var value: Double
    /// The arguments it may be written as in its feature's statement, the
    /// first the one it is written as when the statement would leave it
    /// out: `length`, `position[0]`, `counterbore.depth`.
    public var paths: [[ScriptStep]]
    var write: (inout Feature, Double) -> Void

    /// `counterbore.depth` and `position[0]` as the steps they are.
    static func path(_ text: String) -> [ScriptStep] {
        text.split(separator: ".").flatMap { part -> [ScriptStep] in
            guard let open = part.firstIndex(of: "["), part.hasSuffix("]"),
                  let index = Int(part[part.index(after: open)..<part.index(before: part.endIndex)])
            else { return [.label(String(part))] }
            return [.label(String(part[..<open])), .index(index)]
        }
    }
}

extension Feature {
    /// Its numbers that a formula can drive.
    public var numbers: [FeatureNumber] {
        var found = [FeatureNumber]()
        /// `at` is the argument it is written as, or each it may be, where
        /// that is not one of its own name. Not `written`, the statement
        /// as the feature now is says it some other way, by a datum's name
        /// or as a list, and has nowhere for its formula.
        func number(
            _ title: String, _ value: Double, unit: String = "mm", at: [String] = [], written: Bool = true,
            _ write: @escaping (inout Feature, Double) -> Void
        ) {
            let key = Feature.formulaKey(title)
            let paths = !written ? [] : at.isEmpty ? [[.label(key)]] : at.map(FeatureNumber.path)
            found.append(FeatureNumber(key: key, unit: unit, value: value, paths: paths, write: write))
        }
        /// `at` is the argument, or each, that the three are the list of;
        /// one written `%` is three arguments of their own, `x`, `y`, `z`.
        func vector(
            _ title: String, _ value: SIMD3<Double>, unit: String = "mm", at: [String] = [], written: Bool = true,
            _ access: @escaping (inout Feature, (inout SIMD3<Double>) -> Void) -> Void
        ) {
            let lists = at.isEmpty ? [Feature.formulaKey(title)] : at
            for (axis, letter) in ["X", "Y", "Z"].enumerated() {
                let paths = lists.map { $0.contains("%") ? $0.replacingOccurrences(of: "%", with: letter.lowercased()) : "\($0)[\(axis)]" }
                number("\(title) \(letter)", value[axis], unit: unit, at: paths, written: written) { feature, new in
                    access(&feature) { $0[axis] = new }
                }
            }
        }
        /// A lens's two faces: `front`, `frontConic`, `frontAspheric[0]`.
        func faces(
            _ front: LensFace, _ back: LensFace, _ access: @escaping (inout Feature, Bool, (inout LensFace) -> Void) -> Void
        ) {
            for (title, face, isFront) in [("Front", front, true), ("Back", back, false)] {
                number(title, face.radius) { f, v in access(&f, isFront) { $0.radius = v } }
                number("\(title) Conic", face.conic, unit: "") { f, v in access(&f, isFront) { $0.conic = v } }
                for (index, term) in face.aspheric.enumerated() {
                    number(LensFace.termTitle(title, index), term, unit: "", at: ["\(title.lowercased())Aspheric[\(index)]"]) { f, v in
                        access(&f, isFront) { if $0.aspheric.indices.contains(index) { $0.aspheric[index] = v } }
                    }
                }
            }
        }
        /// Written as `position`, `axis` and `angle`: among the feature's
        /// own arguments, or those of the argument `inside`, and its
        /// position as `position` unless it says another.
        func placement(
            _ value: Placement, title: String = "Placement", inside: String = "", position: [String] = ["position"],
            written: Bool = true, _ access: @escaping (inout Feature, (inout Placement) -> Void) -> Void
        ) {
            let within = inside.isEmpty ? "" : inside + "."
            vector("\(title) Position", value.position, at: position.map { within + $0 }, written: written) { f, change in
                access(&f) { change(&$0.position) }
            }
            vector("\(title) Axis", value.axis, unit: "", at: [within + "axis"], written: written) { f, change in
                access(&f) { change(&$0.axis) }
            }
            number("\(title) Angle", value.angle, unit: "°", at: [within + "angle"], written: written) { f, new in
                access(&f) { $0.angle = new }
            }
        }
        /// A move's or a binder's: `by`, the turn's `axis`, `angle` and
        /// `about`, or `from` and `to`, each as it is written.
        func motion(_ value: Motion, _ access: @escaping (inout Feature, (inout Motion) -> Void) -> Void) {
            let fromTo = value.from != nil
            vector("By", value.by, written: !fromTo) { f, change in access(&f) { change(&$0.by) } }
            vector("Axis", value.axis, unit: "") { f, change in access(&f) { change(&$0.axis) } }
            number("Angle", value.angle, unit: "°") { f, new in access(&f) { $0.angle = new } }
            vector("About", value.about ?? .zero, written: value.about != nil && !fromTo) { f, change in
                access(&f) { motion in
                    var about = motion.about ?? .zero
                    change(&about)
                    motion.about = about
                }
            }
            vector("From", value.from ?? .zero, written: fromTo) { f, change in
                access(&f) { motion in
                    var from = motion.from ?? .zero
                    change(&from)
                    motion.from = from
                }
            }
            vector("To", value.to ?? .zero, written: fromTo) { f, change in
                access(&f) { motion in
                    var to = motion.to ?? .zero
                    change(&to)
                    motion.to = to
                }
            }
        }
        /// Changes the feature's kind as it now is, when it is still the
        /// kind this number was found in.
        func edit<Part>(
            _ feature: inout Feature, _ take: (Kind) -> Part?, _ make: (Part) -> Kind, _ change: (inout Part) -> Void
        ) {
            guard var part = take(feature.kind) else { return }
            change(&part)
            feature.kind = make(part)
        }

        switch kind {
        case let .box(box):
            let take: (Kind) -> Box? = { if case let .box(b) = $0 { b } else { nil } }
            number("Length", box.length) { f, v in edit(&f, take, Kind.box) { $0.length = v } }
            number("Width", box.width) { f, v in edit(&f, take, Kind.box) { $0.width = v } }
            number("Height", box.height) { f, v in edit(&f, take, Kind.box) { $0.height = v } }
            placement(box.placement) { f, change in edit(&f, take, Kind.box) { change(&$0.placement) } }
        case let .cylinder(cylinder):
            let take: (Kind) -> Cylinder? = { if case let .cylinder(c) = $0 { c } else { nil } }
            number("Radius", cylinder.radius) { f, v in edit(&f, take, Kind.cylinder) { $0.radius = v } }
            number("Height", cylinder.height) { f, v in edit(&f, take, Kind.cylinder) { $0.height = v } }
            placement(cylinder.placement) { f, change in edit(&f, take, Kind.cylinder) { change(&$0.placement) } }
        case let .sphere(sphere):
            let take: (Kind) -> Sphere? = { if case let .sphere(s) = $0 { s } else { nil } }
            number("Radius", sphere.radius) { f, v in edit(&f, take, Kind.sphere) { $0.radius = v } }
            placement(sphere.placement) { f, change in edit(&f, take, Kind.sphere) { change(&$0.placement) } }
        case let .cone(cone):
            let take: (Kind) -> Cone? = { if case let .cone(c) = $0 { c } else { nil } }
            number("Bottom Radius", cone.bottomRadius) { f, v in edit(&f, take, Kind.cone) { $0.bottomRadius = v } }
            number("Top Radius", cone.topRadius) { f, v in edit(&f, take, Kind.cone) { $0.topRadius = v } }
            number("Height", cone.height) { f, v in edit(&f, take, Kind.cone) { $0.height = v } }
            placement(cone.placement) { f, change in edit(&f, take, Kind.cone) { change(&$0.placement) } }
        case let .torus(torus):
            let take: (Kind) -> Torus? = { if case let .torus(t) = $0 { t } else { nil } }
            number("Major Radius", torus.majorRadius) { f, v in edit(&f, take, Kind.torus) { $0.majorRadius = v } }
            number("Minor Radius", torus.minorRadius) { f, v in edit(&f, take, Kind.torus) { $0.minorRadius = v } }
            placement(torus.placement) { f, change in edit(&f, take, Kind.torus) { change(&$0.placement) } }
        case let .wedge(wedge):
            let take: (Kind) -> Wedge? = { if case let .wedge(w) = $0 { w } else { nil } }
            number("X Min", wedge.xMin) { f, v in edit(&f, take, Kind.wedge) { $0.xMin = v } }
            number("Y Min", wedge.yMin) { f, v in edit(&f, take, Kind.wedge) { $0.yMin = v } }
            number("Z Min", wedge.zMin) { f, v in edit(&f, take, Kind.wedge) { $0.zMin = v } }
            number("X Max", wedge.xMax) { f, v in edit(&f, take, Kind.wedge) { $0.xMax = v } }
            number("Y Max", wedge.yMax) { f, v in edit(&f, take, Kind.wedge) { $0.yMax = v } }
            number("Z Max", wedge.zMax) { f, v in edit(&f, take, Kind.wedge) { $0.zMax = v } }
            number("X2 Min", wedge.x2Min) { f, v in edit(&f, take, Kind.wedge) { $0.x2Min = v } }
            number("Z2 Min", wedge.z2Min) { f, v in edit(&f, take, Kind.wedge) { $0.z2Min = v } }
            number("X2 Max", wedge.x2Max) { f, v in edit(&f, take, Kind.wedge) { $0.x2Max = v } }
            number("Z2 Max", wedge.z2Max) { f, v in edit(&f, take, Kind.wedge) { $0.z2Max = v } }
            placement(wedge.placement) { f, change in edit(&f, take, Kind.wedge) { change(&$0.placement) } }
        case let .ellipsoid(ellipsoid):
            let take: (Kind) -> Ellipsoid? = { if case let .ellipsoid(e) = $0 { e } else { nil } }
            number("X Radius", ellipsoid.xRadius) { f, v in edit(&f, take, Kind.ellipsoid) { $0.xRadius = v } }
            number("Y Radius", ellipsoid.yRadius) { f, v in edit(&f, take, Kind.ellipsoid) { $0.yRadius = v } }
            number("Z Radius", ellipsoid.zRadius) { f, v in edit(&f, take, Kind.ellipsoid) { $0.zRadius = v } }
            placement(ellipsoid.placement) { f, change in edit(&f, take, Kind.ellipsoid) { change(&$0.placement) } }
        case let .polyhedron(solid):
            let take: (Kind) -> Polyhedron? = { if case let .polyhedron(p) = $0 { p } else { nil } }
            number("Edge", solid.edge) { f, v in edit(&f, take, Kind.polyhedron) { $0.edge = v } }
            placement(solid.placement) { f, change in edit(&f, take, Kind.polyhedron) { change(&$0.placement) } }
        case let .fastener(fastener):
            let take: (Kind) -> Fastener? = { if case let .fastener(f) = $0 { f } else { nil } }
            if (try? fastener.resolved().0.shape.hasLength) ?? true {
                number("Length", fastener.length) { f, v in edit(&f, take, Kind.fastener) { $0.length = v } }
            }
            if let holes = fastener.holes {
                // Where it is is the holes'.
                number("Offset", holes.offset) { f, v in edit(&f, take, Kind.fastener) { $0.holes?.offset = v } }
                if let depth = holes.nut?.depth {
                    number("Nut Depth", depth, at: ["nut.depth"]) { f, v in edit(&f, take, Kind.fastener) { $0.holes?.nut?.depth = v } }
                }
            } else {
                placement(fastener.placement) { f, change in edit(&f, take, Kind.fastener) { change(&$0.placement) } }
            }
        case let .sketch(sketch):
            let take: (Kind) -> Sketch? = { if case let .sketch(s) = $0 { s } else { nil } }
            if let attachment = sketch.attachment {
                // On a face, which says where the plane is; only how far
                // out from it is the sketch's own.
                number("Offset from Face", attachment.offset, at: ["on.offset", "on.position[2]"]) { f, v in
                    edit(&f, take, Kind.sketch) { $0.attachment?.offset = v }
                }
            } else {
                // On a datum plane, that says where it is.
                placement(sketch.plane, title: "Plane", inside: "on", position: ["origin"], written: sketch.datum == nil) { f, change in
                    edit(&f, take, Kind.sketch) { change(&$0.plane) }
                }
            }
            // A pattern's spacings and a fill's margin, written in the
            // sketch's braces where the pattern is, and not among the
            // sketch's own arguments.
            for pattern in sketch.patterns {
                for length in pattern.lengths {
                    let id = pattern.id
                    found.append(FeatureNumber(key: pattern.formulaKey(length.key), unit: "mm", value: length.value, paths: []) { f, v in
                        edit(&f, take, Kind.sketch) { sketch in
                            guard let index = sketch.patterns.firstIndex(where: { $0.id == id }) else { return }
                            sketch.patterns[index].setLength(length.key, to: v)
                            sketch.tidyPatterns()
                        }
                    })
                }
            }
        case let .extrude(extrude):
            let take: (Kind) -> Extrude? = { if case let .extrude(e) = $0 { e } else { nil } }
            if case let .length(length) = extrude.extent {
                number("Length", length) { f, v in edit(&f, take, Kind.extrude) { $0.extent = .length(v) } }
            }
            // A second side that goes to something has no length to write,
            // and symmetric, nothing of one is written.
            let behind: Bool = switch extrude.extentBehind {
            case nil, .length, .toShape: !extrude.isSymmetric
            default: false
            }
            number("Length Behind", extrude.lengthBehind, written: behind) { f, v in
                edit(&f, take, Kind.extrude) { $0.lengthBehind = v }
            }
            if extrude.extentBehind?.isUpTo == true {
                number("Offset Behind", extrude.offsetBehind, written: !extrude.isSymmetric) { f, v in edit(&f, take, Kind.extrude) { $0.offsetBehind = v } }
            }
            number("Start Offset", extrude.startOffset) { f, v in edit(&f, take, Kind.extrude) { $0.startOffset = v } }
            number("Taper", extrude.taper, unit: "°") { f, v in edit(&f, take, Kind.extrude) { $0.taper = v } }
            number("Taper Behind", extrude.taperBehind, unit: "°", written: !extrude.isSymmetric) { f, v in edit(&f, take, Kind.extrude) { $0.taperBehind = v } }
            if extrude.extent.takesOffset {
                number("Offset", extrude.offset) { f, v in edit(&f, take, Kind.extrude) { $0.offset = v } }
            }
        case let .revolve(revolve):
            let take: (Kind) -> Revolve? = { if case let .revolve(r) = $0 { r } else { nil } }
            if revolve.upTo == nil {
                number("Angle", revolve.angle, unit: "°") { f, v in edit(&f, take, Kind.revolve) { $0.angle = v } }
                number("Angle Behind", revolve.angleBehind, unit: "°", written: !revolve.isSymmetric) { f, v in edit(&f, take, Kind.revolve) { $0.angleBehind = v } }
            }
        case let .helix(helix):
            let take: (Kind) -> Helix? = { if case let .helix(h) = $0 { h } else { nil } }
            number("Pitch", helix.pitch) { f, v in edit(&f, take, Kind.helix) { $0.pitch = v } }
            number("Turns", helix.turns, unit: "") { f, v in edit(&f, take, Kind.helix) { $0.turns = v } }
        case let .hole(hole):
            let take: (Kind) -> Hole? = { if case let .hole(h) = $0 { h } else { nil } }
            number("Diameter", hole.diameter) { f, v in edit(&f, take, Kind.hole) { $0.diameter = v } }
            if let depth = hole.depth {
                number("Depth", depth) { f, v in edit(&f, take, Kind.hole) { $0.depth = v } }
            }
            if let point = hole.point {
                number("Point", point, unit: "°") { f, v in edit(&f, take, Kind.hole) { $0.point = v } }
            }
            number("Taper", hole.taper, unit: "°") { f, v in edit(&f, take, Kind.hole) { $0.taper = v } }
            switch hole.mouth {
            case .plain:
                break
            case let .counterbore(diameter, depth):
                number("Counterbore Diameter", diameter, at: ["counterbore.diameter"]) { f, v in
                    edit(&f, take, Kind.hole) { $0.mouth = .counterbore(diameter: v, depth: depth) }
                }
                number("Counterbore Depth", depth, at: ["counterbore.depth"]) { f, v in
                    edit(&f, take, Kind.hole) { $0.mouth = .counterbore(diameter: diameter, depth: v) }
                }
            case let .countersink(diameter, angle):
                number("Countersink Diameter", diameter, at: ["countersink.diameter"]) { f, v in
                    edit(&f, take, Kind.hole) { $0.mouth = .countersink(diameter: v, angle: angle) }
                }
                number("Countersink Angle", angle, unit: "°", at: ["countersink.angle"]) { f, v in
                    edit(&f, take, Kind.hole) { $0.mouth = .countersink(diameter: diameter, angle: v) }
                }
            case let .counterdrill(diameter, depth, angle):
                number("Counterbore Diameter", diameter, at: ["counterdrill.diameter"]) { f, v in
                    edit(&f, take, Kind.hole) { $0.mouth = .counterdrill(diameter: v, depth: depth, angle: angle) }
                }
                number("Counterbore Depth", depth, at: ["counterdrill.depth"]) { f, v in
                    edit(&f, take, Kind.hole) { $0.mouth = .counterdrill(diameter: diameter, depth: v, angle: angle) }
                }
                number("Countersink Angle", angle, unit: "°", at: ["counterdrill.angle"]) { f, v in
                    edit(&f, take, Kind.hole) { $0.mouth = .counterdrill(diameter: diameter, depth: depth, angle: v) }
                }
            }
        case let .fillet(blend):
            let take: (Kind) -> Blend? = { if case let .fillet(b) = $0 { b } else { nil } }
            number("Radius", blend.size) { f, v in edit(&f, take, Kind.fillet) { $0.size = v } }
        case let .chamfer(blend):
            let take: (Kind) -> Blend? = { if case let .chamfer(b) = $0 { b } else { nil } }
            number("Length", blend.size) { f, v in edit(&f, take, Kind.chamfer) { $0.size = v } }
            if let angle = blend.angle {
                number("Angle", angle, unit: "°") { f, v in edit(&f, take, Kind.chamfer) { $0.angle = v } }
            } else if let second = blend.secondSize {
                number("Second Length", second) { f, v in edit(&f, take, Kind.chamfer) { $0.secondSize = v } }
            }
        case let .sheet(sheet):
            let take: (Kind) -> Sheet? = { if case let .sheet(s) = $0 { s } else { nil } }
            number("Thickness", sheet.thickness) { f, v in edit(&f, take, Kind.sheet) { $0.thickness = v } }
        case let .bend(bend):
            let take: (Kind) -> Bend? = { if case let .bend(b) = $0 { b } else { nil } }
            number("Angle", bend.angle, unit: "°") { f, v in edit(&f, take, Kind.bend) { $0.angle = v } }
            number("Radius", bend.radius) { f, v in edit(&f, take, Kind.bend) { $0.radius = v } }
            number("Length", bend.length) { f, v in edit(&f, take, Kind.bend) { $0.length = v } }
            if bend.position == .offset {
                number("Offset", bend.offset) { f, v in edit(&f, take, Kind.bend) { $0.offset = v } }
            }
            number("Gap at Start", bend.gapStart, at: ["gap[0]"]) { f, v in edit(&f, take, Kind.bend) { $0.gapStart = v } }
            number("Gap at End", bend.gapEnd, at: ["gap[1]"]) { f, v in edit(&f, take, Kind.bend) { $0.gapEnd = v } }
            number("Extend at Start", bend.extendStart, at: ["extend[0]"]) { f, v in edit(&f, take, Kind.bend) { $0.extendStart = v } }
            number("Extend at End", bend.extendEnd, at: ["extend[1]"]) { f, v in edit(&f, take, Kind.bend) { $0.extendEnd = v } }
            number("Miter at Start", bend.miterStart, unit: "°", at: ["miter[0]"]) { f, v in edit(&f, take, Kind.bend) { $0.miterStart = v } }
            number("Miter at End", bend.miterEnd, unit: "°", at: ["miter[1]"]) { f, v in edit(&f, take, Kind.bend) { $0.miterEnd = v } }
            if let factor = bend.reliefFactor {
                number("Relief Factor", factor, unit: "") { f, v in edit(&f, take, Kind.bend) { $0.reliefFactor = v } }
            } else {
                number("Relief Width", bend.reliefWidth, at: ["relief[0]"]) { f, v in edit(&f, take, Kind.bend) { $0.reliefWidth = v } }
                number("Relief Depth", bend.reliefDepth, at: ["relief[1]"]) { f, v in edit(&f, take, Kind.bend) { $0.reliefDepth = v } }
            }
            number("Relief Least Gap", bend.reliefLeastGap) { f, v in edit(&f, take, Kind.bend) { $0.reliefLeastGap = v } }
        case let .unfold(unfold):
            let take: (Kind) -> Unfold? = { if case let .unfold(u) = $0 { u } else { nil } }
            number("K-Factor", unfold.kFactor, unit: "") { f, v in edit(&f, take, Kind.unfold) { $0.kFactor = v } }
        case let .shell(shell):
            let take: (Kind) -> Shell? = { if case let .shell(s) = $0 { s } else { nil } }
            number("Thickness", shell.thickness) { f, v in edit(&f, take, Kind.shell) { $0.thickness = v } }
        case let .draft(draft):
            let take: (Kind) -> Draft? = { if case let .draft(d) = $0 { d } else { nil } }
            number("Angle", draft.angle, unit: "°") { f, v in edit(&f, take, Kind.draft) { $0.angle = v } }
            vector("Origin", draft.origin) { f, change in edit(&f, take, Kind.draft) { change(&$0.origin) } }
            vector("Pull", draft.pull, unit: "") { f, change in edit(&f, take, Kind.draft) { change(&$0.pull) } }
        case let .thread(thread):
            let take: (Kind) -> Thread? = { if case let .thread(t) = $0 { t } else { nil } }
            if let long = thread.length {
                number("Length", long) { f, v in edit(&f, take, Kind.thread) { $0.length = v } }
            }
            number("Offset", thread.offset) { f, v in edit(&f, take, Kind.thread) { $0.offset = v } }
        case let .move(move):
            let take: (Kind) -> Move? = { if case let .move(m) = $0 { m } else { nil } }
            motion(move.motion) { f, change in edit(&f, take, Kind.move) { change(&$0.motion) } }
        case let .binder(binder):
            let take: (Kind) -> Binder? = { if case let .binder(b) = $0 { b } else { nil } }
            motion(binder.motion) { f, change in edit(&f, take, Kind.binder) { change(&$0.motion) } }
        case let .mirror(mirror):
            let take: (Kind) -> Mirror? = { if case let .mirror(m) = $0 { m } else { nil } }
            // In a datum plane, that says where it is.
            let own = mirror.planeDatum == nil
            vector("Origin", mirror.origin, written: own) { f, change in edit(&f, take, Kind.mirror) { change(&$0.origin) } }
            vector("Normal", mirror.normal, unit: "", written: own) { f, change in edit(&f, take, Kind.mirror) { change(&$0.normal) } }
        case let .mirrored(mirrored):
            let take: (Kind) -> Mirrored? = { if case let .mirrored(m) = $0 { m } else { nil } }
            let own = mirrored.planeDatum == nil
            vector("Origin", mirrored.origin, written: own) { f, change in edit(&f, take, Kind.mirrored) { change(&$0.origin) } }
            vector("Normal", mirrored.normal, unit: "", written: own) { f, change in edit(&f, take, Kind.mirrored) { change(&$0.normal) } }
        case let .linearPattern(pattern):
            let take: (Kind) -> LinearPattern? = { if case let .linearPattern(p) = $0 { p } else { nil } }
            // Along a datum, or at spacings each its own, it has no
            // direction or spacing of its own to write.
            vector("Axis", pattern.first.direction, unit: "", written: pattern.first.directionDatum == nil) { f, change in
                edit(&f, take, Kind.linearPattern) { change(&$0.first.direction) }
            }
            number("Spacing", pattern.first.spacing, written: pattern.first.spacings == nil) { f, v in
                edit(&f, take, Kind.linearPattern) { $0.first.spacing = v; $0.first.spacings = nil }
            }
            number("Instances", Double(pattern.first.count), unit: "") { f, v in
                edit(&f, take, Kind.linearPattern) { $0.first.count = max(Int(v.rounded()), 1) }
            }
            if let second = pattern.second {
                vector("Axis 2", second.direction, unit: "", written: second.directionDatum == nil) { f, change in
                    edit(&f, take, Kind.linearPattern) { if var run = $0.second { change(&run.direction); $0.second = run } }
                }
                number("Spacing 2", second.spacing, written: second.spacings == nil) { f, v in
                    edit(&f, take, Kind.linearPattern) { $0.second?.spacing = v; $0.second?.spacings = nil }
                }
                number("Instances 2", Double(second.count), unit: "") { f, v in
                    edit(&f, take, Kind.linearPattern) { $0.second?.count = max(Int(v.rounded()), 1) }
                }
            }
        case let .polarPattern(pattern):
            let take: (Kind) -> PolarPattern? = { if case let .polarPattern(p) = $0 { p } else { nil } }
            // About something of the model or a datum, that says where.
            let own = pattern.axisReference == nil && pattern.axisDatum == nil
            vector("Center", pattern.origin, written: own) { f, change in edit(&f, take, Kind.polarPattern) { change(&$0.origin) } }
            vector("Axis", pattern.axis, unit: "", written: own) { f, change in edit(&f, take, Kind.polarPattern) { change(&$0.axis) } }
            number("Instances", Double(pattern.count), unit: "") { f, v in
                edit(&f, take, Kind.polarPattern) { $0.count = max(Int(v.rounded()), 1) }
            }
            number("Angle", pattern.angle, unit: "°", written: pattern.angles == nil) { f, v in
                edit(&f, take, Kind.polarPattern) { $0.angle = v; $0.angles = nil }
            }
        case let .scaledPattern(pattern):
            let take: (Kind) -> ScaledPattern? = { if case let .scaledPattern(p) = $0 { p } else { nil } }
            number("Factor", pattern.factor, unit: "") { f, v in edit(&f, take, Kind.scaledPattern) { $0.factor = max(v, 0.001) } }
            number("Instances", Double(pattern.count), unit: "") { f, v in
                edit(&f, take, Kind.scaledPattern) { $0.count = max(Int(v.rounded()), 1) }
            }
        case let .lens(lens):
            let take: (Kind) -> Lens? = { if case let .lens(l) = $0 { l } else { nil } }
            faces(lens.front, lens.back) { f, front, change in
                edit(&f, take, Kind.lens) { if front { change(&$0.front) } else { change(&$0.back) } }
            }
            number("Thickness", lens.thickness) { f, v in edit(&f, take, Kind.lens) { $0.thickness = max(v, 0) } }
            number("Diameter", lens.diameter) { f, v in edit(&f, take, Kind.lens) { $0.diameter = max(v, 0) } }
            placement(lens.placement) { f, change in edit(&f, take, Kind.lens) { change(&$0.placement) } }
        case let .cylinderLens(lens):
            let take: (Kind) -> CylinderLens? = { if case let .cylinderLens(l) = $0 { l } else { nil } }
            faces(lens.front, lens.back) { f, front, change in
                edit(&f, take, Kind.cylinderLens) { if front { change(&$0.front) } else { change(&$0.back) } }
            }
            number("Thickness", lens.thickness) { f, v in edit(&f, take, Kind.cylinderLens) { $0.thickness = max(v, 0) } }
            number("Height", lens.height) { f, v in edit(&f, take, Kind.cylinderLens) { $0.height = max(v, 0) } }
            number("Length", lens.length) { f, v in edit(&f, take, Kind.cylinderLens) { $0.length = max(v, 0) } }
            placement(lens.placement) { f, change in edit(&f, take, Kind.cylinderLens) { change(&$0.placement) } }
        case let .source(source):
            let take: (Kind) -> LightSource? = { if case let .source(s) = $0 { s } else { nil } }
            // A point's half angle, a beam's radius and a bar's two
            // angles and stripes: each is written for its own shape.
            number("Half Angle", source.halfAngle, unit: "°", written: source.shape == .point && !source.fillsLens) { f, v in
                edit(&f, take, Kind.source) { $0.halfAngle = min(max(v, 0), 89) }
            }
            number("Radius", source.radius, written: source.shape == .beam) { f, v in edit(&f, take, Kind.source) { $0.radius = max(v, 0) } }
            let isBar = source.shape == .bar
            number("Fast Angle", source.fastAngle, unit: "°", written: isBar) { f, v in
                edit(&f, take, Kind.source) { $0.fastAngle = LightSource.farField(v) }
            }
            number("Slow Angle", source.slowAngle, unit: "°", written: isBar) { f, v in
                edit(&f, take, Kind.source) { $0.slowAngle = LightSource.farField(v) }
            }
            number("Slow Order", source.slowOrder, unit: "", written: isBar) { f, v in
                edit(&f, take, Kind.source) { $0.slowOrder = LightSource.slowOrder(v) }
            }
            number("Stripe", source.stripe, written: isBar) { f, v in edit(&f, take, Kind.source) { $0.stripe = max(v, 0) } }
            number("Emitters", Double(source.emitters), unit: "", written: isBar) { f, v in
                edit(&f, take, Kind.source) { $0.emitters = LightSource.emitters(v) }
            }
            number("Pitch", source.pitch, written: isBar) { f, v in edit(&f, take, Kind.source) { $0.pitch = max(v, 0) } }
            number("Wavelength", source.wavelength, unit: "nm", at: ["wavelength", "wavelength[0]"]) { f, v in edit(&f, take, Kind.source) { $0.wavelength = max(v, 1) } }
            number("Rays", Double(source.rays), unit: "") { f, v in
                edit(&f, take, Kind.source) { $0.rays = min(max(Int(v.rounded()), 1), LightSource.mostRays) }
            }
            number("Seed", Double(source.seed), unit: "", written: source.pattern == .random) { f, v in
                edit(&f, take, Kind.source) { $0.seed = LightSource.seed(v) }
            }
            placement(source.placement) { f, change in edit(&f, take, Kind.source) { change(&$0.placement) } }
        case let .detector(detector):
            let take: (Kind) -> Detector? = { if case let .detector(d) = $0 { d } else { nil } }
            number("Width", detector.width) { f, v in edit(&f, take, Kind.detector) { $0.width = max(v, 0) } }
            number("Height", detector.height) { f, v in edit(&f, take, Kind.detector) { $0.height = max(v, 0) } }
            placement(detector.placement) { f, change in edit(&f, take, Kind.detector) { change(&$0.placement) } }
        case let .part(part):
            let take: (Kind) -> Part? = { if case let .part(p) = $0 { p } else { nil } }
            placement(part.placement) { f, change in edit(&f, take, Kind.part) { change(&$0.placement) } }
        case let .instance(instance):
            let take: (Kind) -> Instance? = { if case let .instance(i) = $0 { i } else { nil } }
            placement(instance.placement) { f, change in edit(&f, take, Kind.instance) { change(&$0.placement) } }
        case let .datum(datum):
            let take: (Kind) -> Datum? = { if case let .datum(d) = $0 { d } else { nil } }
            number("Offset", datum.offset) { f, v in edit(&f, take, Kind.datum) { $0.offset = v } }
            number("Angle", datum.angle, unit: "°") { f, v in edit(&f, take, Kind.datum) { $0.angle = v } }
        case let .mate(mate):
            let take: (Kind) -> Mate? = { if case let .mate(m) = $0 { m } else { nil } }
            if mate.kind.takesDistance {
                number(mate.kind.distanceTitle, mate.distance) { f, v in edit(&f, take, Kind.mate) { $0.distance = v } }
            }
            if mate.kind.takesAngle {
                number("Angle", mate.angle, unit: "°") { f, v in edit(&f, take, Kind.mate) { $0.angle = v } }
            }
        case .boolean, .defeature, .offset, .thicken, .moveFaces, .fullRound, .surface, .sweep, .loft, .step, .mesh, .thermal, .heat, .structural, .decal, .note,
             .emptyBody:
            break
        }
        return found
    }

    /// The number a formula kept under `key` drives, when there is one.
    public func number(_ key: String) -> FeatureNumber? {
        numbers.first { $0.key == key }
    }

    /// Sets one of its numbers. False when it has none by that name.
    @discardableResult
    public mutating func setNumber(_ key: String, to value: Double) -> Bool {
        guard let number = number(key) else { return false }
        number.write(&self, value)
        return true
    }
}

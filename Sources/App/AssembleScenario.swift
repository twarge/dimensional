// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

#if DEBUG && os(macOS)
import AppKit
import DimensionalCore
import SwiftUI
import simd

extension SnapshotLauncher {
    /// Assemble on the rail, used as the window uses it — faces picked on
    /// the canvas, the tile read, a click — on a base, a lid beside it, a
    /// pin and a post: that the tile is not there with nothing picked; that
    /// one face says to pick one more; that the lid's underside and the
    /// base's top are Touching, the lid to the base, and a click sits the
    /// lid on the base in one step that the build then finds met; that the
    /// lid's top and the base's top are then grayed as in conflict with
    /// that mate, by 5 mm, with Parallel still in its menu; that the pin's
    /// side and the post's are Coaxial, and a click stands the pin in line
    /// with the post, upright still once built; and that two faces of one
    /// thing are refused. Then what is picked two of each: a block's top and
    /// side and a rail's are Flush + Flush, made in one step that leaves the
    /// block a slide along the rail, with Touching in its menu; a peg's side
    /// and end and a bush's are Coaxial + Flush, which leaves it a turn. A
    /// ball's face and another's are Point, center on center. And two
    /// bodies of a part that is not the one worked in are mated in that
    /// part. Writes a picture of the rail at each.
    ///
    ///     DIMENSIONAL_SCENARIO=assemble DIMENSIONAL_SNAPSHOT=out Dimensional
    ///         → out-1-one-face.png … out-9-in-a-part.png
    @MainActor
    static func assembleScenario(output: String) async {
        var failures = 0
        func check(_ isTrue: Bool, _ what: String) {
            print("Dimensional: \(isTrue ? "ok" : "FAILED"): \(what)")
            if !isTrue { failures += 1 }
        }
        func fail(_ why: String) -> Never {
            print("Dimensional: scenario failed: \(why)")
            exit(1)
        }
        guard let start = try? DocumentContents(script: """
        Base = body() {
          base = box(length = 60, width = 40, height = 10, position = [30, 20, 5])
        }
        Lid = body(position = [80, 0, 0]) {
          lid = box(length = 30, width = 20, height = 5, position = [15, 10, 2.5])
        }
        Pin = body(position = [100, 60, 0]) {
          pin = cylinder(radius = 3, height = 12, position = [0, 0, 6])
        }
        Post = body(position = [20, 70, 0]) {
          post = cylinder(radius = 3, height = 20, position = [0, 0, 10])
        }
        Rail = body(position = [0, -60, 0]) {
          rail = box(length = 80, width = 20, height = 10, position = [40, 10, 5])
        }
        Block = body(position = [10, -100, 20], axis = [0, 0, 1], angle = 8) {
          block = box(length = 20, width = 12, height = 6, position = [10, 6, 3])
        }
        Bush = body(position = [-40, 0, 0]) {
          bush = cylinder(radius = 5, height = 10, position = [0, 0, 5])
        }
        Peg = body(position = [-60, 20, 4], axis = [1, 0, 0], angle = 12) {
          peg = cylinder(radius = 5, height = 16, position = [0, 0, 8])
        }
        Socket = body(position = [-40, 60, 0]) {
          socket = sphere(radius = 6)
        }
        Ball = body(position = [-70, 70, 10]) {
          ball = sphere(radius = 6)
        }
        Fixture = part(position = [120, 0, 0]) {
          Plate = body() {
            plate = box(length = 40, width = 30, height = 6, position = [20, 15, 3])
          }
          Cap = body(position = [50, 0, 0]) {
            cap = box(length = 20, width = 15, height = 4, position = [10, 7.5, 2])
          }
        }
        """) else { fail("the bench did not read") }
        let document = DimensionalDocument()
        document.contents = start
        let session = DocumentSession()
        session.commit = { _, change in
            let before = document.contents
            change(&document.contents)
            // As the window's own edit does.
            document.contents.settle(since: before, with: session.evaluation.mates)
            document.contents = document.contents.inPartOrder()
            if document.contents.hasMateChanged(since: before) { session.glideThings(from: before, to: document.contents) }
        }
        session.amend = { from, to in
            guard document.contents == from, from != to else { return false }
            document.contents = to
            return true
        }
        func settle(there: Bool = true) async {
            session.documentChanged(to: document.contents)
            session.rebuild(document.contents, fileName: "Assemble")
            // And again for what the build found the mates ask, which it
            // builds in its turn.
            for _ in 0..<3 {
                try? await Task.sleep(for: .milliseconds(20))
                while session.isBuilding { try? await Task.sleep(for: .milliseconds(5)) }
            }
            // And for what Assemble moved to have got there on the canvas.
            var waited = 0
            while there, session.thingGlide != nil, waited < 1000 {
                try? await Task.sleep(for: .milliseconds(5))
                waited += 1
            }
        }
        func feature(_ name: String) -> Feature? { document.contents.features.first { $0.name == name } }
        /// The thing a solid of the bench is, by the solid's name.
        func body(_ name: String) -> Thing? {
            guard let id = feature(name)?.id else { return nil }
            return document.contents.things.thing(of: id)
        }
        func place(_ name: String) -> Placement {
            body(name).map { document.contents.things.standing(of: $0) } ?? .identity
        }
        /// A face of a feature's solid by one of its names.
        func face(_ name: String) -> DimensionalSubElement? {
            let solid = String(name.split(separator: ".")[0])
            guard let id = feature(solid)?.id, let part = session.evaluation.partID(of: id),
                  let topology = session.evaluation.partSources[part]?.topology,
                  let index = topology.faces.firstIndex(where: { $0.names.contains(name) }) else {
                let names = feature(solid).flatMap { session.evaluation.partID(of: $0.id) }
                    .flatMap { session.evaluation.partSources[$0]?.topology?.faces.map(\.names) } ?? []
                fail("no face \(name) among \(names)")
            }
            return DimensionalSubElement(objectID: part, element: .face(index + 1))
        }
        func pick(_ names: String...) {
            session.selection = []
            session.subSelection = []
            for name in names { session.subSelection.insert(face(name)!) }
        }
        /// The tile, once what the faces picked are has been read.
        func tile() async -> RailItem? {
            for _ in 0..<400 {
                let item = DocumentView(document: document, session: session).assembleItem
                if item?.subtitle?.hasPrefix("Reading") != true { return item }
                try? await Task.sleep(for: .milliseconds(5))
            }
            return DocumentView(document: document, session: session).assembleItem
        }
        var step = 0
        /// The rail's tiles with their names up, as the pointer over it has
        /// them, drawn in a window off screen.
        func shot(_ name: String) async {
            step += 1
            let size = CGSize(width: 420, height: 360)
            let items = DocumentView(document: document, session: session).railItems
            let rail = VStack(alignment: .leading, spacing: 3) {
                ForEach(items) { RailButton(item: $0, showsName: true, isLight: Self.isLight) }
            }
            .padding(12)
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .background(Self.isLight ? Color(white: 0.93) : Color(white: 0.16))
            .environment(\.colorScheme, Self.isLight ? .light : .dark)
            let host = NSHostingView(rootView: rail)
            host.frame = CGRect(origin: .zero, size: size)
            let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            try? await Task.sleep(for: .milliseconds(150))
            guard let drawn = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
            host.cacheDisplayLessGlass(in: host.bounds, to: drawn)
            guard let image = drawn.cgImage else { return }
            let path = "\(output)-\(step)-\(name).png"
            CanvasSnapshot.writePNG(image, to: URL(fileURLWithPath: path))
            print("Dimensional: wrote \(path)")
        }

        await settle()
        guard let lid = body("lid"), let base = body("base"), let pin = body("pin") else { fail("the bench has no things") }
        check(DocumentView(document: document, session: session).assembleItem == nil, "with nothing picked there is no Assemble")

        pick("lid.start")
        let one = await tile()
        check(one?.isEnabled == false && one?.subtitle == "Pick one more", "one face picked: \(one?.subtitle ?? "no tile")")
        await shot("one-face")

        pick("lid.start", "base.end")
        let touching = await tile()
        check(touching?.isEnabled == true && touching?.subtitle == "Touching · Lid to Base",
              "the lid's underside and the base's top: \(touching?.subtitle ?? "no tile")")
        check(touching?.menu.map(\.title) == ["Touching", "Flush", "Parallel", "Distance", "Angle", "Locked"],
              "its menu: \(touching?.menu.map(\.title) ?? [])")
        await shot("touching")
        let lidWas = place("lid")
        session.assembleSelection()
        // The document has the lid on the base at once, and the canvas
        // takes it there: where it stood to begin with, half way there at
        // half time, and drawn as built once it is there and built.
        let lidPart = feature("lid").flatMap { session.evaluation.partID(of: $0.id) }
        let way = session.thingGlide?.ways[lid]
        check(session.thingGlide?.ways.count == 1 && way?.from.isAt(lidWas) == true && way?.to.isAt(place("lid")) == true,
              "the lid is on its way from where it stood to where the mate has it")
        check(session.draggedParts.isEmpty, "and is drawn where it stood to begin with")
        if let glide = session.thingGlide, let lidPart {
            session.stepThingGlide(at: glide.began + glide.duration / 2)
            let moved = session.draggedParts[lidPart].map { SIMD3<Double>(Double($0.columns.3.x), Double($0.columns.3.y), Double($0.columns.3.z)) }
            let half = (place("lid").position - lidWas.position) / 2
            check(moved.map { simd_distance($0, half) < 1e-3 } == true && simd_length(half) > 1,
                  "at half time it is drawn half way: moved by \(String(describing: moved)) of \(half * 2)")
        } else {
            fail("nothing is on its way")
        }
        await settle()
        check(session.thingGlide == nil && session.draggedParts.isEmpty, "there and built there, it is drawn as built")
        let seat = session.selection.first.flatMap { id in document.contents.feature(id) }
        check(seat?.mate?.kind == .touching, "a click made \(seat?.label ?? "nothing") and picked it")
        check(seat.flatMap { session.state(of: $0.id)?.mate } == .met, "built, it is met: \(String(describing: seat.flatMap { session.state(of: $0.id)?.mate }))")
        check(abs(place("lid").position.z - 10) < 1e-6 && abs(place("lid").position.x - 80) < 1e-6,
              "the lid sits on the base where it was across: \(place("lid").position)")
        check(session.evaluation.freedom[lid]?.count == 3, "and can still slide and turn on it: \(session.evaluation.freedom[lid]?.words ?? "?")")

        pick("lid.end", "base.end")
        let level = await tile()
        check(level?.isEnabled == false && level?.subtitle == "Would conflict with \(seat?.label ?? "")",
              "the lid's top level with the base's: \(level?.subtitle ?? "no tile")")
        check(level?.help?.contains("5 mm out") == true, "and says by how much: \(level?.help ?? "")")
        check(level?.menu.first { $0.title == "Parallel" }?.isEnabled == true && level?.opensMenuDisabled == true,
              "Parallel is still in its menu, which opens")
        await shot("conflict")

        pick("pin.side", "post.side")
        let coaxial = await tile()
        check(coaxial?.isEnabled == true && coaxial?.subtitle == "Coaxial · Pin to Post", "the pin's side and the post's: \(coaxial?.subtitle ?? "no tile")")
        await shot("coaxial")
        // The build of it comes in while the pin is on its way: it is then
        // drawn from where that build has it, back by what is left to go.
        let pinWas = place("pin")
        session.assembleSelection()
        await settle(there: false)
        let pinPart = feature("pin").flatMap { session.evaluation.partID(of: $0.id) }
        if let glide = session.thingGlide, let pinPart, session.built.things.standing(of: pin).isAt(place("pin")) {
            session.stepThingGlide(at: glide.began + glide.duration / 2)
            let moved = session.draggedParts[pinPart].map { SIMD3<Double>(Double($0.columns.3.x), Double($0.columns.3.y), Double($0.columns.3.z)) }
            let left = (pinWas.position - place("pin").position) / 2
            check(moved.map { simd_distance($0, left) < 1e-3 } == true && simd_length(left) > 1,
                  "built part way there, the pin is drawn half way still: moved by \(String(describing: moved)) from where it is built")
        } else {
            fail("the pin was not on its way when the build of it came in")
        }
        await settle()
        check(session.thingGlide == nil && session.draggedParts.isEmpty, "and as built once it is there")
        let bore = session.selection.first.flatMap { id in document.contents.feature(id) }
        check(bore.flatMap { session.state(of: $0.id)?.mate } == .met, "built, \(bore?.label ?? "it") is met")
        let stood = place("pin")
        check(abs(stood.position.x - 20) < 1e-6 && abs(stood.position.y - 70) < 1e-6, "the pin is in line with the post: \(stood.position)")
        check(simd_length(stood.rotation.act(SIMD3(0, 0, 1)) - SIMD3(0, 0, 1)) < 1e-6, "and upright still")
        check(session.evaluation.freedom[pin]?.count == 2, "and can slide along it and spin: \(session.evaluation.freedom[pin]?.words ?? "?")")

        pick("base.end", "base.start")
        let same = await tile()
        check(same?.isEnabled == false && same?.subtitle == "Both are of Base", "two faces of the base: \(same?.subtitle ?? "no tile")")
        await shot("same-thing")
        _ = base

        // Two of each: which goes to which, and touching or level, is
        // whatever turns the block least.
        guard let block = body("block"), let peg = body("peg"), let ball = body("ball") else { fail("the bench has no block, peg or ball") }
        func turned(_ name: String, _ axis: SIMD3<Double>) -> SIMD3<Double> { place(name).rotation.act(axis) }
        pick("block.end", "rail.end", "block.v_max", "rail.v_max")
        let both = await tile()
        check(both?.isEnabled == true && both?.subtitle == "Flush + Flush · Block to Rail",
              "the block's top and side and the rail's: \(both?.subtitle ?? "no tile")")
        check(both?.menu.map(\.title) == ["Flush + Flush", "Touching + Flush", "Touching + Touching"],
              "its menu: \(both?.menu.map(\.title) ?? [])")
        check(both?.menu.allSatisfy(\.isEnabled) == true, "each of which can be made")
        check(both?.help?.contains("Slides along X") == true, "and says what is left: \(both?.help ?? "")")
        await shot("two-pairs")
        session.assembleSelection()
        await settle()
        let pair = document.contents.features.filter { session.selection.contains($0.id) }
        check(pair.count == 2 && pair.allSatisfy { $0.mate?.kind == .flush }, "a click made \(pair.map(\.label)) and picked them")
        check(pair.allSatisfy { session.state(of: $0.id)?.mate == .met }, "built, both are met: \(pair.map { String(describing: session.state(of: $0.id)?.mate) })")
        check(abs(place("block").position.z - 4) < 1e-6 && simd_length(turned("block", SIMD3(1, 0, 0)) - SIMD3(1, 0, 0)) < 1e-6,
              "the block is level with the rail and square to it: \(place("block").position)")
        check(session.evaluation.freedom[block]?.count == 1 && session.evaluation.freedom[block]?.slides.count == 1,
              "and can only slide along it: \(session.evaluation.freedom[block]?.words ?? "?")")

        pick("peg.side", "bush.side", "peg.end", "bush.end")
        let seated = await tile()
        check(seated?.isEnabled == true && seated?.subtitle == "Flush + Coaxial · Peg to Bush",
              "the peg's side and end and the bush's: \(seated?.subtitle ?? "no tile")")
        await shot("axis-and-end")
        session.assembleSelection()
        await settle()
        let stand = place("peg")
        check(abs(stand.position.x + 40) < 1e-6 && abs(stand.position.y) < 1e-6 && abs(stand.position.z + 6) < 1e-6,
              "the peg is in line with the bush, their ends level: \(stand.position)")
        check(session.evaluation.freedom[peg]?.count == 1 && session.evaluation.freedom[peg]?.slides.isEmpty == true,
              "and can only turn: \(session.evaluation.freedom[peg]?.words ?? "?")")

        // A ball by its center.
        pick("ball.skin", "socket.skin")
        let centered = await tile()
        check(centered?.isEnabled == true && centered?.subtitle == "Point · Ball to Socket", "a ball's face and another's: \(centered?.subtitle ?? "no tile")")
        await shot("ball")
        session.assembleSelection()
        await settle()
        let joint = session.selection.first.flatMap { id in document.contents.feature(id) }
        check(joint.flatMap { session.state(of: $0.id)?.mate } == .met, "built, \(joint?.label ?? "it") is met: \(String(describing: joint.flatMap { session.state(of: $0.id) }?.error))")
        check(simd_distance(place("ball").position, place("socket").position) < 1e-6, "the ball's center is on the socket's: \(place("ball").position)")
        check(session.evaluation.freedom[ball]?.count == 3 && session.evaluation.freedom[ball]?.slides.isEmpty == true,
              "and it turns any way: \(session.evaluation.freedom[ball]?.words ?? "?")")
        pick("ball.skin", "rail.end")
        let sunk = await tile()
        check(sunk?.isEnabled == false && sunk?.subtitle == "No mate between these", "a ball's face and a flat one: \(sunk?.subtitle ?? "no tile")")

        // Two bodies of a part that is not being worked in are two things
        // in it: the mate is the part's.
        check(session.activePart(in: document.contents) == nil, "no part is being worked in")
        pick("cap.start", "plate.end")
        let inside = await tile()
        check(inside?.isEnabled == true && inside?.subtitle == "Touching · Cap to Plate",
              "two bodies of a part that is not active: \(inside?.subtitle ?? "no tile")")
        await shot("in-a-part")
        session.assembleSelection()
        await settle()
        let held = session.selection.first.flatMap { id in document.contents.feature(id) }
        check(held?.mate?.kind == .touching && held.flatMap { document.contents.partOf[$0.id] } == feature("Fixture")?.id,
              "the mate is in the part: \(held?.label ?? "none")")
        check(held.flatMap { session.state(of: $0.id)?.mate } == .met, "and built, it is met")
        check(abs(place("cap").position.z - 6) < 1e-6, "the cap sits on the plate: \(place("cap").position)")
        pick("cap.end", "base.end")
        let across = await tile()
        check(across?.isEnabled == true && across?.subtitle == "Flush · Fixture to Base",
              "a body of the part and one outside it: \(across?.subtitle ?? "no tile")")

        // MARK: A mate changed, and what it holds to

        // The pin's mate flipped: the pin turns end for end where it is,
        // on the canvas, and does not jump.
        guard let pinMate = bore.flatMap({ document.contents.feature($0.id) }), let round = pinMate.mate else { fail("the pin has no mate") }
        let pinStood = place("pin")
        session.commit?("Flip") { contents in
            guard let index = contents.features.firstIndex(where: { $0.id == pinMate.id }) else { return }
            var flipped = round
            flipped.isFlipped = !(round.isFlipped ?? false)
            contents.features[index].kind = .mate(flipped)
        }
        let over = session.thingGlide?.ways[pin]
        check(session.thingGlide?.ways.count == 1 && over?.scope == nil && over?.from.isAt(pinStood) == true
              && over?.to.isAt(place("pin")) == true,
              "flipped, the pin is on its way from where it stood to where the mate now has it")
        check(abs(simd_dot(pinStood.zAxis, place("pin").zAxis) + 1) < 1e-6, "which is the other way up: \(place("pin").zAxis)")
        if let way = over {
            let half = way.standing(at: 0.5)
            check(abs(simd_dot(half.zAxis, pinStood.zAxis)) < 1e-6, "half way there it is on its side: \(half.zAxis)")
        }
        await settle()
        check(session.thingGlide == nil && session.draggedParts.isEmpty && session.state(of: pinMate.id)?.mate == .met,
              "and there, it is drawn as built, the mate met")

        // The cap's mate made another kind, in the part it is in: the cap
        // goes to where that has it, in its part.
        guard let cap = body("cap"), let capMate = held.flatMap({ document.contents.feature($0.id) }), let sat = capMate.mate
        else { fail("the cap has no mate") }
        let capStood = place("cap")
        session.commit?("Change mate") { contents in
            guard let index = contents.features.firstIndex(where: { $0.id == capMate.id }) else { return }
            var level = sat
            level.kind = .flush
            contents.features[index].kind = .mate(level)
        }
        let across2 = session.thingGlide?.ways[cap]
        check(session.thingGlide?.ways.count == 1 && across2?.scope == feature("Fixture")?.id && across2?.from.isAt(capStood) == true
              && across2?.to.isAt(place("cap")) == true && !capStood.isAt(place("cap")),
              "made flush, the cap is on its way to where that has it, in its part: \(place("cap").position)")
        await settle()
        check(session.thingGlide == nil && session.draggedParts.isEmpty && session.state(of: capMate.id)?.mate == .met,
              "and there, it is drawn as built, the mate met")

        // What the cap sits on made thicker, from its underside up: the
        // build finds its mate asks it higher, and it goes there on the
        // canvas too.
        let capLow = place("cap")
        let thin = document.contents
        session.commit?("Change plate") { contents in
            guard let index = contents.features.firstIndex(where: { $0.name == "plate" }), case var .box(box) = contents.features[index].kind
            else { return }
            let corner = box.corner
            box.height = 10
            box.corner = corner
            contents.features[index].kind = .box(box)
        }
        check(session.thingGlide == nil, "a change to no mate has nothing on its way at once")
        await settle(there: false)
        let lifted = session.thingGlide?.ways[cap]
        check(lifted?.from.isAt(capLow) == true && lifted.map { abs($0.to.position.z - $0.from.position.z) > 3.9 } == true,
              "the plate thicker, the build has the cap on its way up: \(String(describing: lifted.map { $0.to.position.z - $0.from.position.z }))")
        await settle()
        check(session.thingGlide == nil && session.draggedParts.isEmpty && session.state(of: capMate.id)?.mate == .met,
              "and there, it is drawn as built, the mate met")

        // That undone, as the window's Undo does it: the history as it was
        // put back, and what that moves taken back on the canvas.
        let thick = document.contents
        let capHigh = place("cap")
        document.contents = thin
        session.glideThings(from: thick, to: thin)
        let back = session.thingGlide?.ways[cap]
        check(back?.from.isAt(capHigh) == true && back?.to.isAt(capLow) == true,
              "undone, the cap is on its way back down: \(String(describing: back.map { $0.to.position.z - $0.from.position.z }))")
        await settle()
        check(session.thingGlide == nil && session.draggedParts.isEmpty && place("cap").isAt(capLow)
              && session.state(of: capMate.id)?.mate == .met, "and there, it is drawn as built, the mate met")

        print("Dimensional: assemble scenario \(failures == 0 ? "passed" : "failed with \(failures) failures")")
        exit(failures == 0 ? 0 : 1)
    }
}
#endif

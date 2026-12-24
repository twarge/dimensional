// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd
import Testing
@testable import DimensionalCore

/// A pattern of bodies: a body repeated whole in its part, beside it, the
/// body left as it is; a linear or a polar one's copies each the body shown
/// again, a part of its own (PatternBodies.swift).
@Suite struct PatternBodiesTests {
    /// An arm 10 × 4 × 3 out along X in a part, of `material`, and then in
    /// the part `rest`.
    private func document(_ rest: String, material: String = "") -> String {
        """
        Holder = part(position = [100, 0, 0]) {
          Arm = body(\(material)) {
            s = sketch(on = XY) {
              e0 = line(start = [10, -2], end = [20, -2])
              e1 = line(start = [20, -2], end = [20, 2])
              e2 = line(start = [20, 2], end = [10, 2])
              e3 = line(start = [10, 2], end = [10, -2])
            }
            pad = extrude(s, length = 3)
          }
          \(rest)
        }
        """
    }

    private let arm = 10.0 * 4 * 3

    private func build(_ text: String) async throws -> (contents: DocumentContents, evaluation: Evaluation) {
        let contents = try DocumentContents(script: text)
        let saved = contents.script
        #expect(try DocumentContents(script: saved).script == saved, "it reads back as it was written")
        return (contents, await Evaluator().evaluate(contents))
    }

    private func id(_ name: String, in contents: DocumentContents) throws -> UUID {
        try #require(contents.features.first { $0.name == name }?.id)
    }

    /// Each part drawn, by the name of the feature it is drawn for, with
    /// the box it fills, rounded to a thousandth.
    private func parts(_ built: (contents: DocumentContents, evaluation: Evaluation)) -> [(name: String, box: [Double])] {
        built.evaluation.model.parts.compactMap { part in
            guard let id = built.evaluation.featureIDs[part.id], let feature = built.contents.feature(id),
                  let first = part.mesh.vertices.first?.position else { return nil }
            var low = first, high = first
            for vertex in part.mesh.vertices {
                low = simd_min(low, vertex.position)
                high = simd_max(high, vertex.position)
            }
            let box = [low.x, low.y, low.z, high.x, high.y, high.z].map { (Double($0) * 1000).rounded() / 1000 }
            return (feature.name, box)
        }
    }

    /// The boxes of the parts drawn for `name`, in order.
    private func boxes(_ name: String, _ built: (contents: DocumentContents, evaluation: Evaluation)) -> [[Double]] {
        parts(built).filter { $0.name == name }.map(\.box).sorted { $0.lexicographicallyPrecedes($1) }
    }

    /// The features whose solids are drawn, by name, each with its volume.
    private func drawn(_ built: (contents: DocumentContents, evaluation: Evaluation)) -> [String: Double] {
        var found = [String: Double]()
        for part in built.evaluation.model.parts {
            guard let id = built.evaluation.featureIDs[part.id], let feature = built.contents.feature(id) else { continue }
            found[feature.name] = built.evaluation.states[id]?.info?.volume ?? 0
        }
        return found
    }

    @Test func aBodyTurnedRoundIsShownAgainBesideIt() async throws {
        let built = try await build(document("ring = circularPattern(Arm, instances = 4, axis = [0, 0, 1], center = [0, 0, 0])"))
        let ring = try id("ring", in: built.contents)
        #expect(built.evaluation.states[ring]?.error == nil, "\(built.evaluation.states[ring]?.error ?? "")")
        // The arm where it was, 100 along X with its part, and three copies
        // of it, each a part of its own, turned about the part's own Z.
        #expect(boxes("pad", built) == [[110, -2, 0, 120, 2, 3]])
        #expect(boxes("ring", built) == [
            [80, -2, 0, 90, 2, 3], [98, -20, 0, 102, -10, 3], [98, 10, 0, 102, 20, 3],
        ])
        #expect(built.evaluation.shownParts[ring]?.count == 3)
        #expect(Set(built.evaluation.shownParts[ring] ?? []).count == 3, "each copy a part of its own")

        // Beside the body, in the part, not in the body.
        let contents = built.contents
        #expect(contents.body(containing: ring)?.base == ring)
        #expect(contents.body(containing: try id("pad", in: contents))?.features == [try id("pad", in: contents)])
        #expect(contents.partOf[ring] == (try id("Holder", in: contents)))
        #expect(contents.script.contains("\n  ring = circularPattern(Arm, instances = 4"), "\(contents.script)")
    }

    @Test func suppressedOnlyTheBodyIsLeft() async throws {
        let built = try await build(document(
            "ring = circularPattern(Arm, instances = 4, axis = [0, 0, 1], suppressed = true)"
        ))
        #expect(drawn(built) == ["pad": arm])
        #expect(parts(built).count == 1)
    }

    @Test func copiesThatOverlapAreNotJoined() async throws {
        // Ten long, five apart: each overlaps the next, and is still a part
        // of its own, the whole of the arm.
        let built = try await build(document("row = linearPattern(Arm, instances = 3, spacing = 5, axis = [1, 0, 0])"))
        #expect(boxes("row", built) == [[115, -2, 0, 125, 2, 3], [120, -2, 0, 130, 2, 3]])
        #expect(boxes("pad", built) == [[110, -2, 0, 120, 2, 3]])
    }

    @Test func itRepeatsTheBodyAsItEndsUp() async throws {
        var contents = try DocumentContents(script: document("ring = circularPattern(Arm, instances = 4, axis = [0, 0, 1])"))
        // A pocket built onto the arm afterwards, at the end of the history,
        // as a tool adds one: the ring is put after it, and has it too.
        let pad = try id("pad", in: contents)
        var sketch = Feature.Sketch()
        sketch.plane = Placement(position: SIMD3(0, 0, 3), rotation: simd_quatd(ix: 0, iy: 0, iz: 0, r: 1))
        sketch.add(.circle(center: SIMD2(15, 0), radius: 1))
        let hole = contents.add(.sketch(sketch), named: "Sketch")
        contents.features[contents.features.count - 1].container = contents.partOf[pad]
        var cut = Feature.Extrude(sketch: hole.id)
        cut.operation = .cut
        cut.target = pad
        cut.extent = .length(3)
        cut.isReversed = true
        _ = contents.add(.extrude(cut), named: "Pocket")
        contents = contents.inBodyOrder()
        let pocket = try id("Pocket", in: contents)
        let ring = try id("ring", in: contents)
        #expect(contents.features.firstIndex { $0.id == pocket }! < contents.features.firstIndex { $0.id == ring }!)
        let evaluation = await Evaluator().evaluate(contents)
        let bored = arm - .pi * 3
        #expect(abs((evaluation.states[pocket]?.info?.volume ?? 0) - bored) < 0.05)
        // Each copy is drawn as the arm is now, hole and all.
        let shown = evaluation.model.parts.filter { evaluation.featureIDs[$0.id] == ring }
        let hollow = try #require(evaluation.model.parts.first { evaluation.featureIDs[$0.id] == pocket })
        #expect(shown.count == 3)
        #expect(shown.allSatisfy { $0.mesh.vertices.count == hollow.mesh.vertices.count })
        #expect(contents.script.contains("ring = circularPattern(Arm,"))
    }

    @Test func everyKindMakesBodiesOfItsOwn() async throws {
        let built = try await build(document("""
          row = linearPattern(Arm, instances = 3, spacing = 10, axis = [0, 0, 1])
          image = mirror(Arm, origin = [0, 0, 0], normal = [1, 0, 0])
          grown = scaledPattern(Arm, instances = 2, factor = 2)
        """))
        let solids = drawn(built)
        #expect(Set(solids.keys) == ["pad", "row", "image", "grown"])
        #expect(boxes("row", built) == [[110, -2, 10, 120, 2, 13], [110, -2, 20, 120, 2, 23]])
        // A mirror image and copies of other sizes are other solids, built.
        #expect(abs((solids["image"] ?? 0) - arm) < 1e-6)
        #expect(abs((solids["grown"] ?? 0) - 8 * arm) < 1e-6)
        let image = try #require(built.evaluation.states[try id("image", in: built.contents)]?.info)
        #expect(abs(image.min.x - 80) < 1e-6 && abs(image.max.x - 90) < 1e-6, "mirrored across the part's YZ plane")
    }

    @Test func theCopiesAreOfWhatTheBodyIsMadeOf() async throws {
        let built = try await build(document(
            "ring = circularPattern(Arm, instances = 2, axis = [0, 0, 1])", material: "material = \"aluminum\""
        ))
        let ring = try id("ring", in: built.contents)
        let part = try #require(built.evaluation.model.parts.first { built.evaluation.featureIDs[$0.id] == ring })
        #expect(part.object.material == .aluminum)
    }

    @Test func aBillOfMaterialsCountsEachCopy() throws {
        let contents = try DocumentContents(
            script: document("ring = circularPattern(Arm, instances = 4, axis = [0, 0, 1])"), settling: false
        )
        let table = contents.table(of: BillOfMaterials(name: "All"))
        #expect(table.rows.count == 1)
        #expect(table.rows.first?.label == "Arm" && table.rows.first?.quantity == 4)
    }

    @Test func itGoesWithTheBody() throws {
        var contents = try DocumentContents(script: document("ring = circularPattern(Arm, instances = 4, axis = [0, 0, 1])"))
        let pad = try id("pad", in: contents)
        #expect(contents.dependents(of: pad).contains(try id("ring", in: contents)))
        contents.remove([pad])
        #expect(!contents.features.contains { $0.name == "ring" })
    }

    /// Its copies go with what is moved: as they stand with the part the
    /// pattern is in, and with the body it repeats each as the body goes
    /// seen from where the pattern puts the copy, which is where a build
    /// then has them. A drag draws them so before anything is built.
    @Test func itsCopiesGoWhereTheBodyGoes() async throws {
        let contents = try DocumentContents(
            script: document("ring = circularPattern(Arm, instances = 4, axis = [0, 0, 1])")
        )
        let ring = try id("ring", in: contents), pad = try id("pad", in: contents)
        let holder = try id("Holder", in: contents)
        let known = contents.things
        let arm = try #require(known.thing(of: pad))
        let inside = try #require(known.thing(placing: ring, in: holder))
        #expect(inside.thing == arm && inside.isRepeated)
        let outside = try #require(known.thing(placing: ring, in: nil))
        #expect(outside.thing == .part(holder) && !outside.isRepeated)
        #expect(known.thing(placing: pad, in: holder) == nil, "a feature of the body is no pattern")

        // The body slid in its part, and both built by the one evaluator,
        // which numbers the same solid the same.
        let evaluator = Evaluator()
        let before = await evaluator.evaluate(contents)
        let slide = Placement(position: SIMD3(3, 5, 7))
        var moved = contents
        moved.place(arm, at: slide.then(known.placement(of: arm)), known: known)
        let after = await evaluator.evaluate(moved)
        // How the body went, in the document.
        let frame = known.frame(of: arm)
        let went = frame.then(slide).then(frame.inverse)
        let own = try #require(before.partSources.first { before.featureIDs[$0.key] == pad })
        let stood = own.value.placement ?? .identity
        var copies = 0
        for (part, source) in before.partSources where before.featureIDs[part] == ring {
            let was = source.placement ?? .identity
            let about = was.then(stood.inverse)
            let expected = about.then(went).then(about.inverse).then(was)
            let now = try #require(after.partSources[part]?.placement)
            #expect(simd_distance(now.position, expected.position) < 1e-9, "\(now.position) for \(expected.position)")
            #expect(simd_length((now.rotation * expected.rotation.inverse).imag) < 1e-9)
            #expect(simd_distance(now.position, was.position) > 1, "and it has moved")
            copies += 1
        }
        #expect(copies == 3)
    }

    @Test func inABodyItIsStillJoinedToIt() async throws {
        let built = try await build("""
        Arm = body() {
          s = sketch(on = XY) {
            e0 = line(start = [10, -2], end = [20, -2])
            e1 = line(start = [20, -2], end = [20, 2])
            e2 = line(start = [20, 2], end = [10, 2])
            e3 = line(start = [10, 2], end = [10, -2])
          }
          pad = extrude(s, length = 3)
          ring = circularPattern(instances = 4, axis = [0, 0, 1])
        }
        """)
        #expect(drawn(built) == ["ring": 4 * arm])
    }

    @Test func aDraftOfBodiesIsInThePart() throws {
        let contents = try DocumentContents(script: document(""))
        let pad = try id("pad", in: contents)
        var draft = try #require(contents.patternDraft(.polar, of: [pad], whole: true, solidBox: nil))
        draft.isApart = true
        var scratch = contents
        let made = scratch.add(draft.kindOfFeature, named: draft.baseName)
        let after = draft.contents(adding: made, to: contents)
        let ring = try #require(after.feature(made.id))
        #expect(ring.isPatternOfBodies && ring.repeatedBody == pad && ring.target == nil)
        #expect(ring.container == (try id("Holder", in: contents)))
        draft.isApart = false
        let joined = try #require(draft.contents(adding: made, to: contents).feature(made.id))
        #expect(!joined.isPatternOfBodies && joined.target == pad && joined.container == nil)
    }

    // MARK: - Of a pattern, an instance or a part

    /// The names every face of the solid built for `name` carries, sorted,
    /// one entry a face.
    private func faceNames(_ name: String, _ built: (contents: DocumentContents, evaluation: Evaluation)) throws -> [[String]] {
        let topology = try #require(built.evaluation.states[try id(name, in: built.contents)]?.topology)
        return topology.faces.map { $0.names.sorted() }
    }

    @Test func aPatternOfAPatternRepeatsItWhole() async throws {
        let built = try await build(document("""
          ring = circularPattern(Arm, instances = 4, axis = [0, 0, 1])
          stack = linearPattern(ring, instances = 3, spacing = 10, axis = [0, 0, 1])
        """))
        let ring = try id("ring", in: built.contents), stack = try id("stack", in: built.contents)
        #expect(built.evaluation.states[stack]?.error == nil, "\(built.evaluation.states[stack]?.error ?? "")")
        // The ring is the arm and its three copies; each of the stack's
        // two steps is all four again, the arm's copy among them.
        let round = [[80.0, -2, 0, 90, 2, 3], [98, -20, 0, 102, -10, 3], [98, 10, 0, 102, 20, 3]]
        #expect(boxes("ring", built) == round)
        let above = (round + [[110, -2, 0, 120, 2, 3]]).flatMap { box in
            [10.0, 20].map { [box[0], box[1], box[2] + $0, box[3], box[4], box[5] + $0] }
        }
        #expect(boxes("stack", built) == above.sorted { $0.lexicographicallyPrecedes($1) })
        #expect(Set(built.evaluation.shownParts[stack] ?? []).count == 8, "each copy a part of its own")
        #expect(built.evaluation.shownParts[ring]?.count == 3)
        // Counted as the arm again, each of them.
        let table = built.contents.table(of: BillOfMaterials(name: "All"))
        #expect(table.rows.map(\.label) == ["Arm"] && table.rows.first?.quantity == 12)
        #expect(built.contents.script.contains("\n  stack = linearPattern(ring, instances = 3"), "\(built.contents.script)")
    }

    @Test func aPatternOfAPatternOfAPatternGoesAllTheWayDown() async throws {
        let built = try await build(document("""
          ring = circularPattern(Arm, instances = 4, axis = [0, 0, 1])
          stack = linearPattern(ring, instances = 2, spacing = 10, axis = [0, 0, 1])
          rows = linearPattern(stack, instances = 3, spacing = 100, axis = [0, 1, 0])
        """))
        let rows = try id("rows", in: built.contents)
        #expect(built.evaluation.states[rows]?.error == nil)
        #expect(built.evaluation.shownParts[rows]?.count == 16, "two more of the eight")
        #expect(parts(built).count == 24, "the arm, three round, four above and sixteen beside")
        #expect(built.contents.table(of: BillOfMaterials(name: "All")).rows.first?.quantity == 24)
    }

    @Test func aPatternOfAnInstanceRepeatsWhatItShows() async throws {
        let built = try await build(document("""
          shown = instance(Arm.pad, position = [0, 0, 50])
          row = linearPattern(shown, instances = 3, spacing = 20, axis = [0, 1, 0])
        """, material: "material = \"aluminum\""))
        let row = try id("row", in: built.contents)
        #expect(built.evaluation.states[row]?.error == nil, "\(built.evaluation.states[row]?.error ?? "")")
        #expect(boxes("shown", built) == [[110, -2, 50, 120, 2, 53]])
        #expect(boxes("row", built) == [[110, 18, 50, 120, 22, 53], [110, 38, 50, 120, 42, 53]])
        // Each is the arm, of what the arm is made of, and counted as it.
        let copies = built.evaluation.model.parts.filter { built.evaluation.featureIDs[$0.id] == row }
        #expect(copies.count == 2 && copies.allSatisfy { $0.object.material == .aluminum })
        #expect(built.contents.table(of: BillOfMaterials(name: "All")).rows.first?.quantity == 4)
        // A drawing of everything draws each of them.
        var drawing = Drawing(name: "All")
        drawing.drawsEverything = true
        let drawnFor = built.contents.bodies(drawnBy: drawing)
        #expect(drawnFor.contains(row))
        let evaluator = Evaluator()
        _ = await evaluator.evaluate(built.contents)
        let sources = await evaluator.drawingSources(drawnFor, in: built.contents)
        #expect(sources.count == 4, "the arm, the instance and the two copies of it")
        #expect(sources.allSatisfy { abs($0.volume - arm) < 1e-6 })
    }

    @Test func aPatternOfAPartRepeatsAllThatIsInIt() async throws {
        // A part of an arm and a peg, the peg repeated in it; then the part
        // repeated whole, and an instance of it, which shows the peg's
        // copy as it shows the peg.
        let built = try await build("""
        Holder = part(position = [100, 0, 0]) {
          Arm = body() {
            pad = box(length = 10, width = 4, height = 3, position = [15, 0, 1.5])
          }
          Peg = body() {
            pin = box(length = 2, width = 2, height = 8, position = [15, 10, 4])
          }
          pegs = linearPattern(Peg, instances = 2, spacing = 6, axis = [0, 1, 0])
        }
        row = linearPattern(Holder, instances = 3, spacing = 50, axis = [0, 0, 1])
        shown = instance(Holder, position = [-100, 0, 0])
        turned = circularPattern(shown, instances = 2, axis = [0, 0, 1])
        """)
        for name in ["pegs", "row", "shown", "turned"] {
            let state = built.evaluation.states[try id(name, in: built.contents)]
            #expect(state?.error == nil, "\(name): \(state?.error ?? "")")
        }
        // The arm, the peg and the peg's copy, each time.
        #expect(boxes("row", built) == [
            [110, -2, 50, 120, 2, 53], [110, -2, 100, 120, 2, 103],
            [114, 9, 50, 116, 11, 58], [114, 9, 100, 116, 11, 108],
            [114, 15, 50, 116, 17, 58], [114, 15, 100, 116, 17, 108],
        ])
        #expect(boxes("shown", built) == [[-90, -2, 0, -80, 2, 3], [-86, 9, 0, -84, 11, 8], [-86, 15, 0, -84, 17, 8]])
        #expect(boxes("turned", built) == [[80, -2, 0, 90, 2, 3], [84, -17, 0, 86, -15, 8], [84, -11, 0, 86, -9, 8]])
        let table = built.contents.table(of: BillOfMaterials(name: "All"))
        #expect(table.rows.map(\.quantity).reduce(0, +) == 15, "five holders of an arm and two pegs: \(table.rows.map { "\($0.label) \($0.quantity)" })")
    }

    @Test func aBodyWithAPatternInItIsRepeatedWithItsCopies() async throws {
        // A plate with a boss repeated in it, then the plate repeated, and
        // that row repeated: every copy is the plate with both bosses.
        let built = try await build("""
        Plate = body() {
          base = box(length = 20, width = 20, height = 5)
          s = sketch(on = offsetPlane(XY, offset = 2.5)) {
            c = circle(center = [5, 0], radius = 2)
            fixed(c.center)
            radius(c, 2)
          }
          boss = extrude(s, length = 10)
          pair = linearPattern([boss], instances = 2, spacing = -10, axis = [1, 0, 0])
        }
        row = linearPattern(Plate, instances = 3, spacing = 40, axis = [1, 0, 0])
        grid = linearPattern(row, instances = 2, spacing = 40, axis = [0, 1, 0])
        """)
        let boss: Double = .pi * 4 * 10
        let plate = 2000 + 2 * boss
        #expect(abs((drawn(built)["pair"] ?? 0) - plate) < 0.05)
        #expect(boxes("row", built) == [[30, -10, -2.5, 50, 10, 12.5], [70, -10, -2.5, 90, 10, 12.5]])
        #expect(boxes("grid", built) == [
            [-10, 30, -2.5, 10, 50, 12.5], [30, 30, -2.5, 50, 50, 12.5], [70, 30, -2.5, 90, 50, 12.5],
        ])
        let pair = try id("pair", in: built.contents), grid = try id("grid", in: built.contents)
        let whole = try #require(built.evaluation.model.parts.first { built.evaluation.featureIDs[$0.id] == pair })
        let copies = built.evaluation.model.parts.filter { built.evaluation.featureIDs[$0.id] == grid }
        #expect(copies.count == 3 && copies.allSatisfy { $0.mesh.vertices.count == whole.mesh.vertices.count })
    }

    @Test func aMirrorOrAScaledPatternIsBuiltFromAllThatIsShown() async throws {
        let built = try await build(document("""
          ring = circularPattern(Arm, instances = 4, axis = [0, 0, 1])
          image = mirror(ring, origin = [0, 0, 10], normal = [0, 0, 1])
          shown = instance(Arm.pad, position = [0, 0, 50])
          grown = scaledPattern(shown, instances = 2, factor = 2)
          twin = mirror(shown, origin = [0, 0, 0], normal = [1, 0, 0])
        """))
        let solids = drawn(built)
        #expect(abs((solids["image"] ?? 0) - 4 * arm) < 1e-6, "the arm and its three copies, mirrored: \(solids)")
        #expect(abs((solids["grown"] ?? 0) - 8 * arm) < 1e-6)
        #expect(abs((solids["twin"] ?? 0) - arm) < 1e-6)
        let image = try #require(built.evaluation.states[try id("image", in: built.contents)]?.info)
        #expect(abs(image.min.z - 17) < 1e-6 && abs(image.max.z - 20) < 1e-6)
        let twin = try #require(built.evaluation.states[try id("twin", in: built.contents)]?.info)
        #expect(abs(twin.min.x - 80) < 1e-6 && abs(twin.min.z - 50) < 1e-6, "the instance where it is shown, mirrored")
        // A copy's faces carry the ring's name for the copy, which tells
        // them from the arm's own and from one another's.
        let names = try faceNames("image", built)
        #expect(names.count == 24)
        #expect(Set(names).count == 24, "no two faces called the same: \(names)")
        #expect(names.filter { $0.contains("ring.copy2") }.count == 6)
        #expect(names.filter { face in !face.contains { $0.hasPrefix("ring.copy") } }.count == 6, "the arm's own")
    }

    @Test func aPatternOfAPatternIsATool() async throws {
        // A peg repeated along a plate, and that row repeated across it:
        // the row cuts where its two copies are, and the rows where the
        // peg and both copies are, a step across.
        let built = try await build("""
        Plate = body() {
          base = box(length = 60, width = 30, height = 5)
          Peg = body() {
            pin = cylinder(radius = 2, height = 10, position = [-20, -6, 0])
          }
          pegs = linearPattern(Peg, instances = 3, spacing = 20, axis = [1, 0, 0])
          more = linearPattern(pegs, instances = 2, spacing = 12, axis = [0, 1, 0])
          cut(pegs)
          bored = cut(more)
        }
        """)
        let bored = try id("bored", in: built.contents)
        #expect(built.evaluation.states[bored]?.error == nil, "\(built.evaluation.states[bored]?.error ?? "")")
        let volume = built.evaluation.states[bored]?.info?.volume ?? 0
        let hole: Double = .pi * 4 * 5
        #expect(abs(volume - (9000 - 5 * hole)) < 0.05, "five holes: \(volume)")
        // Each hole's wall is named for the copy that cut it.
        let walls = try faceNames("bored", built).filter { $0.contains { $0.hasSuffix("pin_side") } }
        #expect(walls.count == 5 && Set(walls).count == 5, "\(walls)")
        #expect(walls.contains(["more.copy1", "more.pin_side", "pegs.copy2"]))
        #expect(walls.contains(["more.copy1", "more.pin_side"]), "the peg itself, a step across")
        #expect(walls.contains(["pegs.copy1", "pegs.pin_side"]))
    }

    @Test func whatCannotBeRepeatedIsRefused() async throws {
        // What has no solid to show again is refused as it is read.
        #expect {
            try DocumentContents(script: self.document("row = linearPattern(Arm.s, instances = 3, spacing = 20, axis = [0, 1, 0])"))
        } throws: { error in
            "\(error)".contains("repeats a body, a part, an instance or another pattern of bodies, and s is a sketch")
        }

        // A part with no solid in it, and one the pattern is itself in.
        let built = try await build("""
        Empty = part() {
          s = sketch(on = XY) {
            e0 = line(start = [0, 0], end = [10, 0])
          }
        }
        none = linearPattern(Empty, instances = 2, spacing = 20, axis = [0, 1, 0])
        Holder = part() {
          Arm = body() {
            pad = box(length = 10, width = 4, height = 3)
          }
          itself = linearPattern(Holder, instances = 2, spacing = 20, axis = [0, 1, 0])
          gone = circularPattern(Arm, instances = 4, axis = [0, 0, 1], suppressed = true)
          again = linearPattern(gone, instances = 2, spacing = 20, axis = [0, 1, 0])
          flipped = mirror(gone, origin = [0, 0, 0], normal = [1, 0, 0])
        }
        """)
        func error(_ name: String) throws -> String? { built.evaluation.states[try id(name, in: built.contents)]?.error }
        #expect(try error("none") == "Empty shows no solid to repeat.")
        #expect(try error("itself") == "It is in Holder, which it repeats, and would repeat itself.")
        #expect(try error("again") == "It repeats gone, which is suppressed.")
        #expect(try error("flipped") == "It repeats gone, which is suppressed.")
        #expect(parts(built).map(\.name).filter { $0 != "s" } == ["pad"], "and none of them places anything")
    }

    @Test func patternsThatRepeatEachOtherAreRefused() async throws {
        // Not to be written, since each statement names what is before it,
        // but a history can be put together so.
        var contents = try DocumentContents(script: document("""
          one = circularPattern(Arm, instances = 4, axis = [0, 0, 1])
          two = linearPattern(one, instances = 2, spacing = 10, axis = [0, 0, 1])
        """))
        let one = try id("one", in: contents), two = try id("two", in: contents)
        let at = try #require(contents.features.firstIndex { $0.id == one })
        contents.features[at] = try #require(contents.features[at].apart(true, naming: two))
        let evaluation = await Evaluator().evaluate(contents)
        #expect(evaluation.states[one]?.error != nil && evaluation.states[two]?.error != nil)
        #expect(evaluation.shownParts[one] == nil && evaluation.shownParts[two] == nil)
        // And an instance of a pattern shows it whole.
        let built = try await build(document("""
          ring = circularPattern(Arm, instances = 4, axis = [0, 0, 1])
          lifted = instance(ring, position = [0, 0, 30])
        """))
        #expect(boxes("lifted", built).count == 4)
        #expect(built.evaluation.states[try id("lifted", in: built.contents)]?.error == nil)
    }

    @Test func aDraftOfAPatternOrAnInstanceIsOfBodies() throws {
        let contents = try DocumentContents(script: document("""
          ring = circularPattern(Arm, instances = 4, axis = [0, 0, 1])
          shown = instance(Arm.pad, position = [0, 0, 50])
        """))
        for name in ["ring", "shown", "Holder"] {
            // Picked, it is what is repeated, whole: it has no solid of its
            // own for copies to be joined to.
            let picked = try id(name, in: contents)
            #expect(contents.repeatsShown(picked))
            let subject = try #require(contents.patternSubject(of: [picked]))
            #expect(subject.target == picked && subject.sources.isEmpty)
            var draft = try #require(contents.patternDraft(.linear, of: [picked], solidBox: nil))
            draft.isApart = true
            var scratch = contents
            let made = scratch.add(draft.kindOfFeature, named: draft.baseName)
            let row = try #require(draft.contents(adding: made, to: contents).feature(made.id))
            #expect(row.isPatternOfBodies && row.repeatedBody == picked, "\(name)")
        }
        #expect(!contents.repeatsShown(try id("pad", in: contents)))
    }

    /// The copies of a copy go as the body does, each seen through every
    /// pattern between them; those of an instance go as the instance does.
    @Test func copiesOfCopiesGoWhereWhatIsRepeatedGoes() async throws {
        let contents = try DocumentContents(script: document("""
          ring = circularPattern(Arm, instances = 4, axis = [0, 0, 1])
          stack = linearPattern(ring, instances = 2, spacing = 10, axis = [0, 0, 1])
          shown = instance(Arm.pad, position = [0, 0, 50], angle = 30deg, axis = [0, 0, 1])
          turned = circularPattern(shown, instances = 3, axis = [0, 1, 0])
        """))
        let pad = try id("pad", in: contents), holder = try id("Holder", in: contents)
        let stack = try id("stack", in: contents), turned = try id("turned", in: contents)
        let shown = try id("shown", in: contents)
        let known = contents.things
        let arm = try #require(known.thing(of: pad))
        let ofStack = try #require(known.thing(placing: stack, in: holder))
        #expect(ofStack.thing == arm && ofStack.isRepeated, "through the ring to the arm")
        let ofTurned = try #require(known.thing(placing: turned, in: holder))
        #expect(ofTurned.thing == .instance(shown) && ofTurned.isRepeated)

        let evaluator = Evaluator()
        let before = await evaluator.evaluate(contents)
        for (thing, pattern, count) in [(arm, stack, 4), (Thing.instance(shown), turned, 2)] {
            let slide = Placement(position: SIMD3(3, 5, 7), rotation: simd_quatd(angle: 0.4, axis: SIMD3(0, 0, 1)))
            var moved = contents
            moved.place(thing, at: slide.then(known.placement(of: thing)), known: known)
            let after = await evaluator.evaluate(moved)
            // How the thing went, in the document.
            let frame = known.frame(of: thing)
            let went = frame.then(slide).then(frame.inverse)
            var copies = 0
            for (part, source) in before.partSources where before.featureIDs[part] == pattern {
                let was = source.placement ?? .identity
                let about = try #require(before.copyMoves[part])
                let expected = about.then(went).then(about.inverse).then(was)
                let now = try #require(after.partSources[part]?.placement)
                #expect(simd_distance(now.position, expected.position) < 1e-9, "\(now.position) for \(expected.position)")
                #expect(simd_length((now.rotation * expected.rotation.inverse).imag) < 1e-9)
                #expect(simd_distance(now.position, was.position) > 1, "and it has moved")
                copies += 1
            }
            #expect(copies == count)
        }
    }
}

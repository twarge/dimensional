// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd
import Testing
@testable import DimensionalCore

/// An instance as a boolean's tool, which is in the body that uses it, and
/// a boolean's base and tool changing places (PartInstances.swift).
@Suite struct BooleanInstanceTests {
    private func build(_ text: String) async throws -> (contents: DocumentContents, evaluation: Evaluation) {
        let contents = try DocumentContents(script: text)
        let saved = contents.script
        #expect(try DocumentContents(script: saved).script == saved, "it reads back as it was written")
        return (contents, await Evaluator().evaluate(contents))
    }

    private func feature(_ name: String, in contents: DocumentContents) throws -> Feature {
        try #require(contents.features.first { $0.name == name })
    }

    private func volume(_ name: String, _ built: (contents: DocumentContents, evaluation: Evaluation)) throws -> Double {
        let state = built.evaluation.states[try feature(name, in: built.contents).id]
        #expect(state?.error == nil)
        return try #require(state?.info?.volume)
    }

    /// The icon: a cube of 100 bored with one cylinder, and with two
    /// instances of it turned to the other two ways.
    private let cube = """
        Body = body(material = "aluminum") {
          Box = box(length = 100, width = 100, height = 100)
          Rod = cylinder(radius = 30, height = 100, union = false)
          Bore = cut(Rod)
          Along = instance(Rod, axis = [1, 0, 0], angle = 90deg)
          Across = instance(Rod, axis = [0, 1, 0], angle = 90deg)
          Cross = cut([Along, Across])
        }
        """

    @Test func instancesOfAToolAreCutWhereTheyStand() async throws {
        let built = try await build(cube)
        #expect(built.evaluation.failures == 0)
        // Three cylinders through a cube: 3πr²h less what they share, by
        // inclusion and exclusion with the bicylinder 16r³/3 and the
        // tricylinder 8(2 − √2)r³.
        let r = 30.0
        let bored = 3 * Double.pi * r * r * 100 - 3 * 16 * r * r * r / 3 + 8 * (2 - 2.0.squareRoot()) * r * r * r
        #expect(abs(try volume("Cross", built) - (1e6 - bored)) < 1)
        // Used up, they are not drawn beside it; nor on a drawing, nor counted.
        #expect(built.evaluation.model.parts.count == 1)
        for name in ["Along", "Across"] {
            #expect(built.evaluation.states[try feature(name, in: built.contents).id]?.isConsumed == true)
        }
        var all = Drawing(name: "All")
        all.drawsEverything = true
        #expect(built.contents.bodies(drawnBy: all).count == 1)
    }

    @Test func aFaceAnInstanceLeavesIsNamedAfterTheInstance() async throws {
        let built = try await build("""
            Body = body() {
              Box = box(length = 20, width = 20, height = 20, position = [10, 10, 10])
              Copy = instance(Rod, position = [-90, 10, -10])
              Bore = cut(Copy)
              Round = fillet(radius = 1, edges = [edge(Box.end, Copy.Rod_side)])
            }
            Rod = cylinder(radius = 3, height = 50, position = [100, 0, 25])
            """)
        let box = try feature("Box", in: built.contents), bore = try feature("Bore", in: built.contents)
        #expect(abs(try volume("Bore", built) - (8000 - .pi * 9 * 20)) < 1e-3)
        #expect(try volume("Round", built) < volume("Bore", built))
        // The original is where it was, whole.
        #expect(abs(try volume("Rod", built) - .pi * 9 * 50) < 1e-3)
        #expect(built.evaluation.model.parts.count == 2)
        #expect(box.id != bore.id)
    }

    @Test func aSketchOnAFaceAnInstanceLeftIsOnTheSolidThatWasCut() async throws {
        // A pocket 10 × 10 × 5, and a pin 1 high on its floor: not on the
        // block the instance shows, which is elsewhere.
        let built = try await build("""
            Body = body() {
              Box = box(length = 20, width = 20, height = 20, position = [10, 10, 10])
              Copy = instance(Block, position = [-95, 5, 15])
              Pocket = cut(Copy)
              s = sketch(on = Copy.Block_start) {
                e0 = circle(center = [10, 10], radius = 1)
              }
              Pin = extrude(s, length = 1)
            }
            Block = box(length = 10, width = 10, height = 10, position = [105, 5, 5])
            """)
        #expect(abs(try volume("Pocket", built) - 7500) < 1e-6)
        let pin = try volume("Pin", built)
        #expect(abs(abs(pin - 7500) - .pi) < 1e-3, "\(pin)")
    }

    @Test func anInstanceABodyUsesIsInItAndMovesWithIt() async throws {
        // Given in the body's coordinates: the body is bored through the
        // middle wherever it stands, and wherever the rod's body does.
        for (body, rod) in [("", ""), ("position = [100, 0, 0]", ""), ("position = [100, 0, 0], angle = 30deg", "position = [0, 70, 0]")] {
            let built = try await build("""
                Body = body(\(body)) {
                  Box = box(length = 20, width = 20, height = 20, position = [10, 10, 10])
                  Copy = instance(Pillar.Rod, position = [10, 10, -10])
                  Bore = cut(Copy)
                }
                Pillar = body(\(rod)) {
                  Rod = cylinder(radius = 3, height = 50, position = [0, 0, 25])
                  Edge = chamfer(length = 0.5, edges = [edge(Rod.side, Rod.end)])
                }
                """)
            #expect(abs(try volume("Bore", built) - (8000 - .pi * 9 * 20)) < 1e-3, "\(body) \(rod)")
            let copy = try feature("Copy", in: built.contents), box = try feature("Box", in: built.contents)
            #expect(built.contents.bodyMembership[copy.id] == box.id)
            #expect(built.contents.script.contains("\n  Copy = instance("), "it is written in the body's braces")
            // Nor is it a thing of its own to drag or to mate.
            #expect(!built.contents.things.things(in: nil).contains(.instance(copy.id)))
        }
    }

    @Test func anInstanceOfASolidMadeInTheBodyMovesWithTheBody() async throws {
        // A cube bored three ways by one cylinder and two instances of it:
        // the same wherever the body is put.
        var volumes = [Double]()
        for place in ["", ", position = [100, 0, 0]", ", position = [5, 7, 9], axis = [1, 1, 0], angle = 40deg"] {
            let built = try await build("""
                Body = body(material = "aluminum"\(place)) {
                  Box = box(length = 100, width = 100, height = 100, position = [50, 50, 50])
                  Rod = cylinder(radius = 30, height = 100, position = [50, 50, 50], union = false)
                  Along = instance(Rod, position = [0, 100, 0], axis = [1, 0, 0], angle = 90deg)
                  Across = instance(Rod, position = [0, 0, 100], axis = [0, 1, 0], angle = 90deg)
                  Cut = cut([Rod, Along, Across])
                }
                """)
            #expect(built.evaluation.failures == 0)
            volumes.append(try volume("Cut", built))
        }
        let r = 30.0
        let bored = 3 * Double.pi * r * r * 100 - 3 * 16 * r * r * r / 3 + 8 * (2 - 2.0.squareRoot()) * r * r * r
        for found in volumes { #expect(abs(found - (1e6 - bored)) < 1) }
    }

    @Test func anInstanceWrittenOutsideTheBodyThatUsesItIsReadIntoIt() async throws {
        let contents = try DocumentContents(script: """
            Body = body(position = [100, 0, 0]) {
              Box = box(length = 20, width = 20, height = 20, position = [10, 10, 10])
              Bore = cut(Copy)
            }
            Rod = cylinder(radius = 3, height = 50, position = [0, 0, 25])
            Copy = instance(Rod, position = [10, 10, -10])
            """)
        let saved = contents.script
        let inBraces = try #require(saved.range(of: "\n  Copy = instance(Rod, position = [10, 10, -10])\n  Bore = cut(Copy)\n}"))
        #expect(!saved[inBraces.upperBound...].contains("Copy"))
        #expect(try DocumentContents(script: saved).script == saved)
        let evaluation = await Evaluator().evaluate(contents)
        #expect(abs(try volume("Bore", (contents, evaluation)) - (8000 - .pi * 9 * 20)) < 1e-3)
        // The body is built whole: nothing of it waits on what is outside.
        #expect(contents.buildOrder.turns.isEmpty)
    }

    @Test func anInstanceInABodysBracesThatTheBodyDoesNotUseIsRefused() throws {
        #expect {
            try DocumentContents(script: """
                Body = body() {
                  Box = box(length = 20, width = 20, height = 20, position = [10, 10, 10])
                  Copy = instance(Rod, position = [10, 10, -10])
                }
                Rod = cylinder(radius = 3, height = 50, position = [0, 0, 25])
                """)
        } throws: { error in
            (error as? ScriptError)?.message.contains("'Copy' is used by nothing in 'Body'") == true
        }
        // Used by two bodies it is in neither, and stands in its part.
        let shared = try DocumentContents(script: """
            One = body() {
              Box = box(length = 20, width = 20, height = 20, position = [10, 10, 10])
              Bore = cut(Copy)
            }
            Two = body() {
              Slab = box(length = 20, width = 20, height = 5, position = [10, 10, 32.5])
              Hole = cut(Copy)
            }
            Rod = cylinder(radius = 3, height = 50, position = [0, 0, 25])
            Copy = instance(Rod, position = [10, 10, -10])
            """)
        let copy = try feature("Copy", in: shared)
        #expect(shared.bodyMembership[copy.id] == copy.id)
        #expect(shared.script.contains("\nCopy = instance(Rod, position = [10, 10, -10])\n"))
    }

    @Test func anInstanceTakenIntoABodyOrLetGoStaysWhereItStands() async throws {
        // The box's body stands 100 along X, and the instance shows the
        // rod through the middle of the box: where its own placement puts
        // the rod as built, the rod's body standing 50 along Y or not.
        let loose = try DocumentContents(script: """
            Body = body(position = [100, 0, 0]) {
              Box = box(length = 20, width = 20, height = 20, position = [10, 10, 10])
            }
            Pillar = body(position = [0, 50, 0]) {
              Rod = cylinder(radius = 3, height = 50, position = [0, 0, 25])
            }
            Copy = instance(Pillar.Rod, position = [110, 10, -10])
            """)
        let box = try feature("Box", in: loose), copy = try feature("Copy", in: loose)
        func position(_ contents: DocumentContents) throws -> SIMD3<Double> {
            guard case let .instance(instance) = try feature("Copy", in: contents).kind else { return .zero }
            return instance.placement.position
        }
        var used = loose
        let cut = used.add(.boolean(Feature.Boolean(operation: .cut, target: box.id, tools: [copy.id])), named: "Bore")
        used = used.inBodyOrder()
        used.keepSketchesInPlace(since: loose)
        #expect(used.bodyMembership[copy.id] == box.id)
        #expect(simd_distance(try position(used), SIMD3(10, 10, -10)) < 1e-9)
        let evaluation = await Evaluator().evaluate(used)
        #expect(abs(try volume("Bore", (used, evaluation)) - (8000 - .pi * 9 * 20)) < 1e-3)
        #expect(try DocumentContents(script: used.script).script == used.script)

        var freed = used
        freed.remove([cut.id])
        freed.keepSketchesInPlace(since: used)
        #expect(freed.bodyMembership[copy.id] == copy.id)
        #expect(simd_distance(try position(freed), SIMD3(110, 10, -10)) < 1e-9)
    }

    @Test func aPartAndAPatternAreToolsWhole() async throws {
        let part = try await build("""
            Body = body() {
              Box = box(length = 100, width = 20, height = 20, position = [50, 10, 10])
              Copy = instance(Pins, position = [10, 10, 0])
              Cut = cut(Copy)
            }
            Pins = part(position = [0, 500, 0]) {
              One = cylinder(radius = 2, height = 20, position = [0, 0, 10])
              Two = cylinder(radius = 2, height = 20, position = [30, 0, 10])
            }
            """)
        #expect(abs(try volume("Cut", part) - (40000 - 2 * .pi * 4 * 20)) < 1e-3)
        let pattern = try await build("""
            Pin = cylinder(radius = 2, height = 20, position = [10, 10, 10])
            Body = body() {
              Box = box(length = 100, width = 20, height = 20, position = [50, 10, 10])
              Row = linearPattern(Pin, instances = 4, spacing = 20, axis = [1, 0, 0])
              Cut = cut(Row)
            }
            """)
        // The three copies, and not the original.
        #expect(abs(try volume("Cut", pattern) - (40000 - 3 * .pi * 4 * 20)) < 1e-3)
        // And of a pin in another body, named through that body, which
        // is written by the body's own name.
        let through = try await build("""
            Body = body() {
              Box = box(length = 100, width = 20, height = 20, position = [50, 10, 10])
              Row = linearPattern(Pillar.Pin, instances = 4, spacing = 20, axis = [1, 0, 0])
              Cut = cut(Row)
            }
            Pillar = body() {
              Pin = cylinder(radius = 2, height = 20, position = [10, 10, 10])
              Edge = chamfer(length = 0.5, edges = [edge(Pin.side, Pin.end)])
            }
            """)
        #expect(through.evaluation.failures == 0)
        #expect(through.contents.script.contains("\n  Row = linearPattern(Pillar, "), "\(through.contents.script)")
        let holes = 40000 - (try volume("Cut", through))
        #expect(holes > 3 * .pi * 4 * 19 && holes < 3 * .pi * 4 * 20, "\(holes)")
    }

    @Test func aPatternOfBodiesABodyUsesIsInItAndMovesWithIt() async throws {
        // A pin left apart in the body, and a row of it: four holes
        // along the body, however the body is turned.
        for place in ["", "position = [100, 0, 0]", "position = [5, 7, 9], axis = [0, 0, 1], angle = 90deg"] {
            let built = try await build("""
                Body = body(\(place)) {
                  Box = box(length = 100, width = 20, height = 20, position = [50, 10, 10])
                  Pin = cylinder(radius = 2, height = 20, position = [10, 10, 10], union = false)
                  Row = linearPattern(Pin, instances = 4, spacing = 20, axis = [1, 0, 0])
                  Cut = cut([Pin, Row])
                }
                """)
            #expect(built.evaluation.failures == 0)
            #expect(abs(try volume("Cut", built) - (40000 - 4 * .pi * 4 * 20)) < 1e-3, "\(place)")
            let row = try feature("Row", in: built.contents), box = try feature("Box", in: built.contents)
            #expect(built.contents.bodyMembership[row.id] == box.id)
            #expect(built.contents.script.contains("\n  Row = linearPattern(Pin, instances = 4"), "\(built.contents.script)")
            #expect(built.contents.buildOrder.turns.isEmpty)
        }
        // Written outside the body that uses it, it is read into it; and
        // one in the braces that the body does not use is refused.
        let outside = try DocumentContents(script: """
            Body = body(position = [100, 0, 0]) {
              Box = box(length = 100, width = 20, height = 20, position = [50, 10, 10])
              Pin = cylinder(radius = 2, height = 20, position = [10, 10, 10], union = false)
              Cut = cut([Pin, Row])
            }
            Row = circularPattern(Body.Pin, instances = 2, axis = [0, 0, 1], center = [50, 10, 0])
            """)
        #expect(outside.script.contains("\n  Row = circularPattern(Pin, "), "\(outside.script)")
        #expect(try DocumentContents(script: outside.script).script == outside.script)
        let evaluation = await Evaluator().evaluate(outside)
        #expect(abs(try volume("Cut", (outside, evaluation)) - (40000 - 2 * .pi * 4 * 20)) < 1e-3)
        #expect {
            try DocumentContents(script: """
                Body = body() {
                  Box = box(length = 100, width = 20, height = 20, position = [50, 10, 10])
                  Pin = cylinder(radius = 2, height = 20, position = [10, 10, 10], union = false)
                  Row = linearPattern(Pin, instances = 4, spacing = 20, axis = [1, 0, 0])
                }
                """)
        } throws: { error in
            (error as? ScriptError)?.message.contains("'Row' is used by nothing in 'Body'") == true
        }
    }

    @Test func aBodyIsCutByAnInstanceOfItself() async throws {
        // Wherever it stands: the instance is a move of it in its own
        // coordinates.
        for place in ["", "position = [100, 0, 0]"] {
            let built = try await build("""
                Body = body(\(place)) {
                  Box = box(length = 20, width = 20, height = 20, position = [10, 10, 10])
                  Copy = instance(Box, position = [15, 0, 0])
                  Step = cut(Copy)
                }
                """)
            #expect(abs(try volume("Step", built) - 6000) < 1e-6, "\(place)")
        }
    }

    @Test func anInstanceWithItsOwnValuesCutsWithThem() async throws {
        var contents = try DocumentContents(script: """
            Body = body() {
              Box = box(length = 20, width = 20, height = 20, position = [10, 10, 10])
              Copy = instance(Rod, position = [10, 10, -10], overrides = { pin = "4 mm" })
              Bore = cut(Copy)
            }
            Rod = cylinder(radius = var 3 <= pin, height = 50, position = [0, 0, 25])
            """)
        contents.values = "pin = 3 mm"
        contents.resolveValues()
        let evaluation = await Evaluator().evaluate(contents)
        #expect(abs(try volume("Bore", (contents, evaluation)) - (8000 - .pi * 16 * 20)) < 1e-3)
    }

    @Test func anInstanceMovedCutsWhereItIsNow() async throws {
        var contents = try DocumentContents(script: """
            Body = body() {
              Box = box(length = 20, width = 20, height = 20, position = [10, 10, 10])
              Copy = instance(Rod, position = [10, 10, -10])
              Bore = cut(Copy)
            }
            Rod = cylinder(radius = 3, height = 50, position = [0, 0, 25])
            """)
        let evaluator = Evaluator()
        let before = await evaluator.evaluate(contents)
        let again = await evaluator.evaluate(contents)
        #expect(again.rebuilt == 0, "nothing changed, so nothing is built")
        let place = try #require(contents.features.firstIndex { $0.name == "Copy" })
        guard case var .instance(instance) = contents.features[place].kind else { return }
        instance.placement.position.x = 20
        contents.features[place].kind = .instance(instance)
        let after = await evaluator.evaluate(contents)
        #expect(abs(try volume("Bore", (contents, before)) - (8000 - .pi * 9 * 20)) < 1e-3)
        #expect(abs(try volume("Bore", (contents, after)) - (8000 - .pi * 9 * 10)) < 1e-3)
    }

    @Test func anInstanceIsNeverTheBase() async throws {
        var contents = DocumentContents()
        let block = contents.add(.box(Feature.Box()), named: "Block")
        let shown = contents.instance(of: block.id, at: Placement(position: SIMD3(5, 0, 0)))
        let copy = try #require(shown)
        let other = contents.add(.box(Feature.Box()), named: "Other")
        // Picked with a solid it is the tool, whichever was made first.
        let made = try #require(Feature.Boolean(.cut, of: [copy, other]))
        #expect(made.target == other.id && made.tools == [copy.id])
        #expect(Feature.Boolean(.cut, of: [copy, copy]) == nil)
        // And a hidden solid is the tool of one that is showing.
        var hidden = block
        hidden.isHidden = true
        #expect(Feature.Boolean(.cut, of: [hidden, other])?.target == other.id)
        #expect(Feature.Boolean(.cut, of: [block, other])?.target == block.id)

        // Made the base all the same, it says why that does nothing.
        let wrong = contents.add(.boolean(Feature.Boolean(operation: .cut, target: copy.id, tools: [other.id])), named: "Cut")
        let evaluation = await Evaluator().evaluate(contents)
        let error = try #require(evaluation.states[wrong.id]?.error)
        #expect(error.contains("is an instance") && error.contains("tool, not the base"))
        // And is not made it by a swap.
        contents.remove([wrong.id])
        let cut = contents.add(.boolean(made), named: "Cut")
        let before = contents
        contents.swapBase(of: cut.id, with: copy.id)
        #expect(contents == before)
    }

    @Test func baseAndToolChangePlaces() async throws {
        var contents = try DocumentContents(script: """
            Plate = body(material = "aluminum") {
              slab = box(length = 20, width = 20, height = 5, position = [10, 10, 2.5])
              Cut = cut(Pillar.Post)
            }
            Pillar = body(material = "steel") {
              Post = cylinder(radius = 3, height = 50, position = [10, 10, 25])
            }
            """)
        let cut = try feature("Cut", in: contents), post = try feature("Post", in: contents)
        contents.swapBase(of: cut.id, with: post.id)
        contents = contents.inBodyOrder()
        let evaluation = await Evaluator().evaluate(contents)
        #expect(evaluation.failures == 0)
        #expect(abs(try volume("Cut", (contents, evaluation)) - .pi * 9 * 45) < 1e-3)
        // Two bodies: the post is what is left, and the plate keeps its name.
        #expect(contents.body(containing: cut.id)?.base == post.id)
        #expect(try feature("slab", in: contents).bodyName == "Plate")
        #expect(contents.body(containing: cut.id)?.label == "Pillar")
        #expect(try feature("slab", in: contents).material != feature("Post", in: contents).material)
        let saved = try DocumentContents(script: contents.script)
        #expect(saved.script == contents.script)
        #expect(abs(try volume("Cut", (saved, await Evaluator().evaluate(saved))) - .pi * 9 * 45) < 1e-3)

        // And back.
        contents.swapBase(of: cut.id, with: try feature("slab", in: contents).id)
        #expect(abs(try volume("Cut", (contents, await Evaluator().evaluate(contents))) - (2000 - .pi * 9 * 5)) < 1e-3)
    }

    @Test func aPieceMadeInTheBodyTakesTheBodyWithIt() async throws {
        var contents = try DocumentContents(script: """
            Body = body(material = "aluminum", position = [7, 0, 0]) {
              slab = box(length = 20, width = 20, height = 5, position = [10, 10, 2.5])
              Post = cylinder(radius = 3, height = 50, position = [10, 10, 25], union = false)
              Cut = cut(Post)
            }
            """)
        let cut = try feature("Cut", in: contents), post = try feature("Post", in: contents)
        contents.swapBase(of: cut.id, with: post.id)
        contents = contents.inBodyOrder()
        let saved = try DocumentContents(script: contents.script)
        #expect(saved.script == contents.script)
        for each in [contents, saved] {
            let evaluation = await Evaluator().evaluate(each)
            #expect(evaluation.failures == 0)
            #expect(abs(try volume("Cut", (each, evaluation)) - .pi * 9 * 45) < 1e-3)
            let post = try feature("Post", in: each)
            #expect(post.bodyName == "Body" && post.material != nil)
            #expect(abs((post.bodyPlacement?.position.x ?? 0) - 7) < 1e-9)
            #expect(each.bodyMembership[try feature("slab", in: each).id] == post.id)
            #expect(evaluation.model.parts.count == 1)
        }
    }

    @Test func aBooleanThatLeavesNothingSaysSo() async throws {
        func error(_ statement: String) async throws -> String? {
            let built = try await build("""
                Body = body() {
                  Rod = cylinder(radius = 3, height = 10, position = [0, 0, 5])
                  Box = box(length = 20, width = 20, height = 10, position = [0, 0, 5], union = false)
                  Away = sphere(radius = 2, position = [50, 0, 0], union = false)
                  \(statement)
                }
                """)
            return built.evaluation.states[try feature("Out", in: built.contents).id]?.error
        }
        #expect(try await error("Out = cut(Box)")?.contains("the tool takes away all of the base") == true)
        #expect(try await error("Out = cut([Box, Away])")?.contains("the tools take away all of the base") == true)
        #expect(try await error("Out = intersect(Away)") == "Nothing is left: the solids do not overlap.")
        #expect(try await error("Out = cut(Away)") == nil)
    }
}

// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd
import Testing
@testable import DimensionalCore

/// A square of `side` with a corner at `corner`, as the lines of a sketch.
private func square(_ side: Double, at corner: SIMD2<Double> = .zero) -> String {
    let (x0, y0, x1, y1) = (corner.x, corner.y, corner.x + side, corner.y + side)
    return """
      e0 = line(start = [\(x0), \(y0)], end = [\(x1), \(y0)])
      e1 = line(start = [\(x1), \(y0)], end = [\(x1), \(y1)])
      e2 = line(start = [\(x1), \(y1)], end = [\(x0), \(y1)])
      e3 = line(start = [\(x0), \(y1)], end = [\(x0), \(y0)])
    """
}

/// The tree as text: each row by what it is called, with what is under it
/// in brackets.
private func outline(_ contents: DocumentContents) -> String {
    func said(_ node: FeatureNode) -> String {
        let name: String = switch node.content {
        case let .body(label, _, _): label
        case let .feature(feature): feature.name
        case .constraints: "constraints"
        }
        return node.children.isEmpty ? name : "\(name)[\(node.children.map(said).joined(separator: " "))]"
    }
    return contents.tree.map(said).joined(separator: " ")
}

/// The row of a feature by its name, or of a body by what it is called.
private func row(_ name: String, in contents: DocumentContents) throws -> String {
    if let body = contents.bodies.first(where: { $0.isShown && $0.label == name }) { return "body-\(body.base.uuidString)" }
    return try #require(contents.features.first { $0.name == name }).id.uuidString
}

private func volumes(_ contents: DocumentContents) async -> [String: Double] {
    let evaluation = await Evaluator().evaluate(contents)
    var found = [String: Double]()
    for feature in contents.features {
        guard let state = evaluation.states[feature.id], state.error == nil, !state.isConsumed, let info = state.info else { continue }
        found[feature.name] = (info.volume * 1000).rounded() / 1000
    }
    return found
}

@Suite struct TreeMovingTests {
    private func parts() throws -> DocumentContents {
        try DocumentContents(script: """
        Rig = part() {
          rail = box(length = 40, width = 4, height = 4, position = [20, 2, 2])
          post = box(length = 4, width = 4, height = 30, position = [2, 2, 15])
          stand = box(length = 10, width = 10, height = 10, position = [5, 5, 5])
        }
        Lid = part(position = [100, 0, 0]) {
          cap = box(length = 10, width = 10, height = 2, position = [5, 5, 1])
        }
        loose = sphere(radius = 3)
        other = sphere(radius = 2)
        """).inBodyOrder().inPartOrder()
    }

    @Test func aRowGoesBeforeOrAfterAnotherInItsPart() throws {
        let contents = try parts()
        #expect(outline(contents) == "Rig[rail post stand] Lid[cap] loose other")
        let stand = try row("stand", in: contents), rail = try row("rail", in: contents), post = try row("post", in: contents)
        let first = try #require(contents.placing([stand], at: .before(rail)))
        #expect(outline(first) == "Rig[stand rail post] Lid[cap] loose other")
        let second = try #require(contents.placing([rail], at: .after(post)))
        #expect(outline(second) == "Rig[post rail stand] Lid[cap] loose other")
        // Where it is already, there is nothing to do.
        #expect(contents.placing([post], at: .after(rail)) == nil)
        #expect(contents.placing([post], at: .before(stand)) == nil)
        // Nor beside itself.
        #expect(contents.placing([post], at: .before(post)) == nil)
        // And what is kept reads back as it is.
        #expect(try DocumentContents(script: first.script).features.map(\.name) == first.features.map(\.name))
    }

    @Test func aRowGoesIntoAnotherPartWhereItIsLetGoOf() async throws {
        let contents = try parts()
        let post = try row("post", in: contents), cap = try row("cap", in: contents), loose = try row("loose", in: contents)
        let moved = try #require(contents.placing([post], at: .before(cap)))
        #expect(outline(moved) == "Rig[rail stand] Lid[post cap] loose other")
        // It stands where it stood: the part it went into is elsewhere.
        let before = await Evaluator().evaluate(contents), after = await Evaluator().evaluate(moved)
        let id = try #require(contents.features.first { $0.name == "post" }).id
        let was = try #require(before.states[id]?.info), now = try #require(after.states[id]?.info)
        #expect(simd_length(was.center - now.center) < 1e-6)
        // Out of every part, beside what is in none; and several at once.
        let out = try #require(contents.placing([post, cap], at: .after(loose)))
        #expect(outline(out) == "Rig[rail stand] Lid loose post cap other")
        // Into a part by its row, and out of every part.
        let into = try #require(contents.placing([loose], at: .into(try row("Lid", in: contents))))
        #expect(outline(into) == "Rig[rail post stand] Lid[cap loose] other")
        let free = try #require(contents.placing([cap], at: .into(nil)))
        #expect(free.partOf[try #require(free.features.first { $0.name == "cap" }).id] == nil)
    }

    @Test func partsChangePlacesAndAPartGoesIntoAnother() throws {
        let contents = try parts()
        let rig = try row("Rig", in: contents), lid = try row("Lid", in: contents)
        let swapped = try #require(contents.placing([lid], at: .before(rig)))
        #expect(outline(swapped) == "Lid[cap] Rig[rail post stand] loose other")
        // A part's own bodies are kept together, before the parts in it.
        let nested = try #require(contents.placing([lid], at: .after(try row("stand", in: contents))))
        #expect(outline(nested) == "Rig[rail post stand Lid[cap]] loose other")
        #expect(contents.placing([lid], at: .after(try row("rail", in: contents))) == nil)
        #expect(contents.placing([lid], at: .into(rig)) == nested)
        // And the parts before what is in none.
        #expect(contents.placing([try row("loose", in: contents)], at: .before(rig)) == nil)
        // Not into itself, nor beside what is in it.
        #expect(contents.placing([rig], at: .into(rig)) == nil)
        #expect(contents.placing([rig], at: .before(try row("post", in: contents))) == nil)
    }

    private func block() throws -> DocumentContents {
        try DocumentContents(script: """
        Block = body() {
          base = box(length = 20, width = 20, height = 10, position = [10, 10, 5])
          hole = sketch(on = base.end) {
            e0 = circle(center = [10, 10], radius = 3)
          }
          bore = extrudeCut(hole, length = 10)
          round = fillet(radius = 2, edges = [edge(base.u_max, base.end)])
          bevel = chamfer(length = 1, edges = [edge(base.v_max, base.start)])
        }
        """)
    }

    @Test func aFeatureIsTakenUpAndDownItsBody() async throws {
        let contents = try block()
        #expect(outline(contents) == "Block[base bore[hole] round bevel]")
        let was = await volumes(contents)
        let bevel = try row("bevel", in: contents), bore = try row("bore", in: contents), round = try row("round", in: contents)
        let up = try #require(contents.placing([bevel], at: .before(bore)))
        #expect(outline(up) == "Block[base bevel bore[hole] round]")
        // Each changes what the one before it left, and the body ends
        // where it now ends.
        let names = Dictionary(uniqueKeysWithValues: up.features.map { ($0.id, $0.name) })
        let targets = up.features.reduce(into: [String: String]()) { found, feature in
            if let target = feature.target { found[feature.name] = names[target] }
        }
        #expect(targets == ["bevel": "base", "bore": "bevel", "round": "bore"])
        #expect(up.bodies.first?.features.compactMap { names[$0] } == ["base", "bevel", "bore", "round"])
        // The same things done in another order come to the same solid.
        let now = await volumes(up)
        #expect(now.count == 1)
        #expect(now["round"] == was["bevel"])
        // And back down again.
        let down = try #require(up.placing([bevel], at: .after(round)))
        #expect(outline(down) == "Block[base bore[hole] round bevel]")
        #expect(await volumes(down) == was)
        // Nothing goes before what the body starts from.
        #expect(contents.placing([bevel], at: .before(try row("base", in: contents))) == nil)
        #expect(contents.placing([try row("base", in: contents)], at: .after(bore)) == nil)
        // What is kept reads back as it is.
        #expect(try DocumentContents(script: up.script).script == up.script)
    }

    @Test func aHiddenBodyStaysHiddenWhenItEndsWithAnotherFeature() throws {
        var contents = try block()
        let tip = try #require(contents.bodies.first?.tip)
        contents.toggleShown([tip], used: [])
        #expect(contents.feature(tip)?.isHidden == true)
        let bevel = try row("bevel", in: contents), bore = try row("bore", in: contents)
        let up = try #require(contents.placing([bevel], at: .before(bore)))
        // It ends with the fillet now, which is what is hidden.
        let now = try #require(up.bodies.first?.tip)
        #expect(now != tip)
        #expect(up.feature(now)?.isHidden == true)
        #expect(up.feature(tip)?.isHidden == false)
    }

    @Test func aFeatureDoesNotGoBeforeWhatItIsMadeFrom() throws {
        let contents = try DocumentContents(script: """
        Block = body() {
          base = box(length = 20, width = 20, height = 10, position = [10, 10, 5])
          hole = sketch(on = base.end) {
            e0 = circle(center = [10, 10], radius = 3)
          }
          bore = extrudeCut(hole, length = 10)
          eased = chamfer(length = 0.5, edges = [edge(bore.e0, base.end)])
          round = fillet(radius = 2, edges = [edge(base.u_max, base.end)])
        }
        """)
        let eased = try row("eased", in: contents), bore = try row("bore", in: contents)
        // The chamfer is of an edge of the bore.
        #expect(contents.placing([eased], at: .before(bore)) == nil)
        #expect(contents.placing([bore], at: .after(eased)) == nil)
        #expect(contents.placing([eased], at: .after(try row("round", in: contents))) != nil)
    }

    @Test func whatUsedABodyUsesItAsItNowEnds() throws {
        var contents = try DocumentContents(script: """
        Block = body() {
          base = box(length = 20, width = 20, height = 10, position = [10, 10, 5])
          round = fillet(radius = 2, edges = [edge(base.u_max, base.end)])
          bevel = chamfer(length = 1, edges = [edge(base.v_max, base.start)])
        }
        twin = instance(Block.bevel, position = [40, 0, 0])
        ball = sphere(radius = 4)
        """)
        let ball = try #require(contents.features.first { $0.name == "ball" }).id
        let bevel = try #require(contents.features.first { $0.name == "bevel" }).id
        contents.add(.boolean(Feature.Boolean(operation: .union, target: ball, tools: [bevel])), named: "both")
        let moved = try #require(contents.placing([try row("bevel", in: contents)], at: .before(try row("round", in: contents))))
        let names = Dictionary(uniqueKeysWithValues: moved.features.map { ($0.id, $0.name) })
        let both = try #require(moved.features.first { $0.name == "both" })
        #expect(both.tools.compactMap { names[$0] } == ["round"])
    }

    @Test func aSketchGoesIntoABodyAndOutOfIt() throws {
        let contents = try DocumentContents(script: """
        Block = body() {
          base = box(length = 20, width = 20, height = 10, position = [10, 10, 5])
          round = fillet(radius = 2, edges = [edge(base.u_max, base.end)])
        }
        plan = sketch(on = XY) {
        \(square(4))
        }
        ball = sphere(radius = 4)
        """)
        #expect(outline(contents) == "Block[base round] plan ball")
        let plan = try row("plan", in: contents), block = try row("Block", in: contents)
        let inside = try #require(contents.placing([plan], at: .before(try row("round", in: contents))))
        #expect(outline(inside) == "Block[base plan round] ball")
        let last = try #require(contents.placing([plan], at: .into(block)))
        #expect(outline(last) == "Block[base round plan] ball")
        // In the body's braces, and out again beside the ball.
        #expect(last.script.contains("  plan = sketch("))
        let out = try #require(last.placing([plan], at: .after(try row("ball", in: last))))
        #expect(outline(out) == "Block[base round] ball plan")
        // A body is not put in a body, nor a feature in another's.
        #expect(contents.placing([try row("ball", in: contents)], at: .into(block)) == nil)
        #expect(contents.placing([try row("round", in: contents)], at: .after(plan)) == nil)
    }
}

@Suite struct ClipTests {
    @Test func aBodyIsCopiedWithWhatItIsMadeFromAndPastedUnderFreeNames() async throws {
        let contents = try DocumentContents(script: """
        Rig = part(position = [100, 0, 0]) {
          Block = body() {
            plan = sketch(on = XY) {
          \(square(10))
            }
            pad = extrude(plan, length = 5)
            round = fillet(radius = 1, edges = [edge(pad.e0, pad.end)])
          }
        }
        ball = sphere(radius = 4)
        """)
        let round = try #require(contents.features.first { $0.name == "round" })
        let clip = try #require(contents.clip(of: [round.id]))
        #expect(clip.copied == ["pad"])
        #expect(clip.context.isEmpty)
        // A document of its own, with the body and nothing else.
        let alone = try DocumentContents(script: clip.text)
        #expect(alone.features.map(\.name) == ["plan", "pad", "round"])
        // Pasted, it lies where the one it was copied from lies, in no
        // part, under names that were free.
        var pasted = contents
        let added = try pasted.paste(clip.text, reusing: clip.context)
        #expect(added.count == 3)
        // Called what they were, in a body of their own, and each the
        // kernel's own all the same.
        #expect(pasted.features.suffix(3).map(\.label) == ["plan", "pad", "round"])
        #expect(pasted.features.suffix(3).map(\.name) == ["plan~2", "pad~2", "round~2"])
        let built = await Evaluator().evaluate(pasted)
        let copy = try #require(pasted.features.last), was = try #require(built.states[round.id]?.info)
        let now = try #require(built.states[copy.id]?.info)
        #expect(built.states[copy.id]?.error == nil)
        #expect(abs(was.volume - now.volume) < 1e-6)
        #expect(simd_length(was.center - now.center) < 1e-6)
        #expect(pasted.rows(madeOf: added).map(\.features.count) == [3])
        // Into a part, it still does.
        var inPart = contents
        let rig = try #require(contents.features.first { $0.name == "Rig" }).id
        let again = try inPart.paste(clip.text, into: rig)
        #expect(again.allSatisfy { inPart.partOf[$0] == rig })
        let rebuilt = await Evaluator().evaluate(inPart)
        let other = try #require(inPart.features.last { $0.name == "round~2" })
        let there = try #require(rebuilt.states[other.id]?.info)
        #expect(simd_length(was.center - there.center) < 1e-6)
    }

    @Test func aPartIsCopiedWithAllThatIsInIt() throws {
        let contents = try DocumentContents(script: """
        Rig = part() {
          Frame = part() {
            rail = box(length = 40, width = 4, height = 4, position = [20, 2, 2])
          }
          stand = box(length = 10, width = 10, height = 10, position = [5, 5, 5])
        }
        loose = sphere(radius = 3)
        """)
        let rig = try #require(contents.features.first { $0.name == "Rig" })
        let clip = try #require(contents.clip(of: [rig.id]))
        var other = try DocumentContents(script: "ball = sphere(radius = 4)")
        let added = try other.paste(clip.text)
        #expect(added.count == 4)
        #expect(outline(other.inBodyOrder().inPartOrder()) == "Rig[stand Frame[rail]] ball")
        #expect(other.rows(madeOf: added).count == 1)
    }

    @Test func whatOnlyCameAlongIsNotMadeAgainWhereItWasCopiedFrom() throws {
        let contents = try DocumentContents(script: """
        Block = body() {
          base = box(length = 20, width = 20, height = 10, position = [10, 10, 5])
        }
        mark = sketch(on = Block.base.end) {
        \(square(4, at: SIMD2(2, 2)))
        }
        twin = instance(Block.base, position = [40, 0, 0])
        """)
        let mark = try #require(contents.features.first { $0.name == "mark" })
        let twin = try #require(contents.features.first { $0.name == "twin" })
        let clip = try #require(contents.clip(of: [mark.id, twin.id]))
        #expect(Set(clip.copied) == ["mark", "twin"])
        #expect(clip.context == ["Block.base": "base"])
        // In the document they came from: one more sketch on the same
        // face, and one more instance of the same body.
        var same = contents
        let added = try same.paste(clip.text, reusing: clip.context)
        #expect(added.count == 2)
        #expect(same.features.count { $0.name.hasPrefix("base") } == 1)
        let copy = try #require(same.features.first { added.contains($0.id) && $0.isSketch })
        #expect(copy.label == "mark 2")
        #expect(copy.attachment?.source == "base")
        // In another, the body comes too.
        var other = try DocumentContents(script: "base = sphere(radius = 4)")
        let all = try other.paste(clip.text)
        #expect(all.count == 3)
        let sketch = try #require(other.features.first { $0.isSketch })
        #expect(sketch.attachment?.source == "base~2")
    }

    @Test func whatIsCutIsAllOfWhatWasCopiedAndNoMore() throws {
        let contents = try DocumentContents(script: """
        Rig = part() {
          Block = body() {
            base = box(length = 20, width = 20, height = 10, position = [10, 10, 5])
            hole = sketch(on = base.end) {
              e0 = circle(center = [10, 10], radius = 3)
            }
            bore = extrudeCut(hole, length = 10)
          }
          ball = sphere(radius = 3)
        }
        loose = sphere(radius = 2)
        """)
        let named = Dictionary(uniqueKeysWithValues: contents.features.map { ($0.name, $0.id) })
        func names(_ ids: Set<UUID>) -> Set<String> { Set(contents.features.filter { ids.contains($0.id) }.map(\.name)) }
        // A feature of a body is its body, whole.
        let body = contents.clipped([try #require(named["bore"])])
        #expect(names(body.roots) == ["base"])
        #expect(names(body.owned) == ["base", "hole", "bore"])
        // A part is all that is in it.
        let part = contents.clipped([try #require(named["Rig"])])
        #expect(names(part.owned) == ["Rig", "base", "hole", "bore", "ball"])
        // And taken out, the rest is as it was.
        var cut = contents
        cut.remove(body.owned)
        #expect(Set(cut.features.map(\.name)) == ["Rig", "ball", "loose"])
    }

    @Test func textThatIsNoModelIsNotPasted() throws {
        var contents = try DocumentContents(script: "ball = sphere(radius = 4)")
        #expect(throws: (any Error).self) { try contents.paste("Dear Sir, I write to complain.") }
        #expect(throws: (any Error).self) { try contents.paste("") }
        #expect(contents.features.count == 1)
    }
}

// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import os
import simd
import Testing
@testable import DimensionalCore

/// Screws put in every hole of a Hole feature, with what goes with them.
@Suite struct HoleFastenerTests {
    /// A block 30 × 20 × 10 with a hole at (8, 10) and (22, 10) in its
    /// top, drilled as `hole` says, and `fasten` after it.
    private static func text(_ hole: String, _ fasten: String) -> String {
        """
        Body = body() {
          block = box(length = 30, width = 20, height = 10, position = [15, 10, 5])
          marks = sketch(on = block.end) {
            a = circle(center = [8, 10], radius = 1)
            b = circle(center = [22, 10], radius = 1)
          }
          drill = hole(marks, \(hole))
        }
        Screws = \(fasten)
        """
    }

    private static let clear = #"extent = throughAll, clearance = { size = "M3x0.5" }"#

    private func fastener(_ contents: DocumentContents) throws -> Feature.Fastener {
        guard case let .fastener(fastener)? = contents.features.first(where: { $0.name == "Screws" })?.kind else {
            throw KernelError("Screws is not a fastener")
        }
        return fastener
    }

    private func info(_ contents: DocumentContents) async throws -> SolidInfo {
        let feature = try #require(contents.features.first { $0.name == "Screws" })
        let state = try #require(await Evaluator().evaluate(contents).states[feature.id])
        #expect(state.error == nil, "\(state.error ?? "")")
        return try #require(state.info)
    }

    private func near(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Bool { simd_reduce_max(abs(a - b)) < 1e-3 }

    /// A debug build's frames for building a history, and for the screws in
    /// its holes, come to more than the half megabyte a task's thread has.
    @Test func aHistoryIsBuiltWithStackToSpare() async throws {
        let contents = try DocumentContents(script: Self.text(Self.clear, "fasten(Body.drill, length = 16, washer = true, nut = true)"))
        let deepest = OSAllocatedUnfairLock(initialState: 0)
        _ = await Evaluator().evaluate(contents, progress: { _ in
            let bytes = pthread_get_stacksize_np(pthread_self())
            deepest.withLock { $0 = max($0, bytes) }
        })
        #expect(deepest.withLock { $0 } >= 8 << 20)
    }

    @Test func aSocketHeadCapScrewGoesInEveryHoleTheSizeTheyAreFor() async throws {
        let contents = try DocumentContents(script: Self.text(Self.clear, "fasten(Body.drill, length = 16)"))
        let screws = try fastener(contents)
        #expect(screws.standard == "ISO4762" && screws.size == "M3" && screws.length == 16)
        #expect(screws.holes?.hole == "drill" && screws.holes?.nut == nil)
        let saved = contents.script
        #expect(saved.contains("Screws = fasten(Body.drill, length = 16)"), "\(saved)")
        #expect(try DocumentContents(script: saved).script == saved)
        // Two M3 × 16, their heads 5.5 across and 3 high on the top.
        let both = try await info(contents)
        #expect(near(both.min, SIMD3(5.25, 7.25, -6)) && near(both.max, SIMD3(24.75, 12.75, 13)), "\(both.min) … \(both.max)")
        // The block they are in stays.
        let evaluation = await Evaluator().evaluate(contents)
        let drill = try #require(contents.features.first { $0.name == "drill" })
        #expect(evaluation.states[drill.id]?.isConsumed == false)
    }

    @Test func washersUnderTheHeadAndANutOnTheFarSide() async throws {
        let text = Self.text(Self.clear, "fasten(Body.drill, head = hex, length = 20, washer = true, lockWasher = true, nut = { washer = true })")
        let contents = try DocumentContents(script: text)
        let screws = try fastener(contents)
        #expect(screws.standard == "ISO4017")
        #expect(screws.holes?.washer == true && screws.holes?.lockWasher == true)
        #expect(screws.holes?.nut?.washer == true && screws.holes?.nut?.lockWasher == false && screws.holes?.nut?.depth == nil)
        #expect(contents.script.contains(
            "Screws = fasten(Body.drill, head = hex, length = 20, washer = true, lockWasher = true, nut = { washer = true })"
        ), "\(contents.script)")
        #expect(try DocumentContents(script: contents.script).script == contents.script)

        // On the top, a 0.5 washer and a 0.8 lock washer, the hex head 2
        // high on them; the shank 20 down from under it; under the block,
        // where the holes come out, a washer and a 2.4 nut on it. The
        // washers, 7 across, are the widest.
        let all = try await info(contents)
        #expect(near(all.max, SIMD3(25.5, 13.5, 13.3)) && near(all.min, SIMD3(4.5, 6.5, -8.7)), "\(all.min) … \(all.max)")
        let stack = try screws.stack(in: try #require(contents.holeFeature(of: screws)?.hole), exit: 10)
        #expect(stack.map(\.fastener.standard) == ["ISO4017", "ISO7089", "DIN127", "ISO7089", "ISO4032"])
        #expect(stack.map(\.depth) == [-1.3, 0, -0.5, 10, 10.5])
        #expect(stack.map(\.facesIn) == [false, false, false, true, true])

        // A nut told its depth stands there, whatever the solid: 25 along
        // the hole, 15 under the block, its washer and then the nut further
        // on, past the screw's tip (but not a 30 screw's).
        var deeper = contents
        var told = screws
        told.holes?.nut?.depth = 25
        guard let index = deeper.features.firstIndex(where: { $0.name == "Screws" }) else { return }
        deeper.features[index].kind = .fastener(told)
        #expect(deeper.script.contains("nut = { washer = true, depth = 25 }"), "\(deeper.script)")
        let lower = try await info(deeper)
        #expect(abs(lower.min.z - -17.9) < 1e-3, "\(lower.min)")
        told.length = 30
        deeper.features[index].kind = .fastener(told)
        #expect(abs(try await info(deeper).min.z - -18.7) < 1e-3)

        // An offset lifts what is under the head, and the head.
        var lifted = screws
        lifted.holes?.offset = 1
        let raised = try lifted.stack(in: try #require(contents.holeFeature(of: screws)?.hole), exit: 10)
        #expect(raised.map(\.depth) == [-2.3, -1, -1.5, 10, 10.5])
    }

    @Test func aBillOfMaterialsCountsEachThingInEachHole() throws {
        let contents = try DocumentContents(script: Self.text(
            Self.clear, "fasten(Body.drill, length = 20, washer = true, nut = { lockWasher = true })"
        ))
        let screws = try fastener(contents)
        let items = contents.fastenerItems(of: screws)
        // Under a socket head, the small series washer that goes down
        // into its counterbore.
        #expect(items.map(\.fastener.title) == ["M3×20 ISO 4762", "M3 ISO 7092", "M3 DIN 127 B", "M3 ISO 4032"])
        #expect(items.allSatisfy { $0.count == 2 })
        // A washer under the nut, ISO 7089, as well: another thing to buy.
        var both = screws
        both.holes?.nut?.washer = true
        #expect(contents.fastenerItems(of: both).map(\.count) == [2, 2, 2, 2, 2])
        // The same washer under both: four of it.
        both.holes?.washerStandard = "ISO7089"
        #expect(contents.fastenerItems(of: both).map(\.count) == [2, 4, 2, 2])
        let rows = contents.table(of: BillOfMaterials(name: "All")).rows
        for title in ["M3×20 ISO 4762", "M3 ISO 7092", "M3 DIN 127 B", "M3 ISO 4032"] {
            #expect(rows.first { $0.label == title }?.quantity == 2, "\(title): \(rows.map { "\($0.label) × \($0.quantity)" })")
        }
    }

    @Test func aBlindOrATappedHoleHasNothingOnItsFarSide() throws {
        let blind = Self.text(#"depth = 6, clearance = { size = "M3x0.5" }"#, "fasten(Body.drill, length = 6, nut = true)")
        #expect(throws: ScriptError.self) { try DocumentContents(script: blind) }
        let tapped = Self.text(#"extent = throughAll, thread = { size = "M3x0.5", class = "6H" }"#, "fasten(Body.drill, length = 10, nut = true)")
        #expect(throws: ScriptError.self) { try DocumentContents(script: tapped) }
        // A hole at a tap drill, its thread unsaid, is tapped as well.
        let drilled = Self.text("diameter = 2.5, extent = throughAll", "fasten(Body.drill, length = 10, nut = true)")
        #expect(throws: ScriptError.self) { try DocumentContents(script: drilled) }
        // Washers under the head are another matter.
        let washed = try DocumentContents(script: Self.text(#"extent = throughAll, thread = { size = "M3x0.5", class = "6H" }"#, "fasten(Body.drill, length = 10, washer = true)"))
        let screws = try fastener(washed)
        #expect(screws.size == "M3" && screws.holes?.washer == true)
        guard let hole = washed.holeFeature(of: screws)?.hole else { return }
        #expect(hole.isTapped && !hole.takesNut)
        var nutted = screws
        nutted.holes?.nut = Feature.Fastener.Nut()
        #expect(throws: KernelError.self) { try nutted.stack(in: hole, exit: 10) }
    }

    @Test func aCountersunkHeadTakesNoWasherAndOthersAreRefused() throws {
        let sunk = Self.text(Self.clear, "fasten(Body.drill, head = countersunk, length = 12, washer = true)")
        #expect(throws: ScriptError.self) { try DocumentContents(script: sunk) }
        let both = Self.text(Self.clear, #"fasten(Body.drill, head = hex, standard = "DIN933", length = 12)"#)
        #expect(throws: ScriptError.self) { try DocumentContents(script: both) }
        let nut = Self.text(Self.clear, #"fasten(Body.drill, standard = "ISO4032", length = 12)"#)
        #expect(throws: ScriptError.self) { try DocumentContents(script: nut) }
        let noLength = Self.text(Self.clear, "fasten(Body.drill)")
        #expect(throws: ScriptError.self) { try DocumentContents(script: noLength) }
        let notAHole = Self.text(Self.clear, "fasten(block, length = 12)")
        #expect(throws: ScriptError.self) { try DocumentContents(script: notAHole) }
        // A standard of a head's own is written by it; another by its name.
        let din = try DocumentContents(script: Self.text(Self.clear, #"fasten(Body.drill, standard = "DIN912", length = 12)"#))
        #expect(din.script.contains(#"fasten(Body.drill, standard = "DIN912", length = 12)"#), "\(din.script)")
        let button = try DocumentContents(script: Self.text(Self.clear, "fasten(Body.drill, head = button, length = 12)"))
        #expect(try fastener(button).standard == "ISO7380-1")
    }

    @Test func itsSizeAndLengthFollowTheHoles() throws {
        // A plain 6.6 hole is an M6's clearance; 5 is its tap drill.
        let free = try DocumentContents(script: Self.text("diameter = 6.6, extent = throughAll", "fasten(Body.drill, length = 20)"))
        let screws = try fastener(free)
        #expect(screws.size == "M6")
        let hole = try #require(free.holeFeature(of: screws)?.hole)
        #expect(hole.screw?.name == "M6x1" && !hole.isTapped && hole.takesNut)
        // Through 10, with no nut: 1.5 diameters past it, so 20.
        #expect(screws.suggestedLength(in: hole, exit: 10) == 20)
        // With a washer and a nut: 10 + 1.6 + 5.2 + 2 pitches = 18.8, so 20.
        var nutted = screws
        nutted.holes?.nut = Feature.Fastener.Nut()
        nutted.holes?.nut?.washer = true
        #expect(nutted.suggestedLength(in: hole, exit: 10) == 20)
        // Blind, 12 deep: no further than a thread short of its floor.
        let blind = try DocumentContents(script: Self.text("diameter = 5, depth = 12", "fasten(Body.drill, length = 10)"))
        let into = try fastener(blind)
        let blindHole = try #require(blind.holeFeature(of: into)?.hole)
        #expect(into.size == "M6" && blindHole.isTapped)
        #expect(into.suggestedLength(in: blindHole, exit: nil) == 10)
        // Seated on a counterbore's floor.
        let bored = try DocumentContents(script: Self.text(
            "diameter = 6.6, extent = throughAll, counterbore = { diameter = 11, depth = 6.5 }", "fasten(Body.drill, length = 16)"
        ))
        let sunk = try fastener(bored)
        let boredHole = try #require(bored.holeFeature(of: sunk)?.hole)
        #expect(boredHole.seatDepth == 6.5)
        #expect(try sunk.stack(in: boredHole).first?.depth == 6.5)
        // The small series washer under a socket head, 11 across, goes
        // down to the floor of an 11 counterbore.
        var washed = sunk
        washed.holes?.washer = true
        #expect(try washed.stack(in: boredHole).map(\.depth) == [4.9, 6.5])
        // A 12 ISO 7089 is too wide for it: it spans it, on the top, and
        // the head on it; in a 13 one it goes down to the floor.
        washed.holes?.washerStandard = "ISO7089"
        #expect(try washed.stack(in: boredHole).map(\.depth) == [-1.6, 0])
        var wider = boredHole
        wider.mouth = .counterbore(diameter: 13, depth: 6.5)
        #expect(try washed.stack(in: wider).map(\.depth) == [4.9, 6.5])
    }

    @Test func renamingTheHoleFeatureKeepsItsScrewsInIt() throws {
        // As pasting does, when the name is taken.
        var contents = try DocumentContents(script: Self.text(Self.clear, "fasten(Body.drill, length = 16)"))
        for index in contents.features.indices {
            if contents.features[index].name == "drill" { contents.features[index].name = "bores" }
            contents.features[index].renameFaces(["drill": "bores"])
        }
        #expect(try fastener(contents).holes?.hole == "bores")
        #expect(contents.script.contains("Screws = fasten(Body.bores, length = 16)"), "\(contents.script)")
    }

    @Test func theLockWashersTableSaysWhatDIN127Says() throws {
        let m6 = try #require(FastenerCatalog.din127.size("M6"))
        #expect(m6.bore == 6.1 && m6.width == 11.8 && m6.height == 1.6)
        #expect(FastenerCatalog.standard("DIN127")?.shape == .lockWasher)
        #expect(FastenerHead.of("ISO4762") == .socket && FastenerHead.of("DIN933") == .hex && FastenerHead.of("ISO7089") == nil)
    }

    @Test func aHeadAndADriveSayItsStandard() throws {
        let pan = try DocumentContents(script: Self.text(Self.clear, "fasten(Body.drill, head = pan, drive = torx, length = 10)"))
        #expect(try fastener(pan).standard == "ISO14583")
        #expect(pan.script.contains("Screws = fasten(Body.drill, head = pan, drive = torx, length = 10)"), "\(pan.script)")
        #expect(try DocumentContents(script: pan.script).script == pan.script)
        // The head's usual drive is not written.
        let phillips = try DocumentContents(script: Self.text(Self.clear, "fasten(Body.drill, head = pan, drive = phillips, length = 10)"))
        #expect(try fastener(phillips).standard == "ISO7045")
        #expect(phillips.script.contains("Screws = fasten(Body.drill, head = pan, length = 10)"), "\(phillips.script)")
        let torx = try DocumentContents(script: Self.text(Self.clear, "fasten(Body.drill, drive = torx, length = 10)"))
        #expect(try fastener(torx).standard == "ISO14579")
        // No hex head has a Torx recess.
        #expect(throws: ScriptError.self) { try DocumentContents(script: Self.text(Self.clear, "fasten(Body.drill, head = hex, drive = torx, length = 10)")) }
        for head in FastenerHead.allCases {
            #expect(head.standards.count == head.ids.count, "\(head)")
            for standard in head.standards { #expect(FastenerHead.of(standard.id) == head) }
            #expect(head.standard(drive: head.standards[0].drive) == head.standard)
        }
    }

    @Test func aWasherOfAnotherStandardIsSaidByIt() throws {
        let wide = try DocumentContents(script: Self.text(Self.clear, #"fasten(Body.drill, length = 16, washer = "ISO7093-1", nut = { washer = "ISO7090" })"#))
        let screws = try fastener(wide)
        #expect(screws.holes?.washerStandard == "ISO7093-1" && screws.holes?.nut?.washerStandard == "ISO7090")
        #expect(wide.script.contains(#"washer = "ISO7093-1", nut = { washer = "ISO7090" }"#), "\(wide.script)")
        #expect(try DocumentContents(script: wide.script).script == wide.script)
        // The usual one is only true.
        let usual = try DocumentContents(script: Self.text(Self.clear, #"fasten(Body.drill, length = 16, washer = "ISO7092")"#))
        #expect(try fastener(usual).holes?.washerStandard == nil)
        #expect(usual.script.contains("fasten(Body.drill, length = 16, washer = true)"), "\(usual.script)")
        // A washer is a plain washer, and a nut a nut.
        #expect(throws: ScriptError.self) { try DocumentContents(script: Self.text(Self.clear, #"fasten(Body.drill, length = 16, washer = "DIN127")"#)) }
        let locked = try DocumentContents(script: Self.text(Self.clear, #"fasten(Body.drill, length = 20, nut = "ISO7040")"#))
        let stack = try fastener(locked).stack(in: try #require(locked.holeFeature(of: try fastener(locked))?.hole), exit: 10)
        #expect(stack.map(\.fastener.standard) == ["ISO4762", "ISO7040"])
    }

    @Test func aPinGoesIntoAHoleMadeToTakeIt() async throws {
        // A 6 mm dowel's hole is 6: what it takes says so, as the diameter
        // alone could not.
        let text = Self.text(#"depth = 8, takes = { standard = "ISO8734", size = "6" }"#, #"fasten(Body.drill, standard = "ISO8734", length = 14, offset = 6)"#)
        let contents = try DocumentContents(script: text)
        let pins = try fastener(contents)
        let hole = try #require(contents.holeFeature(of: pins)?.hole)
        #expect(hole.diameter == 6 && hole.takes == Feature.Hole.Takes(standard: "ISO8734", size: "6"))
        #expect(!hole.isTapped && hole.screw == nil && hole.standardDiameter == 6)
        #expect(contents.script.contains(#"drill = hole(marks, depth = 8, takes = { standard = "ISO8734", size = "6" }, diameter = var 6)"#), "\(contents.script)")
        #expect(contents.script.contains(#"Screws = fasten(Body.drill, standard = "ISO8734", length = 14, offset = 6)"#), "\(contents.script)")
        #expect(try DocumentContents(script: contents.script).script == contents.script)
        #expect(pins.size == "6")
        // Its top 6 above the top of the block, 8 of it in the hole.
        #expect(try pins.stack(in: hole).map(\.depth) == [-6])
        let both = try await info(contents)
        #expect(near(both.min, SIMD3(5, 7, 2)) && near(both.max, SIMD3(25, 13, 16)), "\(both.min) … \(both.max)")
        // As long as the hole is deep and what stands above it.
        #expect(pins.suggestedLength(in: hole, exit: nil) == 14)
        // A pin has no washer and nothing on its far side.
        var washed = pins
        washed.holes?.washer = true
        #expect(throws: KernelError.self) { try washed.stack(in: hole) }
        // A plain 5 hole is an M6 tap drill, but a 5 mm pin goes into it.
        let plain = try DocumentContents(script: Self.text("diameter = 5, depth = 8", #"fasten(Body.drill, standard = "ISO2338", length = 8)"#))
        #expect(try fastener(plain).size == "5")
    }

    @Test func aSetScrewGoesIntoATappedHoleAndAnInsertIntoItsOwn() throws {
        let tapped = try DocumentContents(script: Self.text(#"depth = 8, thread = { size = "M3x0.5" }"#, #"fasten(Body.drill, standard = "ISO4027", length = 6)"#))
        let set = try fastener(tapped)
        let hole = try #require(tapped.holeFeature(of: set)?.hole)
        #expect(set.size == "M3" && set.suits(hole))
        #expect(try set.stack(in: hole).map(\.depth) == [0])
        // Into a hole 8 deep, no longer than that.
        #expect(set.suggestedLength(in: hole, exit: nil) == 8)
        // Not into a clearance hole; and fitted, the holes are tapped.
        let clear = try DocumentContents(script: Self.text(Self.clear, #"fasten(Body.drill, standard = "ISO4027", length = 6)"#))
        let loose = try fastener(clear)
        let through = try #require(clear.holeFeature(of: loose)?.hole)
        #expect(throws: KernelError.self) { try loose.stack(in: through) }
        #expect(!loose.suits(through))
        let fitted = try loose.fitted(through)
        #expect(fitted.thread?.size == "M3x0.5" && fitted.diameter == 2.5 && fitted.clearance == nil && loose.suits(fitted))

        // An M3 heat insert's hole is 4 across, and it has no length.
        let melted = try DocumentContents(script: Self.text(#"depth = 7, takes = { standard = "IUTHeatInsert", size = "M3" }"#, #"fasten(Body.drill, standard = "IUTHeatInsert")"#))
        let insert = try fastener(melted)
        let bore = try #require(melted.holeFeature(of: insert)?.hole)
        #expect(bore.diameter == 4 && insert.size == "M3" && insert.suits(bore))
        #expect(melted.script.contains(#"Screws = fasten(Body.drill, standard = "IUTHeatInsert")"#), "\(melted.script)")
        #expect(throws: ScriptError.self) { try DocumentContents(script: Self.text(Self.clear, #"fasten(Body.drill, standard = "IUTHeatInsert", length = 6)"#)) }
        // Into an M3 clearance hole it does not go: fitted, it takes it.
        let screws = try DocumentContents(script: Self.text(Self.clear, #"fasten(Body.drill, standard = "IUTHeatInsert")"#))
        let misplaced = try fastener(screws)
        let clearance = try #require(screws.holeFeature(of: misplaced)?.hole)
        #expect(!misplaced.suits(clearance))
        let made = try misplaced.fitted(clearance)
        #expect(made.diameter == 4 && made.takes?.standard == "IUTHeatInsert" && made.takes?.size == "M3" && made.clearance == nil)
    }

    @Test func whatGoesRoundAShaftOrIsANutIsRefused() throws {
        for id in ["DIN471", "DIN6799", "ISO4032", "ISO7089"] {
            #expect(throws: ScriptError.self, "\(id)") { try DocumentContents(script: Self.text(Self.clear, "fasten(Body.drill, standard = \"\(id)\")")) }
        }
        var hole = Feature.Hole(sketch: UUID(), target: UUID())
        #expect(throws: KernelError.self) { try hole.fit(Feature.Fastener(standard: "DIN471", size: "20", length: 0)) }
    }

    @Test func aHoleIsFittedToEachKind() throws {
        var hole = Feature.Hole(sketch: UUID(), target: UUID())
        // A shoulder screw's hole takes its shoulder, its head in a
        // counterbore.
        try hole.fit(Feature.Fastener(standard: "ISO7379", size: "M6", length: 20))
        #expect(hole.diameter == 8 && hole.takes?.standard == "ISO7379" && hole.clearance == nil && hole.thread == nil)
        guard case let .counterbore(across, depth) = hole.mouth else {
            Issue.record("a shoulder screw's hole is counterbored")
            return
        }
        #expect(across > 13 && depth > 5.5)
        // A pin's is the pin's, plain.
        try hole.fit(Feature.Fastener(standard: "ISO8752", size: "4", length: 12))
        #expect(hole.diameter == 4 && hole.takes?.standard == "ISO8752" && hole.mouth == .plain)
        // A press nut's is its shank's; an internal ring's, its bore.
        try hole.fit(Feature.Fastener(standard: "PEMPressNut", size: "M3", length: 0))
        #expect(hole.diameter == 4.2)
        try hole.fit(Feature.Fastener(standard: "DIN472", size: "20", length: 0))
        #expect(hole.diameter == 20)
        // A screw again: a clearance hole, and what it took is forgotten.
        try hole.fit(Feature.Fastener(standard: "ISO7045", size: "M4", length: 10))
        #expect(hole.diameter == 4.5 && hole.takes == nil && hole.clearance?.size == "M4x0.7")
        try hole.fit(Feature.Fastener(standard: "ISO7046", size: "M4", length: 10))
        #expect(hole.mouth == .countersink(diameter: 9.4, angle: 90))
    }

    @Test func aRecipeSaysWhatAHoleTakes() throws {
        var recipe = HoleRecipe(standard: .isoMetric, size: "M6x1", fit: .clearance)
        recipe.make(for: .pin)
        #expect(recipe.use == .pin && recipe.takes == Feature.Hole.Takes(standard: "ISO8734", size: "6"))
        #expect(recipe.diameter == 6 && recipe.title == "⌀6 for ⌀6 ISO 8734 dowel pin")
        var hole = Feature.Hole(sketch: UUID(), target: UUID())
        recipe.changed { $0.depth = 12 }.apply(to: &hole)
        #expect(hole.diameter == 6 && hole.takes == recipe.takes && hole.clearance == nil && hole.thread == nil)
        #expect(HoleRecipe(hole: hole).takes == recipe.takes && HoleRecipe(hole: hole).use == .pin)
        // Another standard keeps the size; an insert takes the screw's.
        recipe.take(standard: "ISO2338")
        #expect(recipe.takes == Feature.Hole.Takes(standard: "ISO2338", size: "6"))
        var insert = HoleRecipe(standard: .isoMetric, size: "M3x0.5", fit: .clearance)
        insert = insert.changed { $0.make(for: .insert) }
        #expect(insert.takes == Feature.Hole.Takes(standard: "IUTHeatInsert", size: "M3") && insert.diameter == 4)
        // Blind, an insert's length and a millimeter deep.
        #expect(insert.depth == 6.8)
        // A shoulder screw's takes its standard's counterbore.
        let shoulder = HoleRecipe(standard: .isoMetric, size: "M6x1", fit: .clearance).changed { $0.make(for: .shoulder) }
        #expect(shoulder.mouth == .counterbore && shoulder.depth == nil)
        // And back to a screw, at the size it was.
        let back = insert.changed { $0.make(for: .screw) }
        #expect(back.takes == nil && back.size == "M3x0.5" && back.use == .screw)
    }

    // MARK: Inch

    private static let quarter = #"extent = throughAll, clearance = { size = "1/4-20 UNC" }"#

    @Test func anInchHoleIsDrilledAsASMESays() throws {
        let quarter = try #require(ThreadSize.named("1/4-20"))
        #expect(quarter.name == "1/4-20 UNC" && quarter.screwName == "1/4-20" && quarter.isInch)
        #expect(quarter.drillName == "#7" && abs(quarter.tapDrill - 0.201 * 25.4) < 1e-9)
        #expect(ThreadSize.named("#10-32")?.name == "#10-32 UNF" && ThreadSize.named("#4-40")?.drillName == "#43")
        // ASME B18.2.8's close, normal and loose fits, each its drill.
        let fits = ClearanceClass.allCases.compactMap { HoleRecipe.inchClearance(for: quarter, class: $0) }
        #expect(fits.map(\.drill) == ["17/64", "9/32", "19/64"])
        var recipe = HoleRecipe(standard: .unifiedCoarse, size: "1/4-20 UNC", fit: .clearance)
        #expect(recipe.drillName == "9/32" && abs(recipe.diameter - 0.28125 * 25.4) < 1e-9)
        recipe.clearanceClass = .fine
        #expect(recipe.drillName == "17/64" && recipe.title == "Clearance 1/4-20 UNC close")
        #expect(HoleRecipe(standard: .unifiedCoarse, size: "1/4-20 UNC", fit: .tapped, depth: 12).drillName == "#7")
        #expect(HoleRecipe(standard: .isoMetric, size: "M6x1", fit: .tapped, depth: 12).drillName == nil)
        // A close fit is said as one, and read back.
        let close = try DocumentContents(script: Self.text(Self.quarter.replacingOccurrences(of: " }", with: ", fit = close }"), "fasten(Body.drill, length = 0.75in)"))
        guard case let .hole(hole)? = close.features.first(where: { $0.name == "drill" })?.kind else {
            Issue.record("no hole"); return
        }
        #expect(abs(hole.diameter - 17.0 / 64 * 25.4) < 1e-9 && hole.isInch)
        #expect(close.script.contains("fit = close"), "\(close.script)")

        // Counterbored for a socket head: the usual chart's .438 for 1/4,
        // a 64th below the head; a size it leaves out, a 16th round the
        // head, rounded up to a 64th.
        let bore = HoleRecipe.counterbore(for: quarter)
        #expect(abs(bore.diameter - 0.438 * 25.4) < 1e-9 && abs(bore.depth - (0.25 + 1.0 / 64) * 25.4) < 1e-9)
        let big = try #require(ThreadSize.named("3/4-10 UNC"))
        let head = try #require(FastenerCatalog.asmeB18_3_1A.size("3/4-10")).width
        let across = HoleRecipe.counterbore(for: big).diameter
        #expect(across >= head + 25.4 / 16 - 1e-9 && across < head + 25.4 / 16 + 25.4 / 64)
        // Countersunk at 82°, as wide as ASME B18.3.2's head.
        let sink = HoleRecipe.countersink(for: quarter)
        let flat = try #require(FastenerCatalog.asmeB18_3_2.size("1/4-20")).width
        #expect(sink.angle == 82 && sink.diameter >= flat && sink.diameter - flat < 0.0254)
    }

    /// A fit is read in either standard's words, whatever the screw, and
    /// written back as the screw's own standard says it: a metric screw's
    /// `close` is ISO 273's fine.
    @Test func aMetricFitSaidInASMEsWordsIsWrittenInISOs() throws {
        let contents = try DocumentContents(script: Self.text(Self.clear.replacingOccurrences(of: " }", with: ", fit = close }"), "fasten(Body.drill, length = 16)"))
        guard case let .hole(hole)? = contents.features.first(where: { $0.name == "drill" })?.kind else {
            Issue.record("no hole"); return
        }
        #expect(hole.clearance?.fit == .fine)
        #expect(contents.script.contains("fit = fine") && !contents.script.contains("fit = close"), "\(contents.script)")
    }

    @Test func inchLengthsAreFractions() {
        #expect(Inches.fraction(19.05) == "3/4" && Inches.fraction(31.75) == "1 1/4" && Inches.fraction(25.4) == "1")
        #expect(Inches.fraction(25.4 / 64 * 5) == "5/64" && Inches.fraction(10) == nil)
        #expect(Inches.length(10) == ".394" && Inches.decimal(38.1) == "1.500" && Inches.decimal(6.35, places: 4) == ".2500")
        #expect(Inches.decimal(-6.35) == "-.250")
        // An inch screw is sold in fractions of an inch, from its table's
        // shortest to its longest.
        let cap = FastenerCatalog.asmeB18_3_1A
        let lengths = cap.lengths(of: cap.size("1/4-20")!)
        func has(_ length: Double) -> Bool { lengths.contains { abs($0 - length) < 1e-9 } }
        #expect(has(19.05) && has(25.4) && !has(20), "\(lengths.map { $0 / 25.4 })")
        #expect(lengths.allSatisfy { Inches.fraction($0) != nil })
    }

    @Test func everyInchStandardIsReadByItsThread() throws {
        // Wood screws are by their gauge (WoodScrewTests).
        let inch = FastenerCatalog.standards.filter { $0.isInch && !$0.isWood }
        #expect(inch.count == 29)
        for standard in inch {
            #expect(Set(standard.sizes.map(\.name)).count == standard.sizes.count, "\(standard.id)")
            for row in standard.sizes {
                // A threaded size by its thread, an unthreaded one by the
                // screw it is for, with that screw's thread.
                let thread = row.name.contains("-") ? ThreadSize.named(row.name)
                    : ThreadSize.all.first { $0.isInch && $0.screwName.hasPrefix(row.name + "-") }
                #expect(thread != nil, "\(standard.id) \(row.name)")
                if row.pitch > 0, let thread { #expect(abs(thread.pitch - row.pitch) < 1e-9, "\(standard.id) \(row.name)") }
                if let thread { #expect(abs(thread.diameter - row.diameter) < 1e-9, "\(standard.id) \(row.name)") }
                // Only a set screw or a rod has no head.
                if standard.shape != .setScrew, standard.shape != .threadedRod {
                    #expect(row.width > 0 && row.height > 0, "\(standard.id) \(row.name)")
                }
            }
            // Washers by the screw's thread, and FreeCAD's "1/4in".
            #expect(standard.size("1/4in") != nil || !standard.sizes.contains { $0.name.hasPrefix("1/4") }, "\(standard.id)")
        }
        #expect(FastenerCatalog.asmeB18_21_1_12B.size("1/4-20")?.name == "1/4")
        #expect(FastenerCatalog.asmeB18_3_1A.size("1/4in")?.name == "1/4-20")
    }

    @Test func anInchHoleTakesASMEHardware() async throws {
        let text = Self.text(Self.quarter, "fasten(Body.drill, length = 0.75in, washer = true, lockWasher = true, nut = { washer = true })")
        let contents = try DocumentContents(script: text)
        let screws = try fastener(contents)
        #expect(screws.standard == "ASMEB18.3.1A" && screws.size == "1/4-20" && abs(screws.length - 19.05) < 1e-9)
        #expect(screws.title == "1/4-20×3/4 socket head cap screw, ASME B18.3")
        #expect(screws.holes?.nut?.standard == nil && screws.holes?.washerStandard == nil)
        // Said as it was: its head and length in inches, its washers and
        // nut the usual ones for an inch screw.
        #expect(contents.script.contains(
            "Screws = fasten(Body.drill, length = 0.75in, washer = true, lockWasher = true, nut = { washer = true })"
        ), "\(contents.script)")
        #expect(try DocumentContents(script: contents.script).script == contents.script)
        let stack = try screws.stack(in: try #require(contents.holeFeature(of: screws)?.hole), exit: 10)
        #expect(stack.map(\.fastener.standard) == [
            "ASMEB18.3.1A", "ASMEB18.21.1.12A", "ASMEB18.21.1", "ASMEB18.21.1.12B", "ASMEB18.2.2.4A",
        ])
        #expect(stack.dropFirst().allSatisfy { $0.fastener.size == "1/4" || $0.fastener.size == "1/4-20" }, "\(stack.map(\.fastener.size))")
        // Each says its kind, as ASME's standards have many.
        #expect(stack.map(\.fastener.title) == [
            "1/4-20×3/4 socket head cap screw, ASME B18.3", "1/4 narrow plain washer, ASME B18.21.1",
            "1/4 regular helical spring lock washer, ASME B18.21.1", "1/4 regular plain washer, ASME B18.21.1",
            "1/4-20 hex nut, ASME B18.2.2",
        ])
        _ = try await info(contents)

        // A head and drive name its inch standard in inch holes.
        let pan = try fastener(DocumentContents(script: Self.text(Self.quarter, "fasten(Body.drill, head = pan, drive = slot, length = 1in)")))
        #expect(pan.standard == "ASMEB18.6.3.9A" && pan.title == "1/4-20×1 slotted pan head machine screw, ASME B18.6.3")
        #expect(FastenerCatalog.asmeB18_6_3_9B.designation == "Phillips pan head machine screw, ASME B18.6.3")
        #expect(FastenerCatalog.threadedRodInch.designation == "UNC threaded rod, ASME B1.1")
        let hex = try DocumentContents(script: Self.text(Self.quarter, "fasten(Body.drill, head = hex, length = 1.25in)"))
        #expect(try fastener(hex).standard == "ASMEB18.2.1.6" && hex.script.contains("head = hex, length = 1.25in"))
        #expect(throws: (any Error).self) { try DocumentContents(script: Self.text(Self.quarter, "fasten(Body.drill, head = pan, drive = torx, length = 1in)")) }

        // A machine screw nut under 1/4, said only where it is not that.
        let small = ##"extent = throughAll, clearance = { size = "#6-32 UNC" }"##
        let six = try DocumentContents(script: Self.text(small, "fasten(Body.drill, length = 0.5in, nut = true)"))
        let sixes = try fastener(six)
        #expect(sixes.size == "#6-32")
        let nuts = try sixes.stack(in: try #require(six.holeFeature(of: sixes)?.hole), exit: 10)
        #expect(nuts.last?.fastener.standard == "ASMEB18.2.2.1A" && nuts.last?.fastener.size == "#6-32")
        let jam = try DocumentContents(script: Self.text(Self.quarter, #"fasten(Body.drill, length = 0.75in, nut = "ASMEB18.2.2.4B")"#))
        #expect(jam.script.contains(#"nut = "ASMEB18.2.2.4B""#), "\(jam.script)")
        let usual = try DocumentContents(script: Self.text(Self.quarter, #"fasten(Body.drill, length = 0.75in, nut = "ASMEB18.2.2.4A")"#))
        #expect(usual.script.contains("length = 0.75in, nut = true)"), "\(usual.script)")
    }

    /// A plate over a base with a step in it, and holes in the base at the
    /// places marked on the plate's top.
    @Test func aHoleInAnotherBodyIsMeasuredFromWhereItGoesIn() async throws {
        let text = """
        Base = body() {
          side = sketch(on = XZ) {
            a = line(start = [-20, 0], end = [20, 0])
            b = line(start = [20, 0], end = [20, 6])
            c = line(start = [20, 6], end = [0, 6])
            d = line(start = [0, 6], end = [0, 10])
            e = line(start = [0, 10], end = [-20, 10])
            f = line(start = [-20, 10], end = [-20, 0])
          }
          block = extrude(side, length = 20, symmetric = true)
          drill = hole(Plate.marks, diameter = 4, depth = 5, start = entry, counterbore = { diameter = 8, depth = 1 })
        }
        Plate = body() {
          top = box(length = 40, width = 20, height = 6, position = [0, 0, 13])
          marks = sketch(on = top.end) {
            a = circle(center = [-10, 0], radius = 1)
            b = circle(center = [10, 0], radius = 1)
          }
        }
        Screws = fasten(Base.drill, length = 4)
        """
        let contents = try DocumentContents(script: text)
        #expect(contents.script.contains("depth = 5, start = entry, counterbore"), "\(contents.script)")
        #expect(try DocumentContents(script: contents.script).script == contents.script)
        let states = await Evaluator().evaluate(contents).states
        func volume(_ name: String) throws -> Double {
            let feature = try #require(contents.features.first { $0.name == name })
            let state = try #require(states[feature.id])
            #expect(state.error == nil, "\(name): \(state.error ?? "")")
            return try #require(state.info).volume
        }
        // Each is whole, below its own side of the step.
        #expect(abs(try volume("block") - volume("drill") - 2 * .pi * (16 * 1 + 4 * 4)) < 1e-3)
        // The higher screw's head is on its counterbore's floor, at 9.
        #expect(abs(try await info(contents).max.z - 13) < 1e-3)

        // Into a round face no skin is left over its mouth.
        func ball(_ start: String) async throws -> Double {
            let contents = try DocumentContents(script: """
            Ball = body() {
              ball = sphere(radius = 10)
              mark = sketch(on = { origin = [0, 0, 20], xAxis = [1, 0, 0], yAxis = [0, 1, 0] }) {
                a = point(at = [3, 0])
              }
              drill = hole(mark, diameter = 6, extent = throughAll\(start))
            }
            """)
            let state = try #require(await Evaluator().evaluate(contents).states[contents.features.last!.id])
            #expect(state.error == nil, "\(state.error ?? "")")
            return try #require(state.info).volume
        }
        #expect(abs(try await ball(", start = entry") - ball("")) < 1e-3)
    }

    /// Holes over the seam between the two triangles of the face they go
    /// into, and half over its edge, where a ray can miss the face and come
    /// out behind it: none is taken to start inside for that.
    @Test(arguments: [
        (origin: "[0, 0, 0]", above: "[0, 0, 25.6]", x: "[1, 0, 0]", y: "[0, 1, 0]"),
        (origin: "[0, 0, 0]", above: "[0, -15.36, 20.48]", x: "[1, 0, 0]", y: "[0, 0.8, 0.6]"),
    ])
    func aHoleOverASeamOrAnEdgeIsMeasuredFromWhereItGoesIn(at frame: (origin: String, above: String, x: String, y: String)) async throws {
        let contents = try DocumentContents(script: """
        Base = body() {
          square = sketch(on = { origin = \(frame.origin), xAxis = \(frame.x), yAxis = \(frame.y) }) {
            a = line(start = [-50, -50], end = [50, -50])
            b = line(start = [50, -50], end = [50, 50])
            c = line(start = [50, 50], end = [-50, 50])
            d = line(start = [-50, 50], end = [-50, -50])
          }
          block = extrude(square, length = 19.6)
          drill = hole(marks, diameter = 3.4, depth = 10, start = entry)
        }
        marks = sketch(on = { origin = \(frame.above), xAxis = \(frame.x), yAxis = \(frame.y) }) {
          a = point(at = [28.575, 28.575])
          b = point(at = [-28.575, 28.575])
          c = point(at = [-28.575, -28.575])
          d = point(at = [28.575, -28.575])
          e = point(at = [50, 10])
          f = point(at = [-50, 10])
          g = point(at = [10, 50])
          h = point(at = [10, -50])
        }
        """)
        let states = await Evaluator().evaluate(contents).states
        func volume(_ name: String) throws -> Double {
            let feature = try #require(contents.features.first { $0.name == name })
            let state = try #require(states[feature.id])
            #expect(state.error == nil, "\(name): \(state.error ?? "")")
            return try #require(state.info).volume
        }
        // Four whole and four halves.
        let cut = try volume("block") - volume("drill")
        #expect(abs(cut - 6 * .pi * 1.7 * 1.7 * 10) < 1e-3, "\(cut)")
    }
}

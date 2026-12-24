// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd
import Testing
@testable import DimensionalCore

/// Wood screws: DIN 96, 97, 7997 and 571, and ASME B18.6.1's flat and oval
/// heads, their tables, how they are drawn and the holes made for them.
@Suite struct WoodScrewTests {
    private let wood = FastenerCatalog.standards.filter(\.isWood)

    @Test func theTablesSayWhatTheStandardsSay() throws {
        #expect(wood.map(\.id) == [
            "DIN7997", "DIN97", "DIN96", "DIN571", "ASMEB18.6.1.3", "ASMEB18.6.1.2", "ASMEB18.6.1.5", "ASMEB18.6.1.4",
        ])
        // DIN 7997 4: its head 7.5 across and 2.2 high, a size 2 cross
        // recess 4.4 across; DIN 7998's thread, 1.8 apart on a 2.8 core.
        let din7997 = try #require(FastenerCatalog.standard("DIN7997")?.size("4"))
        #expect(din7997.width == 7.5 && din7997.height == 2.2 && din7997.recess == "2" && din7997.drive == 4.4)
        #expect(din7997.pitch == 1.8 && din7997["d3"] == 2.8)
        // DIN 97 10, its thread DIN 571's; DIN 96 4's half round head;
        // DIN 571 10's hexagon.
        let din97 = try #require(FastenerCatalog.standard("DIN 97")?.size("10"))
        #expect(din97.width == 18 && din97.height == 5 && din97.pitch == 4.5 && din97["d3"] == 7)
        let din96 = try #require(FastenerCatalog.standard("DIN96")?.size("4 mm"))
        #expect(din96.width == 8 && din96.height == 2.8 && din96.drive == 1 && din96.driveDepth == 1.6)
        let din571 = try #require(FastenerCatalog.din571.size("10"))
        #expect(din571.width == 17 && din571.height == 7 && din571.pitch == 4.5)
        // ASME B18.6.1 #8: 0.164 in, 15 threads an inch, its head 0.332
        // across sharp and 0.1 high, its slot 0.054 wide; an oval head's
        // dome 0.052 over its rim.
        let flat = try #require(FastenerCatalog.standard("ASMEB18.6.1.2")?.size("#8"))
        #expect(abs(flat.diameter - 0.164 * 25.4) < 1e-9 && abs(flat.pitch - 25.4 / 15) < 1e-9)
        #expect(abs(flat.width - 0.332 * 25.4) < 1e-9 && abs(flat.height - 2.54) < 1e-9 && abs(flat.drive - 0.054 * 25.4) < 1e-9)
        let oval = try #require(FastenerCatalog.standard("ASMEB18.6.1.5")?.size("#8"))
        #expect(abs((oval["f"] ?? 0) - 0.052 * 25.4) < 1e-9 && oval.recess == "2")
        // Left out where a number could not be found.
        #expect(FastenerCatalog.din97.size("1.6") == nil && FastenerCatalog.din97.size("5.5") == nil)
        #expect(FastenerCatalog.din7997.size("2") == nil && FastenerCatalog.din7997.size("5.5") == nil)
        #expect(FastenerCatalog.din7997.size("7") == nil && FastenerCatalog.din7997.size("8") == nil)
        // Sold in the lengths DIN's tables of masses have, 18 among them,
        // which is not one of ISO 888's.
        #expect(FastenerCatalog.din97.lengths(of: try #require(FastenerCatalog.din97.size("2"))) == [8, 10, 12, 14, 16, 18, 20])
        #expect(FastenerCatalog.din7997.lengths(of: din7997) == [12, 16, 20, 25, 30, 35, 40, 45, 50, 60])
        #expect(FastenerCatalog.din96.lengths(of: din96).first == 12 && FastenerCatalog.din96.lengths(of: din96).last == 60)
        // The holes for DIN 7997 4: its pilot 2.8, 0.7 of it (EN 1995-1-1);
        // DIN 74-1's form A, 4.5 for its shank, countersunk 8.6 at 90°.
        #expect(FastenerCatalog.din7997.woodHole(din7997, through: false) == 2.8)
        #expect(FastenerCatalog.din7997.woodHole(din7997, through: true) == 4.5)
        #expect(FastenerCatalog.din7997.mouth(din7997) == .countersink(diameter: 8.6, angle: 90))
        // DIN 571 10's shank through ISO 273's medium clearance, 11; DIN 97
        // 10's countersink, which DIN 74-1 has none for, as wide as its head.
        #expect(FastenerCatalog.din571.woodHole(din571, through: true) == 11 && FastenerCatalog.din571.woodHole(din571, through: false) == 7)
        #expect(FastenerCatalog.din97.mouth(din97) == .countersink(diameter: 18, angle: 90))
        // ASME B18.6.1 #8's, by Aspen's table: its body 5/32, its pilot in
        // hardwood 3/32.
        #expect(abs((FastenerCatalog.asmeB18_6_1_2.woodHole(flat, through: true) ?? 0) - 25.4 * 5 / 32) < 1e-9)
        #expect(abs((FastenerCatalog.asmeB18_6_1_2.woodHole(flat, through: false) ?? 0) - 25.4 * 3 / 32) < 1e-9)
        #expect(FastenerCatalog.asmeB18_6_1_3.size("#7") == nil && FastenerCatalog.asmeB18_6_1_2.size("#7") != nil)
        // Every size has a thread, a core inside it, holes drilled for it
        // (a pilot no wider than its core; for its shank, a metric one's
        // clearance no narrower than it, an inch one's body hole within a
        // 64th of it), and lengths.
        for standard in wood {
            #expect(standard.code.hasPrefix(standard.isInch ? "ASME" : "DIN"))
            for row in standard.sizes {
                let named = "\(standard.id) \(row.name)"
                let core = try #require(row["d3"], "\(named)")
                #expect(core < row.diameter && row.pitch > 0, "\(named)")
                let pilot = try #require(standard.woodHole(row, through: false), "\(named)")
                let shank = try #require(standard.woodHole(row, through: true), "\(named)")
                #expect(pilot <= core + 1e-9 && pilot > core / 2, "\(named): pilot \(pilot), core \(core)")
                if standard.isInch {
                    #expect(abs(shank - row.diameter) <= 25.4 / 64 + 1e-9, "\(named): shank \(shank)")
                } else {
                    #expect(shank >= row.diameter && pilot == (7 * row.diameter).rounded(.down) / 10, "\(named): shank \(shank)")
                }
                #expect(!standard.lengths(of: row).isEmpty, "\(named)")
                if standard.shape.isCountersunk {
                    guard case let .countersink(diameter, angle)? = standard.mouth(row) else {
                        Issue.record("\(named) has no countersink")
                        continue
                    }
                    #expect(diameter >= row.width - 1e-9 && angle == (standard.isInch ? 82 : 90), "\(named)")
                } else {
                    #expect(standard.mouth(row) == nil, "\(named)")
                }
            }
        }
        #expect(FastenerCatalog.standard("ISO4762")?.isWood == false)
    }

    @Test func aWoodScrewIsCalledItsDiameterAndLengthWithNoM() throws {
        let screw = Feature.Fastener(standard: "DIN7997", size: "5", length: 40)
        #expect(screw.title == "5×40 DIN 7997")
        #expect(screw.label(count: 4) == "5×40 DIN 7997 ×4")
        let inch = Feature.Fastener(standard: "ASMEB18.6.1.2", size: "#8", length: 25.4)
        // An inch one by its gauge and its standard's code, and after it,
        // as the code is four kinds, its drive and head, short.
        #expect(inch.label(count: 4) == "#8×1 ASME B18.6.1 (slotted flat) ×4")
        let phillips = Feature.Fastener(standard: "ASMEB18.6.1.3", size: "#10", length: 1.5 * 25.4)
        #expect(phillips.title == "#10×1 1/2 ASME B18.6.1 (Phillips flat)")
        #expect(FastenerCatalog.asmeB18_6_1_4.designation == "ASME B18.6.1 (slotted oval)")
        #expect(FastenerCatalog.asmeB18_6_1_5.designation == "ASME B18.6.1 (Phillips oval)")
        #expect(FastenerCatalog.asmeB18_6_3_9B.designation == "Phillips pan head machine screw, ASME B18.6.3")
        #expect(FastenerCatalog.din96.noun == "Wood Screw" && FastenerCatalog.iso4762.noun == "Screw")
        #expect(FastenedKind(FastenerCatalog.din571) == .woodScrew && FastenedKind(FastenerCatalog.iso4017) == .screw)
        #expect(FastenedKind.woodScrew.standards.map(\.id) == wood.map(\.id))
    }

    @Test func itIsThreadedFromItsPointForSixTenthsOfItsLengthOrTwoThirds() throws {
        let din = FastenerCatalog.din7997, row = try #require(din.size("4"))
        #expect(abs((din.threadLength(of: row, length: 40) ?? 0) - 24) < 1e-9)
        let asme = FastenerCatalog.asmeB18_6_1_2, eight = try #require(asme.size("#8"))
        #expect(abs((asme.threadLength(of: eight, length: 1.5 * 25.4) ?? 0) - 25.4) < 1e-9)
        // A machine screw's is its table's b, whatever its length.
        let cap = FastenerCatalog.iso4762, m6 = try #require(cap.size("M6"))
        #expect(cap.threadLength(of: m6, length: 50) == 24)
    }

    /// How it builds: its volume, and its box's lowest and highest Z.
    private func built(_ fastener: Feature.Fastener) async throws -> (volume: Double, bottom: Double, top: Double) {
        var contents = DocumentContents()
        let feature = contents.add(.fastener(fastener), named: "Screw")
        let state = try #require(await Evaluator().evaluate(contents).states[feature.id])
        #expect(state.error == nil, "\(state.error ?? "")")
        let info = try #require(state.info)
        #expect(info.solids == 1)
        return (info.volume, info.min.z, info.max.z)
    }

    @Test func itComesToAPointAndItsThreadIsCutDownToItsCore() async throws {
        // DIN 7997 4×30: its head sunk below its seat, its point 30 down,
        // 40° across, so that the shank is narrower than a plain one.
        var screw = Feature.Fastener(standard: "DIN7997", size: "4", length: 30)
        let plain = try await built(screw)
        #expect(abs(plain.bottom + 30) < 1e-3 && abs(plain.top) < 1e-3, "\(plain)")
        let r = 2.0, k = 2.2, point = r / tan(20 * Double.pi / 180)
        let cylinder = Double.pi * r * r * (30 - k - point) + Double.pi * r * r * point / 3
        let cone = Double.pi * k / 3 * (3.75 * 3.75 + 3.75 * r + r * r)
        // Less what its recess takes out of the head.
        #expect(plain.volume < cylinder + cone && plain.volume > (cylinder + cone) * 0.9, "\(plain.volume) of \(cylinder + cone)")
        // Modeled, the groove between its ridges is cut out of it.
        screw.isThreadModeled = true
        let threaded = try await built(screw)
        #expect(threaded.volume < plain.volume * 0.85 && threaded.volume > Double.pi * 1.4 * 1.4 * 27, "\(threaded.volume)")
        // A hex head wood screw's head stands on its seat.
        let hex = try await built(Feature.Fastener(standard: "DIN571", size: "8", length: 50))
        #expect(abs(hex.top - 5.5) < 1e-3 && abs(hex.bottom + 50) < 1e-3, "\(hex)")
    }

    /// A block 30 × 20 and `height` high with a hole at (8, 10) and
    /// (22, 10) in its top, drilled as `hole` says, and `fasten` after it.
    private static func text(_ hole: String, _ fasten: String, height: Double = 10) -> String {
        """
        Body = body() {
          block = box(length = 30, width = 20, height = \(ScriptNumber.text(height)), position = [15, 10, \(ScriptNumber.text(height / 2))])
          marks = sketch(on = block.end) {
            a = circle(center = [8, 10], radius = 1)
            b = circle(center = [22, 10], radius = 1)
          }
          drill = hole(marks, \(hole))
        }
        Screws = \(fasten)
        """
    }

    private func screws(_ contents: DocumentContents) throws -> Feature.Fastener {
        guard case let .fastener(fastener)? = contents.features.first(where: { $0.name == "Screws" })?.kind else {
            throw KernelError("Screws is not a fastener")
        }
        return fastener
    }

    /// Screws in a Hole feature's holes go where the body drilled goes:
    /// they are built in its holes, and a drag draws them along with it.
    @Test func screwsInHolesGoWithTheBodyDrilled() throws {
        let contents = try DocumentContents(script: Self.text("extent = throughAll, diameter = 4.5", #"fasten(Body.drill, standard = "DIN7997", length = 30)"#))
        let known = contents.things
        func id(_ name: String) throws -> UUID { try #require(contents.features.first { $0.name == name }).id }
        let screws = try #require(known.thing(of: try id("Screws")))
        let body = try #require(known.thing(of: try id("block")))
        #expect(screws != body)
        #expect(known.thing(carrying: screws, in: nil) == body)
        #expect(known.thing(carrying: body, in: nil) == nil)
    }

    @Test func aWoodScrewGoesThroughTheClearanceForItsShankInWhatItHoldsDown() async throws {
        // A plain hole right through for an M4 is drilled again for a
        // 4 mm DIN 7997: the clearance for its shank, countersunk 90° for
        // its head, made to take it.
        let contents = try DocumentContents(script: Self.text("extent = throughAll, diameter = 4.5", #"fasten(Body.drill, standard = "DIN7997", length = 30)"#))
        let screw = try screws(contents)
        let (_, plain) = try #require(contents.holeFeature(of: screw))
        #expect(screw.size == "4" && !screw.suits(plain))
        let standard = FastenerCatalog.din7997, row = try #require(standard.size("4"))
        let shank = try #require(standard.woodHole(row, through: true))
        let hole = try screw.fitted(plain)
        #expect(hole.takes == Feature.Hole.Takes(standard: "DIN7997", size: "4") && hole.depth == nil)
        #expect(abs(hole.diameter - shank) < 1e-9 && hole.standardDiameter == hole.diameter && screw.suits(hole))
        guard case let .countersink(across, angle) = hole.mouth else { Issue.record("\(hole.mouth)"); return }
        #expect(across >= row.width && angle == 90)
        #expect(HoleRecipe(hole: hole).title == "⌀\(ScriptNumber.text(shank)) clearance for ⌀4 DIN 7997 wood screw")
        #expect(HoleRecipe(hole: hole).use == .woodScrew)
        // Called what it is, with no M, and written by its standard.
        #expect(screw.label(count: 2) == "4×30 DIN 7997 ×2")
        #expect(contents.script.contains(#"Screws = fasten(Body.drill, standard = "DIN7997", length = 30)"#), "\(contents.script)")
        // Its head sunk in the countersink, flush with the top; it comes to
        // its point 30 down, 20 into what is under the block.
        #expect(try screw.stack(in: hole, exit: 10).map(\.depth) == [0])
        // No washer under its head, and no nut on its point.
        var nutted = screw
        nutted.holes?.nut = Feature.Fastener.Nut()
        #expect(throws: KernelError.self) { try nutted.stack(in: hole, exit: 10) }
        #expect(!Feature.Fastener.comesThrough(standard) && !Feature.Fastener.hasWashers(standard))
        // Long enough to go through the block and on into what is under it.
        let length = try #require(screw.suggestedLength(in: hole, exit: 10))
        #expect(length > 10 + 4, "\(length)")
        // The holes drilled so, written as what they take, read back the same.
        var fitted = contents
        let index = try #require(fitted.features.firstIndex { $0.name == "drill" })
        fitted.features[index].kind = .hole(hole)
        #expect(fitted.script.contains(#"takes = { standard = "DIN7997", size = "4" }, diameter = var \#(ScriptNumber.text(shank)))"#), "\(fitted.script)")
        #expect(try DocumentContents(script: fitted.script).script == fitted.script)
        let evaluation = await Evaluator().evaluate(fitted)
        let feature = try #require(fitted.features.first { $0.name == "Screws" })
        #expect(evaluation.states[feature.id]?.error == nil, "\(evaluation.states[feature.id]?.error ?? "")")
        #expect(evaluation.states[feature.id]?.info?.solids == 2)
    }

    @Test func aBlindHoleMadeForItIsItsPilot() throws {
        let text = Self.text(#"depth = 40, takes = { standard = "DIN571", size = "8" }"#, #"fasten(Body.drill, standard = "DIN571", length = 50, washer = true)"#, height: 50)
        let contents = try DocumentContents(script: text)
        let screw = try screws(contents)
        let (_, hole) = try #require(contents.holeFeature(of: screw))
        let standard = FastenerCatalog.din571, row = try #require(standard.size("8"))
        let pilot = try #require(standard.woodHole(row, through: false))
        #expect(abs(hole.diameter - pilot) < 1e-9 && hole.mouth == .plain && screw.size == "8" && screw.suits(hole))
        #expect(HoleRecipe(hole: hole).title == "⌀\(ScriptNumber.text(pilot)) pilot for ⌀8 DIN 571 wood screw")
        // A hex head wood screw takes a washer under its head (DIN 571 has
        // no countersink), and is as long as the pilot is deep but a
        // thread, with the washer: 38, so 35.
        #expect(try screw.stack(in: hole).map(\.fastener.standard) == ["DIN571", "ISO7089"])
        #expect(screw.suggestedLength(in: hole, exit: nil) == 35)
        // Its size changed in the Hole tool, it stays its pilot.
        let recipe = HoleRecipe(hole: hole).changed { $0.takes?.size = "10" }
        let ten = try #require(standard.size("10"))
        #expect(recipe.depth == 40 && abs(recipe.diameter - (standard.woodHole(ten, through: false) ?? 0)) < 1e-9)
        // Made for a wood screw from a screw's hole: the first wood screw,
        // as deep as it was, right through for its shank, or blind, its
        // pilot.
        let clearance = HoleRecipe(standard: .isoMetric, size: "M4x0.7", fit: .clearance).changed { $0.make(for: .woodScrew) }
        #expect(clearance.takes?.standard == "DIN7997" && clearance.takes?.size == "4" && clearance.depth == nil)
        let tapped = HoleRecipe(standard: .isoMetric, size: "M4x0.7", fit: .tapped, depth: 12).changed { $0.make(for: .woodScrew) }
        let four = try #require(FastenerCatalog.din7997.size("4"))
        #expect(tapped.depth == 12 && abs(tapped.diameter - (FastenerCatalog.din7997.woodHole(four, through: false) ?? 0)) < 1e-9)
        #expect(HoleUse.woodScrew.standards.map(\.id) == wood.map(\.id))
    }

    @Test func anInchWoodScrewIsCalledByItsGaugeAndItsStandard() throws {
        let text = Self.text(##"extent = throughAll, takes = { standard = "ASMEB18.6.1.3", size = "#8" }"##, #"fasten(Body.drill, standard = "ASMEB18.6.1.3", length = 1in)"#)
        let contents = try DocumentContents(script: text)
        let screw = try screws(contents)
        #expect(screw.size == "#8" && abs(screw.length - 25.4) < 1e-9)
        #expect(screw.label(count: 2) == "#8×1 ASME B18.6.1 (Phillips flat) ×2")
        #expect(contents.script.contains(#"Screws = fasten(Body.drill, standard = "ASMEB18.6.1.3", length = 1in)"#), "\(contents.script)")
        let (_, hole) = try #require(contents.holeFeature(of: screw))
        #expect(hole.isInch && HoleRecipe(hole: hole).title.hasSuffix(" clearance for #8 ASME B18.6.1 wood screw"))
    }
}

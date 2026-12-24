// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import Testing
@testable import DimensionalCore

/// An assembly: a frame part holding a plate, two legs (one an instance of
/// the other), four screws, a nut, and a sub-part shown twice; a bought
/// sensor imported loose.
private let assembly = """
Frame = part() {
  Plate = body() {
    plate = box(length = 40, width = 20, height = 5, position = [20, 10, 2.5])
  }
  Leg = body() {
    leg = cylinder(radius = 2, height = 30, position = [0, 0, 15])
  }
  leg2 = instance(Leg.leg, position = [30, 0, 0])
  s1 = fastener("ISO4762", size = "M3", length = 10, position = [0, 0, 5])
  s2 = fastener("ISO4762", size = "M3", length = 10, position = [10, 0, 5])
  s3 = fastener("ISO4762", size = "M3", length = 10, position = [20, 0, 5])
  s4 = fastener("ISO4762", size = "M3", length = 12, position = [30, 0, 5])
  nut = fastener("ISO4032", size = "M3", position = [0, 0, -5])
  Bracket = part() {
    Arm = body() {
      arm = box(length = 10, width = 10, height = 2, position = [5, 5, 1])
    }
  }
  again = instance(Bracket, position = [0, 30, 0])
}
"""

private func document(_ text: String = assembly) throws -> DocumentContents {
    try DocumentContents(script: text, settling: false)
}

private func row(_ table: BOMTable, _ label: String) -> BOMRow? {
    table.rows.first { $0.label == label }
}

struct BillOfMaterialsTests {
    @Test func countsBodiesInstancesAndFasteners() throws {
        let contents = try document()
        let table = contents.table(of: BillOfMaterials(name: "All"))
        #expect(table.problem == nil)
        #expect(row(table, "Plate")?.quantity == 1)
        #expect(row(table, "Leg")?.quantity == 2)
        // The bracket is in the frame, and shown again beside itself.
        #expect(row(table, "Arm")?.quantity == 2)
        // Screws by standard, size and length, wherever they are.
        #expect(row(table, "M3×10 ISO 4762")?.quantity == 3)
        #expect(row(table, "M3×12 ISO 4762")?.quantity == 1)
        #expect(row(table, "M3 ISO 4032")?.quantity == 1)
        #expect(table.rows.count == 6)
        // Made first, then hardware.
        #expect(table.rows.map(\.category) == [.made, .made, .made, .hardware, .hardware, .hardware])
        #expect(table.rows.map(\.number) == ["1", "2", "3", "4", "5", "6"])
    }

    /// A body that a bind refers to is used up by nothing: it is counted
    /// as it would be with no bind, and the bind, a reference, is not.
    @Test func aBodyABindRefersToIsStillCounted() throws {
        let bound = """
        Block = body() {
          block = box(length = 20, width = 20, height = 5, position = [10, 10, 2.5])
        }
        Post = body() {
          top = bind(Block.block, by = [0, 0, 20])
          post = cylinder(radius = 2, height = 30, position = [10, 10, 15])
        }
        """
        let table = try document(bound).table(of: BillOfMaterials(name: "All"))
        #expect(table.problem == nil)
        #expect(row(table, "Block")?.quantity == 1)
        #expect(row(table, "Post")?.quantity == 1)
        #expect(table.rows.count == 2)

        // And where what is bound is cut away with, the body it came from
        // is still there to count.
        let cut = bound + "Slab = body() {\n  slab = box(length = 40, width = 40, height = 4, position = [20, 20, 22])\n"
            + "  over = bind(Block.block, by = [0, 0, 20])\n  notched = cut(over)\n}\n"
        let after = try document(cut).table(of: BillOfMaterials(name: "All"))
        #expect(after.problem == nil)
        #expect(row(after, "Block")?.quantity == 1 && row(after, "Slab")?.quantity == 1)
        #expect(after.rows.count == 3)
    }

    @Test func buildQuantityMarginAndPacks() throws {
        var contents = try document()
        var info = BOMItemInfo()
        info.unitCost = 0.12
        info.packSize = 100
        let screw = try #require(contents.bomItems.first { $0.label == "M3×10 ISO 4762" })
        contents.setBOMInfo(info, for: screw.key)
        var plate = BOMItemInfo()
        plate.unitCost = 25
        plate.currency = "EUR"
        contents.setBOMInfo(plate, for: "plate")

        var bom = BillOfMaterials(name: "Build")
        bom.buildQuantity = 10
        bom.marginPercent = 10
        bom.marginMinimum = 5
        let table = contents.table(of: bom)
        let screws = try #require(row(table, "M3×10 ISO 4762"))
        #expect(screws.quantityEach == 3)
        #expect(screws.quantity == 30)
        // 10 % of 30 is 3, less than the minimum of 5.
        #expect(screws.extra == 5)
        // 35, in packs of 100.
        #expect(screws.order == 100)
        #expect(screws.packs == 1)
        #expect(abs((screws.extendedCost ?? 0) - 12) < 1e-9)
        // The margin is for hardware only.
        let plates = try #require(row(table, "Plate"))
        #expect(plates.quantity == 10 && plates.extra == 0 && plates.order == 10)
        #expect(plates.extendedCost == 250)
        #expect(table.totals.map(\.currency) == ["EUR", "USD"])
        #expect(table.uncostedCount == 4)

        bom.marginMinimum = 0
        bom.marginPercent = 12
        // 12 % of 30 is 3.6: four extra.
        #expect(row(contents.table(of: bom), "M3×10 ISO 4762")?.extra == 4)
    }

    @Test func hardwareOnlyList() throws {
        var contents = try document()
        var bom = BillOfMaterials(name: "Screws")
        bom.categories = [.hardware]
        #expect(contents.table(of: bom).rows.map(\.label) == ["M3 ISO 4032", "M3×10 ISO 4762", "M3×12 ISO 4762"])
        // Said otherwise for one item, every list follows.
        var info = BOMItemInfo()
        info.category = .hardware
        contents.setBOMInfo(info, for: "leg")
        #expect(contents.table(of: bom).rows.contains { $0.label == "Leg" })
        info.isExcluded = true
        contents.setBOMInfo(info, for: "leg")
        #expect(!contents.table(of: bom).rows.contains { $0.label == "Leg" })
        #expect(!contents.table(of: BillOfMaterials(name: "All")).rows.contains { $0.label == "Leg" })
    }

    @Test func categoriesWorkedOut() throws {
        #expect(BOMItem.readsAsHardware("Socket head screw"))
        #expect(BOMItem.readsAsHardware("M2.5x8 SHCS"))
        #expect(BOMItem.readsAsHardware("DIN 912"))
        #expect(BOMItem.readsAsHardware("#4-40 standoff"))
        #expect(BOMItem.readsAsHardware("Dowel"))
        #expect(!BOMItem.readsAsHardware("Spacer"))
        #expect(!BOMItem.readsAsHardware("Pinion"))
        #expect(!BOMItem.readsAsHardware("Bearing 6 mm006"))
        let contents = try document("""
        Lock washer = body() {
          washer = box(length = 4, width = 4, height = 1, position = [2, 2, 0.5])
        }
        Motor = importStep(text = "")
        """)
        let items = contents.bomItems
        #expect(items.first { $0.label == "Lock washer" }?.automaticCategory == .hardware)
        #expect(items.first { $0.label == "Motor" }?.automaticCategory == .purchased)
        // An import is called what it was imported as, not the tree's "Body":
        // one moved here, its body given no name.
        var named = try document("""
        Motor = importStep(text = "")
        """)
        let vendor = named.features[0].id
        named.add(.move(Feature.Move(target: vendor, placement: Placement(position: SIMD3(1, 0, 0)))), named: "moved")
        #expect(named.bomItems.map(\.label) == ["Motor"])
        // Written, its body is called that, and goes on being.
        let saved = named.script
        #expect(saved.contains("Motor = body() {\n  Motor = importStep("), "\(saved)")
        let reopened = try document(saved)
        #expect(reopened.bomItems.map(\.label) == ["Motor"])
        #expect(reopened.script == saved)
    }

    @Test func copiesMergeAndPartNumbersMerge() throws {
        var contents = try document("""
        Bearing 6 mm006 = body() {
          a = box(length = 2, width = 2, height = 2, position = [1, 1, 1])
        }
        Bearing 6 mm007 = body() {
          b = box(length = 2, width = 2, height = 2, position = [1, 1, 1])
        }
        Lens = body() {
          c = box(length = 3, width = 3, height = 3, position = [1.5, 1.5, 1.5])
        }
        Lens holder = body() {
          d = box(length = 3, width = 3, height = 3, position = [1.5, 1.5, 1.5])
        }
        Box001 = box(length = 9, width = 9, height = 9, position = [4.5, 4.5, 4.5])
        Box002 = box(length = 8, width = 8, height = 8, position = [4, 4, 4])
        """)
        var bom = BillOfMaterials(name: "All")
        var table = contents.table(of: bom)
        #expect(row(table, "Bearing 6 mm")?.quantity == 2)
        #expect(row(table, "Bearing 6 mm")?.keys == ["a", "b"])
        // A name the document gave is no copy of another.
        #expect(row(table, "Box001")?.quantity == 1)
        #expect(row(table, "Box002")?.quantity == 1)
        bom.mergesCopies = false
        table = contents.table(of: bom)
        #expect(row(table, "Bearing 6 mm006")?.quantity == 1)
        var info = BOMItemInfo()
        info.partNumber = "LH-1"
        contents.setBOMInfo(info, for: "c")
        contents.setBOMInfo(info, for: "d")
        table = contents.table(of: bom)
        #expect(table.rows.filter { $0.partNumber == "LH-1" }.count == 1)
        #expect(table.rows.first { $0.partNumber == "LH-1" }?.quantity == 2)
    }

    @Test func structuredRows() throws {
        var contents = try document()
        var info = BOMItemInfo()
        info.unitCost = 2
        contents.setBOMInfo(info, for: "arm")
        var bom = BillOfMaterials(name: "Tree")
        bom.layout = .structured
        bom.buildQuantity = 3
        let table = contents.table(of: bom)
        let frame = try #require(row(table, "Frame"))
        #expect(frame.isAssembly && frame.level == 0 && frame.number == "1" && frame.quantity == 3)
        let bracket = try #require(row(table, "Bracket"))
        // In the frame once, and shown again once: two to a frame.
        #expect(bracket.isAssembly && bracket.level == 1 && bracket.quantityEach == 2 && bracket.quantity == 6)
        let arm = try #require(row(table, "Arm"))
        #expect(arm.level == 2 && arm.quantityEach == 1 && arm.quantity == 6)
        #expect(arm.number.hasPrefix(bracket.number + "."))
        #expect(bracket.extendedCost == 12)
        #expect(frame.extendedCost == 12)
        #expect(row(table, "Leg")?.quantityEach == 2)
        // A hardware list leaves out the bracket, which holds none.
        bom.categories = [.hardware]
        #expect(row(contents.table(of: bom), "Bracket") == nil)
    }

    @Test func scopeAndFilter() throws {
        let contents = try document()
        var bom = BillOfMaterials(name: "Bracket")
        bom.scope = "Bracket"
        #expect(contents.table(of: bom).rows.map(\.label) == ["Arm"])
        bom.scope = "Gone"
        #expect(contents.table(of: bom).problem != nil)
        bom.scope = nil
        bom.filter = "iso 4762"
        #expect(contents.table(of: bom).rows.count == 2)
    }

    @Test func hiddenAndSuppressed() throws {
        let contents = try document("""
        Shown = body() {
          a = box(length = 2, width = 2, height = 2, position = [1, 1, 1])
          tool = box(length = 1, width = 1, height = 1, position = [0.5, 0.5, 0.5], union = false)
          cut = cut(tool)
        }
        Hidden = body() {
          b = box(length = 2, width = 2, height = 2, position = [1, 1, 1], hidden = true)
        }
        Off = body() {
          c = box(length = 2, width = 2, height = 2, position = [1, 1, 1], suppressed = true)
        }
        """)
        var bom = BillOfMaterials(name: "All")
        #expect(contents.table(of: bom).rows.map(\.label).sorted() == ["Hidden", "Shown"])
        bom.countsHidden = false
        #expect(contents.table(of: bom).rows.map(\.label) == ["Shown"])
    }

    @Test func variantsAreApart() throws {
        let contents = try document("""
        Leg = part() {
          values {
            wall = 2 mm
          }
          Post = body() {
            post = box(length = var 2 <= wall, width = 2, height = 9, position = [1, 1, 4.5])
          }
        }
        tall = instance(Leg, overrides = { wall = "5 mm" })
        thick = instance(Leg.Post.post, overrides = { wall = "3 mm" })
        """)
        let table = contents.table(of: BillOfMaterials(name: "All"))
        // What is in a part shown with values of its own is each a variant.
        #expect(row(table, "Post")?.quantity == 1)
        #expect(row(table, "Post (wall = 5 mm)")?.quantity == 1)
        // A body shown with values of its own is another thing.
        let variant = try #require(row(table, "Post (wall = 3 mm)"))
        #expect(variant.quantity == 1)
        #expect(variant.keys == ["post{wall=3 mm}"])
    }

    @Test func csv() throws {
        var contents = try document()
        var info = BOMItemInfo()
        info.unitCost = 1.5
        info.description = "Plate, 5 mm \"thick\""
        contents.setBOMInfo(info, for: "plate")
        let bom = BillOfMaterials(name: "All")
        let text = contents.table(of: bom).csv(for: bom)
        let lines = text.components(separatedBy: "\r\n")
        #expect(lines[0] == "Item,Name,Part Number,Description,Vendor,Category,Qty Each,Qty,Order Qty,Pack Size,Packs,Unit Cost,Currency,Extended Cost")
        #expect(lines.contains("3,Plate,,\"Plate, 5 mm \"\"thick\"\"\",,Made,1,1,1,,,1.50,USD,1.50"))
        #expect(lines.contains("Total,,,,,,,,,,,,USD,1.50"))
        #expect(BOMTable.quoted("=1+1") == "'=1+1")
        #expect(BOMTable.quoted("-3") == "-3")
        #expect(BOMTable.money(0.034) == "0.034")
        #expect(BOMTable.money(12) == "12.00")
    }

    @Test func listsNamedApartAndRenamed() throws {
        var contents = try document()
        let first = contents.addBOM()
        let second = contents.addBOM()
        #expect(first.name == "Bill of Materials")
        #expect(second.name == "Bill of Materials 2")
        contents.exports.boms = [second.name]
        contents.renameBOM(second.id, to: "Screws")
        #expect(contents.bom(second.id)?.name == "Screws")
        #expect(contents.exports.boms == ["Screws"])
        contents.renameBOM(second.id, to: "bill of materials")
        #expect(contents.bom(second.id)?.name == "bill of materials 2")
        contents.removeBOM(second.id)
        #expect(contents.boms.lists.count == 1)
        #expect(contents.exports.boms.isEmpty)
    }

    @Test func roundTripThroughThePackage() throws {
        var contents = try document()
        var bom = contents.addBOM(named: "Screws")
        bom.categories = [.hardware]
        bom.buildQuantity = 25
        bom.layout = .structured
        bom.marginPercent = 10
        bom.marginMinimum = 2
        bom.scope = "Frame"
        contents.boms.lists[0] = bom
        var info = BOMItemInfo()
        info.unitCost = 0.08
        info.currency = "EUR"
        info.packSize = 50
        info.partNumber = "91290A113"
        info.vendor = "McMaster-Carr"
        info.category = .hardware
        contents.setBOMInfo(info, for: "plate")
        // Said of something the document no longer has: not kept.
        contents.setBOMInfo(info, for: "gone")
        contents.setBOMInfo(info, for: "fastener:ISO4762 M8 40")

        let package = DocumentPackage(contents)
        let text = String(decoding: try #require(package.files[DocumentPackage.bomFile]), as: UTF8.self)
        #expect(text == """
        @cadmium(version = 1)

        Screws = bom(of = Frame, categories = [hardware], build = 25, layout = structured, margin = 10, marginMinimum = 2)

        item(Frame.Plate, category = hardware, partNumber = "91290A113", vendor = "McMaster-Carr", cost = 0.08, currency = "EUR", pack = 50)

        """)
        let read = try package.contents()
        #expect(read.boms.lists.count == 1)
        var back = try #require(read.boms.lists.first)
        // The text keeps no id for a list: reading gives it a new one.
        back.id = bom.id
        #expect(back == bom)
        #expect(read.bomInfo("plate") == info)
        #expect(read.boms.items.count == 1)
        #expect(DocumentPackage(read).files == package.files)
        // The history is as it was: nothing of this is said in its file.
        #expect(package.files[DocumentPackage.modelFile] == DocumentPackage(try document()).files[DocumentPackage.modelFile])
    }

    @Test func packageWithoutBOMsWritesNoFile() throws {
        let package = DocumentPackage(try document())
        #expect(package.files[DocumentPackage.bomFile] == nil)
        #expect(try package.contents().boms == BOMSettings())
    }

    /// A list asked to be called what something beside it is called has a
    /// number, and an export names it by that.
    @Test func aListIsNamedApartFromEverythingElse() throws {
        var contents = try document()
        let feature = try #require(contents.features.first).name
        var first = contents.addBOM(named: feature)
        first.showsCost = false
        contents.boms.lists[0] = first
        let second = contents.addBOM(named: "Bill of Materials")
        contents.exports.boms = [first.name, second.name]
        let package = DocumentPackage(contents)
        let text = String(decoding: try #require(package.files[DocumentPackage.bomFile]), as: UTF8.self)
        #expect(text.contains("\(feature) 2 = bom(cost = false)\n"))
        #expect(text.contains("Bill of Materials = bom()\n"))
        let exports = String(decoding: try #require(package.files[DocumentPackage.exportsFile]), as: UTF8.self)
        #expect(exports.contains("export(\(feature) 2)\n") && exports.contains("export(Bill of Materials)\n"))
        let read = try package.contents()
        #expect(read.boms.lists.map(\.name) == ["\(feature) 2", "Bill of Materials"])
        #expect(read.boms.lists.first?.showsCost == false)
        #expect(read.exports.boms == ["\(feature) 2", "Bill of Materials"])
        #expect(DocumentPackage(read).files == package.files)
    }

    @Test func readsWhatIsWrittenByHand() throws {
        func read(_ text: String) throws -> BOMSettings {
            var files = DocumentPackage(try document()).files
            files["purchasing/kit.cadmium"] = Data(text.utf8)
            return try DocumentPackage(files: files).contents().boms
        }
        // As little as will do, a part that is not there, and an item
        // whose key no name can be.
        let settings = try read("""
        Kit = bom(of = Gone, categories = [hardware], layout = structured, build = 3)
        Spares = bom()
        item("fastener:ISO4762 M3 10", cost = 3, vendor = "Bossard")
        item(leg)
        """)
        #expect(settings.lists.map(\.name) == ["Kit", "Spares"])
        #expect(settings.lists[0].categories == [.hardware] && settings.lists[0].scope == "Gone")
        #expect(settings.lists[0].layout == .structured && settings.lists[0].buildQuantity == 3)
        #expect(settings.lists[1] == { var plain = BillOfMaterials(name: "Spares"); plain.id = settings.lists[1].id; return plain }())
        #expect(settings.items["fastener:ISO4762 M3 10"]?.unitCost == 3)
        #expect(settings.items["leg"] == nil)

        func failure(_ text: String) -> String? {
            do { _ = try read(text) } catch { return (error as? ScriptError)?.message }
            return nil
        }
        #expect(failure("Kit = bom(categories = [consumable])")
            == "In purchasing/kit.cadmium: 'categories' is one of made, purchased, hardware, written without quotes.")
        // A name or text something else defines is in quotes, and the
        // refusal says so of the argument.
        #expect(failure("item(leg, vendor = Bossard)") == "In purchasing/kit.cadmium: 'vendor' is written in quotes: vendor = \"…\".")
        #expect(failure("Kit = bom(colour = red)") == "In purchasing/kit.cadmium: 'bom' does not take an argument 'colour'.")
        #expect(failure("bom()") == "In purchasing/kit.cadmium: A bill of materials needs a name: Parts = bom().")
        #expect(failure("Kit = bom(build = -4)")
            == "In purchasing/kit.cadmium: A build is how many are made: a whole number, 1 or more.")
        #expect(failure("item(leg, cost = 1)\nitem(leg, cost = 2)") == "In purchasing/kit.cadmium: What is said of 'leg' is said once.")
    }

    @Test func exportedAsCSV() throws {
        var contents = try document()
        let bom = contents.addBOM(named: "Parts")
        contents.addBOM(named: "Screws")
        contents.exports.boms = ["Parts", "Screws"]
        var plan = ExportPlan(contents.exports, contents: contents, name: "Frame")
        #expect(plan.jobs.map(\.fileName) == ["Parts.csv", "Screws.csv"])
        #expect(plan.jobs[0].kind == .bom("Parts"))
        #expect(contents.bomCSV(named: "Parts") == contents.table(of: bom).csv(for: bom))
        #expect(contents.bomCSV(named: "Nothing") == nil)
        // A cost changes the list's file, and not the shape's.
        let design = ExportFingerprint.design(contents)
        let before = plan.jobs[0].key(plan.settings)
        var info = BOMItemInfo()
        info.unitCost = 4
        contents.setBOMInfo(info, for: "plate")
        plan = ExportPlan(contents.exports, contents: contents, name: "Frame")
        #expect(ExportFingerprint.design(contents) == design)
        #expect(plan.jobs[0].key(plan.settings) != before)
        // Alone, it is named after the document.
        contents.exports.boms = ["Parts"]
        #expect(ExportPlan(contents.exports, contents: contents, name: "Frame").jobs.map(\.fileName) == ["Frame.csv"])
    }

    @Test func itemOfAFeature() throws {
        let contents = try document("""
        Plate = body() {
          plate = box(length = 4, width = 4, height = 1, position = [2, 2, 0.5])
          nub = box(length = 1, width = 1, height = 1, position = [0.5, 0.5, 0.5], union = false)
          round = union(nub)
        }
        screw = fastener("ISO4762", size = "M3", length = 10)
        """)
        let round = try #require(contents.features.first { $0.name == "round" })
        #expect(contents.bomItem(of: round.id)?.key == "plate")
        #expect(contents.bomItem(of: round.id)?.label == "Plate")
        let screw = try #require(contents.features.first { $0.name == "screw" })
        #expect(contents.bomItem(of: screw.id)?.key == "fastener:ISO4762 M3 10")
    }
}

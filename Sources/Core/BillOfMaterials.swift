// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation

// Bills of materials: lists of what the design is made of, counted from it.
//
// Nothing in a row is typed. A row is an item — a body, counted once for
// each place it is shown (itself, and every instance of it, through every
// part shown again); a standard fastener, counted by its standard, size and
// length wherever it sits; a variant an instance makes, apart from what it
// varies — and its quantity is how many of it one assembly has, times how
// many assemblies are built. What kind of thing an item is (made, bought,
// small hardware) is worked out from where it came from and what it is
// called, and is what a list of "the screws and small hardware" picks by.
//
// What is said of an item — its part number, its cost, a category other
// than the one worked out — is kept once for the document by the item's
// key, so every list shares it. It and the lists are said in the
// document's text, a statement each (`Parts = bom(…)`, `item(Pad, …)`),
// kept in the package as `bom.cadmium` beside `model.cadmium` unless they
// were read from another file of it. See docs/design/bills-of-materials.md.

/// What kind of thing an item is, to a bill of materials.
public enum BOMCategory: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    /// A part of the design, made for it.
    case made
    /// Something bought as it is: a vendor's model, imported.
    case purchased
    /// Screws, nuts, washers and other small standard parts.
    case hardware

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .made: "Made"
        case .purchased: "Purchased"
        case .hardware: "Hardware"
        }
    }

    /// The order rows are grouped in.
    var order: Int {
        switch self {
        case .made: 0
        case .purchased: 1
        case .hardware: 2
        }
    }
}

/// What the document says of one item, shared by every bill of materials.
public struct BOMItemInfo: Hashable, Sendable {
    /// Its category, where it is not the one worked out.
    public var category: BOMCategory?
    /// Left out of every bill of materials.
    public var isExcluded = false
    public var partNumber = ""
    public var description = ""
    public var vendor = ""
    /// What one costs, in `currency`.
    public var unitCost: Double?
    /// An ISO 4217 code; nil for the default, `BOMItemInfo.defaultCurrency`.
    public var currency: String?
    /// Sold in packs of this many: what is ordered is rounded up to whole packs.
    public var packSize: Int?

    public static let defaultCurrency = "USD"

    public init() {}

    public var shownCurrency: String { currency.flatMap { $0.isEmpty ? nil : $0 } ?? Self.defaultCurrency }

    /// Whether it says nothing: then it is not kept.
    public var isEmpty: Bool { self == BOMItemInfo() }
}

/// One bill of materials: which items it lists, and how it counts them.
public struct BillOfMaterials: Hashable, Sendable, Identifiable {
    public enum Layout: String, Codable, CaseIterable, Identifiable, Sendable {
        /// One row an item, summed over everything it covers.
        case flattened
        /// The parts as the document has them, each item under the part it is in.
        case structured

        public var id: String { rawValue }
        public var title: String { self == .flattened ? "Flattened" : "Structured" }
    }

    public var id = UUID()
    /// What it is called: unique among the document's bills of materials,
    /// and what an export names it by.
    public var name: String { didSet { if !name.isOneLine { name = name.oneLine } } }
    /// The part it covers, by its feature's name; nil for the whole document.
    public var scope: String?
    /// The categories it lists.
    public var categories: Set<BOMCategory> = Set(BOMCategory.allCases)
    /// Only items whose name, part number or description has this in them,
    /// case ignored; empty for all.
    public var filter = ""
    /// How many of what it covers are built.
    public var buildQuantity = 1
    public var layout = Layout.flattened
    /// Extra, as a share of the quantity, for the items of `marginCategories`.
    public var marginPercent = 0.0
    /// At least this many extra, for those items.
    public var marginMinimum = 0
    public var marginCategories: Set<BOMCategory> = [.hardware]
    public var showsCost = true
    /// Items whose labels differ only in the three-digit counter FreeCAD
    /// gives a copy ("Bearing006", "Bearing007") are one item.
    public var mergesCopies = true
    /// Counts what is hidden as well as what is shown.
    public var countsHidden = true

    public init(name: String) {
        self.name = name.oneLine
    }

    public var hasMargin: Bool { marginPercent > 0 || marginMinimum > 0 }
}

/// The document's bills of materials and what it says of its items: said
/// in its text, `Parts = bom(…)` and `item(Pad, …)`.
public struct BOMSettings: Hashable, Sendable {
    public var lists: [BillOfMaterials] = []
    /// What is said of each item, by the item's key (`BOMItem.key`).
    public var items: [String: BOMItemInfo] = [:]

    public init() {}

    /// The list of this name.
    public func list(named name: String) -> BillOfMaterials? {
        lists.first { $0.name == name }
    }

    /// Only what is said of items the document still has.
    func pruned(for contents: DocumentContents) -> BOMSettings {
        var kept = self
        let names = Set(contents.features.map(\.name))
        let fasteners = Set(contents.features.flatMap { feature -> [String] in
            guard case let .fastener(fastener) = feature.kind else { return [] }
            return contents.fastenerItems(of: fastener).map { BOMItem.fastenerKey($0.fastener) }
        })
        kept.items = items.filter { key, info in
            guard !info.isEmpty else { return false }
            if key.hasPrefix(BOMItem.fastenerPrefix) { return fasteners.contains(key) }
            return names.contains(BOMItem.featureName(inKey: key))
        }
        return kept
    }
}

// MARK: - Items

/// Something a bill of materials counts: a body, a standard fastener, or
/// what an instance makes of a body with values of its own.
public struct BOMItem: Hashable, Sendable {
    /// What its settings are kept by: the name of its body's first
    /// feature, which the document gives nothing else; `fastener:` and its
    /// standard, size and length for a fastener; and for a variant, its
    /// body's key and the values it changes, `Leg{wall=3 mm}`.
    public var key: String
    public var label: String
    /// The category worked out for it, before anything said of it.
    public var automaticCategory: BOMCategory
    /// The feature to pick to find it in the model: its body's last.
    public var feature: UUID
    /// Whether its name was given to it, and is not just what its first
    /// feature is called: only such are taken for copies of one another.
    var hasOwnLabel: Bool

    static let fastenerPrefix = "fastener:"

    static func fastenerKey(_ fastener: Feature.Fastener) -> String {
        let hasLength = (try? fastener.resolved().0.shape.hasLength) ?? true
        return fastenerPrefix + fastener.standard + " " + fastener.size
            + (hasLength ? " " + ScriptNumber.text(fastener.length) : "")
    }

    /// The name of the feature a key is kept by: what is before a
    /// variant's values.
    static func featureName(inKey key: String) -> String {
        key.firstIndex(of: "{").map { String(key[..<$0]) } ?? key
    }

    /// What a label reads as small hardware: a word for such a part, or a
    /// designation one is made to (`M3x10`, `ISO 4762`, `#4-40`).
    static func readsAsHardware(_ label: String) -> Bool {
        label.firstMatch(of: hardwarePattern) != nil
    }

    nonisolated(unsafe) private static let hardwarePattern = try! Regex(
        #"(?i)\b(screws?|bolts?|nuts?|washers?|dowels?|pins?|rivets?|standoffs?|circlips?|e-?clips?|grommets?|o-?rings?|threaded inserts?|heat[- ]set inserts?|shcs|bhcs|fhcs)\b"#
        + #"|\bM\d+(\.\d+)?\s*[x×]\s*\d+"#
        + #"|\b(ISO|DIN|ANSI|ASME)\s?\d{3,5}\b"#
        + #"|#\d+-\d+"#
    )

    /// Whether an import is called only what FreeCAD calls any solid with
    /// no history: two of those are not two of one thing.
    static func importedPlainly(_ label: String) -> Bool {
        ["Feature", "Part__Feature", "Solid", "Compound", "Shape", "Mesh"].contains(copyStem(label) ?? label)
    }

    /// A label without the three-digit counter FreeCAD gives a copy, or
    /// nil where it has none.
    static func copyStem(_ label: String) -> String? {
        guard label.count > 3 else { return nil }
        let digits = label.suffix(3)
        guard digits.allSatisfy(\.isASCIIDigit), let before = label.dropLast(3).last, !before.isASCIIDigit else {
            return nil
        }
        let stem = String(label.dropLast(3)).trimmingCharacters(in: .whitespaces)
        return stem.isEmpty ? nil : stem
    }
}

private extension Character {
    var isASCIIDigit: Bool { ("0"..."9").contains(self) }
}

// MARK: - Rows

/// One row of a bill of materials.
public struct BOMRow: Identifiable, Hashable, Sendable {
    /// The same for the same row from one working out to the next.
    public var id: String
    /// `3`, or in a structured list `1.2.3`.
    public var number: String
    /// How deep it is in a structured list: 0 at the top.
    public var level: Int
    /// A part, in a structured list: what is under it is what it holds.
    public var isAssembly: Bool
    /// The key of each item it counts: one, or several merged.
    public var keys: [String]
    public var label: String
    public var category: BOMCategory?
    public var partNumber = ""
    public var description = ""
    public var vendor = ""
    /// How many of it one of what it is in has: the whole of what the
    /// list covers for a flattened list, its part for a structured one.
    public var quantityEach: Int
    /// How many the build takes.
    public var quantity: Int
    /// The margin added.
    public var extra = 0
    /// What is to be ordered: the quantity and the margin, in whole packs.
    public var order: Int
    public var packSize: Int?
    public var unitCost: Double?
    public var currency = BOMItemInfo.defaultCurrency
    /// What the order costs: for a part in a structured list, what all it
    /// holds does.
    public var extendedCost: Double?
    /// The features to pick to find it in the model.
    public var features: [UUID] = []

    /// The key its settings are edited under: its first item's.
    public var key: String? { keys.first }

    public var packs: Int? { packSize.map { (order + $0 - 1) / $0 } }
}

/// A bill of materials worked out.
public struct BOMTable: Hashable, Sendable {
    public var rows: [BOMRow] = []
    /// What it all costs, a sum for each currency, in the order first met.
    public var totals: [(currency: String, amount: Double)] {
        var sums = [String: Double]()
        var order = [String]()
        for row in rows where !row.isAssembly {
            guard let cost = row.extendedCost else { continue }
            if sums[row.currency] == nil { order.append(row.currency) }
            sums[row.currency, default: 0] += cost
        }
        return order.map { ($0, sums[$0] ?? 0) }
    }
    /// How many items are listed, and how many of them have no cost.
    public var itemCount: Int { rows.filter { !$0.isAssembly }.count }
    public var uncostedCount: Int { rows.filter { !$0.isAssembly && $0.unitCost == nil }.count }
    /// What is wrong with what it covers, when something is.
    public var problem: String?

    public static func == (a: BOMTable, b: BOMTable) -> Bool { a.rows == b.rows && a.problem == b.problem }
    public func hash(into hasher: inout Hasher) { hasher.combine(rows) }
}

extension DocumentContents {
    /// The bill of materials of this id.
    public func bom(_ id: UUID?) -> BillOfMaterials? {
        guard let id else { return nil }
        return boms.lists.first { $0.id == id }
    }

    /// Adds a bill of materials of everything, named `name` or that with a
    /// number where another has it.
    @discardableResult
    public mutating func addBOM(named name: String = "Bill of Materials") -> BillOfMaterials {
        let made = BillOfMaterials(name: freeBOMName(name))
        boms.lists.append(made)
        return made
    }

    /// A name nothing beside a bill of materials has.
    public func freeBOMName(_ base: String, apartFrom id: UUID? = nil) -> String {
        freeNameOutside(base, else: "Bill of Materials", apartFrom: id)
    }

    /// Renames a bill of materials, to a name none other has; and what
    /// exports it follows it.
    public mutating func renameBOM(_ id: UUID, to name: String) {
        guard let index = boms.lists.firstIndex(where: { $0.id == id }) else { return }
        let old = boms.lists[index].name
        let new = freeBOMName(name, apartFrom: id)
        boms.lists[index].name = new
        if exports.boms.remove(old) != nil { exports.boms.insert(new) }
    }

    public mutating func removeBOM(_ id: UUID) {
        guard let index = boms.lists.firstIndex(where: { $0.id == id }) else { return }
        exports.boms.remove(boms.lists[index].name)
        boms.lists.remove(at: index)
    }

    /// What is said of an item.
    public func bomInfo(_ key: String) -> BOMItemInfo {
        boms.items[key] ?? BOMItemInfo()
    }

    public mutating func setBOMInfo(_ info: BOMItemInfo, for key: String) {
        boms.items[key] = info.isEmpty ? nil : info
    }

    /// The item a feature is part of, for its settings: its body, or the
    /// fastener it is. Nil for what no bill of materials counts.
    public func bomItem(of id: UUID) -> BOMItem? {
        // The copies a pattern of bodies places are the body's item.
        if let copies = feature(id), copies.placesCopies, let body = copies.repeatedBody, body != id {
            return bomItem(of: body)
        }
        guard let body = body(containing: id), let base = feature(body.base), let tip = feature(body.tip) else {
            return nil
        }
        switch tip.kind {
        case .sketch, .decal, .note, .binder, .unfold, .source, .detector, .thermal, .heat, .structural, .datum, .mate, .part, .instance,
             .emptyBody: return nil
        default: break
        }
        return item(base: base, tip: body.tip, chain: body.features.count, label: BOMCounter.label(of: body, base: base), overrides: [:])
    }

    /// The item a body is, by its first feature and its last.
    fileprivate func item(base: Feature, tip: UUID, chain: Int, label: String, overrides: [String: String]) -> BOMItem {
        var item: BOMItem
        if case let .fastener(fastener) = base.kind, chain == 1 {
            item = BOMItem(
                key: BOMItem.fastenerKey(fastener), label: fastener.title, automaticCategory: .hardware,
                feature: tip, hasOwnLabel: false
            )
        } else {
            var category = BOMCategory.made
            var isImported = false
            switch base.kind {
            case .step, .mesh: isImported = true
            default: break
            }
            if case .fastener = base.kind {
                category = .hardware
            } else if BOMItem.readsAsHardware(label) {
                category = .hardware
            } else if case let .step(step) = base.kind, step.replacing == nil, step.madeFrom.isEmpty {
                category = .purchased
            } else if case .mesh = base.kind {
                category = .purchased
            }
            item = BOMItem(
                key: base.name, label: label, automaticCategory: category, feature: tip,
                hasOwnLabel: label != base.name || isImported && !BOMItem.importedPlainly(label)
            )
        }
        if !overrides.isEmpty {
            let said = overrides.sorted { $0.key < $1.key }
            item.key += "{" + said.map { "\($0.key)=\($0.value)" }.joined(separator: ";") + "}"
            item.label += " (" + said.map { "\($0.key) = \($0.value)" }.joined(separator: ", ") + ")"
            item.hasOwnLabel = false
        }
        return item
    }

    /// Works out a bill of materials.
    public func table(of bom: BillOfMaterials) -> BOMTable {
        BOMCounter(self, bom).table()
    }

    /// Every item the document has, in the order they come: what the
    /// Inspector offers settings for.
    public var bomItems: [BOMItem] {
        var everything = BillOfMaterials(name: "")
        everything.mergesCopies = false
        let counter = BOMCounter(self, everything)
        var seen = Set<String>()
        return counter.allItems().filter { seen.insert($0.key).inserted }
    }
}

/// The walk through the parts that counts a bill of materials.
private struct BOMCounter {
    let contents: DocumentContents
    let bom: BillOfMaterials
    let byID: [UUID: Feature]
    /// The body each feature is in.
    let bodyOf: [UUID: FeatureBody]
    /// What something else was built from, and so not a thing of its own.
    let used: Set<UUID>
    /// What is directly in each part, and in none, in the order of the history.
    let held: [UUID: [UUID]]
    let loose: [UUID]

    init(_ contents: DocumentContents, _ bom: BillOfMaterials) {
        self.contents = contents
        self.bom = bom
        byID = Dictionary(contents.features.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var bodyOf = [UUID: FeatureBody]()
        for body in contents.bodies {
            for id in body.features { bodyOf[id] = body }
        }
        self.bodyOf = bodyOf
        var used = Set<UUID>()
        for feature in contents.features where !feature.isSuppressed {
            // A bind refers to what it names and uses none of it up: the
            // body it names is still a thing of its own.
            if case .binder = feature.kind { continue }
            for input in feature.inputs { used.insert(input) }
        }
        self.used = used
        let partOf = contents.partOf
        var held = [UUID: [UUID]]()
        var loose = [UUID]()
        for feature in contents.features {
            if let part = partOf[feature.id] { held[part, default: []].append(feature.id) } else { loose.append(feature.id) }
        }
        self.held = held
        self.loose = loose
    }

    /// What one place in the tree holds.
    indirect enum Entry {
        case item(BOMItem)
        case part(id: UUID, label: String, entries: [Entry])
    }

    /// What `ids` hold, as entries; `path` is the parts and instances on
    /// the way, which nothing may come round to.
    func entries(_ ids: [UUID], path: Set<UUID>, overrides: [String: String] = [:]) -> [Entry] {
        var found = [Entry]()
        for id in ids {
            guard let feature = byID[id], !feature.isSuppressed, bom.countsHidden || !feature.isHidden else { continue }
            switch feature.kind {
            case .part:
                guard !path.contains(id), path.count < 64 else { continue }
                found.append(.part(
                    id: id, label: feature.label, entries: entries(held[id] ?? [], path: path.union([id]), overrides: overrides)
                ))
            case let .instance(instance):
                // One a boolean has used is in the boolean's solid.
                guard !path.contains(id), !used.contains(id) else { continue }
                let said = overrides.merging(instance.overrides) { _, inner in inner }
                found += shown(instance.of, overrides: said, path: path.union([id]))
            case .sketch, .decal, .note, .binder, .unfold, .source, .detector, .thermal, .heat, .structural, .datum, .mate,
                 .emptyBody:
                continue
            default:
                // The copies a pattern of bodies places are each what it
                // repeats again, as an instance of that would be.
                if feature.placesCopies {
                    guard !used.contains(id), !path.contains(id) else { continue }
                    found += repeated(by: feature, overrides: overrides, path: path.union([id])).copies
                    continue
                }
                guard let body = bodyOf[id], body.tip == id, !used.contains(id) else { continue }
                found += items(of: body, overrides: overrides).map(Entry.item)
            }
        }
        return found
    }

    /// What an instance shows: a part again, a body again, what another
    /// instance shows, with the values it changes over that one's, or a
    /// pattern of bodies whole, what it repeats and each of its copies.
    func shown(_ id: UUID, overrides: [String: String], path: Set<UUID>) -> [Entry] {
        guard let source = byID[id] else { return [] }
        switch source.kind {
        case .part:
            guard !path.contains(id), path.count < 64 else { return [] }
            // A part shown with values of its own is built apart: what is
            // in it is each a variant, counted apart from the part's own.
            let said = overrides.sorted { $0.key < $1.key }.map { "\($0.key) = \($0.value)" }
            let label = said.isEmpty ? source.label : source.label + " (" + said.joined(separator: ", ") + ")"
            return [.part(
                id: id, label: label, entries: entries(held[id] ?? [], path: path.union([id]), overrides: overrides)
            )]
        case let .instance(inner):
            guard !path.contains(id) else { return [] }
            return shown(inner.of, overrides: inner.overrides.merging(overrides) { _, outer in outer }, path: path.union([id]))
        case .sketch, .decal, .note, .binder, .unfold, .source, .detector, .thermal, .heat, .structural, .datum, .mate, .emptyBody:
            return []
        default:
            if source.placesCopies {
                guard !path.contains(id) else { return [] }
                let whole = repeated(by: source, overrides: overrides, path: path.union([id]))
                return whole.originals + whole.copies
            }
            guard let body = bodyOf[id] else { return [] }
            return [.item(item(of: body, overrides: overrides))]
        }
    }

    /// What a pattern of bodies that places copies repeats, and its
    /// copies: what it names as an instance would show it, once more for
    /// each copy. So a pattern of a pattern counts the first one whole,
    /// what that repeats and its copies, at each of its own.
    func repeated(by pattern: Feature, overrides: [String: String], path: Set<UUID>) -> (originals: [Entry], copies: [Entry]) {
        guard let named = pattern.repeatedBody, let source = byID[named], !source.isSuppressed,
              let moves = try? pattern.copyMoves() else { return ([], []) }
        let originals = shown(named, overrides: overrides, path: path)
        return (originals, moves.flatMap { _ in originals })
    }

    /// What a body is to count: itself, or for a fastener in a Hole
    /// feature's holes, each screw, washer and nut it puts in each.
    func items(of body: FeatureBody, overrides: [String: String]) -> [BOMItem] {
        guard body.features.count == 1, let base = byID[body.base], case let .fastener(fastener) = base.kind,
              fastener.holes != nil else { return [item(of: body, overrides: overrides)] }
        return contents.fastenerItems(of: fastener).flatMap { each, count in
            let item = BOMItem(
                key: BOMItem.fastenerKey(each), label: each.title, automaticCategory: .hardware, feature: body.tip,
                hasOwnLabel: false
            )
            return Array(repeating: item, count: count)
        }
    }

    func item(of body: FeatureBody, overrides: [String: String]) -> BOMItem {
        guard let base = byID[body.base] else {
            return BOMItem(key: "", label: body.label, automaticCategory: .made, feature: body.tip, hasOwnLabel: false)
        }
        return contents.item(base: base, tip: body.tip, chain: body.features.count, label: Self.label(of: body, base: base), overrides: overrides)
    }

    /// What an item of a body is called: the body's name, or for an
    /// import with none of its own, the import's, which is the product's
    /// and not the tree's "Body".
    static func label(of body: FeatureBody, base: Feature) -> String {
        if base.bodyName == nil, case .step = base.kind { return base.label }
        if base.bodyName == nil, case .mesh = base.kind { return base.label }
        return body.label
    }

    /// The entries of what the list covers, or why there are none.
    func root() -> (entries: [Entry], problem: String?) {
        guard let scope = bom.scope else { return (entries(loose, path: []), nil) }
        guard let part = contents.features.first(where: { $0.name == scope && $0.isPart }) else {
            return ([], "The part it covers, \(scope), is not in the document.")
        }
        return (entries(held[part.id] ?? [], path: [part.id]), nil)
    }

    func allItems() -> [BOMItem] {
        func items(_ entries: [Entry]) -> [BOMItem] {
            entries.flatMap { entry -> [BOMItem] in
                switch entry {
                case let .item(item): [item]
                case let .part(_, _, inner): items(inner)
                }
            }
        }
        return items(root().entries)
    }

    // MARK: Which items, and as what

    /// An item as the list has it, or nil where the list leaves it out.
    struct Counted {
        var group: String
        var item: BOMItem
        var info: BOMItemInfo
        var category: BOMCategory
    }

    func counted(_ item: BOMItem) -> Counted? {
        var info = contents.boms.items[item.key]
        // A variant has what its body has, until something is said of it.
        if info == nil, item.key.contains("{") { info = contents.boms.items[BOMItem.featureName(inKey: item.key)] }
        let said = info ?? BOMItemInfo()
        guard !said.isExcluded else { return nil }
        let category = said.category ?? item.automaticCategory
        guard bom.categories.contains(category) else { return nil }
        let filter = bom.filter.trimmingCharacters(in: .whitespaces)
        if !filter.isEmpty {
            let found = [item.label, said.partNumber, said.description].contains {
                $0.range(of: filter, options: [.caseInsensitive, .diacriticInsensitive]) != nil
            }
            guard found else { return nil }
        }
        // One part number is one thing, whatever its bodies are called.
        let number = said.partNumber.trimmingCharacters(in: .whitespaces)
        var group = item.key
        if !number.isEmpty {
            group = "pn:" + number.lowercased()
        } else if bom.mergesCopies, item.hasOwnLabel, let stem = BOMItem.copyStem(item.label) {
            group = "copy:\(category.rawValue):" + stem.lowercased()
        }
        return Counted(group: group, item: item, info: said, category: category)
    }

    // MARK: The table

    /// A row being added up: items of one group, and how many.
    struct Tally {
        var group: String
        var items: [Counted] = []
        var count = 0
        var first: Int
    }

    func table() -> BOMTable {
        let (entries, problem) = root()
        var table = BOMTable(problem: problem)
        switch bom.layout {
        case .flattened:
            var tallies = [String: Tally]()
            var order = 0
            func add(_ entries: [Entry], times: Int) {
                for entry in entries {
                    switch entry {
                    case let .item(item):
                        guard let counted = counted(item) else { continue }
                        tallies[counted.group, default: Tally(group: counted.group, first: order)].count += times
                        if !(tallies[counted.group]?.items.contains { $0.item.key == item.key } ?? false) {
                            tallies[counted.group]?.items.append(counted)
                        }
                        order += 1
                    case let .part(_, _, inner):
                        add(inner, times: times)
                    }
                }
            }
            add(entries, times: 1)
            let sorted = tallies.values.sorted { a, b in
                let (ca, cb) = (a.items[0].category.order, b.items[0].category.order)
                if ca != cb { return ca < cb }
                let (la, lb) = (label(of: a), label(of: b))
                let compared = la.localizedStandardCompare(lb)
                return compared == .orderedSame ? a.first < b.first : compared == .orderedAscending
            }
            table.rows = sorted.enumerated().map { index, tally in
                row(tally, number: "\(index + 1)", level: 0, each: tally.count, times: bom.buildQuantity, id: tally.group)
            }
        case .structured:
            table.rows = structured(entries, prefix: "", level: 0, times: bom.buildQuantity, id: "")
        }
        return table
    }

    /// The rows of one part's entries, and under each part those of what it holds.
    func structured(_ entries: [Entry], prefix: String, level: Int, times: Int, id: String) -> [BOMRow] {
        // Siblings that are the same thing are one row: items of a group,
        // and a part shown again beside itself.
        enum Sibling {
            case items(Tally)
            case part(id: UUID, label: String, entries: [Entry], count: Int)
        }
        var siblings = [Sibling]()
        for (place, entry) in entries.enumerated() {
            switch entry {
            case let .item(item):
                guard let counted = counted(item) else { continue }
                if let index = siblings.firstIndex(where: { if case let .items(t) = $0 { t.group == counted.group } else { false } }),
                   case var .items(tally) = siblings[index] {
                    tally.count += 1
                    if !tally.items.contains(where: { $0.item.key == item.key }) { tally.items.append(counted) }
                    siblings[index] = .items(tally)
                } else {
                    siblings.append(.items(Tally(group: counted.group, items: [counted], count: 1, first: place)))
                }
            case let .part(part, label, inner):
                if let index = siblings.firstIndex(where: { if case let .part(p, l, _, _) = $0 { p == part && l == label } else { false } }),
                   case let .part(p, l, e, count) = siblings[index] {
                    siblings[index] = .part(id: p, label: l, entries: e, count: count + 1)
                } else {
                    siblings.append(.part(id: part, label: label, entries: inner, count: 1))
                }
            }
        }
        var rows = [BOMRow]()
        var number = 0
        for sibling in siblings {
            switch sibling {
            case let .items(tally):
                number += 1
                rows.append(row(tally, number: prefix + "\(number)", level: level, each: tally.count, times: times,
                                id: id + "/" + tally.group))
            case let .part(part, label, inner, count):
                let under = structured(
                    inner, prefix: prefix + "\(number + 1).", level: level + 1, times: times * count,
                    id: id + "/" + part.uuidString
                )
                // A part none of whose items the list takes is not listed.
                guard under.contains(where: { !$0.isAssembly }) else { continue }
                number += 1
                // What it holds, in each currency: one figure only where
                // there is one currency under it.
                let costed = under.filter { $0.level == level + 1 }
                let currencies = Set(under.filter { !$0.isAssembly && $0.extendedCost != nil }.map(\.currency))
                let cost: Double? = currencies.count == 1 && costed.contains { $0.extendedCost != nil }
                    ? costed.compactMap(\.extendedCost).reduce(0, +) : nil
                var assembly = BOMRow(
                    id: id + "/" + part.uuidString, number: prefix + "\(number)", level: level, isAssembly: true,
                    keys: [], label: label, category: nil, quantityEach: count, quantity: count * times, order: count * times
                )
                assembly.currency = currencies.first ?? BOMItemInfo.defaultCurrency
                assembly.extendedCost = cost
                assembly.features = [part]
                rows.append(assembly)
                rows += under
            }
        }
        return rows
    }

    func label(of tally: Tally) -> String {
        let labels = tally.items.map(\.item.label)
        if Set(labels).count > 1, let stem = BOMItem.copyStem(labels[0]), tally.group.hasPrefix("copy:") { return stem }
        return labels[0]
    }

    func row(_ tally: Tally, number: String, level: Int, each: Int, times: Int, id: String) -> BOMRow {
        // What is said of it: of the first item that says anything.
        let info = tally.items.first { !$0.info.isEmpty }?.info ?? tally.items[0].info
        let category = tally.items[0].category
        let quantity = each * times
        var extra = 0
        if bom.marginCategories.contains(category), bom.hasMargin {
            extra = max(Int((Double(quantity) * bom.marginPercent / 100 - 1e-9).rounded(.up)), bom.marginMinimum)
        }
        var order = quantity + extra
        if let pack = info.packSize, pack > 1 { order = (order + pack - 1) / pack * pack }
        var row = BOMRow(
            id: id, number: number, level: level, isAssembly: false, keys: tally.items.map(\.item.key),
            label: label(of: tally), category: category, partNumber: info.partNumber, description: info.description,
            vendor: info.vendor, quantityEach: each, quantity: quantity, extra: extra, order: order,
            packSize: info.packSize, unitCost: info.unitCost, currency: info.shownCurrency
        )
        row.extendedCost = info.unitCost.map { $0 * Double(order) }
        row.features = tally.items.map(\.item.feature)
        return row
    }
}

// MARK: - CSV

extension DocumentContents {
    /// The bill of materials of this name as CSV, or nil where there is none.
    public func bomCSV(named name: String) -> String? {
        guard let bom = boms.list(named: name) else { return nil }
        return table(of: bom).csv(for: bom)
    }
}

extension BOMTable {
    /// The table as CSV, the columns the list shows, and a total for each
    /// currency at the end.
    public func csv(for bom: BillOfMaterials) -> String {
        var header = ["Item", "Name", "Part Number", "Description", "Vendor", "Category"]
        if bom.layout == .structured { header.insert("Level", at: 1) }
        header += ["Qty Each", "Qty"]
        if bom.hasMargin { header += ["Extra"] }
        header += ["Order Qty", "Pack Size", "Packs"]
        if bom.showsCost { header += ["Unit Cost", "Currency", "Extended Cost"] }
        var lines = [header]
        for row in rows {
            var fields = [row.number, row.label, row.partNumber, row.description, row.vendor, row.category?.title ?? "Assembly"]
            if bom.layout == .structured { fields.insert("\(row.level)", at: 1) }
            fields += ["\(row.quantityEach)", "\(row.quantity)"]
            if bom.hasMargin { fields += [row.isAssembly ? "" : "\(row.extra)"] }
            fields += [row.isAssembly ? "" : "\(row.order)", row.packSize.map(String.init) ?? "", row.packs.map(String.init) ?? ""]
            if bom.showsCost {
                fields += [
                    row.unitCost.map(Self.money) ?? "", row.extendedCost == nil && row.unitCost == nil ? "" : row.currency,
                    row.extendedCost.map(Self.money) ?? "",
                ]
            }
            lines.append(fields)
        }
        if bom.showsCost {
            for total in totals {
                var fields = Array(repeating: "", count: header.count)
                fields[0] = "Total"
                fields[header.count - 2] = total.currency
                fields[header.count - 1] = Self.money(total.amount)
                lines.append(fields)
            }
        }
        return lines.map { $0.map(Self.quoted).joined(separator: ",") }.joined(separator: "\r\n") + "\r\n"
    }

    /// A field as CSV has it: in quotes, its quotes doubled, where it has a
    /// comma, a quote or a line break, or begins with what a spreadsheet
    /// would take for a formula.
    static func quoted(_ field: String) -> String {
        var text = field
        if let first = text.first, "=+@".contains(first) || (first == "-" && Double(text) == nil) { text = "'" + text }
        guard text.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" }) else { return text }
        return "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    /// An amount of money: to the cent, or to a hundredth of one where it
    /// has less, as a screw's price may.
    public static func money(_ amount: Double) -> String {
        var text = String(format: "%.4f", amount)
        while text.hasSuffix("0"), let dot = text.firstIndex(of: "."), text.distance(from: dot, to: text.endIndex) > 3 {
            text.removeLast()
        }
        return text
    }
}

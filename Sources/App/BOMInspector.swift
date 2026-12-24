// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import SwiftUI

/// The settings of the bill of materials that is up, in the Inspector: what
/// it covers, which items it lists, how many are built, the margin on
/// hardware, and the costs; and for the row picked in its table, what is
/// said of that item, which every list shares.
struct BOMInspector: View {
    var bom: BillOfMaterials
    var contents: DocumentContents
    var session: DocumentSession
    /// Changes the document as one step that Undo takes back.
    var edit: (String, (inout DocumentContents) -> Void) -> Void
    var exportCSV: () -> Void

    var body: some View {
        let table = contents.table(of: bom)
        Section("Bill of Materials") {
            NameField(name: bom.name) { [id = bom.id] name in
                edit("Rename Bill of Materials") { $0.renameBOM(id, to: name) }
            }
            .id(bom.id)
            Picker("Covers", selection: binding(\.scope, "Change What It Covers")) {
                Text("Whole Document").tag(String?.none)
                ForEach(contents.features.filter(\.isPart)) { part in
                    Text(part.label).tag(Optional(part.name))
                }
            }
            Picker("Layout", selection: binding(\.layout, "Change Layout")) {
                ForEach(BillOfMaterials.Layout.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .help("Flattened: one row an item. Structured: indented by the parts that hold them.")
            LabeledContent("Build Quantity") {
                HStack(spacing: 6) {
                    TextField("Build Quantity", value: count(\.buildQuantity, "Change Build Quantity", least: 1), format: .number)
                        .labelsHidden()
                        .multilineTextAlignment(.trailing)
                        .frame(width: 70)
                    Stepper("Build Quantity", value: count(\.buildQuantity, "Change Build Quantity", least: 1), in: 1...1_000_000)
                        .labelsHidden()
                }
            }
            .help("How many of what it covers are built: every quantity is multiplied by it")
        }

        Section("Lists") {
            ForEach(BOMCategory.allCases) { category in
                Toggle(isOn: member(category, of: \.categories, "Change Categories")) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(category.title)
                        Text(category.explanation).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            TextField("Only Names With", text: binding(\.filter, "Change Filter"), prompt: Text("Anything"))
                .help("Only items whose name, part number or description has this in them")
            Toggle("Count Copies as One", isOn: binding(\.mergesCopies, "Change Copies"))
                .help("Bodies named alike but for a copy's number, as FreeCAD names copies (Bearing006, Bearing007), are one item")
            Toggle("Count Hidden Parts", isOn: binding(\.countsHidden, "Change Hidden Parts"))
        }

        Section("Margin") {
            LabeledContent("Extra") {
                HStack(spacing: 4) {
                    TextField("Percent", value: percent, format: .number)
                        .labelsHidden()
                        .multilineTextAlignment(.trailing)
                        .frame(width: 60)
                    Text("%").foregroundStyle(.secondary)
                }
            }
            LabeledContent("At Least") {
                HStack(spacing: 6) {
                    TextField("At Least", value: count(\.marginMinimum, "Change Margin", least: 0), format: .number)
                        .labelsHidden()
                        .multilineTextAlignment(.trailing)
                        .frame(width: 60)
                    Stepper("At Least", value: count(\.marginMinimum, "Change Margin", least: 0), in: 0...100_000)
                        .labelsHidden()
                }
            }
            .help("At least this many extra of each item the margin is for")
            LabeledContent("For") {
                HStack(spacing: 10) {
                    ForEach(BOMCategory.allCases) { category in
                        Toggle(category.title, isOn: member(category, of: \.marginCategories, "Change Margin"))
                            #if os(macOS)
                            .toggleStyle(.checkbox)
                            #endif
                    }
                }
            }
            Text("Order quantities are rounded up to whole packs, for items sold in packs.")
                .font(.caption).foregroundStyle(.secondary)
        }

        Section("Cost") {
            Toggle("Show Costs", isOn: binding(\.showsCost, "Show or Hide Costs"))
            if bom.showsCost {
                ForEach(table.totals, id: \.currency) { total in
                    LabeledContent("Total", value: "\(BOMTable.money(total.amount)) \(total.currency)")
                        .monospacedDigit()
                }
                if table.uncostedCount > 0 {
                    Text("\(table.uncostedCount) of \(table.itemCount) items have no cost. Pick a row to give it one.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }

        if let row = table.rows.first(where: { $0.id == session.bomRow }), !row.isAssembly, let key = row.key {
            BOMItemSection(
                key: key, keys: row.keys, title: row.label,
                automatic: contents.bomItems.first { $0.key == key }?.automaticCategory ?? .made,
                contents: contents, edit: edit
            )
        }

        Section("Export") {
            Button("Export as CSV…", action: exportCSV)
            Toggle("Export with the Document", isOn: Binding(
                get: { contents.exports.boms.contains(bom.name) },
                set: { on in
                    edit(on ? "Export Bill of Materials" : "Stop Exporting Bill of Materials") { contents in
                        if on { contents.exports.boms.insert(bom.name) } else { contents.exports.boms.remove(bom.name) }
                    }
                }
            ))
            .help("Writes it as CSV whenever the document's exports are written, as the Export sidebar does")
        }
    }

    /// Changes this list, as one undoable step.
    private func change(_ action: String, _ body: @escaping (inout BillOfMaterials) -> Void) {
        let id = bom.id
        edit(action) { contents in
            guard let index = contents.boms.lists.firstIndex(where: { $0.id == id }) else { return }
            body(&contents.boms.lists[index])
        }
    }

    private func binding<Value: Equatable>(_ path: WritableKeyPath<BillOfMaterials, Value>, _ action: String) -> Binding<Value> {
        Binding(
            get: { bom[keyPath: path] },
            set: { value in
                guard bom[keyPath: path] != value else { return }
                change(action) { $0[keyPath: path] = value }
            }
        )
    }

    private func count(_ path: WritableKeyPath<BillOfMaterials, Int>, _ action: String, least: Int) -> Binding<Int> {
        let plain = binding(path, action)
        return Binding(get: { plain.wrappedValue }, set: { plain.wrappedValue = max(least, $0) })
    }

    private var percent: Binding<Double> {
        let plain = binding(\.marginPercent, "Change Margin")
        return Binding(get: { plain.wrappedValue }, set: { plain.wrappedValue = max(0, min(1000, $0)) })
    }

    private func member(
        _ category: BOMCategory, of path: WritableKeyPath<BillOfMaterials, Set<BOMCategory>>, _ action: String
    ) -> Binding<Bool> {
        Binding(
            get: { bom[keyPath: path].contains(category) },
            set: { on in change(action) { if on { $0[keyPath: path].insert(category) } else { $0[keyPath: path].remove(category) } } }
        )
    }
}

extension BOMCategory {
    var explanation: String {
        switch self {
        case .made: "Parts of the design, made for it"
        case .purchased: "Imported models of things bought as they are"
        case .hardware: "Fasteners, and parts named like screws, nuts, washers, pins"
        }
    }
}

/// What is said of one item, which every bill of materials shares: its
/// category where it is not the one worked out, whether it is left out,
/// its part number and vendor, and what it costs.
struct BOMItemSection: View {
    var key: String
    /// Every item a row counts, where it counts several as one: what is
    /// said is said of all of them.
    var keys: [String]
    var title: String
    var automatic: BOMCategory
    var contents: DocumentContents
    var edit: (String, (inout DocumentContents) -> Void) -> Void

    private var info: BOMItemInfo { contents.bomInfo(key) }

    var body: some View {
        Section {
            Picker("Category", selection: field(\.category, "Change Category")) {
                Text("Automatic (\(automatic.title))").tag(BOMCategory?.none)
                ForEach(BOMCategory.allCases) { Text($0.title).tag(Optional($0)) }
            }
            Toggle("Leave Out of Bills of Materials", isOn: field(\.isExcluded, "Leave Out of Bills of Materials"))
            TextField("Part Number", text: field(\.partNumber, "Change Part Number"))
            TextField("Description", text: field(\.description, "Change Description"))
            TextField("Vendor", text: field(\.vendor, "Change Vendor"))
            LabeledContent("Unit Cost") {
                HStack(spacing: 6) {
                    TextField("Unit Cost", value: field(\.unitCost, "Change Cost"), format: .number.precision(.fractionLength(0...4)))
                        .labelsHidden()
                        .multilineTextAlignment(.trailing)
                        .frame(width: 80)
                    TextField("Currency", text: Binding(
                        get: { info.shownCurrency },
                        set: { text in
                            let code = String(text.uppercased().filter(\.isLetter).prefix(3))
                            update("Change Currency") { $0.currency = code.isEmpty || code == BOMItemInfo.defaultCurrency ? nil : code }
                        }
                    ))
                    .labelsHidden()
                    .frame(width: 50)
                }
            }
            LabeledContent("Pack Size") {
                TextField("Pack Size", value: Binding(
                    get: { info.packSize ?? 1 },
                    set: { size in update("Change Pack Size") { $0.packSize = size > 1 ? size : nil } }
                ), format: .number)
                .labelsHidden()
                .multilineTextAlignment(.trailing)
                .frame(width: 80)
            }
            .help("Sold in packs of this many: what is ordered is rounded up to whole packs")
        } header: {
            Text(title)
        } footer: {
            Text(keys.count > 1
                ? "Said of all \(keys.count) bodies this row counts, and shared by every bill of materials."
                : "Shared by every bill of materials.")
        }
    }

    /// Changes what is said of every item the row counts.
    private func update(_ action: String, _ body: @escaping (inout BOMItemInfo) -> Void) {
        let keys = keys
        edit(action) { contents in
            for key in keys {
                var info = contents.bomInfo(key)
                body(&info)
                contents.setBOMInfo(info, for: key)
            }
        }
    }

    private func field<Value: Equatable>(_ path: WritableKeyPath<BOMItemInfo, Value>, _ action: String) -> Binding<Value> {
        Binding(
            get: { info[keyPath: path] },
            set: { value in
                guard info[keyPath: path] != value else { return }
                update(action) { $0[keyPath: path] = value }
            }
        )
    }
}

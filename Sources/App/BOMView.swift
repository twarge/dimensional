// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import SwiftUI

// Bills of materials in the window: a section of the history's sidebar
// listing them, and the table of the one that is open, in place of the
// canvas, as a drawing's sheet is. Its settings are in the Inspector
// (BOMInspector.swift). See docs/design/bills-of-materials.md.

/// The bills of materials, in the sidebar under the drawings: a click puts
/// one's table up, and puts it away again.
struct BOMRows: View {
    var contents: DocumentContents
    var session: DocumentSession
    var add: () -> Void
    var rename: (UUID, String) -> Void
    var duplicate: (UUID) -> Void
    var delete: (UUID) -> Void

    var body: some View {
        if !contents.boms.lists.isEmpty {
            SidebarSection("Bills of Materials", session: session) {
                ForEach(contents.boms.lists) { bom in
                    let isOpen = session.openBOM == bom.id
                    let toggle = { session.openBOM = isOpen ? nil : bom.id }
                    SidebarOpenRow(
                        id: bom.id, session: session, title: bom.name, symbol: "list.bullet.rectangle", isOpen: isOpen,
                        openHelp: "Show this bill of materials", placeholder: "Bill of Materials",
                        toggle: toggle,
                        rename: { rename(bom.id, $0) }
                    ) {
                        Text(summary(bom)).foregroundStyle(.secondary).monospacedDigit()
                    }
                    .contextMenu {
                        Button(isOpen ? "Back to the Model" : "Open", action: toggle)
                        Button("Rename") { session.renamingRow = bom.id }
                        Button("Duplicate") { duplicate(bom.id) }
                        Button("New Bill of Materials") { add() }
                        Divider()
                        Button("Delete Bill of Materials", role: .destructive) { delete(bom.id) }
                    }
                }
            }
        }
    }

    /// How many items it lists, said small beside its name.
    private func summary(_ bom: BillOfMaterials) -> String {
        "\(contents.table(of: bom).itemCount)"
    }
}

/// The table of a bill of materials, in place of the canvas.
struct BOMTableView: View {
    var bom: BillOfMaterials
    var contents: DocumentContents
    var session: DocumentSession
    @Environment(\.panelClearance) private var sides
    @Environment(\.footClearance) private var foot

    var body: some View {
        let table = contents.table(of: bom)
        VStack(alignment: .leading, spacing: 0) {
            header(table)
                .padding(.horizontal, 20)
                .padding(.top, 14)
                .padding(.bottom, 10)
                .clearsChrome()
                // At the top: what is at the foot is the table's to clear.
                .environment(\.footClearance, 0)
            Divider()
            if let problem = table.problem {
                ContentUnavailableView(problem, systemImage: "exclamationmark.triangle")
            } else if table.rows.isEmpty {
                ContentUnavailableView(
                    "Nothing to list", systemImage: "list.bullet.rectangle",
                    description: Text("No item of the document is in the categories this list takes.")
                )
            } else {
                ScrollView([.horizontal, .vertical]) {
                    LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                        Section {
                            ForEach(Array(table.rows.enumerated()), id: \.element.id) { index, row in
                                line(row, striped: index % 2 == 1)
                            }
                            totals(table)
                        } header: {
                            headings
                        }
                    }
                    .frame(minWidth: columns.reduce(0) { $0 + $1.width + 12 } + 28, alignment: .leading)
                }
                // The table runs out under the panels with the canvas it is
                // in place of: its rows begin clear of them, and scroll
                // under.
                .contentMargins(.horizontal, sides, for: .scrollContent)
                .contentMargins(.horizontal, sides, for: .scrollIndicators)
                .contentMargins(.bottom, foot, for: .scrollContent)
            }
        }
        .background(.background)
    }

    // MARK: Header

    private func header(_ table: BOMTable) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(bom.name).font(.title2.weight(.semibold))
                Text(scopeLine).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 3) {
                Text("\(table.itemCount) item\(table.itemCount == 1 ? "" : "s") · \(bom.layout.title)")
                    .font(.callout).foregroundStyle(.secondary)
                if bom.showsCost {
                    if table.totals.isEmpty {
                        Text("No costs given").font(.callout).foregroundStyle(.secondary)
                    } else {
                        Text(table.totals.map { "\(BOMTable.money($0.amount)) \($0.currency)" }.joined(separator: " + "))
                            .font(.title3.weight(.medium).monospacedDigit())
                    }
                }
            }
        }
    }

    private var scopeLine: String {
        var parts = [String]()
        if let scope = bom.scope {
            let label = contents.features.first { $0.name == scope }?.label ?? scope
            parts.append("Of \(label)")
        } else {
            parts.append("Of the whole document")
        }
        if bom.categories.count < BOMCategory.allCases.count {
            parts.append(BOMCategory.allCases.filter(bom.categories.contains).map(\.title).joined(separator: ", "))
        }
        parts.append("\(bom.buildQuantity) built")
        if bom.hasMargin {
            var margin = [String]()
            if bom.marginPercent > 0 { margin.append("\(bom.marginPercent.formatted())%") }
            if bom.marginMinimum > 0 { margin.append("at least \(bom.marginMinimum)") }
            parts.append("margin " + margin.joined(separator: ", "))
        }
        return parts.joined(separator: " · ")
    }

    // MARK: Columns

    private struct Column: Identifiable {
        enum Key { case number, name, partNumber, category, each, quantity, extra, order, unitCost, extended }
        var key: Key
        var title: String
        var width: CGFloat
        var isNumber = false
        var id: Key { key }
    }

    private var columns: [Column] {
        var made = [
            Column(key: .number, title: "Item", width: 50),
            Column(key: .name, title: "Name", width: 220),
            Column(key: .partNumber, title: "Part Number", width: 96),
            Column(key: .category, title: "Category", width: 78),
            Column(key: .each, title: bom.layout == .structured ? "Each" : "Per Unit", width: 56, isNumber: true),
            Column(key: .quantity, title: "Qty", width: 48, isNumber: true),
        ]
        if bom.hasMargin { made.append(Column(key: .extra, title: "Extra", width: 44, isNumber: true)) }
        made.append(Column(key: .order, title: "Order", width: 52, isNumber: true))
        if bom.showsCost {
            made.append(Column(key: .unitCost, title: "Unit Cost", width: 84, isNumber: true))
            made.append(Column(key: .extended, title: "Extended", width: 92, isNumber: true))
        }
        return made
    }

    private var headings: some View {
        HStack(spacing: 0) {
            ForEach(columns) { column in
                Text(column.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: column.width, alignment: column.isNumber ? .trailing : .leading)
                    .padding(.horizontal, 6)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
    }

    private func line(_ row: BOMRow, striped: Bool) -> some View {
        let isPicked = session.bomRow == row.id
        return HStack(spacing: 0) {
            ForEach(columns) { column in
                cell(row, column)
                    .frame(width: column.width, alignment: column.isNumber ? .trailing : .leading)
                    .padding(.horizontal, 6)
            }
        }
        .lineLimit(1)
        .padding(.horizontal, 14)
        .padding(.vertical, 5)
        .background(isPicked ? AnyShapeStyle(.tint.opacity(0.22)) : striped ? AnyShapeStyle(.quaternary.opacity(0.5)) : AnyShapeStyle(.clear))
        .contentShape(Rectangle())
        .onTapGesture {
            session.bomRow = isPicked ? nil : row.id
        }
        // Picked by the keys too: reached by Tab with keyboard navigation
        // on, and picked or let go by Space or Return.
        .focusable(interactions: .activate)
        .onKeyPress(keys: [.space, .return]) { _ in
            session.bomRow = isPicked ? nil : row.id
            return .handled
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isPicked ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { session.bomRow = isPicked ? nil : row.id }
        .help(row.keys.count > 1 ? "\(row.keys.count) bodies counted as one item" : "")
    }

    @ViewBuilder
    private func cell(_ row: BOMRow, _ column: Column) -> some View {
        switch column.key {
        case .number:
            Text(row.number).monospacedDigit().foregroundStyle(.secondary)
        case .name:
            HStack(spacing: 5) {
                Image(systemName: symbol(row)).foregroundStyle(.secondary).frame(width: 16)
                Text(row.label).fontWeight(row.isAssembly ? .semibold : .regular)
            }
            .padding(.leading, CGFloat(row.level) * 16)
        case .partNumber:
            Text(row.partNumber).foregroundStyle(.secondary)
        case .category:
            Text(row.category?.title ?? "Assembly").foregroundStyle(.secondary)
        case .each:
            Text("\(row.quantityEach)").monospacedDigit()
        case .quantity:
            Text("\(row.quantity)").monospacedDigit()
        case .extra:
            Text(row.isAssembly || row.extra == 0 ? "" : "+\(row.extra)").monospacedDigit().foregroundStyle(.secondary)
        case .order:
            if row.isAssembly {
                Text("")
            } else if let packs = row.packs, let size = row.packSize {
                Text("\(row.order)").monospacedDigit()
                    .help("\(packs) pack\(packs == 1 ? "" : "s") of \(size)")
            } else {
                Text("\(row.order)").monospacedDigit().fontWeight(.medium)
            }
        case .unitCost:
            Text(row.unitCost.map { BOMTable.money($0) + " " + row.currency } ?? "—")
                .monospacedDigit().foregroundStyle(row.unitCost == nil ? .tertiary : .primary)
        case .extended:
            Text(row.extendedCost.map { BOMTable.money($0) + " " + row.currency } ?? "")
                .monospacedDigit().fontWeight(row.isAssembly ? .semibold : .regular)
        }
    }

    private func symbol(_ row: BOMRow) -> String {
        switch row.category {
        case nil: "shippingbox"
        case .made: "cube"
        case .purchased: "cart"
        case .hardware: "screwdriver"
        }
    }

    @ViewBuilder
    private func totals(_ table: BOMTable) -> some View {
        if bom.showsCost, !table.totals.isEmpty {
            HStack(spacing: 0) {
                Text("Total").font(.callout.weight(.semibold)).padding(.horizontal, 6)
                Spacer(minLength: 0)
                Text(table.totals.map { BOMTable.money($0.amount) + " " + $0.currency }.joined(separator: " + "))
                    .font(.callout.weight(.semibold).monospacedDigit())
                    .padding(.horizontal, 6)
            }
            .frame(width: columns.reduce(0) { $0 + $1.width + 12 })
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .overlay(alignment: .top) { Divider() }
            if table.uncostedCount > 0 {
                Text("\(table.uncostedCount) item\(table.uncostedCount == 1 ? " has" : "s have") no cost yet.")
                    .font(.caption).foregroundStyle(.secondary)
                    .padding(.horizontal, 20)
            }
        }
    }
}

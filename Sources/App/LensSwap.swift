// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import SwiftUI

/// Which catalog lens a lens is, if it is one, and the button that opens the
/// catalog to put another in its place.
struct CatalogLensRow: View {
    var feature: Feature
    var contents: DocumentContents
    var swap: (LensCatalog.Item, LensCatalog.Held) -> Void
    @State private var isOpen = false

    var body: some View {
        let item = LensCatalog.item(of: feature)
        LabeledContent("Catalog") {
            HStack(spacing: 6) {
                Text(item?.part ?? "None")
                    .foregroundStyle(.secondary)
                    .help(item.map { "\($0.vendor.rawValue) sells it as " + $0.numbers.joined(separator: ", ") } ?? "It is none of the stock lenses")
                Button("Swap…") { isOpen = true }
                    .help("Put a stock lens from Thorlabs or Edmund Optics in its place")
                    .popover(isPresented: $isOpen, arrowEdge: .leading) {
                        LensCatalogList(feature: feature, contents: contents, current: item?.id, swap: swap)
                            .presentationCompactAdaptation(.sheet)
                    }
            }
        }
    }
}

/// The catalog's lenses of one kind, those nearest a focal length first. A
/// click swaps one in and leaves the list open, to try one after another.
struct LensCatalogList: View {
    var feature: Feature
    var contents: DocumentContents
    var current: String?
    var swap: (LensCatalog.Item, LensCatalog.Held) -> Void

    @State private var query = ""
    @State private var focal: Double?
    @State private var smallest: Double?
    @State private var vendor: LensCatalog.Vendor?
    @State private var held = LensCatalog.Held.frontFace
    @State private var rows: [Row] = []
    @State private var hasStarted = false
    @FocusState private var isFocused: Bool

    struct Row: Identifiable {
        var item: LensCatalog.Item
        var focal: Double
        var id: String { item.id }
    }

    private var light: (wavelength: Double, outside: Double) { contents.lensLight(for: feature.material ?? .glass) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Part number or glass", text: $query)
                .textFieldStyle(.roundedBorder)
                .focused($isFocused)
                .accessibilityIdentifier("Catalog Search")
            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 6) {
                GridRow {
                    Text("Focal Length")
                    length("Any", $focal, format: .number.precision(.significantDigits(1...4)).grouping(.never))
                        .help("Lenses nearest this focal length come first")
                        .accessibilityIdentifier("Catalog Focal Length")
                }
                GridRow {
                    Text("Smallest Size")
                    length("Any", $smallest, format: .number.grouping(.never))
                        .help("The least diameter, or height across the curve")
                        .accessibilityIdentifier("Catalog Size")
                }
                GridRow {
                    Text("Supplier")
                    Picker("Supplier", selection: $vendor) {
                        Text("Any").tag(LensCatalog.Vendor?.none)
                        ForEach(LensCatalog.Vendor.allCases) { Text($0.rawValue).tag(LensCatalog.Vendor?.some($0)) }
                    }
                    .labelsHidden()
                }
                GridRow {
                    Text("Keep in Place")
                    Picker("Keep in Place", selection: $held) {
                        ForEach(LensCatalog.Held.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .help("The lens moves along its axis to keep a focus where it was")
                }
            }
            Divider()
            let shown = Array(matches.prefix(60))
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(shown) { row in
                        Button { swap(row.item, held) } label: { label(row) }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("Catalog \(row.item.part)")
                            .accessibilityAddTraits(row.id == current ? .isSelected : [])
                    }
                    if shown.isEmpty { Text("No stock lens is like that.").foregroundStyle(.secondary) }
                }
            }
            .frame(height: 280)
            Text("Focal lengths are at \(light.wavelength.formatted(.number.precision(.significantDigits(1...5)).grouping(.never))) nm. The figures are from the suppliers' published catalogs: check the part's own drawing before you order.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        // Not as in the Inspector's row that opens it.
        .multilineTextAlignment(.leading)
        .padding(12)
        .frame(minWidth: 340, idealWidth: 380)
        .onAppear(perform: start)
    }

    private func length(_ prompt: String, _ value: Binding<Double?>, format: FloatingPointFormatStyle<Double>) -> some View {
        HStack(spacing: 4) {
            TextField(prompt, value: value, format: format)
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .frame(width: 90)
            Text("mm").foregroundStyle(.secondary)
        }
    }

    private func label(_ row: Row) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack {
                Text(row.item.part).fontWeight(.medium)
                if row.item.isAspheric { Text("Asphere").font(.caption).foregroundStyle(.secondary) }
                Spacer()
                Text("f = \(OpticsReport.length(row.focal))").monospacedDigit()
            }
            Text("\(Self.size(row.item)), \(row.item.glass.title), \(row.item.vendor.rawValue)")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 3)
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 4).fill(row.id == current ? Color.accentColor.opacity(0.25) : .clear))
        .contentShape(Rectangle())
        .help("Sold as " + row.item.numbers.joined(separator: ", "))
    }

    static func size(_ item: LensCatalog.Item) -> String {
        func text(_ value: Double) -> String { value.formatted(.number.precision(.significantDigits(1...4)).grouping(.never)) }
        return switch item.shape {
        case let .round(diameter): "⌀\(text(diameter)) mm"
        case let .cylinder(height, length): "\(text(height)) × \(text(length)) mm"
        }
    }

    /// Works out the list once: focal lengths for the light there is.
    private func start() {
        guard !hasStarted else { return }
        hasStarted = true
        let isCylinder = if case .cylinderLens = feature.kind { true } else { false }
        let wavelength = light.wavelength
        rows = LensCatalog.items.compactMap { item in
            guard item.shape.isCylinder == isCylinder, let focal = item.focalLength(at: wavelength) else { return nil }
            return Row(item: item, focal: focal)
        }
        focal = contents.lensFocalLength(of: feature.id)
        held = contents.heldFocus(of: feature.id)
        isFocused = true
    }

    private var matches: [Row] {
        let words = query.lowercased().split(separator: " ").map { $0.filter { $0 != "-" } }
        let found = rows.filter { row in
            if let vendor, row.item.vendor != vendor { return false }
            if let smallest, row.item.section.diameter < smallest - 1e-6 { return false }
            guard !words.isEmpty else { return true }
            let text = (row.item.numbers + [row.item.part, row.item.glass.title, row.item.isAspheric ? "asphere aspheric" : ""])
                .joined(separator: " ").lowercased().filter { $0 != "-" }
            return words.allSatisfy { text.contains($0) }
        }
        guard let focal else { return found }
        // By ratio, so that half and twice it are as far off.
        func away(_ row: Row) -> Double {
            row.focal * focal > 0 ? abs(log(row.focal / focal)) : .infinity
        }
        return found.map { ($0, away($0)) }.sorted { $0.1 < $1.1 }.map(\.0)
    }
}

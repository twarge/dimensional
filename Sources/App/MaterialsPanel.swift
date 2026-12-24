// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import SwiftUI

/// A material on its way from the Materials panel, as a drag carries it:
/// text with a prefix of its own, so that the canvas and the list's rows
/// take only what came from the panel, and a row dragged out of a part is
/// told apart from it.
enum MaterialDrag {
    static let prefix = "dimensional-material:"

    static func token(_ material: PartMaterial) -> String { prefix + material.name }

    /// The material a drag carries, if it is one of the panel's: one of
    /// the app's own, or one of the document's.
    static func material(in dropped: [String], of contents: DocumentContents) -> PartMaterial? {
        for text in dropped where text.hasPrefix(prefix) {
            if let material = contents.material(named: String(text.dropFirst(prefix.count))) { return material }
        }
        return nil
    }
}

/// The Materials sidebar, in the inspector's place as the Export sidebar
/// is: what the design is made of, each material with the solids made of
/// it and what they weigh, and the whole of it; and every material there
/// is, by group, to give to what is selected with a click or to a solid by
/// dragging it there, on the canvas or onto its row in the list. A
/// material clicked shows its figures underneath.
///
/// The design's own materials are listed in their groups after the app's,
/// and a group only they are in after the app's groups. New Material makes one that is complete in itself, starting with the
/// figures of the material shown, and Derive from it one that says only
/// what it changes.
/// One of the design's own that is clicked shows its figures to be
/// changed (`MaterialEditorSection`); the app's own are only read.
///
/// The inspector says what one solid is made of; this is for the design
/// as a whole and for giving many solids theirs.
struct MaterialsPanel: View {
    var contents: DocumentContents
    var session: DocumentSession
    /// Makes all of each body that one of the features is in of a
    /// material, or of none, as one undoable step.
    var apply: (PartMaterial?, [UUID]) -> Void
    /// Makes the design's own materials these, as one undoable step of
    /// the name given; what is wrong, where they are refused.
    var setMaterials: (String, [DocumentMaterial]) -> String?

    @State private var search = ""
    /// The material whose figures are shown, by its name: the one last
    /// clicked.
    @State private var shown: String?
    /// Why a change to the design's own materials was refused.
    @State private var problem: String?
    /// Counted up when a material is made, to bring its figures into
    /// view: they are at the foot of a long list.
    @State private var made = 0

    init(contents: DocumentContents, session: DocumentSession, shown: PartMaterial? = nil,
         apply: @escaping (PartMaterial?, [UUID]) -> Void,
         setMaterials: @escaping (String, [DocumentMaterial]) -> String? = { _, _ in nil }) {
        self.contents = contents
        self.session = session
        self.apply = apply
        self.setMaterials = setMaterials
        _shown = State(initialValue: shown?.name)
    }
    /// The materials in use whose solids are folded away.
    @State private var folded = Set<String>()

    /// A solid of the design: a body standing on its own, by its last
    /// feature, with what it is made of and how much of it there is.
    struct Solid: Identifiable, Equatable {
        var id: UUID
        var base: UUID
        var label: String
        var material: PartMaterial?
        /// In cubic millimeters.
        var volume: Double?

        /// In grams, when what it is made of is known.
        var mass: Double? {
            guard let material, let volume else { return nil }
            return material.properties.mass(ofVolume: volume)
        }
    }

    /// Every solid that stands on its own: not used up by another, not a
    /// part or an instance (whose solids are counted where they are), nor what
    /// makes none, as a study's fixtures do not, and built; hidden or not.
    static func solids(in contents: DocumentContents, session: DocumentSession) -> [Solid] {
        contents.bodies.compactMap { body -> Solid? in
            guard let feature = contents.feature(body.tip), let state = session.state(of: body.tip),
                  !state.isConsumed, state.error == nil, !feature.isSuppressed,
                  !feature.isPart, !feature.showsAgain, !feature.isStudy, !feature.isOptical, !feature.isEmptyBody
            else { return nil }
            return Solid(
                id: body.tip, base: body.base, label: body.isShown ? body.label : feature.label,
                material: state.material, volume: state.info?.volume
            )
        }
    }

    /// The solids a click on a material gives it to: those selected, whole
    /// or by a face or an edge of theirs.
    static func targets(in contents: DocumentContents, session: DocumentSession, among solids: [Solid]) -> [Solid] {
        var picked = Set<UUID>()
        for id in session.selection { picked.insert(contents.body(containing: id)?.tip ?? id) }
        for element in session.subSelection {
            if let feature = session.feature(ofPart: element.objectID) {
                picked.insert(contents.body(containing: feature)?.tip ?? feature)
            }
        }
        return solids.filter { picked.contains($0.id) }
    }

    /// What the design is made of: each material in use with its solids,
    /// most used first, and those of none last.
    static func usage(of solids: [Solid]) -> [(material: PartMaterial?, solids: [Solid])] {
        let grouped = Dictionary(grouping: solids, by: \.material)
        return grouped.keys.sorted { a, b in
            switch (a, b) {
            case (nil, _): false
            case (_, nil): true
            case let (a?, b?):
                (grouped[a]?.count ?? 0, b.title) > (grouped[b]?.count ?? 0, a.title)
            }
        }
        .map { ($0, grouped[$0] ?? []) }
    }

    var body: some View {
        let solids = Self.solids(in: contents, session: session)
        let targets = Self.targets(in: contents, session: session, among: solids)
        let shown = shown.flatMap { contents.material(named: $0) }
        ScrollViewReader { scroll in
        List {
            Section {
                Text(hint(for: targets))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if !targets.isEmpty, targets.contains(where: { $0.material != nil }) {
                    Button("Clear Material", systemImage: "circle.dashed") {
                        apply(nil, targets.map(\.id))
                    }
                    .help("Make the selected \(targets.count == 1 ? "solid" : "solids") of no material")
                }
            }
            if !solids.isEmpty {
                Section("In This Design") {
                    ForEach(Self.usage(of: solids), id: \.material) { entry in
                        used(entry.material, entry.solids, isSelected: { id in targets.contains { $0.id == id } })
                    }
                    total(solids)
                }
            }
            Section {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Find a Material", text: $search)
                        .textFieldStyle(.plain)
                }
            }
            Section {
                if contents.materials.isEmpty {
                    Text("A material made here is kept in this design, in its Materials folder.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                // From the material shown, or the commonest stock with none.
                let from = shown ?? .aluminum
                Button("New Material", systemImage: "plus") { add(completeFrom: from) }
                    .help("Make a material of this design's own that is complete in itself, starting with \(from.title)'s figures")
                Button("Derive from \(from.title)", systemImage: "arrow.turn.down.right") { add(derivedFrom: from) }
                    .help("Make a material of this design's own that is \(from.title) but for what it says: click another material first to derive from that")
            }
            ForEach(contents.materialGroups) { group in
                let members = group.materials.filter(matches)
                if !members.isEmpty {
                    Section(group.name) {
                        ForEach(members) { material in
                            libraryRow(material, targets: targets, uses: solids.filter { $0.material == material }.count)
                        }
                    }
                }
            }
            if let shown {
                if let material = contents.ownMaterial(shown) {
                    MaterialEditorSection(
                        material: material, resolved: shown, contents: contents,
                        uses: solids.filter { $0.material == shown }.count,
                        change: { change($0, $1) },
                        duplicate: { duplicate(shown) },
                        delete: { delete(material) }
                    )
                    .id(material.id)
                } else {
                    MaterialFiguresSection(material: shown, volume: nil)
                }
            }
        }
        #if os(macOS)
        // On the inspector's glass, as the forms there are, the canvas
        // showing through: a list's own backing is opaque.
        .scrollContentBackground(.hidden)
        #endif
        .onChange(of: made) {
            // Once the list has the new material's rows.
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(150))
                withAnimation { scroll.scrollTo(MaterialEditorSection.top, anchor: .top) }
            }
        }
        }
        .alert("That cannot be done.", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK") { problem = nil }
        } message: {
            Text(problem ?? "")
        }
    }

    /// Adds one to the design's own materials and shows it.
    private func add(_ material: DocumentMaterial) {
        problem = setMaterials("New Material", contents.materials + [material])
        guard problem == nil else { return }
        shown = material.name
        made += 1
    }

    /// A new material complete in itself, with every figure `from` has.
    private func add(completeFrom from: PartMaterial) {
        add(DocumentMaterial(name: contents.freeMaterialName("New Material"), copying: from))
    }

    /// A new material derived from `base`, saying nothing yet.
    private func add(derivedFrom base: PartMaterial) {
        add(DocumentMaterial(name: contents.freeMaterialName("\(base.title) Variant"), base: base.name))
    }

    /// A copy of a material as one of the design's own: of one of the
    /// design's, just what it says; of one of the app's, all its figures.
    private func duplicate(_ material: PartMaterial) {
        var copy = contents.ownMaterial(material) ?? DocumentMaterial(name: "", copying: material)
        copy.id = UUID()
        copy.name = contents.freeMaterialName("\(material.title) Copy")
        add(copy)
    }

    /// Changes one of the design's own, which may rename it.
    private func change(_ material: DocumentMaterial, _ action: String) {
        var all = contents.materials
        guard let index = all.firstIndex(where: { $0.id == material.id }) else { return }
        let wasShown = shown.map(PartMaterial.folded) == PartMaterial.folded(all[index].name)
        all[index] = material
        problem = setMaterials(action, all)
        if problem == nil, wasShown { shown = material.name.trimmingCharacters(in: .whitespaces) }
    }

    /// Deletes one of the design's own, unless something is made of it or
    /// derived from it: then it says what.
    private func delete(_ material: DocumentMaterial) {
        problem = setMaterials("Delete Material", contents.materials.filter { $0.id != material.id })
        if problem == nil, shown.map(PartMaterial.folded) == PartMaterial.folded(material.name) { shown = nil }
    }

    /// What a click on a material does now.
    private func hint(for targets: [Solid]) -> String {
        switch targets.count {
        case 0: "Select solids and click a material to make them of it, or drag a material onto a solid or its row."
        case 1: "Click a material to make \(targets[0].label) of it, or drag one onto a solid."
        default: "Click a material to make the \(targets.count) selected solids of it, or drag one onto a solid."
        }
    }

    private func matches(_ material: PartMaterial) -> Bool {
        let wanted = search.trimmingCharacters(in: .whitespaces)
        guard !wanted.isEmpty else { return true }
        return material.title.localizedCaseInsensitiveContains(wanted)
            || material.grade.localizedCaseInsensitiveContains(wanted)
            || material.group.localizedCaseInsensitiveContains(wanted)
            || PartMaterial(scriptName: wanted) == material
    }

    /// A material in use: its swatch, how many solids and what they weigh,
    /// and under it the solids, each a click from being selected whole.
    private func used(_ material: PartMaterial?, _ solids: [Solid], isSelected: @escaping (UUID) -> Bool) -> some View {
        let key = material?.rawValue ?? ""
        let mass = solids.compactMap(\.mass).reduce(0, +)
        return DisclosureGroup(isExpanded: Binding(
            get: { !folded.contains(key) },
            set: { open in if open { folded.remove(key) } else { folded.insert(key) } }
        )) {
            ForEach(solids) { solid in
                Button {
                    session.selectBody(containing: solid.id, in: contents)
                } label: {
                    HStack {
                        Text(solid.label)
                            .fontWeight(isSelected(solid.id) ? .semibold : .regular)
                        Spacer(minLength: 4)
                        if let grams = solid.mass {
                            Text(FeatureInspector.mass(grams))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Select \(solid.label)")
            }
        } label: {
            HStack(spacing: 8) {
                MaterialSwatch(material: material).frame(width: 18, height: 18)
                Text(material?.title ?? "No Material")
                    .foregroundStyle(material == nil ? .secondary : .primary)
                Spacer(minLength: 4)
                Text(material == nil
                     ? Self.count(solids.count)
                     : "\(Self.count(solids.count)) · \(FeatureInspector.mass(mass))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// What all the solids weigh, and how many could not be weighed.
    private func total(_ solids: [Solid]) -> some View {
        let unknown = solids.filter { $0.mass == nil }.count
        let mass = solids.compactMap(\.mass).reduce(0, +)
        return HStack {
            Text("Total").fontWeight(.medium)
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 1) {
                Text(unknown == solids.count ? "—" : FeatureInspector.mass(mass))
                    .monospacedDigit()
                if unknown > 0 {
                    Text("\(Self.count(unknown)) of no material not weighed")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    /// A material in the library: a click gives it to what is selected and
    /// shows its figures; it can be dragged onto a solid.
    private func libraryRow(_ material: PartMaterial, targets: [Solid], uses: Int) -> some View {
        Button {
            shown = material.name
            if !targets.isEmpty { apply(material, targets.map(\.id)) }
        } label: {
            HStack(spacing: 10) {
                MaterialSwatch(material: material).frame(width: 24, height: 24)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 4) {
                        Text(material.title)
                        if uses > 0 {
                            Text("\(uses)")
                                .font(.caption2.monospacedDigit())
                                .padding(.horizontal, 5)
                                .background(Capsule().fill(.quaternary))
                                .help("\(Self.count(uses)) in this design")
                        }
                    }
                    Text(caption(of: material))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Text("\(FeatureInspector.figure(material.properties.density / 1000)) g/cm³")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(shown == material.name ? Color.accentColor.opacity(0.14) : nil)
        .draggable(MaterialDrag.token(material)) {
            HStack(spacing: 6) {
                MaterialSwatch(material: material).frame(width: 20, height: 20)
                Text(material.title)
            }
            .padding(6)
        }
        .help(targets.isEmpty ? "\(material.title): drag it onto a solid" : "Make \(targets.count == 1 ? targets[0].label : "the selected solids") \(material.title)")
        .contextMenu {
            Button("Make Selected \(targets.count == 1 ? "Solid" : "Solids") \(material.title)") {
                apply(material, targets.map(\.id))
            }
            .disabled(targets.isEmpty)
            Button("Show Figures") { shown = material.name }
            Divider()
            Button("New Material Derived from \(material.title)") { add(derivedFrom: material) }
            Button("Duplicate") { duplicate(material) }
            if let own = contents.ownMaterial(material) {
                Button("Delete", role: .destructive) { delete(own) }
            }
        }
    }

    /// What is said under a material's name: its grade, and for one of
    /// the design's own that it is, or what it is derived from.
    private func caption(of material: PartMaterial) -> String {
        guard let own = contents.ownMaterial(material) else { return material.grade }
        guard let base = own.base else {
            return material.grade.isEmpty ? "This design's own" : "This design's own · \(material.grade)"
        }
        let from = "From \(contents.material(named: base)?.title ?? base)"
        return own.grade.map { "\($0) · \(from)" } ?? from
    }

    static func count(_ solids: Int) -> String { solids == 1 ? "1 solid" : "\(solids) solids" }
}

/// A material as a small round of it, lit from the upper left: a metal
/// with a bright highlight and a dark edge, a plastic softly, a glass
/// faint and with a rim. No material is a dashed ring.
struct MaterialSwatch: View {
    var material: PartMaterial?

    var body: some View {
        if let material {
            let base = Color(.sRGB, red: Double(material.color.x), green: Double(material.color.y), blue: Double(material.color.z))
            let lift = material.isMetal ? 0.75 : 0.35
            let shade = material.isMetal ? 0.45 : 0.18
            GeometryReader { geometry in
                let size = min(geometry.size.width, geometry.size.height)
                Circle()
                    .fill(RadialGradient(
                        colors: [base.mix(with: .white, by: lift), base, base.mix(with: .black, by: shade)],
                        center: UnitPoint(x: 0.32, y: 0.28), startRadius: 0, endRadius: size * 0.75
                    ))
                    .opacity(material.isTransparent ? 0.55 : 1)
                    .overlay(Circle().strokeBorder(
                        material.isTransparent ? Color.white.opacity(0.9) : Color.primary.opacity(0.18),
                        lineWidth: material.isTransparent ? 1.2 : 0.5
                    ))
                    .overlay(Circle().strokeBorder(Color.primary.opacity(material.isTransparent ? 0.25 : 0), lineWidth: 0.5))
            }
            .aspectRatio(1, contentMode: .fit)
        } else {
            Circle()
                .strokeBorder(Color.secondary, style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
                .aspectRatio(1, contentMode: .fit)
        }
    }
}

/// A menu of materials by group, each group a submenu, with the one chosen
/// checked and none of them the first choice.
struct MaterialMenu: View {
    var title: String
    /// What choosing no material is called.
    var none: String
    var groups: [MaterialGroup]
    var selection: PartMaterial?
    var choose: (PartMaterial?) -> Void

    var body: some View {
        LabeledContent(title) {
            Menu(selection?.title ?? none) {
                item(none, nil)
                Divider()
                ForEach(groups) { group in
                    Menu(group.name) {
                        ForEach(group.materials) { item($0.title, $0) }
                    }
                }
            }
            .fixedSize()
            .accessibilityLabel(title)
            .accessibilityValue(selection?.title ?? none)
            .accessibilityIdentifier(title)
        }
    }

    /// A toggle, which a menu shows as an item with a check mark.
    private func item(_ name: String, _ material: PartMaterial?) -> some View {
        Toggle(name, isOn: Binding(
            get: { selection?.name == material?.name },
            set: { _ in if selection != material { choose(material) } }
        ))
    }
}

/// A material's own figures, and what a solid of it weighs: the
/// inspector's, for one solid, and the Materials panel's, for the one
/// clicked.
struct MaterialFiguresSection: View {
    var material: PartMaterial
    /// The solid's, in cubic millimeters, for its mass.
    var volume: Double?

    var body: some View {
        let properties = material.properties
        Section(material.title) {
            LabeledContent("Group", value: material.group)
            LabeledContent("Grade", value: material.grade)
            if let volume, volume > 0 {
                LabeledContent("Mass", value: FeatureInspector.mass(properties.mass(ofVolume: volume)))
            }
            LabeledContent("Density", value: "\(FeatureInspector.figure(properties.density)) kg/m³")
            LabeledContent("Young's Modulus", value: "\(FeatureInspector.figure(properties.youngsModulus)) GPa")
            LabeledContent("Poisson's Ratio", value: FeatureInspector.figure(material.poissonsRatio))
            LabeledContent(material.isBrittle ? "Design Strength" : "Yield Strength",
                           value: "\(FeatureInspector.figure(material.yieldStrength)) MPa")
            LabeledContent("Thermal Conductivity", value: "\(FeatureInspector.figure(properties.thermalConductivity)) W/(m·K)")
            LabeledContent("Thermal Expansion", value: "\(FeatureInspector.figure(properties.thermalExpansion)) µm/(m·K)")
            LabeledContent("Specific Heat", value: "\(FeatureInspector.figure(properties.specificHeat)) J/(kg·K)")
            // A conductor is known by how well it conducts, an insulator
            // by how well it does not.
            if properties.electricalResistivity < 1 {
                LabeledContent("Electrical Conductivity", value: "\(FeatureInspector.figure(properties.electricalConductivity)) S/m")
            } else {
                LabeledContent("Electrical Resistivity", value: "\(FeatureInspector.figure(properties.electricalResistivity)) Ω·m")
            }
            LabeledContent("Relative Permeability", value: FeatureInspector.figure(properties.relativePermeability, digits: 6))
            if let permittivity = properties.relativePermittivity {
                LabeledContent("Relative Permittivity", value: FeatureInspector.figure(permittivity))
            }
            if let index = properties.refractiveIndex {
                LabeledContent("Refractive Index", value: FeatureInspector.figure(index, digits: 5))
            }
            if let abbe = material.abbeNumber {
                LabeledContent("Abbe Number", value: FeatureInspector.figure(abbe))
            }
            if let terms = properties.sellmeier {
                LabeledContent("Sellmeier Terms") {
                    VStack(alignment: .trailing) {
                        ForEach(Array(terms.enumerated()), id: \.offset) { _, term in
                            Text("\(FeatureInspector.figure(term.x, digits: 6)), \(FeatureInspector.figure(term.y, digits: 6)) µm²")
                        }
                    }
                }
                .help("B and C of each: n² = 1 + Σ B λ² / (λ² − C), with λ in micrometers")
            }
            if let transmits = properties.transmits {
                LabeledContent("Passes Light", value: "\(FeatureInspector.figure(transmits.lowerBound, digits: 5))–\(FeatureInspector.figure(transmits.upperBound, digits: 5)) nm")
            }
            Text((properties.note.map { $0 + " " } ?? "") + "Typical figures at room temperature, not a data sheet.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

/// One of the design's own materials, to be changed: its name, what it is
/// derived from, and every figure a material has.
///
/// A derived material says only what it changes. A figure of its own is
/// written in its field, with an arrow beside it that gives it back to the
/// base; one it has from its base is shown gray, as the base now has it,
/// and typing over it makes it the material's own. A complete material
/// has every figure in its field, and none to give back.
struct MaterialEditorSection: View {
    var material: DocumentMaterial
    /// The material as it is, with what it has from its base.
    var resolved: PartMaterial
    var contents: DocumentContents
    /// How many solids are made of it.
    var uses: Int
    /// Changes it, as a step of the name given.
    var change: (DocumentMaterial, String) -> Void
    var duplicate: () -> Void
    var delete: () -> Void

    /// The name of a new group for it, while that is asked for.
    @State private var newGroup = ""
    @State private var asksGroup = false

    /// What its first row is known by, to be brought into view.
    static let top = "material editor"

    /// What it is derived from, as that now is.
    private var base: PartMaterial? { material.base.flatMap { contents.material(named: $0) } }

    /// What it has where it says nothing: its base's, or for a complete
    /// material what one has anyway.
    private var start: PartMaterial { base ?? resolved }

    /// The materials it can be derived from: any but itself and those
    /// derived from it, however far down.
    private var bases: [PartMaterial] {
        let own = contents.materials
        func comesFrom(_ other: DocumentMaterial) -> Bool {
            var at: DocumentMaterial? = other
            var steps = 0
            while let now = at, steps <= own.count {
                if now.id == material.id { return true }
                let key = now.base.map(PartMaterial.folded)
                at = key.flatMap { key in own.first { PartMaterial.folded($0.name) == key } }
                steps += 1
            }
            return false
        }
        return contents.materialLibrary.filter { candidate in
            contents.ownMaterial(candidate).map { !comesFrom($0) } ?? true
        }
    }

    var body: some View {
        Section {
            MaterialTextField(title: "Name", own: material.name, inherited: "", canClear: false) { name in
                guard let name, !name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
                var changed = material
                changed.name = name
                change(changed, "Rename Material")
            }
            .id(Self.top)
            LabeledContent("Group") {
                HStack(spacing: 6) {
                    if material.isDerived, material.group != nil { giveBack("Group") { $0.group = nil } }
                    Menu(resolved.group) {
                        ForEach(contents.materialGroups) { group in
                            Toggle(group.name, isOn: Binding(
                                get: { group.id == PartMaterial.folded(resolved.group) },
                                set: { _ in move(to: group.name) }
                            ))
                        }
                        Divider()
                        Button("New Group…") {
                            newGroup = ""
                            asksGroup = true
                        }
                    }
                    .fixedSize()
                    .accessibilityIdentifier("Material Group")
                }
            }
            .help("The group it is listed in: one there is, or a new one")
            .alert("New Group", isPresented: $asksGroup) {
                TextField("Name", text: $newGroup)
                Button("Cancel", role: .cancel) {}
                Button("Create") { move(to: newGroup) }
            } message: {
                Text("\(resolved.title) is put in it. A group is there while a material is in it.")
            }
            MaterialMenu(title: "Derived From", none: "Nothing", groups: MaterialGroup.sorted(bases), selection: base) { picked in
                var changed = material
                if let picked {
                    changed.base = picked.name
                } else {
                    // Complete in itself from here on: all it had
                    // from its base is its own.
                    changed = DocumentMaterial(name: material.name, copying: resolved)
                    changed.id = material.id
                }
                change(changed, "Change Material")
            }
            .help("The material it has everything from that it does not say itself; Nothing makes it complete in itself")
            if let base {
                Text(material.saysNothing
                     ? "It is \(base.title) in everything. Type over a figure to make it this material's own."
                     : "Gray figures are \(base.title)'s, and follow it. The others are this material's own: the arrow beside one gives it back to \(base.title).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            MaterialTextField(
                title: "Grade", own: material.isDerived ? material.grade : resolved.grade,
                inherited: base?.grade ?? "", canClear: true
            ) { grade in
                var changed = material
                changed.grade = grade
                change(changed, "Change Material")
            }
            LabeledContent("Color") {
                HStack(spacing: 6) {
                    if material.isDerived, material.color != nil { giveBack("Color") { $0.color = nil } }
                    ColorPicker("Color", selection: Binding(
                        get: { Color(.sRGB, red: Double(resolved.color.x), green: Double(resolved.color.y), blue: Double(resolved.color.z)) },
                        set: { color in
                            let picked = color.resolve(in: EnvironmentValues())
                            let rgb = SIMD3<Float>(picked.red, picked.green, picked.blue)
                                .clamped(lowerBound: .zero, upperBound: .one)
                            // Rounded to what the document writes.
                            let written = (rgb * 255).rounded(.toNearestOrEven) / 255
                            guard written != resolved.color else { return }
                            var changed = material
                            changed.color = written
                            change(changed, "Change Material")
                        }
                    ), supportsOpacity: false)
                    .labelsHidden()
                }
            }
            flag("Metal", own: material.isMetal, shown: resolved.isMetal, clear: { $0.isMetal = nil }) { $0.isMetal = $1 }
                .help("Whether it reflects as a metal does, in its own color")
            figure(.roughness)
            figure(.opacity)
        } header: {
            HStack {
                Text(resolved.title)
                Spacer()
                Text(uses == 0 ? "This design's own" : "\(MaterialsPanel.count(uses)) of it")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        Section("Mechanical") {
            figure(.density)
            figure(.youngsModulus)
            figure(.poissonsRatio)
            figure(.yieldStrength)
            flag("Brittle", own: material.isBrittle, shown: resolved.isBrittle, clear: { $0.isBrittle = nil }) { $0.isBrittle = $1 }
                .help("Whether it breaks before it yields: its yield strength is then a stress to design to in tension")
            figure(.lossFactor)
        }
        Section("Thermal") {
            figure(.thermalConductivity)
            figure(.thermalExpansion)
            figure(.specificHeat)
            figure(.emissivity)
        }
        Section("Electrical and Optical") {
            figure(.electricalResistivity)
            figure(.relativePermeability)
            figure(.relativePermittivity)
            figure(.refractiveIndex)
            if resolved.properties.refractiveIndex != nil {
                if let abbe = resolved.abbeNumber {
                    LabeledContent("Abbe Number") {
                        HStack(spacing: 6) {
                            if material.isDerived, material.sellmeier != nil { giveBack("Dispersion") { $0.sellmeier = nil } }
                            Text(FeatureInspector.figure(abbe))
                        }
                    }
                }
                ForEach(0..<max(3, resolved.properties.sellmeier?.count ?? 0), id: \.self) { index in
                    sellmeier(index, isC: false)
                    sellmeier(index, isC: true)
                }
            }
            MaterialTextField(
                title: "Note", own: material.isDerived ? material.note : resolved.properties.note,
                inherited: base?.properties.note ?? "", canClear: true
            ) { note in
                var changed = material
                changed.note = note
                change(changed, "Change Material")
            }
        }
        Section {
            Button("Duplicate", systemImage: "plus.square.on.square", action: duplicate)
            Button("Delete", systemImage: "trash", role: .destructive, action: delete)
                .help(uses == 0 ? "Take it out of this design" : "\(MaterialsPanel.count(uses)) made of it: it is not deleted while it is in use")
        }
    }

    /// Puts the material in the group of a name, new or not.
    private func move(to group: String) {
        let group = group.trimmingCharacters(in: .whitespaces)
        guard !group.isEmpty, PartMaterial.folded(group) != PartMaterial.folded(resolved.group) else { return }
        var changed = material
        // As it is spelled already, where there is one.
        changed.group = contents.materialGroups.first { $0.id == PartMaterial.folded(group) }?.name ?? group
        change(changed, "Change Material Group")
    }

    /// The arrow that gives something the material says back to its base.
    private func giveBack(_ title: String, _ clear: @escaping (inout DocumentMaterial) -> Void) -> some View {
        Button("Give Back", systemImage: "arrow.uturn.backward.circle.fill") {
            var changed = material
            clear(&changed)
            change(changed, "Change Material")
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .foregroundStyle(.secondary)
        .help("Have its \(title.lowercased()) from \(base?.title ?? "its base") again")
        .accessibilityIdentifier("Give Back \(title)")
    }

    /// A yes or no the material has: its own, or its base's.
    private func flag(
        _ title: String, own: Bool?, shown: Bool, clear: @escaping (inout DocumentMaterial) -> Void,
        _ write: @escaping (inout DocumentMaterial, Bool) -> Void
    ) -> some View {
        LabeledContent(title) {
            HStack(spacing: 6) {
                if material.isDerived, own != nil { giveBack(title, clear) }
                Toggle(title, isOn: Binding(
                    get: { shown },
                    set: { flag in
                        var changed = material
                        write(&changed, flag)
                        change(changed, "Change Material")
                    }
                ))
                .labelsHidden()
                .opacity(material.isDerived && own == nil ? 0.6 : 1)
            }
        }
    }

    /// One number of its Sellmeier equation, which says its index for every
    /// color: the B or the C of one term.
    private func sellmeier(_ index: Int, isC: Bool) -> some View {
        func value(_ terms: [SIMD2<Double>]?) -> Double? {
            terms.flatMap { $0.indices.contains(index) ? $0[index][isC ? 1 : 0] : nil }
        }
        let own = value(material.sellmeier)
        return MaterialNumberField(
            title: "Sellmeier \(isC ? "C" : "B")\(["₁", "₂", "₃", "₄", "₅", "₆"][min(index, 5)])", unit: isC ? "µm²" : "",
            own: material.isDerived ? own : own ?? value(resolved.properties.sellmeier),
            inherited: value(resolved.properties.sellmeier), canClear: true, giveBack: nil
        ) { typed in
            var changed = material
            var terms = material.sellmeier ?? resolved.properties.sellmeier ?? []
            while terms.count <= index { terms.append(.zero) }
            terms[index][isC ? 1 : 0] = typed ?? 0
            while terms.last == .zero { terms.removeLast() }
            changed.sellmeier = terms.isEmpty ? nil : terms
            if !terms.isEmpty { changed.figures[.refractiveIndex] = nil }
            change(changed, "Change Material")
        }
        .help("n² = 1 + Σ B λ² / (λ² − C), with λ in micrometers, as a glass's data sheet gives it")
        .id("\(material.id)-sellmeier-\(index)-\(isC)-\(material.base ?? "")")
    }

    /// One of the material's numbers.
    private func figure(_ figure: DocumentMaterial.Figure) -> some View {
        let own = material.figures[figure]
        return MaterialNumberField(
            title: resolved.isBrittle && figure == .yieldStrength ? "Design Strength" : figure.title,
            unit: figure.unit,
            // A complete material has every figure in its field.
            own: material.isDerived ? own : own ?? figure.value(in: resolved),
            // An index worked out from its own dispersion is no base's.
            inherited: figure.value(in: figure == .refractiveIndex && material.sellmeier != nil ? resolved : start),
            canClear: material.isDerived || figure.mayBeNone,
            giveBack: material.isDerived && own != nil ? (base?.title ?? "its base") : nil
        ) { value in
            var changed = material
            changed.figures[figure] = value
            // One index said is the index at every wavelength.
            if figure == .refractiveIndex { changed.sellmeier = nil }
            change(changed, "Change Material")
        }
        .id("\(material.id)-\(figure.rawValue)-\(material.base ?? "")")
    }
}

/// A number of a material's, typed: its own in the field, or where it has
/// none what it has anyway, gray. Written when Return is pressed or the
/// field is left; an empty field gives the number back, where it can be.
private struct MaterialNumberField: View {
    var title: String
    var unit: String
    var own: Double?
    /// What the material has where it says nothing; nil for none.
    var inherited: Double?
    /// Whether the field may be left empty.
    var canClear: Bool
    /// Whose it is given back to, where there is an arrow for that.
    var giveBack: String?
    var write: (Double?) -> Void

    @State private var text = ""
    @FocusState private var isFocused: Bool

    /// A number as it is typed: the shortest that reads back as it.
    static func typed(_ value: Double) -> String {
        value == value.rounded() && abs(value) < 1e15 ? String(format: "%.0f", value) : "\(value)"
    }

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 4) {
                if let giveBack {
                    Button("Give Back", systemImage: "arrow.uturn.backward.circle.fill") { write(nil) }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                        .help("Have its \(title.lowercased()) from \(giveBack) again")
                        .accessibilityIdentifier("Give Back \(title)")
                }
                TextField(title, text: $text, prompt: Text(inherited.map { FeatureInspector.figure($0, digits: 4) } ?? "None"))
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                    // Its own among those it has from its base.
                    .fontWeight(giveBack == nil ? .regular : .semibold)
                    .focused($isFocused)
                    .onSubmit(commit)
                    .accessibilityIdentifier("Material \(title)")
                if !unit.isEmpty { Text(unit).foregroundStyle(.secondary) }
            }
        }
        .onAppear { text = own.map(Self.typed) ?? "" }
        .onChange(of: own) { _, own in text = own.map(Self.typed) ?? "" }
        .onChange(of: isFocused) { _, focused in if !focused { commit() } }
    }

    private func commit() {
        let typed = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        if typed.isEmpty {
            if canClear, own != nil { write(nil) } else { text = own.map(Self.typed) ?? "" }
        } else if let value = Double(typed), value.isFinite {
            if value != own { write(value) }
        } else {
            text = own.map(Self.typed) ?? ""
        }
    }
}

/// A line of a material's, typed, as `MaterialNumberField` is.
private struct MaterialTextField: View {
    var title: String
    var own: String?
    var inherited: String
    var canClear: Bool
    var write: (String?) -> Void

    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        LabeledContent(title) {
            TextField(title, text: $text, prompt: Text(inherited.isEmpty ? "None" : inherited))
                .labelsHidden()
                .multilineTextAlignment(.trailing)
                .focused($isFocused)
                .onSubmit(commit)
                .accessibilityIdentifier("Material \(title)")
        }
        .onAppear { text = own ?? "" }
        .onChange(of: own) { _, own in text = own ?? "" }
        .onChange(of: isFocused) { _, focused in if !focused { commit() } }
    }

    private func commit() {
        let typed = text.trimmingCharacters(in: .whitespaces)
        if typed.isEmpty {
            if canClear, own != nil { write(nil) } else { text = own ?? "" }
        } else if typed != own {
            write(typed)
        }
    }
}

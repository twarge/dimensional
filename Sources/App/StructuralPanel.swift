// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import simd
import SwiftUI

// MARK: The inspector

extension FeatureInspector {
    /// A structural study's settings, a fixture's or a load's, and what the
    /// study found.
    @ViewBuilder
    func structuralSections(_ structural: Feature.Structural) -> some View {
        switch structural {
        case let .study(study):
            if study.analysis == .stress { studySections(study) } else { dynamicSections(study) }
        case let .fixture(fixture):
            // What it holds first, then how.
            loadedSection("Holds", fixture.on, whole: "every face of it is held")
            Section("Fixture") {
                Picker("Kind", selection: Binding(
                    get: { fixture.kind },
                    set: { kind in set { var f = fixture; f.kind = kind; $0.kind = .structural(.fixture(f)) } }
                )) {
                    ForEach(Feature.Fixture.Kind.allCases) { Text($0.title).tag($0) }
                }
                .help("Fixed holds the faces still in every direction. A roller holds them only square to themselves, so they slide in their own plane: a part on a floor, or a plane of symmetry.")
            }
            loadedReports(fixture.on)
        case let .load(load):
            // What it is on first, then what is put on it.
            loadedSection("On", load.on, whole: "the load is on every face of it")
            Section("Load") {
                Picker("Kind", selection: Binding(
                    get: { () -> Int in if case .force = load.kind { 0 } else { 1 } },
                    set: { (kind: Int) in
                        set {
                            var l = load
                            l.kind = kind == 0 ? .force(SIMD3(0, 0, -100)) : .pressure(1)
                            $0.kind = .structural(.load(l))
                        }
                    }
                )) {
                    Text("Force").tag(0)
                    Text("Pressure").tag(1)
                }
                switch load.kind {
                case let .force(force):
                    vector("Force", force, unit: "N") { v in set { var l = load; l.kind = .force(v); $0.kind = .structural(.load(l)) } }
                        .help("The whole force, spread evenly over everything it is on, by area")
                    LabeledContent("Magnitude", value: "\(Self.figure(simd_length(force))) N")
                    Text("Drag either turning arrow on the model to aim it. Its size stays as it is.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                case let .pressure(pressure):
                    number("Pressure", pressure, unit: "MPa") { v in
                        set { var l = load; l.kind = .pressure(v); $0.kind = .structural(.load(l)) }
                    }
                    .help("Pushing into each face along its own normal; less than nothing pulls. 1 MPa is 10 bar.")
                }
            }
            loadedReports(load.on)
        case let .contact(contact):
            Section("Where They Touch") {
                ForEach(0..<2, id: \.self) { index in
                    solidPicker(index == 0 ? "Part" : "And", contact.parts.indices.contains(index) ? contact.parts[index] : nil) { part in
                        set {
                            var c = contact
                            while c.parts.count < 2 { c.parts.append(part) }
                            c.parts[index] = part
                            $0.kind = .structural(.contact(c))
                        }
                    }
                }
                Picker("Contact", selection: Binding(
                    get: { contact.kind },
                    set: { kind in set { var c = contact; c.kind = kind; $0.kind = .structural(.contact(c)) } }
                )) {
                    ForEach(Feature.Contact.Kind.allCases) { Text($0.title).tag($0) }
                }
                .help("For these two parts, over what the study says of all that touch")
                Text(contact.kind.help)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// Where parts that touch are held, for the whole study, and the
    /// contacts that say otherwise for two of them.
    @ViewBuilder
    private func contactSection(_ study: Feature.StructuralStudy) -> some View {
        let pairs = contents.conditions(of: feature.id).filter {
            if case .structural(.contact) = $0.kind { true } else { false }
        }
        Section("Where Parts Touch") {
            Picker("Contact", selection: Binding(
                get: { study.contact },
                set: { kind in set { var s = study; s.contact = kind; $0.kind = .structural(.study(s)) } }
            )) {
                ForEach(Feature.Contact.Kind.allCases) { Text($0.title).tag($0) }
            }
            .help(study.contact.help + " A contact of the study's own says otherwise for two parts.")
            ForEach(pairs) { pair in
                if case let .structural(.contact(contact)) = pair.kind {
                    Button {
                        session.selection = [pair.id]
                    } label: {
                        LabeledContent(
                            contact.parts.map { contents.partName(of: $0) }.joined(separator: " and "),
                            value: contact.kind.title
                        )
                    }
                    .buttonStyle(.plain)
                    .help("\(pair.label): select it to change it")
                }
            }
            Button("Add a Contact Between Two Parts") {
                let solids = touchableParts.map(\.id)
                let kind: Feature.Contact.Kind = study.contact == .bonded ? .frictionless : .bonded
                let study = feature.id
                editContents("Add Contact") { contents in
                    let made = contents.add(
                        .structural(.contact(Feature.Contact(parts: Array(solids.prefix(2)), kind: kind))), named: "Contact"
                    )
                    if let index = contents.features.firstIndex(where: { $0.id == made.id }) {
                        contents.features[index].inStudy = study
                    }
                    session.selection = [made.id]
                }
            }
            .disabled(touchableParts.count < 2)
            .help("Says how two parts hold each other where they touch, over what the study says of all of them: to glue a window in its seat while the rest only bear on each other, say")
        }
    }

    /// Whether the parts are warmed, and by what: a heat study's
    /// temperatures, each part growing by its expansion from where it is
    /// free of stress.
    @ViewBuilder
    private func warmthSection(_ study: Feature.StructuralStudy) -> some View {
        let heats = contents.features.filter(\.isHeatStudy)
        Section("Warmth") {
            Picker("Temperatures From", selection: Binding<UUID?>(
                get: { study.heat },
                set: { heat in set { var s = study; s.heat = heat; $0.kind = .structural(.study(s)) } }
            )) {
                Text("None").tag(UUID?.none)
                ForEach(heats) { Text($0.label).tag(UUID?.some($0.id)) }
            }
            .disabled(heats.isEmpty && study.heat == nil)
            .help(heats.isEmpty
                ? "Add a heat study, and the parts can be stressed by the temperatures it finds"
                : "Warms the parts to the temperatures a heat study finds: each grows by its material's thermal expansion, and is stressed where what it touches or what holds it will not let it")
            if let heat = study.heat {
                let ambient = contents.features.first { $0.id == heat }.flatMap { feature -> Double? in
                    if case let .thermal(thermal) = feature.kind { thermal.ambient } else { nil }
                }
                optionalNumber("Free of Stress At", study.stressFreeAt, unit: "°C") { v in
                    set { var s = study; s.stressFreeAt = v; $0.kind = .structural(.study(s)) }
                }
                .help("The temperature the parts were put together at, where warmth stresses nothing. Empty is the heat study's ambient\(ambient.map { ", \(Self.figure($0)) °C" } ?? "").")
            }
        }
    }

    /// The solids a contact may be between.
    private var touchableParts: [Feature] {
        contents.features.filter { candidate in
            (session.state(of: candidate.id).map { $0.info != nil && !$0.isConsumed && $0.error == nil } ?? false)
                && !candidate.isSuppressed
        }
    }

    private func solidPicker(_ title: String, _ part: UUID?, _ write: @escaping (UUID) -> Void) -> some View {
        Picker(title, selection: Binding(get: { part }, set: { if let new = $0 { write(new) } })) {
            if part == nil { Text("None").tag(UUID?.none) }
            let shown = touchableParts + contents.features.filter { $0.isInstance && !$0.isSuppressed }
            // Each by its own name: a body's, not its last feature's.
            ForEach(shown.contains { $0.id == part } ? shown : shown + contents.features.filter { $0.id == part }) {
                Text(contents.partName(of: $0.id)).tag(UUID?.some($0.id))
            }
        }
    }

    @ViewBuilder
    private func studySections(_ study: Feature.StructuralStudy) -> some View {
        studiedSection(study.parts)
        Section("Loads") {
            Toggle("Gravity", isOn: Binding(
                get: { study.acceleration != .zero },
                set: { on in
                    set {
                        var s = study
                        s.acceleration = on ? SIMD3(0, 0, -Feature.StructuralStudy.gravity) : .zero
                        $0.kind = .structural(.study(s))
                    }
                }
            ))
            .help("Every part's own weight, down along −Z")
            if study.acceleration != .zero {
                vector("Acceleration", study.acceleration, unit: "m/s²") { v in
                    set { var s = study; s.acceleration = v; $0.kind = .structural(.study(s)) }
                }
            }
        }
        Section("Cells") {
            number("Along the Longest Side", named: "resolution", Double(study.resolution), unit: "") { v in
                set {
                    var s = study
                    let allowed = Feature.StructuralStudy.resolutions
                    s.resolution = min(max(Int(v.rounded()), allowed.lowerBound), allowed.upperBound)
                    $0.kind = .structural(.study(s))
                }
            }
            .help("More cells follow holes and fillets more closely, and take longer. Raise it until the largest stress settles.")
        }
        warmthSection(study)
        contactSection(study)
        shownSection(study)
        StructuralReport(analysis: session.evaluation.structural, part: nil)
        fromThisSection(study)
    }

    /// A study of another kind of the same parts, held as this one is.
    func fromThisSection(_ study: Feature.StructuralStudy) -> some View {
        Section {
            Menu("New Study of These Parts") {
                ForEach(Feature.StructuralStudy.Analysis.allCases.filter { $0 != study.analysis }) { analysis in
                    Button(analysis.title, systemImage: analysis.symbol) {
                        let from = feature.id
                        editContents("Add \(analysis.title) Study") { contents in
                            let made = contents.addMechanicalStudy(analysis, from: from)
                            session.selection = [made.id]
                        }
                    }
                }
            }
            .help("Begins a study of another kind of the same parts, held by copies of this one's fixtures")
        }
    }

    /// How the parts are drawn by a structural study of any kind.
    @ViewBuilder
    func shownSection(_ study: Feature.StructuralStudy) -> some View {
        let analysis = study.analysis
        Section("Shown") {
            // Whether the results are on the parts is whether the study is
            // open, which its row, the Mechanical tile and Done say
            // (StudyMode.swift): there is no switch for it here.
            Picker("Color By", selection: Binding(
                get: { analysis.shows(study.quantity) },
                set: { quantity in set { var s = study; s.quantity = quantity; $0.kind = .structural(.study(s)) } }
            )) {
                ForEach(analysis.quantities) { Text($0.title(in: analysis)).tag($0) }
            }
            highestRow(study)
            if analysis.hasStress { yieldRows(study) }
            if analysis.isDeformed { deformedRows(study) }
        }
    }

    @ViewBuilder
    private func yieldRows(_ study: Feature.StructuralStudy) -> some View {
            Toggle("Mark Where It Yields", isOn: Binding(
                get: { study.marksYield },
                set: { on in set { var s = study; s.marksYield = on; $0.kind = .structural(.study(s)) } }
            ))
            .help("Draws red and white stripes wherever the von Mises stress is over what the part may bear: the yield strength of what it is made of, over the factor of safety below. Whatever the parts are colored by")
            number("Factor of Safety to Keep", named: "safetyFactor", study.safetyFactor, unit: "") { v in
                set { var s = study; s.safetyFactor = min(max(v, 1), 100); $0.kind = .structural(.study(s)) }
            }
            .help("A part may be stressed to its yield strength over this, and is marked and warned of where it is stressed more. 1 asks only that nothing yields")
    }

    @ViewBuilder
    private func deformedRows(_ study: Feature.StructuralStudy) -> some View {
            Toggle("Deformed Shape", isOn: Binding(
                get: { study.deformed },
                set: { on in set { var s = study; s.deformed = on; $0.kind = .structural(.study(s)) } }
            ))
            if study.deformed {
                optionalNumber("Exaggeration", study.exaggeration, unit: "×") { v in
                    set { var s = study; s.exaggeration = v.map { max($0, 0) }; $0.kind = .structural(.study(s)) }
                }
                .help("How many times its real size the movement is drawn. Empty draws the largest a twentieth of the parts' size\(session.evaluation.structural?.exaggeration.map { ", which is \(Self.figure($0))×" } ?? "").")
                Toggle("Ghost of the Parts as They Were", isOn: Binding(
                    get: { study.ghost },
                    set: { on in set { var s = study; s.ghost = on; $0.kind = .structural(.study(s)) } }
                ))
                .help("Draws the parts where they were before the loads moved them, faint and see-through, behind the parts as moved")
            }
    }

    /// How much of the parts is picked out at the worst end of what they
    /// are colored by: ringed on them, or with the Isosurface tile on the
    /// right rail, solid inside them. The legend's slider sets it too.
    private func highestRow(_ study: Feature.StructuralStudy) -> some View {
        number("Highlight", study.highest * 100, unit: "%") { v in
            set {
                var s = study
                s.highest = min(max(v / 100, Feature.StructuralStudy.highestShares.lowerBound), 1)
                $0.kind = .structural(.study(s))
            }
        }
        .help("How much of the parts is picked out at the worst end of what they are colored by: the most stressed, the most moved, or the least safe. Ringed in white on them, or with Isosurface on the right rail, drawn solid inside them, the parts see-through. A share of the parts, not of the colors' range. The slider on the legend sets it too")
    }

    /// What the study found for each part a fixture or a load is on.
    @ViewBuilder
    private func loadedReports(_ on: [Feature.Loaded]) -> some View {
        let parts = on.reduce(into: [UUID]()) { found, loaded in
            if let part = loadedPart(loaded.part), !found.contains(part) { found.append(part) }
        }
        if parts.isEmpty {
            StructuralReport(analysis: session.evaluation.structural, part: nil)
        } else {
            ForEach(parts, id: \.self) { StructuralReport(analysis: session.evaluation.structural, part: $0) }
        }
    }

    /// The part a fixture or load ended up on.
    private func loadedPart(_ part: UUID) -> UUID? {
        var tip = part
        for later in contents.features where !later.isSuppressed && later.inputs.contains(tip) { tip = later.id }
        return session.evaluation.structural?.body(tip)?.id
    }
}

// MARK: The report

/// What a structural study found, under its settings: each part's largest
/// stress, movement and factor of safety, and whether the fixtures push
/// back with what is put on. Whether it is solved, and its largest stress,
/// movement and least factor of safety, are at the top of the Inspector
/// while it is open (`StudyResults`).
struct StructuralReport: View {
    var analysis: StructuralAnalysis?
    var part: UUID?

    var body: some View {
        if let analysis, analysis.isSolved {
            if analysis.kind != .stress, analysis.problem == nil, part == nil {
                DynamicReport(analysis: analysis)
            } else {
                if analysis.problem == nil {
                    if let part {
                        if let body = analysis.body(part) {
                            Section("Results: \(body.label)") { figures(body) }
                        }
                    } else {
                        if analysis.bodies.count > 1 {
                            Section("Parts") {
                                ForEach(analysis.bodies) { body in
                                    LabeledContent(body.label) {
                                        VStack(alignment: .trailing, spacing: 1) {
                                            Text((body.isBrittle ? body.maxPrincipal.map { "σ₁ " + Self.stress($0) } : nil)
                                                ?? body.maxStress.map(Self.stress) ?? "Not held")
                                            if let safety = body.minSafety {
                                                Text("Safety \(Self.safety(safety)) · moves \(body.maxDisplacement.map(Self.length) ?? "–")")
                                                    .font(.caption).foregroundStyle(.secondary)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                        Section("Balance") {
                            LabeledContent("Load", value: Self.force(analysis.applied))
                            LabeledContent("Fixtures Push Back", value: Self.force(-analysis.reaction))
                            LabeledContent(
                                "Cells",
                                value: "\(analysis.grid.cells.x) × \(analysis.grid.cells.y) × \(analysis.grid.cells.z) of "
                                    + OpticsReport.length(analysis.grid.spacing)
                            )
                            LabeledContent("Steps", value: "\(analysis.iterations)")
                            if let scale = analysis.exaggeration {
                                LabeledContent("Drawn Moved", value: "\(FeatureInspector.figure(scale))×")
                            }
                        }
                    }
                }
                let caveat = analysis.problem == nil && part == nil
                if !analysis.notes.isEmpty || caveat {
                    Section {
                        ForEach(analysis.notes, id: \.self) { note in
                            Label(note, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                        }
                        if caveat {
                            Text("Linear and static: small movements, and materials that spring back. Parts that touch are glued where they touch, unless the study says they bear on each other or come apart. A factor of safety under 1 means a part yields there, or one of glass, silicon or a ceramic is pulled past its strength: those are judged by their largest principal stress, not von Mises. The largest stress at a sharp inside corner or the edge of a fixture grows as the cells shrink.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func figures(_ body: StructuralAnalysis.Body) -> some View {
        if !body.isHeld {
            Text("Nothing holds it.").foregroundStyle(.secondary)
        }
        LabeledContent("Largest von Mises Stress", value: body.maxStress.map(Self.stress) ?? "None")
        if body.isBrittle {
            LabeledContent("Largest Principal Stress", value: body.maxPrincipal.map(Self.stress) ?? "None")
                .help("The most it is pulled anywhere: what a brittle material breaks by, and what its factor of safety is taken against")
        }
        LabeledContent("Largest Displacement", value: body.maxDisplacement.map(Self.length) ?? "None")
        if let safety = body.minSafety {
            LabeledContent("Least Factor of Safety") { safetyLabel(safety) }
        }
        LabeledContent(
            body.isBrittle ? "Design Strength" : "Yield Strength",
            value: "\(FeatureInspector.figure(body.yieldStrength)) MPa" + (body.material == nil ? " (assumed)" : "")
        )
    }

    private func safetyLabel(_ safety: Double) -> some View {
        Self.safetyLabel(safety, asked: analysis?.safetyFactor ?? 1)
    }

    /// A factor of safety, said against the one the study asks the parts
    /// to keep: red under it, and orange with less than half as much again.
    static func safetyLabel(_ safety: Double, asked: Double) -> some View {
        Label(Self.safety(safety), systemImage: safety >= asked ? "checkmark.circle" : "exclamationmark.triangle")
            .foregroundStyle(StructuralAnalysis.safetyColor(safety, asked: asked))
    }

    static func stress(_ mpa: Double) -> String {
        let size = abs(mpa)
        if size >= 1000 { return (mpa / 1000).formatted(.number.precision(.significantDigits(3))) + " GPa" }
        if size >= 0.1 || size == 0 { return mpa.formatted(.number.precision(.significantDigits(3)).grouping(.never)) + " MPa" }
        return (mpa * 1000).formatted(.number.precision(.significantDigits(3))) + " kPa"
    }

    static func length(_ mm: Double) -> String {
        let size = abs(mm)
        if size >= 0.1 || size == 0 { return mm.formatted(.number.precision(.significantDigits(3)).grouping(.never)) + " mm" }
        return (mm * 1000).formatted(.number.precision(.significantDigits(3))) + " µm"
    }

    static func safety(_ value: Double) -> String {
        value >= 1000 ? "Over 1000" : value.formatted(.number.precision(.significantDigits(2...3)))
    }

    static func force(_ f: SIMD3<Double>) -> String {
        let parts = [f.x, f.y, f.z].map { abs($0) < 1e-6 * max(simd_length(f), 1e-12) ? 0 : $0 }
        return "(" + parts.map { $0.formatted(.number.precision(.significantDigits(1...4)).grouping(.never)) }.joined(separator: ", ") + ") N"
    }

    /// A value of a quantity as it is read; a mode's are of its shape, and
    /// of no size.
    static func value(
        _ value: Double, of quantity: Feature.StructuralStudy.Quantity, in analysis: Feature.StructuralStudy.Analysis = .stress
    ) -> String {
        if analysis == .modes, quantity != .safety { return value.formatted(.number.precision(.significantDigits(2...3))) }
        if quantity == .acceleration { return acceleration(value) }
        return quantity.isStress ? stress(value) : quantity.isDisplacement ? length(value) : safety(value)
    }

    static func acceleration(_ g: Double) -> String {
        g.formatted(.number.precision(.significantDigits(3)).grouping(.never)) + " g"
    }

    /// A share of the parts, from 0 to 1, as a percentage: "10%", "2.5%".
    static func share(_ share: Double) -> String {
        (share * 100).formatted(.number.precision(.significantDigits(1...2)).grouping(.never)) + "%"
    }
}

extension StructuralAnalysis {
    /// What is picked out at the worst end of what the parts are colored
    /// by, for the legend: how much of them, and from what level.
    @MainActor func highestWords(share: Double, from: Double) -> String {
        let much = StructuralReport.share(share), level = StructuralReport.value(from, of: quantity, in: kind)
        if quantity == .safety { return "Least safe \(much), under \(level)" }
        if quantity.isDisplacement { return "Most moved \(much), over \(level)" }
        if quantity == .acceleration { return "Most shaken \(much), over \(level)" }
        return "Most stressed \(much), over \(level)"
    }
}

// MARK: The legend

/// What the colors mean while parts are drawn by a structural study, and
/// what the two small balls mark. Where a share of the parts is picked out
/// at the worst end of the colors, ringed or solid inside them, a slider
/// on the colors says from where, and dragged, sets how much.
struct StructuralLegend: View {
    var analysis: StructuralAnalysis
    var range: ClosedRange<Double>
    /// Sets how much of the parts is picked out, as the slider is let go:
    /// nil where the legend is only looked at.
    var setHighest: ((Double) -> Void)?
    /// Where the slider is while it is dragged, from 0 at the left to 1,
    /// until the share it set is what is shown.
    @State private var dragged: Double?
    @Environment(\.colorScheme) private var scheme

    private static let width: CGFloat = 200

    var body: some View {
        let palette = CanvasPalette(scheme)
        let quantity = analysis.quantity
        VStack(alignment: .leading, spacing: 5) {
            Text(quantity.title(in: analysis.kind)).font(.system(size: 11, weight: .semibold)).foregroundStyle(palette.ink.opacity(0.7))
                .allowsHitTesting(false)
            colors
            HStack {
                Text(StructuralReport.value(range.lowerBound, of: quantity, in: analysis.kind))
                Spacer()
                Text((quantity == .safety && analysis.minSafety.map { range.upperBound < $0 * 10 - 1e-9 } == true ? "≥ " : "")
                    + StructuralReport.value(range.upperBound, of: quantity, in: analysis.kind))
            }
            .font(.system(size: 12))
            .foregroundStyle(palette.ink)
            .frame(width: Self.width)
            .allowsHitTesting(false)
            Group {
                if quantity.isDisplacement {
                    // A mode's shape is of no size: no largest is marked.
                    if analysis.kind != .modes { marker(Color(red: 0.75, green: 0.08, blue: 0.08), "Largest") }
                } else if quantity == .acceleration {
                    marker(Color(red: 0.75, green: 0.08, blue: 0.08), "Shaken most")
                }
                if analysis.picksHighest, let picked {
                    HStack(spacing: 5) {
                        if analysis.ringsHighest {
                            HighestSwatch().frame(width: 22, height: 10)
                        } else if let shade = analysis.highestShade {
                            VolumeSwatch(from: shade).frame(width: 22, height: 10)
                        }
                        Text(analysis.highestWords(share: picked.share, from: picked.from)).monospacedDigit()
                    }
                }
            }
            .font(.system(size: 10))
            .foregroundStyle(palette.ink.opacity(0.7))
            .allowsHitTesting(false)
            if analysis.marksYield, analysis.isMarked {
                HStack(spacing: 5) {
                    YieldSwatch().frame(width: 22, height: 10).clipShape(RoundedRectangle(cornerRadius: 2))
                    Text(analysis.yieldWords)
                }
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(palette.ink)
                .allowsHitTesting(false)
            }
            if let scale = analysis.exaggeration, analysis.kind != .modes {
                Text("Movement drawn \(FeatureInspector.figure(scale))×")
                    .font(.system(size: 10))
                    .foregroundStyle(palette.ink.opacity(0.7))
                    .allowsHitTesting(false)
            }
            if let words = analysis.momentWords {
                Text(words).font(.system(size: 10)).foregroundStyle(palette.ink.opacity(0.7))
                    .allowsHitTesting(false)
            }
        }
        .padding(10)
        // Only the slider takes the pointer: the rest lets the canvas
        // under it have it, as the whole legend did before it had one.
        .background { RoundedRectangle(cornerRadius: 9).fill(palette.legend).allowsHitTesting(false) }
        .accessibilityElement(children: .contain)
        .onChange(of: analysis.highestShare) { dragged = nil }
    }

    /// The colors, and where a share of the parts is picked out, the
    /// slider at where it begins, that stretch of the colors ringed.
    @ViewBuilder
    private var colors: some View {
        let colors = ThermalAnalysis.ramp.map { Color(red: Double($0.x), green: Double($0.y), blue: Double($0.z)) }
        let reversed = analysis.quantity == .safety
        let bar = LinearGradient(colors: reversed ? colors.reversed() : colors, startPoint: .leading, endPoint: .trailing)
            .frame(width: Self.width, height: 10)
            .clipShape(RoundedRectangle(cornerRadius: 3))
        if analysis.picksHighest, let at = position {
            let x = Self.width * at
            bar
                .overlay(alignment: .leading) {
                    // What is picked out: toward the worst end, which for a
                    // factor of safety is the left.
                    RoundedRectangle(cornerRadius: 3)
                        .strokeBorder(.white, lineWidth: 1.5)
                        .frame(width: max(reversed ? x : Self.width - x, 3), height: 10)
                        .offset(x: reversed ? 0 : x)
                }
                .overlay(alignment: .leading) {
                    Capsule()
                        .fill(.white)
                        .overlay(Capsule().strokeBorder(.black.opacity(0.55), lineWidth: 1))
                        .frame(width: 6, height: 18)
                        .shadow(color: .black.opacity(0.25), radius: 1.5, y: 0.5)
                        .offset(x: x - 3)
                }
                .frame(height: 18)
                .contentShape(Rectangle().inset(by: -4))
                .gesture(setHighest == nil ? nil : DragGesture(minimumDistance: 0)
                    .onChanged { drag in dragged = min(max(drag.location.x / Self.width, 0), 1) }
                    .onEnded { drag in
                        let at = min(max(drag.location.x / Self.width, 0), 1)
                        let share = Self.clamped(analysis.share(beyondShade: shade(at)))
                        if abs(share - analysis.highestShare) < 1e-9 { dragged = nil } else { dragged = at }
                        setHighest?(share)
                    })
                .help(setHighest == nil ? "" : "Drag to pick out more or less of the parts")
                .accessibilityElement()
                .accessibilityLabel("Highlight")
                .accessibilityValue(StructuralReport.share(analysis.highestShare) + " of the parts")
                .accessibilityAdjustableAction { direction in
                    let share = analysis.highestShare
                    let next = direction == .increment ? Self.steps.first { $0 > share + 1e-9 }
                        : Self.steps.last { $0 < share - 1e-9 }
                    if let next { setHighest?(next) }
                }
        } else {
            bar.allowsHitTesting(false)
        }
    }

    /// Where the slider is, from 0 at the left to 1: as dragged, or where
    /// the share picked out begins.
    private var position: Double? {
        if let dragged { return dragged }
        guard let shade = analysis.highestShade else { return nil }
        return analysis.quantity == .safety ? 1 - Double(shade) : Double(shade)
    }

    /// The shade at a place on the colors, from 0 at the left to 1.
    private func shade(_ at: Double) -> Float {
        Float(analysis.quantity == .safety ? 1 - at : at)
    }

    /// How much is picked out, and from what level: as the slider is
    /// dragged, what letting it go there would pick out.
    private var picked: (share: Double, from: Double)? {
        if let dragged, let from = analysis.value(atShade: shade(dragged)) {
            return (Self.clamped(analysis.share(beyondShade: shade(dragged))), from)
        }
        return analysis.highestFrom.map { (analysis.highestShare, $0) }
    }

    /// A share as the slider sets it: to a whole percent, or to a tenth of
    /// one below 1%, within what a study takes.
    private static func clamped(_ share: Double) -> Double {
        let percent = share * 100
        let rounded = percent < 1 ? (percent * 10).rounded() / 10 : percent.rounded()
        return min(max(rounded / 100, Feature.StructuralStudy.highestShares.lowerBound), 1)
    }

    /// The shares the slider steps through from the keyboard or VoiceOver.
    private static let steps = [0.001, 0.002, 0.005, 0.01, 0.02, 0.05, 0.1, 0.15, 0.2, 0.25,
                                0.3, 0.4, 0.5, 0.6, 0.7, 0.8, 0.9, 1]

    private func marker(_ color: Color, _ title: String) -> some View {
        HStack(spacing: 3) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(title)
        }
    }
}

/// The ring round the most stressed tenth of the parts, as the canvas
/// draws it on the colors it rings.
struct HighestSwatch: View {
    var body: some View {
        // Whatever color the stress is there, a little lighter, within a
        // white ring: the stress's colors under a light veil.
        RoundedRectangle(cornerRadius: 2)
            .fill(LinearGradient(colors: [Color(red: 0.4, green: 0.75, blue: 0.95), Color(red: 0.85, green: 0.85, blue: 0.4)],
                                 startPoint: .leading, endPoint: .trailing))
            .overlay(RoundedRectangle(cornerRadius: 2).fill(.white.opacity(0.15)))
            .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(.white, lineWidth: 1.5))
            .accessibilityHidden(true)
    }
}

/// What is solid inside the parts with the Isosurface tile on: the colors
/// from where it begins to the worst end, which it is drawn in.
struct VolumeSwatch: View {
    /// Where it begins among the colors, from 0 to 1.
    var from: Float

    var body: some View {
        let ramp = ThermalAnalysis.ramp
        let last = Double(ramp.count - 1)
        let tail = ramp.indices.filter { Double($0) / last >= Double(from) - 1 / last }.map {
            Color(red: Double(ramp[$0].x), green: Double(ramp[$0].y), blue: Double(ramp[$0].z))
        }
        RoundedRectangle(cornerRadius: 2)
            .fill(LinearGradient(colors: tail.count > 1 ? tail : [tail.last ?? .red, tail.last ?? .red], startPoint: .leading, endPoint: .trailing))
            .accessibilityHidden(true)
    }
}

/// The stripes that mark where a part is past its yield, as the canvas
/// draws them.
struct YieldSwatch: View {
    var body: some View {
        Canvas { context, size in
            let red = CanvasMaterials.yieldRed
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.white))
            let step = 4.0
            var x = -size.height
            while x < size.width {
                var stripe = Path()
                stripe.move(to: CGPoint(x: x, y: size.height))
                stripe.addLine(to: CGPoint(x: x + size.height, y: 0))
                stripe.addLine(to: CGPoint(x: x + size.height + step, y: 0))
                stripe.addLine(to: CGPoint(x: x + step, y: size.height))
                stripe.closeSubpath()
                context.fill(stripe, with: .color(Color(red: Double(red.x), green: Double(red.y), blue: Double(red.z))))
                x += step * 2
            }
        }
        .accessibilityHidden(true)
    }
}

extension StructuralAnalysis {
    /// What the stripes mean, for the legend: past the yield of the one
    /// material there is, or of each part's own; with a factor of safety
    /// to keep, over the stress that leaves that much.
    @MainActor var yieldWords: String {
        let yields = Set(bodies.map(\.yieldStrength))
        let brittle = bodies.allSatisfy { ($0.material ?? .aluminum).isBrittle }
        let what = brittle ? "design strength" : "yield"
        guard safetyFactor > 1 else {
            if yields.count == 1, let only = yields.first { return "Past \(what), \(FeatureInspector.figure(only)) MPa" }
            return "Past its \(what)"
        }
        let over = "\(what) ÷ \(FeatureInspector.figure(safetyFactor))"
        if yields.count == 1, let only = yields.first {
            return "Over \(FeatureInspector.figure(only / safetyFactor)) MPa, \(over)"
        }
        return "Over its \(over)"
    }

    /// What the Inspector says of parts with less of a factor of safety
    /// than the study asks them to keep.
    @MainActor var shortfallWords: String {
        let yields = (minSafety ?? 1) < 1
        let under = "under a factor of safety of \(FeatureInspector.figure(safetyFactor))"
        let what = safetyFactor > 1 ? (yields ? "Past yield in places, and \(under)," : under.prefix(1).uppercased() + under.dropFirst()) : "Past yield"
        guard marksYield else { return "\(what) somewhere. Mark Where It Yields shows where." }
        // The largest stress is at a point of the study's grid, which at a
        // sharp inside corner is just off the surface.
        return isMarked
            ? "\(what) where it is striped red and white. A section shows how deep that goes."
            : "\(what) only just under the surface, in the ringed patch where it is most stressed: no stretch of the surface itself is, so nothing is striped. A section there shows it."
    }

    /// What is said of a study not solved for the parts as they are now.
    static let unsolvedWords = "Not solved yet for the parts as they are. Solve, on the right, solves the studies as the model changes."

    /// The color a factor of safety is said in, against the one asked:
    /// red under it, orange with less than half as much again to spare.
    static func safetyColor(_ safety: Double, asked: Double) -> Color {
        safety < asked ? .red : safety < 1.5 * asked ? .orange : .secondary
    }
}

// MARK: The sidebar

/// What a structural study found, in the sidebar: a picture of the parts
/// in its colors. What it found in figures is at the top of the
/// Inspector while it is open (`StudyResults`).
struct StressPreview: View {
    var analysis: StructuralAnalysis?
    var picture: CGImage?
    /// Whether the space of its picture is held while the picture is made.
    var isComing = false
    /// Whether it is of a study that is not the one solved just now: its
    /// picture is of what it found when it last was, faded where `isOld`,
    /// the parts having changed since.
    var isKept = false
    var isOld = false

    var body: some View {
        if isKept {
            if let picture { SidebarPicture(image: picture, aspect: StudyPictures.aspect, isFaded: isOld) }
        } else if let analysis {
            if analysis.isSolved, StudyPictures.shows(analysis), picture != nil || isComing {
                SidebarPicture(image: picture, aspect: StudyPictures.aspect)
            } else if !analysis.isSolved, let picture {
                // Being solved again: what it found last, until it has
                // found it anew.
                SidebarPicture(image: picture, aspect: StudyPictures.aspect, isWorking: true)
            }
        } else {
            // Being worked out: what it found last, or the space its
            // picture will take.
            SidebarPicture(image: picture, aspect: StudyPictures.aspect, isWorking: true)
        }
    }
}

// MARK: The probe

/// What a structural study found at the point of a part under the pointer.
struct StructuralProbe: Equatable {
    var location: CGPoint
    var quantity: Feature.StructuralStudy.Quantity
    var kind = Feature.StructuralStudy.Analysis.stress
    var value: Double
    var vonMises: Double
    var displacement: Double
    var part: String?
}

extension StructuralProbe {
    static func read(
        at point: CGPoint, in size: CGSize, viewpoint: Viewpoint, model: DimensionalModel, evaluation: Evaluation
    ) -> StructuralProbe? {
        guard let analysis = evaluation.structural, analysis.isShown, !viewpoint.showsFinishes else { return nil }
        let ray = viewpoint.ray(through: point, in: size, model: model)
        guard let hit = model.firstFace(hitBy: ray),
              let part = model.parts.first(where: { $0.id == hit.partID }), !part.warmth.isEmpty
        else { return nil }
        let drawn = SIMD3<Double>(ray.origin + ray.direction * hit.distance)
        let at = analysis.undeformed(drawn)
        guard let found = analysis.point(at: at) else { return nil }
        let index = evaluation.featureIDs[hit.partID].flatMap { id in analysis.bodies.firstIndex { $0.id == id } }
        let strength = analysis.strength(ofBody: index.map { $0 + 1 })
        return StructuralProbe(
            location: point, quantity: analysis.quantity, kind: analysis.kind,
            value: StructuralAnalysis.value(analysis.quantity, of: found, strength: strength),
            vonMises: found.vonMises, displacement: simd_length(found.displacement),
            part: index.map { analysis.bodies[$0].label }
        )
    }
}

extension DocumentSession {
    /// Follows the pointer with what the structural study found under it.
    func structuralHover(at point: CGPoint?, in size: CGSize) {
        let probe = point.flatMap { StructuralProbe.read(at: $0, in: size, viewpoint: viewpoint, model: model, evaluation: evaluation) }
        if probe != structuralProbe { structuralProbe = probe }
    }
}

struct StructuralProbeLabel: View {
    var session: DocumentSession

    var body: some View {
        if let probe = session.structuralProbe { StructuralProbeTag(probe: probe) }
    }
}

struct StructuralProbeTag: View {
    var probe: StructuralProbe
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = CanvasPalette(scheme)
        VStack(alignment: .leading, spacing: 1) {
            Text(StructuralReport.value(probe.value, of: probe.quantity, in: probe.kind))
                .font(.system(size: 12, weight: .semibold).monospacedDigit())
            if probe.quantity != .vonMises, probe.kind != .modes, probe.kind != .vibration {
                Text("von Mises \(StructuralReport.stress(probe.vonMises))").font(.system(size: 10))
            }
            if !probe.quantity.isDisplacement, probe.kind != .modes {
                Text("Moves \(StructuralReport.length(probe.displacement))\(probe.kind == .vibration ? " RMS" : "")").font(.system(size: 10))
            }
            if let part = probe.part { Text(part).font(.system(size: 10)).foregroundStyle(palette.ink.opacity(0.7)) }
        }
        .foregroundStyle(palette.ink)
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .background(palette.legend, in: RoundedRectangle(cornerRadius: 6))
        .offset(x: probe.location.x + 14, y: probe.location.y + 10)
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
    }
}

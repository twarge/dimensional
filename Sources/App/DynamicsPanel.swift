// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Charts
import DimensionalCore
import simd
import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#endif

// MARK: The inspector

extension FeatureInspector {
    /// A study of how the parts move: what moves them, the moment or mode
    /// shown, how the parts are drawn, and what it found.
    @ViewBuilder
    func dynamicSections(_ study: Feature.StructuralStudy) -> some View {
        let found = session.evaluation.structural.flatMap { $0.kind == study.analysis ? $0.dynamics : nil }
        studiedSection(study.parts)
        switch study.analysis {
        case .modes:
            Section("Modes") {
                modeCount(study, "How Many")
                if let modes = found?.modes, !modes.isEmpty {
                    Picker("Shown", selection: binding(study, min(max(study.mode, 1), modes.count)) { s, mode in s.mode = mode }) {
                        ForEach(Array(modes.enumerated()), id: \.offset) { index, mode in
                            Text("Mode \(index + 1) · \(DynamicReport.frequency(mode.frequency))").tag(index + 1)
                        }
                    }
                    Toggle("Swing", isOn: binding(study, study.animates) { s, on in s.animates = on })
                        .help("Swings the parts to and fro in the mode shown, over and over")
                }
                number("Added Damping", named: "damping", study.damping * 100, unit: "%") { v in
                    set { var s = study; s.damping = min(max(v / 100, 0), 50); $0.kind = .structural(.study(s)) }
                }
                .help("A share of critical damping added to every mode for what the materials do not lose: joints, mounts, air. Bolted metal parts add 1–5 %. 0 % leaves each mode the Q of its materials alone, as of a part rung in a vacuum, held by nothing that rubs")
                temperature(study)
            }
        case .shock:
            Section("Shock") {
                Picker("Given As", selection: binding(study, study.spectrum.count >= 2) { s, spectrum in
                    s.spectrum = spectrum ? (s.spectrum.count >= 2 ? s.spectrum : DynamicReport.standardSpectrum) : []
                }) {
                    Text("A Pulse").tag(false)
                    Text("A Response Spectrum").tag(true)
                }
                .help("A pulse is followed in time. A shock response spectrum gives the peak each mode reaches, which are taken together as the root of the sum of their squares")
                if study.spectrum.count >= 2 {
                    TableField(title: "Spectrum", rows: study.spectrum, units: ("Hz", "g")) { rows in
                        set { var s = study; s.spectrum = rows; $0.kind = .structural(.study(s)) }
                    }
                } else {
                    Picker("Pulse", selection: binding(study, study.pulse) { s, pulse in s.pulse = pulse }) {
                        ForEach(Feature.StructuralStudy.Pulse.allCases) { Text($0.title).tag($0) }
                    }
                    number("Peak", named: "peak", study.peak, unit: "g") { v in
                        set { var s = study; s.peak = v; $0.kind = .structural(.study(s)) }
                    }
                    number("Duration", named: "duration", study.duration, unit: "ms") { v in
                        set { var s = study; s.duration = max(v, 0.001); $0.kind = .structural(.study(s)) }
                    }
                }
                base(study)
            }
        case .vibration:
            Section("Vibration") {
                TableField(title: "Spectral Density", rows: study.psd, units: ("Hz", "g²/Hz")) { rows in
                    set { var s = study; s.psd = rows; $0.kind = .structural(.study(s)) }
                }
                .help("The base's acceleration spectral density, between straight lines on a log-log scale. The input's RMS is below")
                Button("NAVMAT P-9492 Screen") {
                    set { var s = study; s.psd = Feature.StructuralStudy.standardPSD; $0.kind = .structural(.study(s)) }
                }
                .disabled(study.psd == Feature.StructuralStudy.standardPSD)
                base(study)
            }
        case .drop:
            Section("Drop") {
                number("Height", named: "height", study.height, unit: "mm") { v in
                    set { var s = study; s.height = max(v, 0); $0.kind = .structural(.study(s)) }
                }
                .help("How far the parts fall before they reach the floor, which they do at √(2gh). They are followed from then on")
                vector("Down", named: "down", study.down, unit: "") { v in
                    set { var s = study; s.down = v; $0.kind = .structural(.study(s)) }
                }
                .help("The way the parts fall: the floor is square to it, under the lowest point of them")
            }
        case .stress:
            EmptyView()
        }
        if study.analysis == .shock || study.analysis == .drop, let found, !(found.isSpectrum) {
            Section("Moment") {
                Toggle("Play", isOn: binding(study, study.animates) { s, on in s.animates = on })
                    .help("Plays the \(study.analysis == .drop ? "drop" : "shock") over and over on the parts, the movement drawn as many times over as it is shown. The colors stay those of the moment below")
                Toggle("The Worst Moment", isOn: binding(study, study.time == nil) { s, on in s.time = on ? nil : (found.moment(nil) ?? 0) * 1000 })
                    .help("Shows the moment the stress is greatest, or one picked below")
                if let time = study.time {
                    Slider(
                        value: Binding(
                            get: { time },
                            set: { v in set { var s = study; s.time = min(max(v, 0), found.length); $0.kind = .structural(.study(s)) } }
                        ),
                        in: 0...max(found.length, 0.001)
                    ) { Text("Time") }
                }
                LabeledContent("At", value: found.moment(study.time).map { DynamicReport.milliseconds($0 * 1000) } ?? "—")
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
            .help(study.analysis == .drop
                ? "More cells follow the parts more closely and take far longer: each halving of the cells' size takes sixteen times as long, as the steps in time shorten with them."
                : "More cells follow holes and fillets more closely, and take longer.")
        }
        shownSection(study)
        StructuralReport(analysis: session.evaluation.structural, part: nil)
        fromThisSection(study)
    }

    /// The way the base moves, how much each mode is damped, and how many
    /// modes it is worked out by.
    @ViewBuilder
    private func base(_ study: Feature.StructuralStudy) -> some View {
        vector("Direction", named: "direction", study.direction, unit: "") { v in
            set { var s = study; s.direction = v; $0.kind = .structural(.study(s)) }
        }
        .help("The way the base moves: the parts take it through their fixtures")
        if study.analysis != .shock || study.spectrum.count < 2 {
            number("Added Damping", named: "damping", study.damping * 100, unit: "%") { v in
                set { var s = study; s.damping = min(max(v / 100, 0), 50); $0.kind = .structural(.study(s)) }
            }
            .help("A share of critical damping added to every mode, over what its materials lose: joints, mounts, air. Bolted metal parts add 1–5 %, a single welded or machined part well under 1 %")
        }
        temperature(study)
        modeCount(study, "Modes Used")
    }

    /// How warm the parts are, which plastics' stiffness and loss follow.
    private func temperature(_ study: Feature.StructuralStudy) -> some View {
        number("Temperature", named: "temperature", study.temperature, unit: "°C") { v in
            set { var s = study; s.temperature = min(max(v, -273.15), 1000); $0.kind = .structural(.study(s)) }
        }
        .help("How warm the parts are. Plastics are stiffer and lose less cold or shaken fast, and soften and lose more near their transitions: PTFE's at 19 and 30 °C, nylon's from 50 °C, acrylic's and ABS's past 100 °C. Metals, glass and ceramics barely change")
    }

    private func modeCount(_ study: Feature.StructuralStudy, _ title: String) -> some View {
        number(title, named: "modeCount", Double(study.modeCount), unit: "") { v in
            set {
                var s = study
                let allowed = Feature.StructuralStudy.modeCounts
                s.modeCount = min(max(Int(v.rounded()), allowed.lowerBound), allowed.upperBound)
                $0.kind = .structural(.study(s))
            }
        }
        .help("How many of the parts' lowest modes are found. Those above take the base's movement as if it stood still")
    }

    /// One setting of `study`, as it is, written into the document when
    /// it is changed.
    private func binding<Value>(
        _ study: Feature.StructuralStudy, _ value: Value, _ change: @escaping (inout Feature.StructuralStudy, Value) -> Void
    ) -> Binding<Value> {
        Binding(get: { value }, set: { new in set { var s = study; change(&s, new); $0.kind = .structural(.study(s)) } })
    }
}

/// A table of (frequency, value) pairs, a row to a line as text: what the
/// inspector shows of a spectrum, and takes back when it is changed.
struct TableField: View {
    var title: String
    var rows: [SIMD2<Double>]
    var units: (String, String)
    var write: ([SIMD2<Double>]) -> Void
    @State private var text = ""
    @State private var trouble: String?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(title), \(units.0) and \(units.1), a pair to a line").font(.callout).foregroundStyle(.secondary)
            TextEditor(text: $text)
                .font(.body.monospacedDigit())
                .frame(minHeight: 70, maxHeight: 140)
                .focused($focused)
                .onAppear { text = TypedNumbers.table(rows) }
                .onChange(of: rows.map { [$0.x, $0.y] }) { if !focused { text = TypedNumbers.table(rows) } }
                .onChange(of: focused) { if !focused { commit() } }
            if let trouble { Text(trouble).font(.caption).foregroundStyle(.red) }
        }
    }

    private func commit() {
        guard let parsed = TypedNumbers.rows(in: text), parsed.count >= 2, parsed.allSatisfy({ $0.x > 0 && $0.y >= 0 }), zip(parsed, parsed.dropFirst()).allSatisfy({ $0.x < $1.x }) else {
            trouble = "Two pairs or more, rising in \(units.0), each \(units.1) 0 or more."
            return
        }
        trouble = nil
        if parsed != rows { write(parsed) }
    }
}

// MARK: The report

/// What a study of how the parts move found, under its settings: its modes
/// one by one, plots of what the shock or the vibration or the drop did,
/// and each part's share of it. Its headline figures are at the top of the
/// Inspector while it is open (`DynamicResults`).
struct DynamicReport: View {
    var analysis: StructuralAnalysis

    var body: some View {
        if let found = analysis.dynamics {
            switch found.analysis {
            case .modes: modes(found)
            case .shock: shock(found)
            case .vibration: vibration(found)
            case .drop: drop(found)
            case .stress: EmptyView()
            }
            if found.analysis != .modes, analysis.bodies.count > 1 {
                Section("Parts") {
                    ForEach(analysis.bodies) { body in
                        LabeledContent(body.label) {
                            VStack(alignment: .trailing, spacing: 1) {
                                Text(body.maxStress.map(StructuralReport.stress) ?? "–")
                                if let safety = body.minSafety {
                                    Text("Safety \(StructuralReport.safety(safety))"
                                        + (body.maxAcceleration.map { " · \(StructuralReport.acceleration($0))" } ?? ""))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
            Section("Worked Out") {
                LabeledContent(
                    "Cells",
                    value: "\(analysis.grid.cells.x) × \(analysis.grid.cells.y) × \(analysis.grid.cells.z) of "
                        + OpticsReport.length(analysis.grid.spacing)
                )
                if found.analysis == .drop {
                    LabeledContent("Steps", value: "\(found.steps) of \(Self.microseconds(found.step))")
                } else {
                    LabeledContent("Steps to Find the Modes", value: "\(analysis.iterations)")
                }
                if let scale = analysis.exaggeration, found.analysis != .modes {
                    LabeledContent("Drawn Moved", value: "\(FeatureInspector.figure(scale))×")
                }
            }
            Section {
                ForEach(analysis.notes, id: \.self) { note in
                    Label(note, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }
                Text(found.analysis.caveat).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func modes(_ found: StructuralAnalysis.Dynamics) -> some View {
        let spectrum = found.spectrum
        if let lowHz = spectrum.first?.hz, let highHz = spectrum.last?.hz {
            let floor = found.mass * 1e-3
            let grams = spectrum.flatMap { [$0.mass.x, $0.mass.y, $0.mass.z] }.map { max($0, floor) * 1000 }
            let lowG = Foundation.pow(10, Foundation.floor(Foundation.log10(grams.min() ?? 1)))
            let highG = Foundation.pow(10, Foundation.ceil(Foundation.log10(grams.max() ?? 1)))
            Section("Shaken at the Base") {
                Chart {
                    ForEach(0..<3, id: \.self) { axis in
                        let name = ["X", "Y", "Z"][axis]
                        ForEach(Array(spectrum.enumerated()), id: \.offset) { _, point in
                            LineMark(
                                x: .value("Hz", point.hz), y: .value("g", max(point.mass[axis], found.mass * 1e-3) * 1000),
                                series: .value("Along", name)
                            )
                            .foregroundStyle(by: .value("Along", name))
                            .lineStyle(StrokeStyle(lineWidth: 1.2))
                        }
                    }
                    RuleMark(y: .value("g", found.mass * 1000))
                        .foregroundStyle(.gray.opacity(0.5))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    if found.modes.indices.contains(analysis.shownMode) {
                        RuleMark(x: .value("Hz", found.modes[analysis.shownMode].frequency))
                            .foregroundStyle(.gray.opacity(0.3))
                    }
                }
                .chartXScale(domain: lowHz...highHz, type: .log)
                .chartYScale(domain: lowG...highG, type: .log)
                .chartXAxis {
                    AxisMarks(values: Self.ticks(lowHz, highHz)) { value in
                        AxisGridLine()
                        AxisTick()
                        AxisValueLabel { if let hz = value.as(Double.self) { Text(Self.hertz(hz)) } }
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading, values: Self.ticks(lowG, highG, steps: [1])) { value in
                        AxisGridLine()
                        AxisValueLabel { if let g = value.as(Double.self) { Text(Self.grams(g)) } }
                    }
                }
                .chartForegroundStyleScale(["X": Color.red, "Y": Color.green, "Z": Color.blue])
                .chartYAxisLabel("Apparent Mass", position: .leading, alignment: .center)
                .chartXAxisLabel("Frequency (Hz)", position: .bottom, alignment: .center)
                .frame(height: 220)
                .contentShape(Rectangle())
                .contextMenu {
                    let table = Self.apparentMassTable(spectrum)
                    Button("Copy Data", systemImage: "doc.on.doc") { copyToPasteboard(table) }
                    #if os(macOS)
                    Button("Export Data…", systemImage: "square.and.arrow.up") { Self.save(table, named: "Apparent Mass.csv") }
                    #else
                    ShareLink("Share Data", item: table)
                    #endif
                }
                Text("What the base feels per g it is shaken with along X, Y or Z, as a shaker's force gauge reads it. Slow, it is the parts' mass, dashed; at each mode, about its share of that mass times its Q. Drawn up to a little past the highest mode found. Right-click it for its figures.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        Section("Modes") {
            Grid(alignment: .trailing, horizontalSpacing: 8, verticalSpacing: 3) {
                GridRow {
                    Text("").gridColumnAlignment(.leading)
                    Text("Frequency")
                    Text("X")
                    Text("Y")
                    Text("Z")
                    Text("Q")
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                ForEach(Array(found.modes.enumerated()), id: \.offset) { index, mode in
                    GridRow {
                        Text("\(index + 1)").foregroundStyle(.secondary)
                        Text(Self.frequency(mode.frequency))
                        ForEach(0..<3, id: \.self) { axis in Text(Self.percent(mode.share[axis])) }
                        Text(Self.quality(mode.quality))
                            .help(Self.losses(of: mode, materials: analysis.bodies.map { $0.material ?? .aluminum }, added: found.added))
                    }
                    .font(.callout.monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                }
                GridRow {
                    Text("All").foregroundStyle(.secondary)
                    Text("")
                    ForEach(0..<3, id: \.self) { axis in Text(Self.percent(found.modes.reduce(0) { $0 + $1.share[axis] })) }
                    Text("")
                }
                .font(.callout.monospacedDigit().weight(.semibold))
            }
            Text("Each mode's share of the mass that moves when the base is shaken along X, Y or Z: modes with much of it are those a shake that way rings. Those found should have most of it between them. Q is how sharply each rings: its frequency over the width of its peak, from what its materials lose, the heat that flows in them as it rings, and the damping added.")
                .font(.caption).foregroundStyle(.secondary)
            if found.rigid > 0 {
                LabeledContent("Rigid Motions Left Out", value: "\(found.rigid)")
            }
            LabeledContent("Moving Mass", value: Self.mass(found.movingMass))
            let shown = found.modes.indices.contains(analysis.shownMode) ? found.modes[analysis.shownMode] : found.modes.first
            ForEach(Array(Set(analysis.bodies.map { $0.material ?? .aluminum })).sorted { $0.title < $1.title }) { material in
                if material.viscoelasticity != nil, let shown, shown.frequency > 0 {
                    // A plastic, as stiff and as lossy as it is at the mode
                    // shown's frequency and the study's temperature.
                    let (storage, loss) = material.response(hz: shown.frequency, celsius: found.celsius)
                    let datasheet = material.properties.youngsModulus
                    LabeledContent("\(material.title), at \(Self.frequency(shown.frequency))",
                                   value: "\(Self.gigapascals(storage * datasheet)) · loss \(Self.loss(loss))")
                        .help("\(material.title)'s Young's modulus, \(Self.gigapascals(datasheet)), is as it is strained once a second at 23 °C. Strained at the mode shown's frequency at \(FeatureInspector.figure(found.celsius)) °C it is \(Self.gigapascals(storage * datasheet)) and loses \(Self.loss(loss)) of the energy it springs back with each cycle, over 2π. Plastics are stiffer and lose less strained faster or cold, and soften and lose more near their transitions; each mode rings with them as they are at its own frequency")
                } else {
                    LabeledContent("Loss Factor, \(material.title)", value: Self.loss(material.lossFactor))
                        .help("What \(material.title.lowercased()) loses of the energy it springs back with, each cycle, over 2π: a part of it alone rings with a Q of \(Self.quality(1 / material.lossFactor)). Each mode's Q comes from the materials of the parts it strains, as much as it strains each, the heat flowing in them and the damping added")
                }
            }
        }
    }

    @ViewBuilder
    private func shock(_ found: StructuralAnalysis.Dynamics) -> some View {
        if !found.isSpectrum, found.frames.count > 1 {
            Section("The Pulse") {
                Chart {
                    ForEach(Array(found.frames.enumerated()), id: \.offset) { _, frame in
                        LineMark(x: .value("Time", frame.time * 1000), y: .value("Base", frame.base / Feature.StructuralStudy.gravity))
                    }
                    if let peak = found.peak {
                        RuleMark(x: .value("Worst", peak.time * 1000)).foregroundStyle(.red.opacity(0.6))
                    }
                }
                .chartXAxisLabel("ms")
                .chartYAxisLabel("g")
                .frame(height: 130)
            }
        }
    }

    @ViewBuilder
    private func vibration(_ found: StructuralAnalysis.Dynamics) -> some View {
        if !found.input.isEmpty {
            Section("Spectra") {
                Chart {
                    ForEach(Array(found.input.enumerated()), id: \.offset) { _, point in
                        LineMark(x: .value("Hz", point.x), y: .value("g²/Hz", max(point.y, 1e-12)), series: .value("Of", "Input"))
                            .foregroundStyle(by: .value("Of", "Input"))
                    }
                    ForEach(Array(found.response.enumerated()), id: \.offset) { _, point in
                        LineMark(x: .value("Hz", point.x), y: .value("g²/Hz", max(point.y, 1e-12)), series: .value("Of", "Shaken Most"))
                            .foregroundStyle(by: .value("Of", "Shaken Most"))
                    }
                    ForEach(Array(found.modes.enumerated()), id: \.offset) { _, mode in
                        if let low = found.input.first?.x, let high = found.input.last?.x, mode.frequency >= low, mode.frequency <= high {
                            RuleMark(x: .value("Mode", mode.frequency)).foregroundStyle(.gray.opacity(0.25))
                        }
                    }
                }
                .chartXScale(type: .log)
                .chartYScale(type: .log)
                .chartXAxisLabel("Hz")
                .chartYAxisLabel("g²/Hz")
                .frame(height: 170)
            }
        }
    }

    @ViewBuilder
    private func drop(_ found: StructuralAnalysis.Dynamics) -> some View {
        if found.force.count > 1 {
            Section("What the Floor Pushes With") {
                Chart {
                    ForEach(Array(found.force.enumerated()), id: \.offset) { _, point in
                        LineMark(x: .value("Time", point.x * 1e6), y: .value("Force", point.y / 1000))
                    }
                    if let peak = found.peak {
                        RuleMark(x: .value("Worst", peak.time * 1e6)).foregroundStyle(.red.opacity(0.6))
                    }
                }
                .chartXAxisLabel("µs")
                .chartYAxisLabel("kN")
                .frame(height: 130)
            }
        }
    }

    /// A shock response spectrum to start from: a pyroshock-like ramp of
    /// 6 dB an octave to 1000 g at 2 kHz.
    static let standardSpectrum: [SIMD2<Double>] = [SIMD2(100, 50), SIMD2(2000, 1000), SIMD2(10000, 1000)]

    nonisolated static func frequency(_ hz: Double) -> String {
        hz <= 0 ? "Rigid" : hz >= 1000
            ? (hz / 1000).formatted(.number.precision(.significantDigits(3))) + " kHz"
            : hz.formatted(.number.precision(.significantDigits(3)).grouping(.never)) + " Hz"
    }

    static func percent(_ share: Double) -> String {
        share < 0.0005 ? "–" : (share * 100).formatted(.number.precision(.significantDigits(1...(share < 0.01 ? 2 : 3)))) + " %"
    }

    /// 1, 2 and 5 of each power of ten from `low` to `high`, or those of
    /// `steps`, for a log axis's marks.
    /// The apparent mass drawn, as comma-separated figures: frequency in Hz
    /// and kilograms along x, y and z, each to six figures, as worked out
    /// and not cut off where the plot's axis stops.
    static func apparentMassTable(_ spectrum: [(hz: Double, mass: SIMD3<Double>)]) -> String {
        let six = { (v: Double) in String(format: "%.6g", v) }
        return (["Frequency (Hz),Along X (kg),Along Y (kg),Along Z (kg)"]
            + spectrum.map { [six($0.hz), six($0.mass.x), six($0.mass.y), six($0.mass.z)].joined(separator: ",") })
            .joined(separator: "\n") + "\n"
    }

    #if os(macOS)
    /// Saves comma-separated figures where the person says.
    @MainActor
    static func save(_ table: String, named name: String) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = name
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? table.write(to: url, atomically: true, encoding: .utf8)
    }
    #endif

    /// What a mode's Q is made of: its materials' loss, the heat flowing
    /// in it and the damping added, each as a loss factor.
    static func losses(of mode: StructuralAnalysis.Dynamics.Mode, materials: [PartMaterial], added: Double) -> String {
        guard mode.frequency > 0 else { return "A rigid motion does not ring" }
        let own = mode.loss ?? zip(mode.strain, materials).reduce(0) { $0 + $1.0 * $1.1.lossFactor }
        var parts = ["materials \(loss(own))"]
        if let heat = mode.thermoelastic, heat > 0 { parts.append("heat flowing \(loss(heat))") }
        if added > 0 { parts.append("damping added \(loss(2 * added))") }
        return "Loss factors: " + parts.joined(separator: ", ") + ". Q is one over their sum"
    }

    static func ticks(_ low: Double, _ high: Double, steps: [Double] = [1, 2, 5]) -> [Double] {
        guard low > 0, high > low else { return [] }
        let first = Int(Foundation.floor(Foundation.log10(low))), last = Int(Foundation.ceil(Foundation.log10(high)))
        return (first...last).flatMap { power in steps.map { $0 * Foundation.pow(10, Double(power)) } }
            .filter { $0 >= low * 0.999 && $0 <= high * 1.001 }
    }

    /// A frequency on an axis, in hertz, as short as it goes: 500, 2k.
    static func hertz(_ hz: Double) -> String {
        hz >= 1000 ? (hz / 1000).formatted(.number.precision(.significantDigits(1...3))) + "k"
            : hz.formatted(.number.precision(.significantDigits(1...3)).grouping(.never))
    }

    /// A mass on an axis, from grams: g, kg or t.
    static func grams(_ g: Double) -> String {
        let (value, unit) = g >= 1e6 ? (g / 1e6, "t") : g >= 1000 ? (g / 1000, "kg") : (g, "g")
        return value.formatted(.number.precision(.significantDigits(1...3)).grouping(.never)) + " " + unit
    }

    /// How sharply a mode rings, as few figures as say it.
    static func quality(_ q: Double?) -> String {
        guard let q, q.isFinite else { return "–" }
        return q.formatted(.number.notation(.compactName).precision(.significantDigits(2)))
    }

    /// A loss factor: as a decimal down to a thousandth, and below as a
    /// power of ten.
    static func loss(_ eta: Double) -> String {
        if eta >= 1e-3 { return eta.formatted(.number.precision(.significantDigits(1...2))) }
        let exponent = Int(Foundation.floor(Foundation.log10(eta)))
        let mantissa = eta / Foundation.pow(10, Double(exponent))
        let raised = Array("⁻⁰¹²³⁴⁵⁶⁷⁸⁹")
        let superscript = String(String(exponent).map { $0 == "-" ? raised[0] : raised[Int(String($0))! + 1] })
        let lead = abs(mantissa - 1) < 0.05 ? "" : mantissa.formatted(.number.precision(.significantDigits(1...2))) + " × "
        return lead + "10" + superscript
    }

    static func gigapascals(_ gpa: Double) -> String {
        gpa.formatted(.number.precision(.significantDigits(3))) + " GPa"
    }

    static func mass(_ kg: Double) -> String {
        kg >= 1 ? kg.formatted(.number.precision(.significantDigits(3))) + " kg" : (kg * 1000).formatted(.number.precision(.significantDigits(3))) + " g"
    }

    nonisolated static func milliseconds(_ ms: Double) -> String {
        ms.formatted(.number.precision(.significantDigits(3)).grouping(.never)) + " ms"
    }

    static func microseconds(_ s: Double) -> String {
        s >= 1e-3 ? milliseconds(s * 1000) : (s * 1e6).formatted(.number.precision(.significantDigits(3))) + " µs"
    }

    static func force(_ n: Double) -> String {
        n >= 1000 ? (n / 1000).formatted(.number.precision(.significantDigits(3))) + " kN" : n.formatted(.number.precision(.significantDigits(3))) + " N"
    }
}

extension Feature.StructuralStudy.Analysis {
    /// What the study takes for granted, said under its results.
    var caveat: String {
        switch self {
        case .stress: ""
        case .modes: "Linear: small movements, materials that spring back, and parts that touch glued where they touch. A mode's shape and stress are of no size: what matters is how they are spread. The cells make a part a little stiffer than it is, its frequencies a few per cent high. Each material's loss factor is a typical figure, good to a factor of a few; an assembly's Q is mostly its joints', which Added Damping stands for."
        case .shock: "Worked out from the modes found, each damped by its materials and the damping added, the modes above them taken as following the base. A response spectrum says its own damping. Linear: what yields, slips or comes apart is not followed."
        case .vibration: "Worked out from the modes found, each damped by its materials and the damping added, the base shaken one way, at random, with Gaussian peaks: three standard deviations is exceeded 0.3 % of the time. The von Mises stress is Segalman's: the root of its mean square."
        case .drop: "Elastic: the parts spring back however hard they land, glued where they touch, onto a floor that does not give, square to it. That is the worst of drops: a floor that gives, or a landing on an edge, slows them over longer and less. The cells' own fastest ringing is damped a little. What yields, dents or breaks is not followed."
        }
    }
}

extension StructuralAnalysis {
    /// What the legend says of the moment or mode the parts show.
    var momentWords: String? {
        guard let dynamics else { return nil }
        switch kind {
        case .modes:
            guard !dynamics.modes.isEmpty else { return nil }
            let shown = shownMode
            return "Mode \(shown + 1) of \(dynamics.modes.count), \(DynamicReport.frequency(dynamics.modes[shown].frequency))"
        case .shock, .drop:
            if dynamics.isSpectrum { return "The modes' peaks, taken together" }
            return shownTime.map { "At \(DynamicReport.milliseconds($0 * 1000))\(isWorstMoment ? ", the worst" : "")" }
        case .vibration:
            return "Input \(FeatureInspector.figure(dynamics.inputRMS)) g RMS"
        case .stress:
            return nil
        }
    }
}

// MARK: The results

/// What a study of how the parts move found, in figures, at the top of the
/// Inspector while it is open (`StudyResults`): the lowest modes, or how
/// hard the parts were stressed and shaken and how far they moved. The
/// charts and the modes one by one are in its report, under its settings.
struct DynamicResults: View {
    var analysis: StructuralAnalysis
    var found: StructuralAnalysis.Dynamics

    var body: some View {
        switch found.analysis {
        case .modes:
            LabeledContent(found.modes.count == 1 ? "Lowest Mode" : "Lowest Modes",
                           value: found.modes.isEmpty ? "None" : found.modes.prefix(3).map { DynamicReport.frequency($0.frequency) }.joined(separator: ", "))
            LabeledContent("Modes Found", value: "\(found.modes.count)")
        case .shock:
            worst()
            if let g = found.maxAcceleration {
                LabeledContent("Shaken Most", value: StructuralReport.acceleration(g))
            }
            if let peak = found.peak, !found.isSpectrum {
                LabeledContent("Worst at", value: DynamicReport.milliseconds(peak.time * 1000))
            }
            shortfall
        case .vibration:
            LabeledContent("Input", value: "\(FeatureInspector.figure(found.inputRMS)) g RMS")
            if let g = found.maxAcceleration {
                LabeledContent("Shaken Most", value: "\(FeatureInspector.figure(g)) g RMS")
            }
            if let miles = found.miles, let index = found.milesMode, index < found.modes.count {
                LabeledContent("Miles, Mode \(index + 1)", value: "\(FeatureInspector.figure(miles)) g RMS")
                    .help("Miles's equation, √(π/2 · f · Q · PSD(f)), for the mode the base drives most, at \(DynamicReport.frequency(found.modes[index].frequency)) with a Q of \(DynamicReport.quality(found.modes[index].quality)): what an oscillator of that frequency alone would do, to check the response against")
            }
            worst(sigma: true)
            shortfall
        case .drop:
            worst()
            LabeledContent("Lands at", value: "\(FeatureInspector.figure(found.speed)) m/s")
            if let contact = found.contact {
                LabeledContent("On the Floor", value: DynamicReport.microseconds(contact.upperBound - contact.lowerBound))
            }
            LabeledContent("Slowed, on Average", value: "\(FeatureInspector.figure(found.deceleration)) g")
                .help("How fast the parts were going down as they landed and up as they left, over how long they were on the floor")
            LabeledContent("Floor Pushes up to", value: DynamicReport.force(found.peakForce))
                .help("Most at the moment the parts land: the front of the wave the floor sends up them, ρcAv on a flat face, far more than they are slowed by on average")
            LabeledContent("Leaves at", value: "\(FeatureInspector.figure(max(found.rebound, 0))) m/s")
            if found.energy.x > 0 {
                LabeledContent("Energy Kept", value: DynamicReport.percent((found.energy.y + found.energy.z) / found.energy.x))
                    .help("Of what the parts had as they landed, what they have at the end, moving and strained. The rest is what the damping of the cells' own ringing took")
            }
            shortfall
        case .stress:
            EmptyView()
        }
    }

    /// The largest stress and movement and the least factor of safety: for
    /// random vibration, the stress and safety at three standard
    /// deviations and the movement's RMS.
    @ViewBuilder
    private func worst(sigma: Bool = false) -> some View {
        LabeledContent(sigma ? "Largest von Mises Stress, 3σ" : "Largest von Mises Stress", value: analysis.maxStress.map(StructuralReport.stress) ?? "None")
        if sigma, let rms = analysis.bodies.compactMap(\.rmsStress).max() {
            LabeledContent("Largest, RMS", value: StructuralReport.stress(rms))
        }
        LabeledContent(sigma ? "Largest Displacement, RMS" : "Largest Displacement", value: analysis.maxDisplacement.map(StructuralReport.length) ?? "None")
        if let safety = analysis.minSafety {
            LabeledContent(sigma ? "Least Factor of Safety, 3σ" : "Least Factor of Safety") {
                StructuralReport.safetyLabel(safety, asked: analysis.safetyFactor)
            }
        }
    }

    @ViewBuilder
    private var shortfall: some View {
        if analysis.isOverstressed {
            Label(analysis.shortfallWords, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(.red)
        }
    }
}

// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import SwiftUI

/// What a thermal study found: how warm each part is, where the heat goes,
/// and whether what is put in is what is taken out.
struct ThermalReport: View {
    var analysis: ThermalAnalysis?
    /// The part to report on alone, or nil for the whole study.
    var part: UUID?

    var body: some View {
        if let analysis {
            // For the whole study, whether it is solved, and its coolest
            // and hottest, are at the top of the Inspector while it is
            // open (`StudyResults`). Heat is said of here too, and may be
            // of no study, which opens nothing.
            if !analysis.isSolved {
                if part != nil {
                    Section("Temperatures") {
                        Text(StructuralAnalysis.unsolvedWords).foregroundStyle(.secondary)
                    }
                }
            } else if let problem = analysis.problem {
                if part != nil {
                    Section("Temperatures") {
                        Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
                    }
                }
            } else if let part {
                if let body = analysis.body(part) {
                    Section("Temperature") { figures(body, in: analysis) }
                    flows(analysis, of: .body(part))
                }
            } else {
                if !analysis.bodies.isEmpty || analysis.mediumRange != nil {
                    Section("Temperatures") {
                        ForEach(analysis.bodies) { body in
                            LabeledContent(body.label) {
                                VStack(alignment: .trailing, spacing: 1) {
                                    Text(body.mean.map(Self.degrees) ?? "Not settled")
                                    if let min = body.min, let max = body.max, max - min >= 0.05 {
                                        Text("\(Self.degrees(min)) to \(Self.degrees(max))")
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                        if let medium = analysis.mediumRange {
                            LabeledContent(analysis.convectsFromSurfaces ? "\(analysis.medium.title) Inside" : analysis.medium.title) {
                                VStack(alignment: .trailing, spacing: 1) {
                                    Text(Self.degrees(medium.mean))
                                    Text("\(Self.degrees(medium.min)) to \(Self.degrees(medium.max))")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
                if !analysis.faces.isEmpty {
                    Section("Faces") {
                        ForEach(analysis.faces) { face in
                            LabeledContent(face.label) {
                                VStack(alignment: .trailing, spacing: 1) {
                                    Text(ThermalFaceReport.summary(face))
                                    Text(analysis.body(face.body)?.label ?? "").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
                flows(analysis, of: nil)
                Section("Balance") {
                    LabeledContent("Heat In", value: Self.watts(analysis.powerIn))
                    LabeledContent("Heat Out", value: Self.watts(analysis.powerOut))
                    LabeledContent("Apart By") {
                        Label(
                            analysis.imbalance < 1e-4
                                ? "Less than 0.01%"
                                : (analysis.imbalance * 100).formatted(.number.precision(.significantDigits(1...2))) + "%",
                            systemImage: analysis.isBalanced ? "checkmark.circle" : "exclamationmark.triangle"
                        )
                        .foregroundStyle(analysis.isBalanced ? Color.secondary : Color.orange)
                    }
                    LabeledContent(
                        "Cells",
                        value: "\(analysis.grid.cells.x) × \(analysis.grid.cells.y) × \(analysis.grid.cells.z) of "
                            + OpticsReport.length(analysis.grid.spacing)
                    )
                    LabeledContent("Steps", value: "\(analysis.iterations)")
                    if analysis.radiates { LabeledContent("Passes", value: "\(analysis.passes)") }
                }
            }
            if !analysis.notes.isEmpty || analysis.problem == nil {
                Section {
                    ForEach(analysis.notes, id: \.self) { note in
                        Label(note, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    }
                    if analysis.problem == nil {
                        Text(analysis.convectsFromSurfaces
                            ? (analysis.radiates
                                ? "Conduction through the parts, convection from their surfaces through each one's film, and radiation, each surface seeing what is straight across from it. Air the parts close off is mixed through to one temperature."
                                : "Conduction through the parts and convection from their surfaces through each one's film. Air the parts close off is mixed through to one temperature. Nothing radiates: turn radiation on where parts are hot or dark.")
                            : analysis.radiates
                            ? "Conduction and radiation: nothing flows, and each surface sees only what is straight across from it. In open air, where rising air carries heat too, parts run cooler than this."
                            : "Conduction only: nothing flows and nothing radiates. In open air, where rising air and radiation carry most of the heat, parts run cooler than this.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func figures(_ body: ThermalAnalysis.Body, in analysis: ThermalAnalysis) -> some View {
        if let mean = body.mean, let min = body.min, let max = body.max {
            LabeledContent("Mean", value: Self.degrees(mean))
            LabeledContent("Coolest", value: Self.degrees(min))
            LabeledContent("Warmest", value: Self.degrees(max))
        } else {
            Text("Nothing settles its temperature.").foregroundStyle(.secondary)
        }
        LabeledContent(body.power >= 0 ? "Gives" : "Takes", value: Self.watts(abs(body.power)))
        if let film = body.film {
            LabeledContent("Film", value: "\(FeatureInspector.figure(film)) W/(m²·K)")
        }
        if analysis.radiates {
            LabeledContent("Radiates to the Room", value: Self.watts(body.radiated))
            LabeledContent("Emissivity", value: FeatureInspector.figure(body.emissivity))
        }
        LabeledContent(
            "Conducts",
            value: "\(FeatureInspector.figure(body.conductivity)) W/(m·K)" + (body.material == nil ? " (assumed)" : "")
        )
    }

    /// Where the heat goes: all of it, or what crosses into and out of `end`.
    @ViewBuilder
    private func flows(_ analysis: ThermalAnalysis, of end: ThermalAnalysis.Flow.End?) -> some View {
        let shown = analysis.flows.filter { end == nil || $0.from == end || $0.to == end }
        if !shown.isEmpty {
            Section("Heat Flow") {
                ForEach(Array(shown.enumerated()), id: \.offset) { _, flow in
                    LabeledContent(
                        "\(name(flow.from, in: analysis)) → \(name(flow.to, in: analysis))",
                        value: Self.watts(flow.watts)
                    )
                }
            }
        }
    }

    private func name(_ end: ThermalAnalysis.Flow.End, in analysis: ThermalAnalysis) -> String {
        switch end {
        case let .body(id): analysis.body(id)?.label ?? "A part"
        case .medium: analysis.convectsFromSurfaces ? "\(analysis.medium.title) Inside" : analysis.medium.title
        case .surroundings: analysis.convectsFromSurfaces ? "Room" : "Surroundings"
        }
    }

    static func degrees(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(abs(value) < 1000 ? 1 : 0)).grouping(.never)) + " °C"
    }

    /// A power in whichever of watts, milliwatts or microwatts reads best.
    static func watts(_ value: Double) -> String {
        let size = abs(value)
        let (scaled, unit) = size >= 1 || size == 0 ? (value, "W") : size >= 1e-3 ? (value * 1e3, "mW") : (value * 1e6, "µW")
        return scaled.formatted(.number.precision(.significantDigits(1...3)).grouping(.never)) + " " + unit
    }
}

/// What became of a heat load on some faces.
struct ThermalFaceReport: View {
    var face: ThermalAnalysis.Face

    var body: some View {
        Section("On the Faces") {
            if face.sides == 0 {
                Label("Too small for the cells to find: raise the study's resolution.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            } else {
                LabeledContent("Area", value: "\(FeatureInspector.figure(face.area)) mm²")
                if let mean = face.mean { LabeledContent("Temperature", value: ThermalReport.degrees(mean)) }
                LabeledContent(Self.flowTitle(face), value: ThermalReport.watts(abs(face.watts)))
            }
        }
    }

    static func flowTitle(_ face: ThermalAnalysis.Face) -> String {
        switch face.load {
        case .film: face.watts >= 0 ? "Lost to the Air" : "Taken from the Air"
        case .power, .temperature: face.watts >= 0 ? "Put In" : "Taken Out"
        }
    }

    /// A line for the study's report: how warm, and how much heat.
    static func summary(_ face: ThermalAnalysis.Face) -> String {
        guard face.sides > 0 else { return "Not found" }
        let warmth = face.mean.map(ThermalReport.degrees) ?? "Not settled"
        return "\(warmth) · \(face.watts < 0 ? "−" : "")\(ThermalReport.watts(abs(face.watts)))"
    }
}

/// What the colors mean while parts are drawn by their temperature.
struct ThermalLegend: View {
    var range: ClosedRange<Double>
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = CanvasPalette(scheme)
        VStack(alignment: .leading, spacing: 5) {
            Text("Temperature").font(.system(size: 11, weight: .semibold)).foregroundStyle(palette.ink.opacity(0.7))
            LinearGradient(
                colors: ThermalAnalysis.ramp.map { Color(red: Double($0.x), green: Double($0.y), blue: Double($0.z)) },
                startPoint: .leading, endPoint: .trailing
            )
            .frame(width: 180, height: 10)
            .clipShape(RoundedRectangle(cornerRadius: 3))
            HStack {
                Text(ThermalReport.degrees(range.lowerBound))
                Spacer()
                Text(ThermalReport.degrees(range.upperBound))
            }
            .font(.system(size: 12))
            .foregroundStyle(palette.ink)
            .frame(width: 180)
        }
        .padding(10)
        .background(palette.legend, in: RoundedRectangle(cornerRadius: 9))
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            "Temperature, from \(ThermalReport.degrees(range.lowerBound)) to \(ThermalReport.degrees(range.upperBound))"
        )
    }
}

/// The document's studies, in the history's sidebar under the drawings and
/// renders, each with a small picture of what it found: the light, as the
/// spot it makes on the detector, and each thermal study, as how warm its
/// parts come out. A click selects the study, which the inspector then
/// reports on in full.
/// Which study's section of the sidebar a feature is listed under, if it is
/// one that only a study reads, and builds no solid.
enum StudyGroup: Hashable {
    case light, heat, stress

    init?(of feature: Feature) {
        switch feature.kind {
        case .source, .detector: self = .light
        case .thermal, .heat: self = .heat
        case .structural: self = .stress
        default: return nil
        }
    }

    /// Its section's heading in the sidebar.
    var title: String {
        switch self {
        case .light: "Light"
        case .heat: "Heat"
        case .stress: "Mechanical"
        }
    }

    /// Whether a feature is what its study's results are shown under: the
    /// study itself, or for light, the detector, where it is looked at.
    static func leads(_ feature: Feature) -> Bool {
        switch feature.kind {
        case .thermal, .structural(.study), .detector: true
        default: false
        }
    }
}

/// Some of the rows of a group's studies, between those that what a study
/// found is shown straight under.
enum StudyPiece: Hashable {
    /// Light's rows that what it found is shown after, the detectors', or
    /// the rest.
    case leading(Bool)
    /// The rows after `after`, or from the first, up to and with
    /// `through`, or to the last.
    case span(after: UUID?, through: UUID?)

    /// The row that what a study found is shown under, after the rest.
    var through: UUID? {
        if case let .span(_, through) = self { through } else { nil }
    }

    /// All of the rows, in pieces each ending with one of `under`, in
    /// order, and then the rest.
    static func spans(_ under: [UUID]) -> [StudyPiece] {
        let ends = under.map(Optional.some)
        return zip([nil] + ends, ends + [nil]).map { StudyPiece.span(after: $0, through: $1) }
    }
}

/// The studies, each a section of the sidebar under the model, listing
/// what it reads, picked, hidden, suppressed and deleted as the model's
/// rows are, with what it found under the row it is shown for.
struct StudyRows<Members: View>: View {
    var contents: DocumentContents
    var session: DocumentSession
    /// Whether what the light found is shown, which it is not while the
    /// detector's row it is under is folded away.
    var showsFound: (StudyGroup) -> Bool
    /// The rows of a group's studies that what each found is shown
    /// straight under, in order: each stress study's with something to
    /// show, and the heat study's that is solved, none folded away.
    var previewed: (StudyGroup) -> [UUID]
    /// Some of the rows of a study's features, as the model's rows are
    /// drawn (`StudyPiece`).
    @ViewBuilder var members: (StudyGroup, StudyPiece) -> Members

    var body: some View {
        let groups = Set(contents.features.compactMap(StudyGroup.init(of:)))
        let detector = contents.features.contains { if case .detector = $0.kind { true } else { false } }
        if groups.contains(.light) {
            SidebarSection("Light", session: session) {
                members(.light, .leading(true))
                // With no detector the light is still drawn, and the
                // preview says what to add.
                if showsFound(.light) {
                    found(LightPreview(analysis: session.evaluation.optics), under: detector)
                }
                members(.light, .leading(false))
            }
        }
        if groups.contains(.stress) {
            // Each stress study is an entry, opened to be worked in as a
            // drawing is, with its own fixtures and loads under it
            // (`FeatureList.nested`); what each found is straight under its
            // row: the solved one's as it is now, the others' as they were
            // when last solved.
            SidebarSection("Mechanical", session: session) {
                ForEach(StudyPiece.spans(previewed(.stress)), id: \.self) { piece in
                    members(.stress, piece)
                    if let study = piece.through { found(stressPreview(study), under: true) }
                }
            }
        }
        if groups.contains(.heat) {
            // Each heat study is an entry too, with its heat under it.
            SidebarSection("Heat", session: session) {
                ForEach(StudyPiece.spans(previewed(.heat)), id: \.self) { piece in
                    members(.heat, piece)
                    if piece.through != nil {
                        let analysis = session.evaluation.thermal
                        found(HeatPreview(
                            analysis: analysis, picture: analysis.flatMap { session.studyPictures.pictures[$0.study] },
                            isComing: analysis.map { session.studyPictures.isMaking($0.study) } ?? false
                        ), under: true)
                    }
                }
            }
        }
    }

    /// What the stress study `id` found: where it is the study solved, as
    /// it is now, or what it found last while it is solved again; and
    /// otherwise the picture of what it found when it last was.
    private func stressPreview(_ id: UUID) -> StressPreview {
        let pictures = session.studyPictures
        guard id == contents.stressStudy?.id else {
            return StressPreview(
                picture: pictures.pictures[id], isKept: true, isOld: !pictures.isOfParts(id, in: session.evaluation.model)
            )
        }
        // The build may not have caught up with the study opened.
        let analysis = session.evaluation.structural.flatMap { $0.study == id ? $0 : nil }
        return StressPreview(analysis: analysis, picture: pictures.pictures[id], isComing: pictures.isMaking(id))
    }

    /// What a study found, set in under the row it belongs to; a row of its
    /// own, which picks nothing.
    private func found(_ preview: some View, under row: Bool) -> some View {
        preview
            .padding(.leading, row ? 36 : 4)
            .padding(.bottom, 2)
            .selectionDisabled()
    }
}

/// The light on the detector, small: a map of its intensity, or its spot
/// (`Preference.showsIntensityFirst`).
private struct LightPreview: View {
    var analysis: OpticalAnalysis?
    @AppStorage(Preference.showsIntensityFirst) private var showsIntensityFirst = true

    var body: some View {
        if let analysis {
            if let problem = analysis.problem {
                Text(problem).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            } else if let spot = analysis.spot {
                // How much of the light got there, and how widely it
                // spread, are the detector's to say, in the Inspector.
                if !spot.points.isEmpty {
                    let images = OpticsReport.images(of: spot)
                    Group {
                        // More images than there is room for are a spot
                        // diagram, all on the one picture.
                        if showsIntensityFirst, images.count <= 3 {
                            HStack(spacing: 1) {
                                ForEach(images.indices, id: \.self) { IntensityPreview(spot: images[$0]) }
                            }
                        } else {
                            SpotDiagramView(spot: spot)
                        }
                    }
                    .frame(height: 80)
                    .frame(maxWidth: 140)
                    .clipShape(RoundedRectangle(cornerRadius: 3))
                    .overlay(RoundedRectangle(cornerRadius: 3).stroke(.separator))
                }
            } else {
                Text("Add a detector to see where the light lands.").font(.caption).foregroundStyle(.secondary)
            }
        } else {
            ProgressView().controlSize(.mini)
        }
    }
}

/// How warm the study's parts come out: a picture of them in the colors
/// of their temperatures. The coolest, the hottest and which part is
/// hottest are at the top of the Inspector while it is open
/// (`StudyResults`).
private struct HeatPreview: View {
    var analysis: ThermalAnalysis?
    var picture: CGImage?
    /// Whether the space of its picture is held while the picture is made.
    var isComing = false

    var body: some View {
        if let analysis {
            if analysis.isSolved, StudyPictures.shows(analysis), picture != nil || isComing {
                SidebarPicture(image: picture, aspect: StudyPictures.aspect)
            } else if !analysis.isSolved, let picture {
                // Being solved again: what it found last, until it has
                // found it anew.
                SidebarPicture(image: picture, aspect: StudyPictures.aspect, isWorking: true)
            }
        } else {
            // Being worked out: the space its picture will take.
            SidebarPicture(image: nil, aspect: StudyPictures.aspect, isWorking: true)
        }
    }
}

/// The temperature at a point of a part under the pointer, and where.
struct ThermalProbe: Equatable {
    /// Where the pointer is, in the canvas's coordinates.
    var location: CGPoint
    /// °C.
    var temperature: Double
    /// The part's label, or nil where the point is on the study's slice.
    var part: String?
}

extension ThermalProbe {
    /// The temperature under a point of the canvas while parts are drawn
    /// by theirs: at the first face the camera's ray through it meets, half
    /// a cell inside, which is where the part's own temperature is.
    static func read(
        at point: CGPoint, in size: CGSize, viewpoint: Viewpoint, model: DimensionalModel, evaluation: Evaluation
    ) -> ThermalProbe? {
        guard let analysis = evaluation.thermal, analysis.problem == nil, !viewpoint.showsFinishes,
              evaluation.structural?.isShown != true,
              model.parts.contains(where: { !$0.warmth.isEmpty })
        else { return nil }
        let ray = viewpoint.ray(through: point, in: size, model: model)
        guard let hit = model.firstFace(hitBy: ray),
              model.parts.first(where: { $0.id == hit.partID })?.warmth.isEmpty == false
        else { return nil }
        let surface = SIMD3<Double>(ray.origin + ray.direction * hit.distance)
        let inside = surface + SIMD3<Double>(ray.direction) * analysis.grid.spacing * 0.5
        let index = evaluation.featureIDs[hit.partID].flatMap { id in analysis.bodies.firstIndex { $0.id == id } }
        guard let temperature = analysis.temperature(at: inside, in: index.map { $0 + 1 }) else { return nil }
        return ThermalProbe(location: point, temperature: temperature, part: index.map { analysis.bodies[$0].label })
    }
}

extension DocumentSession {
    /// Follows the pointer with the temperature under it.
    func thermalHover(at point: CGPoint?, in size: CGSize) {
        let probe = point.flatMap { ThermalProbe.read(at: $0, in: size, viewpoint: viewpoint, model: model, evaluation: evaluation) }
        if probe != thermalProbe { thermalProbe = probe }
    }
}

/// The temperature under the pointer, beside it. A view of its own so that
/// only it follows the pointer.
struct ThermalProbeLabel: View {
    var session: DocumentSession

    var body: some View {
        if let probe = session.thermalProbe { ThermalProbeTag(probe: probe) }
    }
}

/// A temperature read off the model, by where it was read.
struct ThermalProbeTag: View {
    var probe: ThermalProbe
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = CanvasPalette(scheme)
        VStack(alignment: .leading, spacing: 1) {
            Text(ThermalReport.degrees(probe.temperature)).font(.system(size: 12, weight: .semibold).monospacedDigit())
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

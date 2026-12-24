// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import SwiftUI
import simd
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Puts text on the pasteboard.
@MainActor
func copyToPasteboard(_ text: String) {
    #if os(macOS)
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
    #else
    UIPasteboard.general.string = text
    #endif
}

/// The unit measurements are shown in, to choose.
struct LengthUnitPicker: View {
    var session: DocumentSession

    var body: some View {
        Picker("Units", selection: Binding(get: { session.lengthUnit }, set: { session.lengthUnit = $0 })) {
            ForEach(LengthUnit.allCases) { unit in
                Text(unit.title).tag(unit)
            }
        }
    }
}

/// What is measured of what is picked: a length, an angle, a distance
/// between two things. Shown whenever there is something to say.
struct MeasureSection: View {
    var session: DocumentSession

    var body: some View {
        if let measurement = session.measurement, !measurement.rows.isEmpty {
            let unit = session.lengthUnit
            Section("Measure") {
                Text(measurement.title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ForEach(measurement.rows) { row in
                    LabeledContent(row.title, value: ModelMeasurement.value(of: row, unit: unit))
                        .textSelection(.enabled)
                }
                if measurement.closest == nil, session.ruler == nil {
                    Text("Shift-click a second item to measure between them.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                HStack {
                    Button("Clear Measurement") { clear() }
                    Spacer()
                    Button("Copy") { copyToPasteboard(measurement.text(unit: unit)) }
                        .help("Put the measurement on the pasteboard as text")
                }
            }
        } else if let problem = session.measureProblem {
            Section("Measure") {
                Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
            }
        } else if session.ruler != nil {
            Section("Measure") {
                Text(session.ruler?.isEmpty == false
                     ? "Click the second face, edge, corner or solid."
                     : "Click two faces, edges, corners or solids. Click twice for a whole solid.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

extension MeasureSection {
    /// Lets go of what is measured, keeping the ruler in hand if it is.
    func clear() {
        if session.ruler != nil { session.ruler = [] }
        session.subSelection = []
        session.selection = []
    }
}

/// The mass, center of mass and inertia of what is selected, or of the
/// whole model with nothing selected, each solid where it stands and of
/// its material.
struct MassSection: View {
    var session: DocumentSession
    @State private var showsInertia = false

    var body: some View {
        let weighed = session.weighedParts
        if !weighed.parts.isEmpty, let weighing = session.massProperties(of: weighed.parts) {
            let properties = weighing.properties, unmade = weighing.unmade
            let unit = session.lengthUnit
            let l = unit.symbol
            let k = unit.millimeters * unit.millimeters
            Section {
                LabeledContent("Mass", value: InspectorMass.text(properties.mass))
                LabeledContent("Volume", value: unit.format(volume: properties.volume))
                LabeledContent("Center of Mass", value: Self.point(properties.center, unit: unit))
                    .textSelection(.enabled)
                Toggle("Show Center of Mass", isOn: Binding(
                    get: { session.showsCenterOfMass }, set: { session.showsCenterOfMass = $0 }
                ))
                DisclosureGroup("Inertia (kg·\(l)²)", isExpanded: $showsInertia) {
                    Text("About the center of mass").font(.caption).foregroundStyle(.secondary)
                    ForEach(MassProperties.components(properties.inertia), id: \.name) { item in
                        LabeledContent(item.name, value: LengthUnit.figure(item.value / k))
                    }
                    Text("About the origin").font(.caption).foregroundStyle(.secondary)
                    ForEach(MassProperties.components(properties.inertiaAboutOrigin), id: \.name) { item in
                        LabeledContent(item.name, value: LengthUnit.figure(item.value / k))
                    }
                    Text("Principal, about the center of mass").font(.caption).foregroundStyle(.secondary)
                    let (moments, axes) = properties.principal
                    ForEach(0..<3, id: \.self) { i in
                        LabeledContent("I\(i + 1)", value: LengthUnit.figure(moments[i] / k))
                        LabeledContent("Axis \(i + 1)", value: Self.direction(axes[i]))
                            .font(.caption)
                    }
                }
                LengthUnitPicker(session: session)
                if unmade > 0 {
                    Text(unmade == weighed.parts.count
                        ? "No material is set, so this is weighed as water, 1000 kg/m³."
                        : "\(unmade) of the solids have no material and are weighed as water.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Button("Copy") { copyToPasteboard(properties.text(unit: unit, title: weighed.title)) }
                    .help("Put the mass properties on the pasteboard as text")
            } header: {
                Text(weighed.title)
            }
        }
    }

    static func point(_ p: SIMD3<Double>, unit: LengthUnit) -> String {
        "(" + [p.x, p.y, p.z].map { LengthUnit.figure((unit.length($0) * 1e4).rounded() / 1e4) }.joined(separator: ", ") + ") " + unit.symbol
    }

    static func direction(_ v: SIMD3<Double>) -> String {
        "(" + [v.x, v.y, v.z].map { $0.formatted(.number.precision(.fractionLength(0...4))) }.joined(separator: ", ") + ")"
    }
}

/// A mass in the unit it reads best in.
enum InspectorMass {
    static func text(_ kilograms: Double) -> String {
        if kilograms >= 1 { return LengthUnit.figure((kilograms * 1000).rounded() / 1000) + " kg" }
        if kilograms >= 1e-3 { return LengthUnit.figure((kilograms * 1e5).rounded() / 100) + " g" }
        return LengthUnit.figure(kilograms * 1e6) + " mg"
    }
}

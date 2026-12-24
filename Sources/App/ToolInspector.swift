// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import SwiftUI

/// The inspector while an extrusion is under way: what it is, Cancel and
/// Done, then its numbers, in the selection's place until it is finished
/// or given up. The arrow on the canvas still pulls it; this is where the
/// rest of it is set, out of the canvas's way. `ExtrudePanel` says the same
/// over the canvas when there is no inspector to say it in.
struct ExtrudeInspector: View {
    var tool: ExtrudeTool
    var failure: String?
    var change: ((inout ExtrudeTool) -> Void) -> Void
    var cancel: () -> Void
    var done: () -> Void

    var body: some View {
        Form {
            // What the tool expects, while the hint is here.
            InspectorHint()
            Section {
                HStack(spacing: 8) {
                    Label(tool.heading, symbol: .pad)
                        .font(.headline)
                        .toolTitle()
                    Spacer(minLength: 8)
                    Button("Cancel", action: cancel)
                        .help("Put the history back as it was (Esc)")
                    Button("Done", action: done)
                        .buttonStyle(.borderedProminent)
                        .disabled(tool.isEmpty || tool.refusal != nil)
                        .help(tool.isEditing
                            ? "Put the change into the history as one step (Return)"
                            : "Add the extrusion to the history as one step (Return)")
                }
            }
            Section("Extrude") {
                LabeledContent("Profile", value: tool.sketchLabel)
                LabeledContent("Regions") {
                    HStack(spacing: 6) {
                        Text(DocumentSession.regionsTitle(chosen: tool.regions.count, of: tool.regionCount))
                        if !tool.regions.isEmpty {
                            Button("Whole Sketch") { change { $0.regions = [] } }
                                .controlSize(.small)
                                .help("Pull every closed region of the sketch")
                        }
                    }
                }
                .help("Click a region of the sketch to pull it alone; Shift-click to add another or take one off.")
                Picker("Extent", selection: Binding(
                    get: { tool.reach }, set: { value in change { $0.reach = value } }
                )) {
                    ForEach(ExtrudeReach.allCases) { Text($0.title).tag($0) }
                }
                .help("Its own distance, or through or up to the body it works on. Pulling the arrow goes back to a distance.")
                if tool.reach == .length {
                    LabeledContent("Distance") {
                        HStack(spacing: 4) {
                            // Takes the document's named values (`valueContext`),
                            // and a calculation that names one is kept, to follow it.
                            NumberField(
                                title: "Distance", value: tool.distanceShown, formula: tool.distanceFormula, places: 3,
                                follows: tool.distanceFormula != nil
                            ) { value, formula in
                                if let value { change { $0.distance = value; $0.distanceFormula = formula } }
                            }
                            .labelsHidden()
                            .multilineTextAlignment(.trailing)
                            .frame(maxWidth: 90)
                            UnitText("mm").foregroundStyle(.secondary)
                            Stepper("Distance", value: Binding(
                                get: { tool.distance },
                                set: { value in change { $0.distance = value; $0.distanceFormula = nil } }
                            ), step: 1)
                            .labelsHidden()
                        }
                    }
                }
                LabeledContent("Taper") {
                    HStack(spacing: 4) {
                        NumberField(
                            title: "Taper", value: tool.taper, unit: "°", formula: tool.taperFormula, places: 3,
                            follows: tool.taperFormula != nil
                        ) { value, formula in
                            if let value { change { $0.setTaper(value, formula: formula) } }
                        }
                        .labelsHidden()
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 90)
                        Text("°").foregroundStyle(.secondary)
                    }
                }
                .disabled(tool.reach.isUpTo)
                .help("How far the sides lean out as they leave the sketch; negative leans them in. Up to a face, the sides are straight.")
                LabeledContent("Start Offset") {
                    HStack(spacing: 4) {
                        NumberField(
                            title: "Start Offset", value: tool.startOffset, formula: tool.startOffsetFormula, places: 3,
                            follows: tool.startOffsetFormula != nil
                        ) { value, formula in
                            if let value { change { $0.setStartOffset(value, formula: formula) } }
                        }
                        .labelsHidden()
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 90)
                        UnitText("mm").foregroundStyle(.secondary)
                    }
                }
                .help(tool.startOffsetHelp + " A face or a plane to start at is picked in the inspector once it is made.")
                Picker("Sides", selection: Binding(
                    get: { tool.sides }, set: { value in change { $0.sides = value } }
                )) {
                    ForEach(ExtrudeSides.allCases) { Text($0.title).tag($0) }
                }
                .help("One way from where it starts, half its distance each way, or a distance of its own each way.")
                if tool.isTwoSided {
                    Picker("Second Extent", selection: Binding(
                        get: { tool.secondReach }, set: { value in change { $0.secondReach = value } }
                    )) {
                        ForEach(ExtrudeReach.second) { Text($0.title).tag($0) }
                    }
                    .help("How far the second side goes: its own distance, or through or up to the body it works on.")
                }
                if tool.showsSecondArrow {
                    LabeledContent("Second Distance") {
                        HStack(spacing: 4) {
                            NumberField(
                                title: "Second Distance", value: tool.secondDistance,
                                formula: tool.secondDistanceFormula, places: 3,
                                follows: tool.secondDistanceFormula != nil
                            ) { value, formula in
                                if let value { change { $0.secondDistance = abs(value); $0.secondDistanceFormula = formula } }
                            }
                            .labelsHidden()
                            .multilineTextAlignment(.trailing)
                            .frame(maxWidth: 90)
                            UnitText("mm").foregroundStyle(.secondary)
                            Stepper("Second Distance", value: Binding(
                                get: { tool.secondDistance },
                                set: { value in change { $0.secondDistance = max(value, 0); $0.secondDistanceFormula = nil } }
                            ), step: 1)
                            .labelsHidden()
                        }
                    }
                    .help("How far it goes the other way from where it starts. Flip Direction swaps the two sides.")
                }
                Button("Flip Direction", systemImage: "arrow.up.arrow.down") {
                    change { $0.distance = -$0.distance }
                }
                .disabled(tool.isEmpty)
            }
            Section("Result") {
                Picker("Result", selection: Binding(
                    get: { tool.result }, set: { value in change { $0.result = value } }
                )) {
                    ForEach(ExtrudeResult.allCases) { result in
                        Label(result.title, symbol: result.symbol).tag(result)
                    }
                }
                if tool.result == .auto {
                    Text(tool.resultTitle).font(.callout).foregroundStyle(.secondary)
                }
            }
            if let failure {
                Section {
                    Label(failure, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
            }
        }
        .formStyle(.grouped)
        .scrollsUnderToolbar()
    }
}

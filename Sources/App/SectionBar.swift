// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import SwiftUI

/// The controls of a section view, over the corner of the canvas: which
/// axis the plane is square to, where along it the plane is, and which side
/// is cut away.
struct SectionBar: View {
    @Binding var section: SectionPlane
    /// The model's extent along an axis.
    var range: (SectionPlane.Axis) -> ClosedRange<Double>
    var onClose: () -> Void
    /// The document's datum planes, which the plane can be put on.
    var datums: [(id: UUID, label: String)] = []
    var onDatum: (UUID) -> Void = { _ in }
    @Environment(\.phoneRoom) private var phone

    var body: some View {
        let extent = range(section.axis)
        Group {
            // On an iPhone upright, in two rows: one is wider than it is.
            if phone == .upright {
                VStack(spacing: 8) {
                    HStack(spacing: 10) {
                        plane
                        Spacer(minLength: 0)
                        ends
                    }
                    HStack(spacing: 10) { place(in: extent) }
                }
                .frame(width: 300)
            } else {
                HStack(spacing: 10) {
                    plane
                    place(in: extent)
                    ends
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
    }

    /// Which axis the plane is square to, or the datum plane it is on.
    @ViewBuilder private var plane: some View {
        Image(symbol: .section)
            .foregroundStyle(.secondary)
            .accessibilityLabel("Section")
        Picker("Axis", selection: axis) {
            ForEach(SectionPlane.Axis.allCases) { axis in
                Text(axis.title).tag(axis)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
        if !datums.isEmpty {
            Menu("Datum", systemImage: "square.on.square.dashed") {
                ForEach(datums, id: \.id) { datum in
                    Button(datum.label) { onDatum(datum.id) }
                }
            }
            .labelStyle(.iconOnly)
            .fixedSize()
            .help("Cut on a datum plane")
        }
    }

    /// Where along the axis the plane is.
    @ViewBuilder private func place(in extent: ClosedRange<Double>) -> some View {
        Slider(value: position(in: extent), in: extent)
            .frame(width: 180)
            .accessibilityLabel("Position")
        NumberField(title: "Position", value: section.position, places: 2) { value, _ in
            if let value { section = SectionPlane(axis: section.axis, position: value, isFlipped: section.isFlipped) }
        }
            .textFieldStyle(.roundedBorder)
            .multilineTextAlignment(.trailing)
            .frame(width: 64)
        UnitText("mm").foregroundStyle(.secondary)
    }

    /// The other side, and the way out.
    @ViewBuilder private var ends: some View {
        Button("Flip", systemImage: "arrow.left.arrow.right") { section = section.flipped }
            .labelStyle(.iconOnly)
            .help("Show the other side")
        Button("Close", systemImage: "xmark") { onClose() }
            .labelStyle(.iconOnly)
            .help("Close the section view")
    }

    /// Changing the axis puts the plane through the middle of the model
    /// along the new one, since a position along the old means nothing there.
    private var axis: Binding<SectionPlane.Axis> {
        Binding(
            get: { section.axis },
            set: { axis in
                let extent = range(axis)
                section = SectionPlane(
                    axis: axis, position: (extent.lowerBound + extent.upperBound) / 2, isFlipped: section.isFlipped
                )
            }
        )
    }

    /// A typed position may lie outside the model; the slider shows the
    /// nearest it can.
    private func position(in extent: ClosedRange<Double>) -> Binding<Double> {
        Binding(
            get: { min(max(section.position, extent.lowerBound), extent.upperBound) },
            set: { section = SectionPlane(axis: section.axis, position: $0, isFlipped: section.isFlipped) }
        )
    }
}

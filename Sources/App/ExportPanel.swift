// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import SwiftUI

/// The Export sidebar, on the right where the inspector is, as Horizontal
/// has it: what the document exports — the model as STEP and as FreeCAD,
/// each drawing as a PDF or what its row chooses, renders as JPEG, bills of materials as CSV — each with a box to turn it on,
/// a small picture of each drawing and render, Export, and the two
/// things the document can do for itself: export as it closes, and keep
/// its exports up to date as it changes.
///
/// Everything chosen here is the document's (`ExportSettings`), saved with
/// it and undone like any other change.
struct ExportPanel: View {
    var contents: DocumentContents
    var session: DocumentSession
    var fileURL: URL?
    /// Changes the export settings, as one undoable step.
    var change: (String, (inout ExportSettings) -> Void) -> Void
    var exportNow: () -> Void
    /// Puts a drawing's sheet on the pasteboard, as a file of one format.
    var copyDrawing: (Drawing, DrawingFormat) -> Void

    private var settings: ExportSettings { contents.exports }
    private var exporter: Exporter { session.exporter }
    private var name: String { fileURL?.deletingPathExtension().lastPathComponent ?? "Untitled" }
    private var plan: ExportPlan { ExportPlan(settings, contents: contents, name: name) }

    var body: some View {
        List {
            Section("Export") {
                HStack(spacing: 10) {
                    // All, where there is more than one thing ticked.
                    Button(plan.jobs.count > 1 ? "Export All" : "Export", action: exportNow)
                        .disabled(plan.jobs.isEmpty || fileURL == nil || exporter.isRunning)
                    status
                    Spacer(minLength: 0)
                }
                Text(destination)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Toggle("Update Exports on Close", isOn: setting(\.updatesOnClose, "Update Exports on Close"))
                Toggle("Keep Exports Updated", isOn: setting(\.keepsUpdated, "Keep Exports Updated"))
                    .help("Exports again a moment after each change, in the background")
            }

            Section("Model") {
                line(.step, "STEP", isOn: setting(\.step, "Export STEP"))
                line(.fcstd, "FreeCAD", note: "Only some features supported", isOn: setting(\.fcstd, "Export FreeCAD"))
                line(.threeMF, "3MF", note: "Triangles for a slicer, each body named and colored.", isOn: setting(\.threeMF, "Export 3MF"))
            }

            Section("Drawings") {
                if contents.drawings.isEmpty {
                    Text("The document has no drawings.").foregroundStyle(.secondary)
                }
                ForEach(contents.drawings) { drawing in
                    let isOn = settings.drawings.contains(drawing.name)
                    VStack(alignment: .leading, spacing: 6) {
                        line(.drawing(drawing.name), drawing.title.isEmpty ? drawing.name : drawing.title, isOn: Binding(
                            get: { isOn },
                            set: { on in
                                change(on ? "Export Drawing" : "Stop Exporting Drawing") { settings in
                                    if on {
                                        settings.drawings.insert(drawing.name)
                                    } else {
                                        // What it was exported as is said
                                        // with its being exported.
                                        settings.drawings.remove(drawing.name)
                                        settings.drawingFormats[drawing.name] = nil
                                    }
                                }
                            }
                        )) {
                            Picker("Format", selection: Binding(
                                get: { settings.format(ofDrawing: drawing.name) },
                                set: { format in
                                    change("Change Drawing Format") { $0.drawingFormats[drawing.name] = format == .pdf ? nil : format }
                                }
                            )) {
                                ForEach(DrawingFormat.allCases) { Text($0.title).tag($0) }
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                            .controlSize(.small)
                            .fixedSize()
                            .disabled(!isOn)
                            .help("What the drawing is exported as")
                        }
                        preview(Exporter.previewKey(drawing: drawing.id), aspect: CGFloat(drawing.sheet.extent.x / drawing.sheet.extent.y))
                    }
                    .contextMenu { DrawingCopyButtons { copyDrawing(drawing, $0) } }
                }
            }

            if !contents.boms.lists.isEmpty {
                Section("Bills of Materials") {
                    ForEach(contents.boms.lists) { bom in
                        line(.bom(bom.name), "\(bom.name) (CSV)", isOn: Binding(
                            get: { settings.boms.contains(bom.name) },
                            set: { on in
                                change(on ? "Export Bill of Materials" : "Stop Exporting Bill of Materials") { settings in
                                    if on { settings.boms.insert(bom.name) } else { settings.boms.remove(bom.name) }
                                }
                            }
                        ))
                    }
                }
            }

            Section("Renders") {
                if settings.renders.isEmpty {
                    Text("The document has no renders.").foregroundStyle(.secondary)
                }
                ForEach(settings.renders) { render in
                    renderRow(render)
                }
            }
        }
        // Below the toolbar, as the Materials list is: a sidebar list run up
        // under it (`scrollsUnderToolbar`) took no margin for it, and its
        // first rows started behind the toolbar.
        #if os(macOS)
        .listStyle(.sidebar)
        #else
        .listStyle(.insetGrouped)
        #endif
    }

    private var destination: String {
        guard fileURL != nil else { return "Save the document to export it." }
        switch plan.jobs.count {
        case 0: return "Choose what to export."
        case 1: return "Writes \(plan.jobs[0].fileName) beside the document."
        default: return "Writes \(plan.jobs.count) files to “\(ExportPlan.plain(name)) Exports”."
        }
    }

    @ViewBuilder
    private var status: some View {
        switch exporter.phase {
        case .idle:
            EmptyView()
        case let .running(done, total, _):
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("\(done + 1) of \(total)…").foregroundStyle(.secondary)
            }
            .font(.callout)
        case let .finished(result):
            HStack(spacing: 6) {
                Image(systemName: result.succeeded ? "checkmark.circle" : "exclamationmark.triangle")
                    .foregroundStyle(result.succeeded ? .green : .orange)
                Text(result.succeeded ? "Exported" : result.failures.first ?? "Nothing exported")
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .help(result.failures.joined(separator: "\n"))
                #if os(macOS)
                if !result.outputs.isEmpty {
                    Button("Show in Finder", systemImage: "folder") {
                        let existing = result.outputs.filter { FileManager.default.fileExists(atPath: $0.path) }
                        NSWorkspace.shared.activateFileViewerSelecting(existing)
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                }
                #endif
            }
            .font(.callout)
        }
    }

    /// One thing exported: its box or switch, what else is set of it, and
    /// Copy and Share at the end.
    private func line(
        _ kind: ExportJob.Kind, _ title: String, note: String? = nil, isOn: Binding<Bool>,
        @ViewBuilder options: () -> some View = { EmptyView() }
    ) -> some View {
        let buttons = ExportHandingButtons(kind: kind, contents: contents, name: name, exporter: exporter)
        let problem = ExportHandingProblem(kind: kind, contents: contents, exporter: exporter)
        let noted = note.map {
            Text($0).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        #if os(macOS)
        // A long name is cut short for what follows it.
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Toggle(isOn: isOn) { Label(title, systemImage: kind.symbol).lineLimit(1) }
                    .help(title)
                Spacer(minLength: 0)
                options()
                buttons
            }
            Group {
                noted
                problem
            }
            // Under the name and not the box; and a sidebar has its text on
            // one line unless told.
            .padding(.leading, 23)
            .lineLimit(nil)
        }
        #else
        // A switch and two buttons to touch leave little of a sidebar's
        // width: a name that does not fit beside them goes over them, as
        // that of a line with more to set always does. And not a `Label`,
        // which puts its icon over the name where it is narrow.
        let options = options()
        let named = HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: kind.symbol).frame(width: 24).accessibilityHidden(true)
            Text(title)
        }
        let controls = HStack(spacing: 6) {
            Toggle(title, isOn: isOn).labelsHidden()
            buttons
        }
        return VStack(alignment: .leading, spacing: 2) {
            ViewThatFits(in: .horizontal) {
                if options is EmptyView {
                    HStack(spacing: 0) {
                        named.lineLimit(1)
                        Spacer(minLength: 8)
                        controls
                    }
                }
                VStack(alignment: .leading, spacing: 0) {
                    named.lineLimit(2)
                    HStack(spacing: 0) {
                        // A menu's own margin is outside the name's edge.
                        options.padding(.leading, 18)
                        Spacer(minLength: 8)
                        controls
                    }
                }
            }
            Group {
                noted
                problem
            }
            .padding(.leading, 30)
        }
        #endif
    }

    /// A render as a drawing is listed: ticked to be exported, with its
    /// small picture. Its view, style and size are set where it is opened,
    /// from the sidebar's Renders.
    private func renderRow(_ render: ExportRender) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            line(.render(render.id), render.title, isOn: Binding(
                get: { render.isEnabled },
                set: { on in
                    change(on ? "Export Render" : "Stop Exporting Render") { settings in
                        guard let index = settings.renders.firstIndex(where: { $0.id == render.id }) else { return }
                        settings.renders[index].isEnabled = on
                    }
                }
            ))
            preview(Exporter.previewKey(render), aspect: render.aspect)
        }
    }

    /// A small picture, or a space of its shape while it is made.
    private func preview(_ key: String, aspect: CGFloat) -> some View {
        Group {
            if let image = exporter.previews[key] {
                Image(decorative: image, scale: 1).resizable().scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(.separator))
            } else {
                Rectangle().fill(.quaternary)
                    .aspectRatio(max(aspect, 0.1), contentMode: .fit)
                    .overlay { if exporter.isMaking(key) { ProgressView().controlSize(.small) } }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: 160)
        .showsPreview(key, of: exporter)
    }

    private func setting(_ path: WritableKeyPath<ExportSettings, Bool>, _ action: String) -> Binding<Bool> {
        Binding(get: { settings[keyPath: path] }, set: { value in change(action) { $0[keyPath: path] = value } })
    }
}

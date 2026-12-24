// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import CoreTransferable
import DimensionalCore
import SwiftUI
import UniformTypeIdentifiers

// One line of the Export sidebar given to another application: copied, or
// through the share sheet. The file is made as it is asked for, by the
// window's `Exporter`.

extension ExportJob {
    /// What kind of file it writes.
    var type: UTType {
        switch kind {
        case .step: .stepModel
        case .fcstd: .freeCADDocument
        case .threeMF: .threeMF
        case .drawing: format.type
        case .render: .jpeg
        case .bom: .commaSeparatedText
        }
    }
}

/// The files made to be copied and shared: each in a folder of its own, so
/// that it goes by its proper name.
enum HandedExports {
    private static let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Handed Exports", isDirectory: true)

    /// Writes a file, and takes away those of a day ago and more. A newer
    /// one may still be on the clipboard, or on its way somewhere.
    static func write(_ data: Data, named name: String) throws -> URL {
        let files = FileManager.default
        let old = (try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey])) ?? []
        for each in old {
            let made = try? each.resourceValues(forKeys: [.creationDateKey]).creationDate
            if let made, made.timeIntervalSinceNow < -86400 { try? files.removeItem(at: each) }
        }
        let own = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: own, withIntermediateDirectories: true)
        let url = own.appendingPathComponent(name)
        try data.write(to: url)
        return url
    }
}

/// An exported file on the clipboard.
@MainActor
enum ExportClipboard {
    /// Goes up each time anything is copied, by any application.
    static var changes: Int {
        #if os(macOS)
        NSPasteboard.general.changeCount
        #else
        UIPasteboard.general.changeCount
        #endif
    }

    /// The file itself, which the Finder, Files and Mail paste under its
    /// name; and what is in it, where an application may paste that: a
    /// sheet or a picture, and the text of a table or an SVG.
    static func put(_ url: URL, as job: ExportJob) async throws {
        let isPasted: Bool = switch job.kind {
        case .step, .fcstd, .threeMF: false
        case .drawing, .render, .bom: true
        }
        let data = isPasted ? try await Task.detached { try Data(contentsOf: url) }.value : nil
        let isText = job.type == .commaSeparatedText || job.type == .svg
        let text = isText ? data.map { String(decoding: $0, as: UTF8.self) } : nil
        #if os(macOS)
        let item = NSPasteboardItem()
        item.setString(url.absoluteString, forType: .fileURL)
        if let data { item.setData(data, forType: NSPasteboard.PasteboardType(job.type.identifier)) }
        if let text { item.setString(text, forType: .string) }
        let board = NSPasteboard.general
        board.clearContents()
        guard board.writeObjects([item]) else { throw Headless.Failure("The clipboard did not take \(job.fileName).") }
        #else
        let provider = NSItemProvider()
        provider.suggestedName = job.fileName
        provider.registerFileRepresentation(forTypeIdentifier: job.type.identifier, fileOptions: [], visibility: .all) { done in
            done(url, false, nil)
            return nil
        }
        if let text { provider.registerObject(text as NSString, visibility: .all) }
        UIPasteboard.general.setItemProviders([provider], localOnly: false, expirationDate: nil)
        #endif
    }
}

/// An export for the share sheet, whose file is made when the sheet asks for it.
struct SharedExport: Transferable {
    var job: ExportJob
    var make: @Sendable () async throws -> URL

    static var transferRepresentation: some TransferRepresentation {
        file(.stepModel)
        file(.freeCADDocument)
        file(.threeMF)
        file(.pdf)
        file(.svg)
        file(.dxf)
        file(.png)
        file(.jpeg)
        file(.commaSeparatedText)
    }

    private static func file(_ type: UTType) -> some TransferRepresentation<SharedExport> {
        FileRepresentation(exportedContentType: type) { SentTransferredFile(try await $0.make()) }
            .suggestedFileName { $0.job.fileName }
            .exportingCondition { $0.job.type == type }
    }
}

/// Copy and Share, at the end of a line of the Export sidebar, whether or
/// not the line is on.
struct ExportHandingButtons: View {
    var kind: ExportJob.Kind
    var contents: DocumentContents
    var name: String
    var exporter: Exporter

    /// Why there is nothing to hand over, where that is known beforehand.
    private var refusal: String? {
        switch kind {
        case .step, .fcstd, .threeMF, .render: contents.hasSolidToExport ? nil : "The document has no solid to export"
        case .drawing, .bom: nil
        }
    }

    var body: some View {
        if let job = ExportPlan.job(kind, settings: contents.exports, contents: contents, name: name) {
            let handing = exporter.handing(kind, in: contents)
            HStack(spacing: 0) {
                Button { exporter.copy(job, of: contents, name: name) } label: {
                    if case .copied = handing {
                        icon("Copied", "checkmark", isBusy: false)
                    } else {
                        icon("Copy \(job.fileName)", "doc.on.doc", isBusy: handing.isCopying)
                    }
                }
                .help(refusal ?? "Copy \(job.fileName)")
                .disabled(handing.isCopying)
                ShareLink(
                    item: SharedExport(job: job) { [exporter, contents, name] in
                        try await exporter.share(job, of: contents, name: name)
                    },
                    preview: SharePreview(job.fileName, image: picture)
                ) {
                    icon("Share \(job.fileName)", "square.and.arrow.up", isBusy: handing.isSharing)
                }
                .help(refusal ?? "Share \(job.fileName)")
            }
            .buttonStyle(.borderless)
            .disabled(refusal != nil)
            .fixedSize()
            #if os(iOS)
            // The space around the last icon goes into the row's margin.
            .padding(.trailing, -12)
            #endif
        }
    }

    /// What the share sheet shows of it: its small picture, or its symbol,
    /// drawn, as a sheet shows a symbol itself white on white.
    private var picture: Image {
        let key: String? = switch kind {
        case let .drawing(name): contents.drawings.first { $0.name == name }.map { Exporter.previewKey(drawing: $0.id) }
        case let .render(id): contents.exports.renders.first { $0.id == id }.map(Exporter.previewKey)
        case .step, .fcstd, .threeMF, .bom: nil
        }
        if let key, let image = exporter.previews[key] { return Image(decorative: image, scale: 1) }
        return Self.drawn(kind.symbol)
    }

    /// Not the main actor's: the share sheet has it drawn on a thread of its own.
    private nonisolated static func drawn(_ symbol: String) -> Image {
        Image(size: CGSize(width: 64, height: 64), opaque: true) { context in
            context.fill(Path(CGRect(x: 0, y: 0, width: 64, height: 64)), with: .color(.white))
            context.draw(Text(Image(systemName: symbol)).font(.system(size: 34)).foregroundStyle(.gray), at: CGPoint(x: 32, y: 32))
        }
    }

    /// A button's picture, or a spinner in its place while the file is made.
    private func icon(_ title: String, _ symbol: String, isBusy: Bool) -> some View {
        Label(title, systemImage: symbol)
            .labelStyle(.iconOnly)
            .opacity(isBusy ? 0 : 1)
            .overlay { if isBusy { ProgressView().controlSize(.small) } }
            #if os(macOS)
            // The Mac does not dim a disabled one in a sidebar.
            .foregroundStyle(refusal == nil ? AnyShapeStyle(.foreground) : AnyShapeStyle(.tertiary))
            .frame(width: 24, height: 20)
            #else
            .frame(width: 44, height: 44)
            #endif
            .contentShape(Rectangle())
    }
}

/// Why a line's export could not be copied or shared, under the line.
struct ExportHandingProblem: View {
    var kind: ExportJob.Kind
    var contents: DocumentContents
    var exporter: Exporter

    var body: some View {
        if case let .failed(why, _)? = exporter.handing(kind, in: contents) {
            Label(why, systemImage: "exclamationmark.triangle")
                .font(.caption)
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

extension ExportJob.Kind {
    var symbol: String {
        switch self {
        case .step: "cube"
        case .fcstd: "cube.transparent"
        case .threeMF: "printer"
        case .drawing: "doc.richtext"
        case .render: "photo"
        case .bom: "list.bullet.rectangle"
        }
    }
}

private extension Exporter.Handing? {
    var isCopying: Bool { if case .copying? = self { true } else { false } }
    var isSharing: Bool { if case .sharing? = self { true } else { false } }
}

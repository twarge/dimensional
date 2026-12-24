// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import AppIntents
import DimensionalCore
import Foundation
import UniformTypeIdentifiers

// What Dimensional does for Shortcuts, for Spotlight's actions and for an
// automation that runs when a file changes: the same things the command
// line does (`Headless`), each taking a document and handing back a file.
// None of them opens a window.

/// A document handed to an action, opened.
private func opened(_ file: IntentFile) throws -> Headless {
    if let url = file.fileURL {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        return try Headless(opening: url)
    }
    // Not a file on disk: what it holds, read as its name says it is.
    let name = URL(fileURLWithPath: file.filename)
    let read = try DocumentContents.open(
        file.data, fileExtension: name.pathExtension, name: name.deletingPathExtension().lastPathComponent
    )
    return Headless(contents: read.contents, name: name.deletingPathExtension().lastPathComponent)
}

private let documentTypes: [UTType] = [.dimensionalDocument] + UTType.importable

struct ExportSTEPIntent: AppIntent {
    static let title: LocalizedStringResource = "Export STEP"
    static let description = IntentDescription(
        "Builds a Dimensional document and writes one of its solids as a STEP file.",
        categoryName: "Export"
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Document", supportedContentTypes: documentTypes)
    var document: IntentFile
    @Parameter(title: "Solid", description: "The solid's name. Not needed when the document has only one.")
    var solid: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Export \(\.$document) as STEP") { \.$solid }
    }

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> {
        var model = try opened(document)
        let data = try await model.step(body: solid)
        return .result(value: IntentFile(data: data, filename: "\(solid ?? model.name).step", type: .stepModel))
    }
}

struct ExportDrawingIntent: AppIntent {
    static let title: LocalizedStringResource = "Export Drawing as PDF"
    static let description = IntentDescription(
        "Builds a Dimensional document and writes a drawing of it, or all of its drawings, as a PDF.",
        categoryName: "Export"
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Document", supportedContentTypes: documentTypes)
    var document: IntentFile
    @Parameter(title: "Drawing", description: "The drawing's title. Without one, every drawing is a page.")
    var drawing: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Export drawings of \(\.$document) as PDF") { \.$drawing }
    }

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> {
        var model = try opened(document)
        let data = try await model.drawingPDF(titled: drawing)
        return .result(value: IntentFile(data: data, filename: "\(drawing ?? model.name).pdf", type: .pdf))
    }
}

enum RenderStyle: String, AppEnum {
    case shaded, visualized, wireframe, xray

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Draw Style"
    static let caseDisplayRepresentations: [RenderStyle: DisplayRepresentation] = [
        .shaded: "Shaded", .visualized: "Visualized", .wireframe: "Wireframe", .xray: "X-Ray",
    ]
}

enum RenderView: String, AppEnum {
    case isometric, front, top, right, rear, bottom, left

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "View"
    static let caseDisplayRepresentations: [RenderView: DisplayRepresentation] = [
        .isometric: "Isometric", .front: "Front", .top: "Top", .right: "Right",
        .rear: "Rear", .bottom: "Bottom", .left: "Left",
    ]
}

struct RenderModelIntent: AppIntent {
    static let title: LocalizedStringResource = "Render Model"
    static let description = IntentDescription(
        "Builds a Dimensional document and makes a picture of the model, fitted to the frame.",
        categoryName: "Export"
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Document", supportedContentTypes: documentTypes)
    var document: IntentFile
    @Parameter(title: "Style", default: .shaded)
    var style: RenderStyle
    @Parameter(title: "View", default: .isometric)
    var view: RenderView
    @Parameter(title: "Width", default: 1600, inclusiveRange: (16, 8192))
    var width: Int
    @Parameter(title: "Height", default: 1200, inclusiveRange: (16, 8192))
    var height: Int
    @Parameter(title: "Dark Background", default: false)
    var dark: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Render \(\.$document)") {
            \.$style
            \.$view
            \.$width
            \.$height
            \.$dark
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> {
        var model = try opened(document)
        var picture = Headless.Picture()
        picture.width = width
        picture.height = height
        picture.style = Viewpoint.DrawStyle(rawValue: style.rawValue) ?? .shaded
        picture.view = ViewPreset(rawValue: view.rawValue) ?? .isometric
        picture.isLight = !dark
        let data = try await model.render(picture)
        return .result(value: IntentFile(data: data, filename: "\(model.name).png", type: .png))
    }
}

struct ExportUSDZIntent: AppIntent {
    static let title: LocalizedStringResource = "Export USDZ"
    static let description = IntentDescription(
        "Builds a Dimensional document and writes the model as a USDZ file, for AR Quick Look and other 3D applications.",
        categoryName: "Export"
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Document", supportedContentTypes: documentTypes)
    var document: IntentFile

    static var parameterSummary: some ParameterSummary {
        Summary("Export \(\.$document) as USDZ")
    }

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> {
        var model = try opened(document)
        let data = try await model.usdz()
        return .result(value: IntentFile(data: data, filename: "\(model.name).usdz", type: .usdz))
    }
}

struct ExportSTLIntent: AppIntent {
    static let title: LocalizedStringResource = "Export STL"
    static let description = IntentDescription(
        "Builds a Dimensional document and writes its solids, or one of them, as an STL file for 3D printing.",
        categoryName: "Export"
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Document", supportedContentTypes: documentTypes)
    var document: IntentFile
    @Parameter(title: "Solid", description: "The solid's name. Without one, every solid is in the file.")
    var solid: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Export \(\.$document) as STL") { \.$solid }
    }

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> {
        var model = try opened(document)
        let data = try await model.stl(body: solid)
        return .result(value: IntentFile(data: data, filename: "\(solid ?? model.name).stl", type: .stl))
    }
}

struct Export3MFIntent: AppIntent {
    static let title: LocalizedStringResource = "Export 3MF"
    static let description = IntentDescription(
        "Builds a Dimensional document and writes its solids, or one of them, as a 3MF file for 3D printing: in millimeters, each body named and in its color.",
        categoryName: "Export"
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Document", supportedContentTypes: documentTypes)
    var document: IntentFile
    @Parameter(title: "Solid", description: "The solid's name. Without one, every solid is in the file.")
    var solid: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Export \(\.$document) as 3MF") { \.$solid }
    }

    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> {
        var model = try opened(document)
        let data = try await model.threeMF(body: solid)
        return .result(value: IntentFile(data: data, filename: "\(solid ?? model.name).3mf", type: .threeMF))
    }
}

struct SetValueIntent: AppIntent {
    static let title: LocalizedStringResource = "Set Named Value"
    static let description = IntentDescription(
        "Gives one of a Dimensional document's named values a new definition, works out everything that follows from it, and saves the document where it is.",
        categoryName: "Edit"
    )
    static let supportedModes: IntentModes = .background

    @Parameter(title: "Document", supportedContentTypes: [.package])
    var document: IntentFile
    @Parameter(title: "Name", description: "The value's name. One of a part's own is the part and the name: Fixture: peg diameter.")
    var name: String
    @Parameter(title: "Value", description: "A quantity or a calculation, as it would be typed: 8 mm, 2 * wall.")
    var value: String

    static var parameterSummary: some ParameterSummary {
        Summary("Set \(\.$name) to \(\.$value) in \(\.$document)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> {
        guard let url = document.fileURL, url.pathExtension.lowercased() == "dimensional" else {
            throw Headless.Failure("Setting a value needs a Dimensional document that is a file, to save it back to.")
        }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        var model = try Headless(opening: url)
        // Nothing saved here has a study's results in it.
        model.studies = .apart
        try await model.set(name, to: value)
        // Saved as a window would save it: what the value moved takes
        // what is held to it along.
        _ = await model.built()
        let files = model.package()
        var failure: Error?
        var coordination: NSError?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &coordination) { target in
            // Only what differs is touched: what else is kept in the package stays.
            do { try DocumentPackage(files: files).update(target) } catch { failure = error }
        }
        if let error = failure ?? coordination { throw error }
        return .result(value: IntentFile(fileURL: url, filename: url.lastPathComponent, type: .dimensionalDocument))
    }
}

struct DimensionalShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ExportSTEPIntent(),
            phrases: ["Export STEP with \(.applicationName)"],
            shortTitle: "Export STEP", systemImageName: "cube"
        )
        AppShortcut(
            intent: ExportDrawingIntent(),
            phrases: ["Export a drawing with \(.applicationName)"],
            shortTitle: "Export Drawing", systemImageName: "doc.richtext"
        )
        AppShortcut(
            intent: RenderModelIntent(),
            phrases: ["Render a model with \(.applicationName)"],
            shortTitle: "Render Model", systemImageName: "photo"
        )
        AppShortcut(
            intent: SetValueIntent(),
            phrases: ["Set a value with \(.applicationName)"],
            shortTitle: "Set Value", systemImageName: "number"
        )
    }
}

// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import os
import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    /// A folder the Finder shows as one file: see `DocumentPackage`.
    nonisolated static let dimensionalDocument = UTType(exportedAs: "com.twarge.app.dimensional.document", conformingTo: .package)
    /// A whole document as one file of Cadmium, `Bracket.cadmium`: all a
    /// package says in one text, what it imports written out inside it.
    /// Opened and saved as it is, as a package is.
    nonisolated static let dimensionalText = UTType(exportedAs: "com.twarge.app.dimensional.text", conformingTo: .plainText)
    nonisolated static let freeCADDocument = UTType(importedAs: "com.twarge.app.dimensional.fcstd", conformingTo: .zip)
    nonisolated static let stepModel = UTType(importedAs: "com.twarge.app.dimensional.step", conformingTo: .text)
    /// A flat drawing for a laser, a waterjet or a CAD program: a sketch's
    /// profile (`SketchExport`).
    nonisolated static let dxf = UTType(filenameExtension: "dxf", conformingTo: .data) ?? UTType(importedAs: "com.autodesk.dxf")

    /// Our declared type for `extension`, plus whatever the system actually
    /// resolves that extension to.
    ///
    /// Declaring a type does not make files use it. Another application may
    /// already own the extension — FreeCAD owns `.FCStd` — and macOS types
    /// real files as *theirs*. Matching only our own declaration then rejects
    /// every document the user has, which shows up as an open panel where
    /// nothing is selectable. Reading dispatches on the file extension, not
    /// the type, so this is safe.
    nonisolated static func readable(_ declared: UTType, extension ext: String) -> [UTType] {
        guard let resolved = UTType(filenameExtension: ext), resolved != declared else {
            return [declared]
        }
        return [declared, resolved]
    }

    /// Everything that can be brought into a document.
    nonisolated static var importable: [UTType] {
        [.dimensionalText] + readable(.freeCADDocument, extension: "fcstd")
            + readable(.stepModel, extension: "step") + readable(.stepModel, extension: "stp")
            + [.stl, .objModel] + readable(.threeMF, extension: "3mf")
    }
}

/// One window per document. A document is a history of features; springrep
/// builds it, and RealityKit draws what it builds.
struct DimensionalApp: App {
    #if DEBUG && os(macOS)
    @NSApplicationDelegateAdaptor(SnapshotLauncher.self) private var snapshotLauncher
    #endif

    init() {
        // A screenshot's settings are its launch arguments alone.
        if !ScreenshotMode.isOn { CloudSettings.shared.start() }
        #if os(macOS)
        // Nor is its appearance the setting's: a screenshot says its own.
        if !ScreenshotMode.isOn { AppAppearance.start() }
        AgentAccess.start()
        OpenDocuments.start()
        DemoDocument.offerInOpenPanel()
        #endif
    }

    var body: some Scene {
        DocumentGroup { document in
            DocumentWindow(document: document)
                #if os(macOS)
                .task(id: document.fileURL) {
                    if let url = document.fileURL { ImportedDocument.detach(from: url) }
                    // For an agent to find, by `documents` (MCPAccess.swift).
                    OpenDocuments.note()
                }
                .onDisappear { OpenDocuments.note() }
                #endif
                .task(id: document.fileURL) { document.watchPackage() }
        } makeDocument: { configuration, context in
            let document = DimensionalDocument(configuration: configuration)
            #if os(iOS)
            // Made for the first screen's Open Demo Document: the save that
            // makes its file writes these, and it is then opened from there.
            if context.creationSource == DemoDocument.source { document.contents = try DemoDocument.contents() }
            #endif
            return document
        }
        // Room for the history, the canvas and the inspector side by side.
        .defaultSize(width: 1280, height: 800)
        .commands {
            SidebarCommands()
            InspectorCommands()
            ViewMenuCommands()
            ModelMenuCommands()
            ToolsMenuCommands()
            DocumentWindowCommands()
            DemoDocumentCommands()
            AboutCommands()
        }
        #if os(macOS)
        Settings { AppSettings() }
        #endif
        #if os(iOS)
        // It looks as the launch screen the system draws when none is
        // declared. But without one declared, the system wraps each open
        // document in a navigation bar of its own, over the split view's:
        // two bars, each with a Back and the title. With one, the split
        // view's bar is the document's (see `documentBars(isNarrow:)`).
        DocumentGroupLaunchScene("Dimensional") {
            NewDocumentButton("Create Document")
            NewDocumentButton("Open Demo Document", source: DemoDocument.source)
        }
        #endif
        // About Dimensional, with the licenses of what it is built on.
        AboutScenes()
    }
}

#if os(macOS)
/// An import opens as a document of its own, not as the file it came from.
///
/// The document group opens a FreeCAD or STEP file as it would one of its
/// own, and from then on takes the file to be the document: a save, the
/// automatic kind included, writes a Dimensional package where the original
/// was. So as soon as such a window is up, the document is cut loose from
/// the file. It becomes untitled, named after what it was read from and
/// marked as changed, and the first save asks where it should go.
enum ImportedDocument {
    /// Whether a file is one that is translated rather than opened.
    static func isImport(_ url: URL) -> Bool {
        url.pathExtension.lowercased() != "dimensional"
    }

    @MainActor
    static func detach(from url: URL) {
        guard isImport(url) else { return }
        let path = url.standardizedFileURL.path
        for document in NSDocumentController.shared.documents
        where document.fileURL?.standardizedFileURL.path == path {
            document.fileURL = nil
            document.fileType = UTType.dimensionalDocument.identifier
            document.fileModificationDate = nil
            document.displayName = url.deletingPathExtension().lastPathComponent
            // Not saved anywhere yet, so closing it asks.
            document.updateChangeCount(.changeDone)
            Trace.log.info("\(url.lastPathComponent, privacy: .public) opened as a new document")
        }
    }
}
#endif

/// What the app keeps between launches, by the name it is stored under.
enum Preference {
    /// Whether the names beside the rails' buttons hide until the pointer
    /// is over a rail.
    static let hidesRailNames = "hidesRailNames"
    /// Whether, hidden, they stay hidden under the pointer as well: the
    /// buttons alone, each still saying what it is when hovered over.
    static let neverShowsRailNames = "neverShowsRailNames"
    /// Whether the buttons themselves are out of sight until the pointer
    /// is where they are.
    static let hidesRails = "hidesRails"
    /// Whether the crumb over the canvas that says where the work is (the
    /// part worked in, the body made active, the sketch open) is drawn:
    /// View ▸ Breadcrumbs. On until it is turned off. The bar that says a
    /// body or part is isolated is drawn either way.
    static let showsCrumb = "showsCrumb"
    /// Whether opening a sketch cuts the model open at the sketch's plane,
    /// so that what is in front of it does not hide what is drawn. On
    /// until it is turned off.
    static let sketchSection = "sketchSection"
    /// Whether a drag on the canvas draws a lasso round what it selects,
    /// rather than a rectangle. A rectangle until it is changed.
    static let selectsWithLasso = "selectsWithLasso"
    /// How far the view cube has been dragged from the top right corner of
    /// the canvas, leftward and down, in points. In the corner until it is
    /// dragged.
    static let viewCubeLeft = "viewCubeLeft"
    static let viewCubeDown = "viewCubeDown"

    /// How long the view takes to come round when it moves by itself — a
    /// turn from the view cube, the glide to a new sketch, squaring to
    /// one — as a multiple of the shortest that still reads as a move
    /// (`DocumentSession.turnDuration`). None at all, at the quick end, is
    /// at once. Two and a half times until it is changed.
    static let transitionPace = "transitionPace"

    /// Whether Visualized is ray traced as it is worked in, on a machine
    /// whose graphics can (see `LiveRayTracer`). On until it is turned off.
    static let tracesRays = "tracesRays"

    /// How dim the rest of the model is behind a sketch being edited, from
    /// 0, as it is with no sketch open, to 1, all but gone. Set from the
    /// sketch's own rail (`SketchDimmingControl`); three quarters until it
    /// is changed, which is as far as a sketch always took it.
    static let sketchDimming = "sketchDimming"
    static let defaultSketchDimming = 0.75

    /// `dimming` as a share of how far a sketch fades the model by
    /// default, which is what the canvas is told (`Appearance.fade`): 1
    /// at the default, and a third as much again at the most.
    static func sketchFadeShare(_ dimming: Double) -> Float {
        Float(min(1, max(0, dimming)) / defaultSketchDimming)
    }

    /// The size of the steps a handle of the gizmo slides by, in
    /// millimeters, and of those it turns by, in degrees, as `StepSize`
    /// keeps one: zero for the size that suits the view, and for 5°; less
    /// than zero for none. Set from Drag Steps on the rail, which is
    /// there while the gizmo is (`GizmoStepsControl`).
    static let moveStep = "gizmoMoveStep"
    static let turnStep = "gizmoTurnStep"

    /// How much detail a big model loses while the view turns
    /// (`MotionDetail`): Settings ▸ General. Medium until it is changed.
    static let motionDetail = MotionDetail.key

    /// Whether the app is light or dark, or as the system is
    /// (`AppAppearance`): Settings ▸ General. The system's until it is
    /// changed.
    static let appearance = AppAppearance.key

    /// The unit a new document is in (`LengthUnit`'s symbol): Settings ▸
    /// General. Millimeters until it is changed. A document keeps its own
    /// unit, in its text; this is only where a new one starts.
    static let newDocumentUnit = "NewDocumentLengthUnit"

    static var newDocumentLengthUnit: LengthUnit {
        UserDefaults.standard.string(forKey: newDocumentUnit).flatMap(LengthUnit.init(rawValue:)) ?? .millimeter
    }

    /// Whether Claude, Codex and other agents may use Dimensional through
    /// its MCP server, `Dimensional mcp` (`AgentAccess`). On until it is
    /// turned off.
    static let agentAccess = "agentAccess"

    /// Whether a part pressed on the canvas is taken hold of and dragged,
    /// and whether one dragged lines up with what it is near: the Drag
    /// Parts and Snap tiles on the right rail. Drag Parts is on until
    /// turned off (`isOn`), and Snap is off until turned on.
    static let dragsParts = "dragsParts"
    static let snapsParts = "snapsParts"

    /// How much more or less than is worked out a picture of the light on
    /// a detector is smoothed (`IntensityMap`): 1 is as worked out.
    static let intensitySmoothing = "intensitySmoothing"

    /// Whether what a study of light found is shown first as a map of its
    /// intensity, in the sidebar and at the top of what the Inspector says
    /// of it, rather than as a spot diagram: Settings ▸ General. On until it
    /// is turned off.
    static let showsIntensityFirst = "showsIntensityFirst"

    /// What `key`, one of the switches that are on until turned off, says
    /// now.
    static func isOn(_ key: String) -> Bool {
        UserDefaults.standard.object(forKey: key) == nil || UserDefaults.standard.bool(forKey: key)
    }
    static let defaultTransitionPace = 2.5
    static let transitionPaces: ClosedRange<Double> = 0...5

    /// What `transitionPace` says now.
    static var transitionPaceNow: Double {
        guard UserDefaults.standard.object(forKey: transitionPace) != nil else { return defaultTransitionPace }
        let pace = UserDefaults.standard.double(forKey: transitionPace)
        return min(transitionPaces.upperBound, max(transitionPaces.lowerBound, pace))
    }

    /// What `sketchSection` says now.
    static var sketchSectionIsOn: Bool {
        // Read as `bool(forKey:)` reads it, which takes "NO" given on the
        // command line as well as a switch's false.
        UserDefaults.standard.object(forKey: sketchSection) == nil || UserDefaults.standard.bool(forKey: sketchSection)
    }
}

#if os(macOS)
/// The Settings window: General, and Agents (`AgentSettings`), which is
/// the Mac's only.
struct AppSettings: View {
    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") {
                GeneralSettings()
                    .frame(width: 460)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Tab("Agents", systemImage: "sparkles") {
                AgentSettings()
                    .frame(width: 460)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
#endif

/// Settings ▸ General.
struct GeneralSettings: View {
    @AppStorage(Preference.hidesRailNames) private var hidesRailNames = true
    @AppStorage(Preference.neverShowsRailNames) private var neverShowsRailNames = false
    @AppStorage(Preference.hidesRails) private var hidesRails = false
    @AppStorage(Preference.sketchSection) private var sketchSection = true
    @AppStorage(Preference.transitionPace) private var transitionPace = Preference.defaultTransitionPace
    @AppStorage(Preference.motionDetail) private var motionDetail = MotionDetail.standard
    @AppStorage(Preference.showsIntensityFirst) private var showsIntensityFirst = true
    @AppStorage(Preference.transparentToolbar) private var transparentToolbar = true
    @AppStorage(Preference.distractionFree) private var distractionFree = false
    @AppStorage(Preference.distractionFreeHidesPanels) private var distractionFreeHidesPanels = true
    @AppStorage(Preference.appearance) private var appearance = AppAppearance.system
    @AppStorage(Preference.newDocumentUnit) private var newDocumentUnit = LengthUnit.millimeter

    var body: some View {
        Form {
            Section {
                Picker("Appearance", selection: $appearance) {
                    ForEach(AppAppearance.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            Section("New Documents") {
                Picker("Units", selection: $newDocumentUnit) {
                    ForEach(LengthUnit.allCases) { Text($0.title).tag($0) }
                }
                .help("The unit a new document starts in. Each document keeps its own, set where the inspector shows the document")
            }
            Section("Window") {
                Toggle("Transparent toolbar", isOn: $transparentToolbar)
                Toggle("Distraction-free mode", isOn: $distractionFree)
                Toggle("Hide sidebars in distraction-free mode", isOn: $distractionFreeHidesPanels)
            }
            Section("Canvas") {
                // An iPhone has no pointer to bring them back.
                if !isPhone { Toggle("Hide the tool buttons until hovered", isOn: $hidesRails) }
                Toggle("Hide the tool button names", isOn: $hidesRailNames)
                if !isPhone {
                    Toggle("Keep them hidden under the pointer too", isOn: $neverShowsRailNames)
                        .disabled(!hidesRailNames)
                }
                Toggle("Cut the model open at a sketch's plane", isOn: $sketchSection)
                LabeledContent("View transitions") {
                    Slider(value: $transitionPace, in: Preference.transitionPaces) {
                        Text("View transitions")
                    } minimumValueLabel: {
                        Text("Instant")
                    } maximumValueLabel: {
                        Text("Slow")
                    }
                    .labelsHidden()
                }
                Picker("Detail while the view moves", selection: $motionDetail) {
                    ForEach(MotionDetail.allCases) { Text($0.title).tag($0) }
                }
            }
            Section("Optical Studies") {
                Toggle("Show light as an intensity map", isOn: $showsIntensityFirst)
                    .help("The picture in the sidebar is a color map of how bright the light on the detector is, and the Inspector shows it first. Off, both start with the spot diagram")
            }
        }
        .formStyle(.grouped)
    }
}

/// A Dimensional document on disk: a package holding the history as text and the
/// files it imports.
///
/// A document is a package, or one file of Cadmium that says all a package
/// does (`Bracket.cadmium`): either is opened and saved as it is, and Save
/// As makes one of the other. It also opens what it can translate — a
/// FreeCAD document, a STEP file — but only ever writes its own two forms,
/// so the first save of an import asks where to put the Dimensional
/// document rather than writing over the original.
///
/// The window edits `contents`, a value, and registers each edit with the
/// undo manager itself (`DocumentView.edit`); that registration is also what
/// tells the document group there is something to save.
@MainActor @Observable
final class DimensionalDocument: Document {
    nonisolated static let readableContentTypes: [UTType] = [.dimensionalDocument] + UTType.importable
    nonisolated static let writableContentTypes: [UTType] = [.dimensionalDocument, .dimensionalText]

    var contents = DocumentContents()
    /// What an import said about each object, for the window to show once.
    var report: [FCStdImport.Entry] = []
    var importSummary: String?
    /// Where the document is, as the document group knows it; none for a
    /// document made outside a group.
    @ObservationIgnored private let configuration: URLDocumentConfiguration?
    /// The package's files as this document last read or wrote them.
    @ObservationIgnored private var onDisk = PackageOnDisk()
    /// The history as last read or handed over to be saved.
    @ObservationIgnored private var saved = DocumentContents()
    @ObservationIgnored private var watcher: PackageWatcher?
    /// Whether the package changed on disk under edits that are not saved,
    /// which is for whoever is at the window to settle.
    var isInConflict = false
    /// Why the package on disk is no longer this one's to save over: a
    /// newer Dimensional wrote a file of it. Said once by the window.
    var newerOnDisk: String?
    /// Writes in the answer after each `=>` of the values as the window has
    /// them, for saving: the values are kept as Calcium keeps a document,
    /// answers and all, and what the model measures is the window's to know.
    /// Without a window, the values are saved as they are.
    @ObservationIgnored var answering: (@MainActor (DocumentContents) -> DocumentContents)?
    /// The model whose meshes to keep for `contents`, drawn the next time
    /// it opens until it is built: the window's, when it is that of what is
    /// saved (`DocumentSession.modelToKeep`). See `MeshCache`.
    @ObservationIgnored var keeping: (@MainActor (DocumentContents) -> DimensionalModel?)?
    /// The meshes kept from its last build, when they are of what the
    /// package now holds: for the window to draw until its first build.
    @ObservationIgnored private(set) var kept: DimensionalModel?

    /// The kept meshes, once: they are wanted only at the first build.
    func takeKept() -> DimensionalModel? {
        defer { kept = nil }
        return kept
    }

    /// The file the document is saved in, once it is in one.
    var fileURL: URL? { configuration?.fileURL }

    /// False from when the document group makes the document for a file
    /// until that file's contents arrive in `apply`. The window is asked for
    /// before the read finishes, and until then there is nothing to show or
    /// to change, and nothing that may be saved.
    private(set) var isLoaded: Bool

    init(configuration: URLDocumentConfiguration? = nil) {
        self.configuration = configuration
        isLoaded = configuration?.fileURL == nil
        // A new document of the app's own starts in the unit Settings says.
        if configuration != nil, configuration?.fileURL == nil { contents.setLengthUnit(Preference.newDocumentLengthUnit) }
    }

    isolated deinit {
        watcher?.stop()
    }

    /// A document as it goes to and from disk: read and laid out as files
    /// off the main actor, taken up and handed over on it.
    struct Snapshot: Sendable {
        var contents = DocumentContents()
        var report: [FCStdImport.Entry] = []
        var importSummary: String?
        var onDisk = PackageOnDisk()
        /// Read: the meshes kept for its files, if there are any.
        var kept: DimensionalModel?
        /// To write: the model whose meshes to keep, if there is one.
        var keeping: DimensionalModel?
    }

    nonisolated func reader(configuration: sending ReadConfiguration) -> sending FileWrapperDocumentReader<Snapshot> {
        FileWrapperDocumentReader(configuration) { file in try Snapshot(reading: file) }
    }

    func apply(snapshot: sending Snapshot, previous: sending Snapshot?) async throws {
        kept = snapshot.kept
        contents = snapshot.contents
        report = snapshot.report
        importSummary = snapshot.importSummary
        onDisk = snapshot.onDisk
        saved = snapshot.contents
        isInConflict = false
        isLoaded = true
    }

    nonisolated func writer(configuration: sending WriteConfiguration) -> sending PackageWriter {
        PackageWriter(isOneFile: configuration.contentType.conforms(to: .dimensionalText))
    }

    func snapshot(contentType: UTType) async throws -> sending Snapshot {
        if !isLoaded {
            // A file that is already there and has not been read yet is an
            // existing document still opening: saving now would write an
            // empty document over it. A file that is not there yet is how
            // iOS makes a new document, and this is the save that fills it.
            if let fileURL, FileManager.default.fileExists(atPath: fileURL.path) {
                throw CocoaError(.fileWriteUnknown, userInfo: [
                    NSLocalizedFailureReasonErrorKey: "The document has not finished opening.",
                ])
            }
            isLoaded = true
        }
        // Whatever led here — a save, an autosave, Save Anyway — a file a
        // newer Dimensional wrote is not written over.
        if let fileURL, let newer = Self.newer(at: fileURL) {
            throw CocoaError(.fileWriteNoPermission, userInfo: [
                NSLocalizedFailureReasonErrorKey: newer.localizedDescription + " Nothing is saved over it.",
            ])
        }
        saved = contents
        return Snapshot(
            contents: answering?(contents) ?? contents, report: report, importSummary: importSummary, onDisk: onDisk,
            keeping: keeping?(contents)
        )
    }
}

/// What a document knows its package to hold, which is what tells a change
/// made to the package from outside from the document's own saving: see
/// `KnownPackage`. The reader and the writer, off the main actor, say what
/// they read and wrote; the document, on it, asks.
final class PackageOnDisk: Sendable {
    private let held = OSAllocatedUnfairLock(initialState: KnownPackage())

    /// What the package held when it was last read, or last seen to hold
    /// what was written. None until the document is in a package.
    var files: [String: Data]? {
        get { held.withLock { $0.files } }
        set { held.withLock { $0 = KnownPackage(files: newValue) } }
    }

    /// What the document last read or wrote, in the package yet or not.
    var latest: [String: Data]? { held.withLock { $0.latest } }

    /// The writer's: `files` are written, and are not the package's until
    /// the document group puts what was written in its place.
    func wrote(_ files: [String: Data]) {
        held.withLock { $0.wrote(files) }
    }

    /// Whether `found`, which the package holds now, is what the document
    /// read or has written since.
    func knows(_ found: [String: Data]) -> Bool {
        held.withLock { $0.knows(found) }
    }

    /// What of a package is the document: nothing hidden, and nothing
    /// someone has put beside the model that it does not read.
    static func document(_ files: [String: Data]) -> [String: Data] {
        DocumentPackage.document(files)
    }
}

// MARK: Changes from outside

extension DimensionalDocument {
    /// Watches the package the document is in, from now on. A `git pull`
    /// where it is kept, or `model.cadmium` saved from an editor, is then taken
    /// up as it happens: see `packageChanged`.
    func watchPackage() {
        watcher?.stop()
        watcher = nil
        guard let url = fileURL, url.pathExtension.lowercased() == "dimensional" else { return }
        watcher = PackageWatcher(url) { [weak self] in await self?.packageChanged() }
    }

    /// Something in the package changed. If it is not what this document
    /// wrote, and it is a document that can be read, then what is on disk
    /// replaces what is open — unless there are edits here that are not
    /// saved, and then it is asked which to keep.
    func packageChanged() async {
        guard let url = fileURL, onDisk.latest != nil else { return }
        let looked = await Self.look(at: url, knowing: onDisk)
        guard fileURL == url else { return }
        switch looked {
        case .unsettled:
            break
        case let .asKnown(dated):
            newerOnDisk = nil
            noteDate(dated, of: url)
        case let .newer(newer):
            Trace.log.info("\(url.lastPathComponent, privacy: .public) was changed by a newer Dimensional")
            newerOnDisk = newer.localizedDescription + " This window saves nothing over it."
        case let .changed(found):
            newerOnDisk = nil
            Trace.log.info("\(url.lastPathComponent, privacy: .public) changed on disk")
            if hasUnsavedEdits {
                noteConflict()
            } else {
                // The study open here, and where it is looked at from, stay as
                // they are: they are no edit, and the disk has whichever was
                // open when it was last saved.
                let shown = contents
                revertToDisk(found)
                if contents == found.contents { contents = contents.studiesShown(as: shown) }
            }
        }
    }

    /// What a look at the package finds.
    private enum Look: Sendable {
        /// What the document read or has written since, in a package
        /// dated so when it was looked at.
        case asKnown(dated: Date?)
        /// Something else, which reads as a document.
        case changed(Snapshot)
        /// Something a newer Dimensional wrote, which is not read.
        case newer(NewerCadmium)
        /// Nothing to go by: it cannot be read as a document, as in the
        /// middle of a checkout, or it is still changing. The end of
        /// either is another change.
        case unsettled
    }

    /// Looks at the package at `url` for what it holds of the document,
    /// beside what `known` has the document read and written.
    ///
    /// The document's own saving is told by what was written, not by when:
    /// the package is stirred at any time, and a save is on its way into
    /// it for a while after it is written (`KnownPackage`).
    @concurrent
    private static func look(at url: URL, knowing known: PackageOnDisk) async -> Look {
        // The date first: whatever changes after it is in what is read,
        // or gives the package another date.
        let dated = modified(url)
        guard let files = try? DocumentPackage(directory: url).files else { return .unsettled }
        guard !known.knows(files) else { return .asKnown(dated: dated) }
        // Read while a save was put in its place, or a checkout was half
        // way, it is some of each: it is taken up once it stands still.
        try? await Task.sleep(for: .milliseconds(200))
        guard let again = try? DocumentPackage(directory: url).files,
              PackageOnDisk.document(again) == PackageOnDisk.document(files), !known.knows(again) else { return .unsettled }
        do {
            try Cadmium.refuseNewer(again)
        } catch let newer as NewerCadmium {
            return .newer(newer)
        } catch {}
        guard let found = snapshot(of: again) else { return .unsettled }
        return .changed(found)
    }

    /// What says the document at `url` was written by a newer Dimensional,
    /// if it was.
    private nonisolated static func newer(at url: URL) -> NewerCadmium? {
        do {
            try Cadmium.refuseNewer(at: url)
        } catch let newer as NewerCadmium {
            return newer
        } catch {}
        return nil
    }

    /// A package's files as a document read from disk, if they are one.
    private nonisolated static func snapshot(of files: [String: Data]) -> Snapshot? {
        guard let contents = try? DocumentPackage(files: files).contents() else { return nil }
        let onDisk = PackageOnDisk()
        onDisk.files = files
        return Snapshot(contents: contents, onDisk: onDisk)
    }

    /// The package at `url` as it is, if it can be read as a document.
    @concurrent
    private static func package(at url: URL) async -> Snapshot? {
        (try? DocumentPackage(directory: url).files).flatMap(snapshot(of:))
    }

    /// The package changed and the document in it did not: a file was put
    /// beside the model, or taken away, a hidden one included. That gives
    /// the package a new date, and AppKit saves nothing over a date it
    /// does not know: it asks instead, with the sheet `noteConflict` keeps
    /// from coming up, about a change there is nothing to ask about. So
    /// it is told the date. Only while the package still has it, so that
    /// a date from before a save was put in the package's place is not
    /// told after it.
    private func noteDate(_ date: Date?, of url: URL) {
        #if os(macOS)
        guard !isInConflict, let date, let document = platformDocument,
              document.fileModificationDate != date, Self.modified(url) == date else { return }
        document.fileModificationDate = date
        Trace.log.debug("\(url.lastPathComponent, privacy: .public) has a new date, and the document is as it was")
        #endif
    }

    /// Whether the history here differs from what was last saved, for a
    /// change from outside to be asked about. Which study is open and
    /// where it is looked at from are left out: they mark the window
    /// changed, and are saved by themselves, but a pull or an agent's
    /// edit is no conflict with them, and they stay as they are here.
    private var hasUnsavedEdits: Bool {
        contents.studiesShown(as: saved) != saved
    }

    /// Says there is something to save that no step of Undo's made: where
    /// a study is looked at from (`DocumentView.keepStudyView`). A step of
    /// Undo's tells the document group by being registered; this has none,
    /// so the document the platform keeps is told itself. Where that one
    /// is not to be found — a document not yet saved anywhere — the change
    /// goes out with the next save of anything else.
    func noteChange() {
        // While the file's own changes are in question nothing is to be
        // saved over it (`noteConflict`).
        guard !isInConflict else { return }
        #if os(macOS)
        platformDocument?.updateChangeCount(.changeDone)
        #else
        guard let path = fileURL?.standardizedFileURL.path else { return }
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            var waiting = scene.windows.compactMap(\.rootViewController)
            while let controller = waiting.popLast() {
                if let host = controller as? UIDocumentViewController, let document = host.document,
                   document.fileURL.standardizedFileURL.path == path {
                    document.updateChangeCount(.done)
                    return
                }
                waiting += controller.children
                if let presented = controller.presentedViewController { waiting.append(presented) }
            }
        }
        #endif
    }

    #if os(macOS)
    /// The document as AppKit keeps it, which is where the standard
    /// behavior of a document lives.
    private var platformDocument: NSDocument? {
        guard let path = fileURL?.standardizedFileURL.path else { return nil }
        return NSDocumentController.shared.documents.first { $0.fileURL?.standardizedFileURL.path == path }
    }
    #endif

    /// With nothing unsaved here, what is on disk is the document.
    private func revertToDisk(_ found: Snapshot) {
        isInConflict = false
        #if os(macOS)
        // As Revert To Saved does it, so that everything that goes with a
        // document — its undo, its dates, whether it has changes — follows.
        if let document = platformDocument, let url = document.fileURL, let type = document.fileType {
            do {
                try document.revert(toContentsOf: url, ofType: type)
                return
            } catch {
                Trace.log.error("could not revert: \(error.localizedDescription, privacy: .public)")
            }
        }
        #endif
        contents = found.contents
        report = []
        importSummary = nil
        onDisk = found.onDisk
        saved = found.contents
    }

    /// With edits here that are not saved, neither side is thrown away
    /// without asking: the window asks, Save Anyway or Revert, as a
    /// document's window does.
    ///
    /// AppKit has a sheet of its own for this, which it puts up when it
    /// goes to save and finds the file's date is not the one it knows. It
    /// is kept from coming up: its Revert first saves the edits as a
    /// version, and a document of the `Document` protocol hangs there, the
    /// main thread waiting on itself (the 27.2 SDK). So AppKit is told the
    /// date, and that there is nothing to save, until the question is
    /// answered; otherwise it would save the edits over what is on disk
    /// while the question was still up.
    private func noteConflict() {
        #if os(macOS)
        if let document = platformDocument {
            document.fileModificationDate = Self.modified(document.fileURL)
            document.updateChangeCount(.changeCleared)
        }
        #endif
        isInConflict = true
    }

    private nonisolated static func modified(_ url: URL?) -> Date? {
        try? url?.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }

    /// Revert: the edits here are dropped for what is on disk.
    func resolveConflictByReverting() async {
        isInConflict = false
        guard let url = fileURL, let found = await Self.package(at: url) else { return }
        revertToDisk(found)
    }

    /// Save Anyway: the edits here are written over what is on disk.
    func resolveConflictBySaving() {
        isInConflict = false
        #if os(macOS)
        if let document = platformDocument, let url = document.fileURL, let type = document.fileType {
            document.fileModificationDate = Self.modified(url)
            document.save(to: url, ofType: type, for: .saveOperation) { error in
                if let error { Trace.log.error("could not save: \(error.localizedDescription, privacy: .public)") }
            }
            return
        }
        #endif
        // Where the saving is not ours to start, what is on disk is known
        // now and not asked about again, and the next save writes over it.
        if let url = fileURL, let files = try? DocumentPackage(directory: url).files { onDisk.files = files }
    }
}

extension DimensionalDocument.Snapshot {
    /// Reads a package, or whatever else Dimensional translates.
    init(reading file: FileWrapper) throws {
        if file.isDirectory {
            var files = [String: Data]()
            Self.gather(file, under: "", into: &files)
            do {
                contents = try DocumentPackage(files: files).contents()
            } catch let newer as NewerCadmium {
                throw Self.refusal(newer)
            } catch let error as ScriptError {
                // Said with why, where the window would otherwise say only
                // that the document could not be opened: a mistake in its
                // text, or a file its text names that is gone, as a
                // material's from its Materials folder.
                throw CocoaError(.fileReadCorruptFile, userInfo: [
                    NSLocalizedFailureReasonErrorKey: error.errorDescription ?? error.message,
                    NSLocalizedRecoverySuggestionErrorKey:
                        "The document is a folder of text files: Show Package Contents in the Finder to put it right.",
                ])
            }
            onDisk.files = files
            kept = MeshCache.kept(for: files, in: MeshCache.forWindows)?.model(fileName: file.filename ?? "Model")
            return
        }
        guard let data = file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let url = URL(fileURLWithPath: file.filename ?? "Model")
        let opened: OpenedDocument
        do {
            opened = try DocumentContents.open(
                data, fileExtension: url.pathExtension, name: url.deletingPathExtension().lastPathComponent
            )
        } catch let newer as NewerCadmium {
            throw Self.refusal(newer)
        }
        contents = opened.contents
        report = opened.report
        importSummary = opened.summary
    }

    /// A document a newer Dimensional wrote, refused with why and nothing
    /// to put right by hand.
    private static func refusal(_ newer: NewerCadmium) -> CocoaError {
        CocoaError(.fileReadCorruptFile, userInfo: [NSLocalizedFailureReasonErrorKey: newer.localizedDescription])
    }

    /// Every file in a folder and the folders in it, by its path from the top.
    private static func gather(_ wrapper: FileWrapper, under prefix: String, into files: inout [String: Data]) {
        for (name, child) in wrapper.fileWrappers ?? [:] {
            if child.isDirectory {
                gather(child, under: prefix + name + "/", into: &files)
            } else if let data = child.regularFileContents {
                files[prefix + name] = data
            }
        }
    }

    /// The package to write, as files by their paths in it.
    func files() -> [String: Data] {
        DocumentPackage(contents).files
    }
}

/// Writes a document's package, touching only the files that changed.
///
/// The document group asks for a save into a folder beside the document
/// that already holds a copy of the package as it is on disk, and puts that
/// folder in the document's place when the writing is done. So what has not
/// changed is left where it is, and what is written is what differs: see
/// `DocumentPackage.update`. A wrapper of files, which is what a document
/// usually hands over, is written out whole each time.
struct PackageWriter: DocumentWriter {
    /// Whether the document is one file of Cadmium and not a package.
    var isOneFile = false

    @concurrent
    func write(
        snapshot: sending DimensionalDocument.Snapshot, to destination: sending URL,
        previous: sending DimensionalDocument.Snapshot?, progress: consuming Subprogress
    ) async throws {
        if isOneFile {
            // The one text, whole: there is nothing beside it to keep.
            try snapshot.contents.encoded().write(to: destination, options: .atomic)
            snapshot.onDisk.files = nil
            return
        }
        let files = snapshot.files()
        let before = snapshot.onDisk.latest
        let changed = try DocumentPackage(files: files).update(destination)
        // Written, and not yet the package's: `destination` is the copy.
        snapshot.onDisk.wrote(files)
        Trace.log.debug("saved, writing \(changed.written, privacy: .public) and removing \(changed.removed, privacy: .public)")
        // The meshes are a convenience: a document saves whole without them.
        guard let folder = MeshCache.forWindows else { return }
        do {
            let meshes = try await MeshCache.update(files: files, previous: before, model: snapshot.keeping, in: folder)
            Trace.log.debug("kept meshes: \(meshes, privacy: .public)")
        } catch {
            Trace.log.error("could not keep the meshes: \(error.localizedDescription, privacy: .public)")
        }
    }
}

extension MeshCache {
    /// The folder the windows keep the meshes of what they save in, from one
    /// launch to the next: a folder of the system's caches
    /// (`MeshCache.folder`), or the one `DIMENSIONAL_MESH_CACHE` names, or
    /// none for `none`. As with the studies' answers
    /// (`StudyCache.forWindows`), a run the environment asks something of —
    /// a scenario, a probe, a picture — keeps none unless it is given a
    /// folder, and leaves the folder of whoever works at this Mac alone.
    static let forWindows: URL? = {
        let environment = ProcessInfo.processInfo.environment
        if let asked = environment["DIMENSIONAL_MESH_CACHE"] {
            return asked.isEmpty || asked == "none" ? nil : URL(fileURLWithPath: asked, isDirectory: true)
        }
        guard !ScreenshotMode.isOn, !environment.keys.contains(where: { $0.hasPrefix("DIMENSIONAL_") }) else { return nil }
        return MeshCache.folder
    }()
}

/// Something on its way out of a document as one file: a solid as STEP,
/// the whole document as text, a drawing's sheet as PDF or SVG, a sketch as
/// DXF or SVG, or a bill of materials as CSV.
final class ExportedFile: WritableDocument, Sendable {
    static let writableContentTypes: [UTType] = [.stepModel, .dimensionalText, .pdf, .svg, .usdz, .stl, .threeMF, .commaSeparatedText, .dxf]
    let data: Data
    let type: UTType

    init(data: Data, type: UTType) {
        self.data = data
        self.type = type
    }

    func writer(configuration: sending WriteConfiguration) -> sending FileWrapperDocumentWriter<Data> {
        FileWrapperDocumentWriter(configuration) { data, _ in FileWrapper(regularFileWithContents: data) }
    }

    @MainActor
    func snapshot(contentType: UTType) async throws -> sending Data { data }
}

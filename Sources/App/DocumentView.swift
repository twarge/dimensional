// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import SwiftUI
import CryptoKit
import UniformTypeIdentifiers

/// A document's window: the history on the left, the model in the middle,
/// the selected feature's numbers on the right.
struct DocumentView: View {
    var document: DimensionalDocument
    /// Set in a window opened beside the document's own, to have it up on
    /// another screen (`ExtraWindow`).
    var extra: ExtraWindow?
    var fileURL: URL? { document.fileURL }

    @State var session = DocumentSession()
    /// Whether Visualized is ray traced as it is worked in: the Display
    /// menu's Ray Tracing.
    @AppStorage(Preference.tracesRays) var tracesRays = true
    @AppStorage(CanvasLighting.preference) var lighting = CanvasLighting.studio
    /// Whether the lighting stays where the eye is and the model turns
    /// in it: View ▸ Turn Model in Fixed Lighting.
    @AppStorage(CanvasLighting.turnsModelPreference) var lightingTurnsModel = false
    @AppStorage(CanvasGrid.visualizedPreference) var gridInVisualized = true
    @AppStorage(CanvasGrid.otherPreference) var gridElsewhere = false
    @AppStorage(CanvasGrid.floorPreference) var showsFloor = true
    /// The standard view Home turns to, and whether the view cube is
    /// drawn: View ▸ View Cube.
    @AppStorage(Preference.homeView) var homeView = ViewPreset.dimetric
    @AppStorage(Preference.showsViewCube) var showsViewCube = true
    /// Whether the crumb that says where the work is is drawn: View ▸
    /// Breadcrumbs.
    @AppStorage(Preference.showsCrumb) var showsCrumb = true
    /// Shut to begin with on an iPhone, where it lies over the model.
    @State var showsInspector = !isPhone && ScreenshotMode.showsInspector
    @State private var columns = ScreenshotMode.columns
    /// Which column a window too narrow for two of them shows: the model,
    /// with the list a step back from it.
    @State private var narrowColumn = NavigationSplitViewColumn.detail
    /// Where the view was, and where it was slid to for a number being typed
    /// on an iPhone's canvas.
    @State private var slid: (from: SIMD3<Float>?, to: SIMD3<Float>)?
    /// Whether the inspector went for a pick on the model it had asked for,
    /// on an iPhone, and is to come back.
    @State private var detailsWait = false
    /// How tall what is at the top of the canvas is, on an upright iPhone
    /// or in as narrow a window:
    /// the crumb and the hint, which there are as wide as the canvas.
    @State private var headHeight: CGFloat = 0
    /// What distraction-free mode has put away (see `windowChrome`).
    @State var panels = WindowChromeState()
    /// Whether the Export sidebar is up in the inspector's place.
    @State var showsExports = false
    /// Whether the Materials sidebar is, instead.
    @State var showsMaterials = false
    /// The canvas's size, for what is dropped on it.
    @State private var canvasSize = CGSize.zero
    /// How the document was last looked at, kept beside the app and not in
    /// the package (see `KeptView`): read when the window opens, and its
    /// view put up once there is a model to look at.
    @State private var kept: KeptView?
    @State var showsSearch = false
    /// Whether the canvas has the keyboard, which the Tools menu's keys
    /// follow (`KeyMenu.swift`).
    @State var keyboard = KeyboardOwner()
    @State private var showsReport = false
    @State private var isImporting = false
    @State var exported: ExportedFile?
    @State var exportName = "Model"
    @State var problem: String?
    /// The sketch tool put down by the last double tap on an Apple Pencil,
    /// which the next one takes up again.
    @State private var pencilTool = SketchTool.line
    /// A picture dropped on the window, on its way to being a decal.
    @State private var droppedPicture: (image: DecalImage, name: String)?
    @Environment(\.undoManager) private var undoManager
    /// Whether the window is light: a render made from the canvas is of it
    /// as it looks.
    @Environment(\.colorScheme) var colorScheme
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    #endif
    /// Settings or About, over an iPhone's window (`PhoneMenu`).
    @State private var phoneSheet: PhoneSheet?

    /// Whether the window is too narrow for the list beside the model.
    private var isNarrow: Bool {
        #if os(iOS)
        horizontalSizeClass == .compact
        #else
        false
        #endif
    }

    /// How an iPhone is held, for what floats over the canvas to fit it.
    var phoneRoom: PhoneRoom? {
        #if os(iOS)
        guard isPhone else { return nil }
        if verticalSizeClass == .compact { return .sideways }
        return horizontalSizeClass == .compact ? .upright : nil
        #else
        nil
        #endif
    }

    /// Whether the canvas has the shape of an upright iPhone's: that one's,
    /// or an iPad's window made as narrow.
    private var isUpright: Bool { phoneRoom == .upright || (!isPhone && isNarrow) }

    var contents: DocumentContents { document.contents }
    private var fileName: String { fileURL?.lastPathComponent ?? "Untitled" }

    /// Counted by the spin probe, in a debug build: the window is not to
    /// be made again as the view turns (see `SpinProbe`).
    private func noteWindowMade() {
        #if DEBUG
        SpinProbe.windowsMade += 1
        #endif
    }

    var body: some View {
        @Bindable var session = session
        let _ = noteWindowMade()
        NavigationSplitView(columnVisibility: panels.columns($columns), preferredCompactColumn: $narrowColumn) {
            FeatureList(
                contents: contents, session: session,
                toggleHidden: { id in edit("Show or Hide") { toggleShown([id], in: &$0) } },
                toggleSuppressed: { ids in edit("Suppress or Resume") { toggle(\.isSuppressed, of: ids, in: &$0) } },
                delete: { ids in edit("Delete") { $0.remove(ids) } },
                editSketch: { id in contents.feature(id).map { session.editSketch($0) } },
                editFeature: { id in editFeature(id) },
                showDetails: { showDetailsOnPhone() },
                group: { ids in
                    edit("Group into a Part") { contents in
                        let part = contents.group(ids)
                        session.selection = [part.id]
                    }
                },
                ungroup: { ids in edit("Take out of Its Part") { $0.ungroup(ids) } },
                move: { ids, part in edit(part == nil ? "Take out of Its Part" : "Move into a Part") { $0.move(ids, into: part) } },
                rearrange: { rows, spot in rearrange(rows, to: spot) },
                dissolve: { id in edit("Dissolve Part") { $0.dissolve(id) } },
                newPart: { newPart() },
                instance: { makeInstance(of: $0) },
                renameBody: { base, name in renameBody(base, to: name) },
                renamePart: { id, name in rename(id, to: name, action: "Rename Part") },
                renameFeature: { id, name in rename(id, to: name) },
                setMaterial: { material, id in applyMaterial(material, to: [id]) },
                dropFiles: { drop($0) },
                copyRows: { copyPicked($0) },
                cutRows: { cutPicked($0) },
                duplicateRows: { duplicatePicked($0) },
                addNote: { addNote(at: $0) },
                pasteRows: { pasteModel() },
                openDrawing: { openDrawing($0) },
                deleteDrawing: { id in
                    if session.openDrawing == id { session.openDrawing = nil }
                    edit("Delete Drawing") { $0.drawings.removeAll { $0.id == id } }
                },
                addBOM: { newBOM() },
                renameBOM: { id, name in edit("Rename Bill of Materials") { $0.renameBOM(id, to: name) } },
                duplicateBOM: { id in duplicateBOM(id) },
                deleteBOM: { id in
                    if session.openBOM == id { session.openBOM = nil }
                    edit("Delete Bill of Materials") { $0.removeBOM(id) }
                },
                openRender: { openRender($0) },
                renameRender: { id, name in edit("Rename Render") { $0.renameRender(id, to: name) } },
                renameDrawing: { id, name in
                    edit("Rename Drawing") { contents in
                        guard let index = contents.drawings.firstIndex(where: { $0.id == id }) else { return }
                        contents.drawings[index].title = name
                    }
                },
                copyDrawing: { copyDrawing($0, as: $1) },
                duplicateRender: { duplicateRender($0) },
                deleteRender: { deleteRender($0) }
            )
            .equatable()
            .navigationSplitViewColumnWidth(min: 200, ideal: ScreenshotMode.sidebarWidth, max: 360)
            // What is made from the model and listed beside it is added
            // here, at the head of the list it goes into; with the list
            // put away, so is the button.
            .toolbar {
                if isNarrow || panels.columns($columns).wrappedValue != .detailOnly {
                    ToolbarItem {
                        Watching {
                            SidebarAddMenu(
                                newPart: { newPart() },
                                newBody: modelCommands.newBody,
                                newDrawing: !hasDrawnSolids ? nil : { modelCommands.newDrawing?() },
                                newBOM: contents.features.isEmpty ? nil : { newBOM() },
                                newRender: !hasDrawnSolids ? nil : { newRender() },
                                addStudy: { addStudy($0) },
                                addMechanical: { addMechanicalStudy($0) }
                            )
                        }
                    }
                }
                if isNarrow {
                    ToolbarItem {
                        Button("Show Model", systemImage: "cube") { leave(.sidebar, for: .detail) }
                    }
                }
            }
        } detail: {
            // Each in a body of its own, as is the inspector: read here, what
            // they show of the model would have the whole window made again
            // each time a build came in.
            Watching {
                canvas.runsUnderChrome()
            }
            #if os(iOS)
            .background { KeepsSwipes(isNarrow: isNarrow) }
            // The split view's bar is the document's, and has what the
            // window's toolbar has on a Mac.
            // The inspector is within it and so under its bar: beside the
            // split view, it would push the bar's buttons in as it opened.
            .inspector(isPresented: panels.inspector($showsInspector)) {
                inspectorContent.modifier(InspectorSheet(isSheet: isNarrow, title: inspectorTitle) {
                    panels.inspector($showsInspector).wrappedValue = false
                })
            }
            .toolbar { toolbar }
            .documentBars(isNarrow: isNarrow)
            #endif
        }
        #if os(macOS)
        .inspector(isPresented: panels.inspector($showsInspector)) { inspectorContent }
        .toolbar { toolbar }
        #endif
        .windowChrome(panels)
        // The window is asked for before an existing document's file has
        // been read: until it has, nothing in it is to be changed.
        .disabled(!document.isLoaded)
        .overlay { if !document.isLoaded { ProgressView() } }
        // Files dragged onto the window: a model is imported, a picture
        // goes on the one face that is selected. The sidebar and the
        // canvas, which take rows and materials too, hand theirs on.
        .dropDestination(for: Dropped.self) { dropped, _ in drop(dropped.files) }
        #if os(macOS)
        // The Edit menu's Cut, Copy and Paste, of what is picked in the model.
        .background {
            TreeClipboardReach(
                canCopy: { canCopyPicked }, canPaste: { canPasteModel },
                copy: { copyPicked() }, cut: { cutPicked() }, paste: { pasteModel() }
            )
        }
        #endif
        .background {
            Watching {
                Color.clear
                    .focusedSceneValue(\.viewCommands, viewCommands)
                    .focusedSceneValue(\.modelCommands, modelCommands)
                    .focusedSceneValue(\.keyCommands, keyCommands)
                    .focusedSceneValue(\.pickedCommands, pickedCommands)
                    #if os(macOS)
                    .focusedSceneValue(\.newDocumentWindow, NewDocumentWindow(window: ObjectIdentifier(session)) { openAnotherWindow() })
                    #endif
            }
        }
        .onChange(of: document.contents, initial: true) {
            session.documentChanged(to: document.contents)
            session.followOffer(to: document.contents)
            // What the package kept of its last build, drawn until this
            // first one is in.
            if let kept = document.takeKept() ?? extra?.takeModel() { session.showInterim(kept, of: document.contents) }
            session.rebuild(document.contents, fileName: fileName)
            session.followSketch(in: document.contents)
            session.refreshDrawing(in: document.contents)
        }
        // What every length in the window is shown and typed in.
        .environment(\.lengthUnit, contents.lengthUnit)
        .environment(\.phoneRoom, phoneRoom)
        #if os(iOS)
        // An iPhone shows the list or the model, not both: what is opened
        // or taken up from the list is on the canvas, which comes up for it.
        .background {
            Watching {
                Color.clear
                    .onChange(of: workbench) { _, now in
                        guard now != .idle, now != .selection else { return }
                        showModelOnPhone()
                        putDetailsAway()
                    }
                    .onChange(of: session.editing?.editingDimension == nil) { _, done in if done { slideBack() } }
                    // A reference picked on the model for a setting in the
                    // inspector, which is back once it is.
                    .onChange(of: session.referencePick != nil) { _, picking in
                        if picking {
                            detailsWait = detailsCoverModel && showsInspector
                            putDetailsAway()
                        } else if detailsWait {
                            detailsWait = false
                            showDetailsOnPhone()
                        }
                    }
                    .onChange(of: session.openBOM) { _, now in if now != nil { showModelOnPhone() } }
            }
        }
        .sheet(item: $phoneSheet) { PhoneSheetContent(sheet: $0) }
        #endif
        #if DEBUG
        .task { CanvasMaterials.prepare() }
        // The probes and pictures are of the document's own window.
        .task { if extra == nil { await SpinProbe.run(session) } }
        .task { if extra == nil { await DragProbe.run(session) } }
        .task { if extra == nil { await DrawingProbe.run(session, makeDrawing: newDrawing) } }
        .task { if extra == nil { await EditProbe.run(session) } }
        #if DEBUG && os(macOS)
        .task { if extra == nil { await WindowProbe.run(self) } }
        .task { if extra == nil { await DemoScenario.run(self) } }
        #endif
        .task { if extra == nil { await OpenProbe.run(session) } }
        #endif
        #if DEBUG && os(macOS)
        .task { if extra == nil { await SaveProbe.run(session, document: document) } }
        #endif
        #if DEBUG && !os(visionOS)
        .task(id: session.hasBuilt) { if extra == nil { await ScreenshotMode.stage(session, document: document) } }
        #endif
        .screenshotWindow()
        // Spotlight is told the names in the document, a moment after they
        // last changed.
        .task(id: SpotlightKey(url: fileURL, contents: document.contents)) {
            guard let fileURL, extra == nil else { return }
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            SpotlightIndex.update(document.contents, at: fileURL)
        }
        // The window opens the way the document was last left: its rows,
        // its panels, and once there is a model, the view of it.
        .task(id: RecallKey(url: fileURL, isLoaded: document.isLoaded)) { recall() }
        // Whatever picks a light source or a detector, a click or what was
        // just added, makes Light the section worked in. A heat study or a
        // stress study is opened instead, which is the document's to say
        // (`StudyModeKeeper`).
        // Values picked have the inspector, opened for them if it was
        // shut and taken back from the exports or the materials.
        .onChange(of: session.showsValues) { _, shown in
            guard shown else { return }
            showsExports = false
            showsMaterials = false
            #if os(iOS)
            // Over the model, which is what they change.
            showModelOnPhone()
            #endif
            panels.inspector($showsInspector).wrappedValue = true
        }
        .onChange(of: session.selection) {
            let groups = Set(session.selection.compactMap { contents.feature($0).flatMap(StudyGroup.init(of:)) })
            if groups == [.light], session.activeSection != .light { session.activeSection = .light }
        }
        // A stress study and whatever else is worked in, kept apart
        // (StudyMode.swift). Behind the window and not the canvas, which is
        // not there while a sheet or a table is up in its place.
        .background {
            StudyModeKeeper(
                session: session, open: contents.openStudy?.id,
                pickedStudy: { pickedStudy }, pickedOfStudy: { pickedOfStudy }, pickedOfShutStudy: { pickedOfShutStudy },
                enter: { openStudy($0) }, leave: { closeStudy() }
            )
        }
        .onChange(of: session.hasBuilt) { if !session.hadInterim { restoreView() } }
        .onChange(of: session.hadInterim) { restoreView() }
        // In a body of their own, as they follow the build and the pictures
        // asked for: read here, each of those would run the whole window
        // again, in the middle of putting up what it was about.
        .background {
            Watching {
                exportKeeper
                studyPictureKeeper
            }
        }
        .background {
            ViewKeeper(
                session: session, contents: contents, fileURL: document.isLoaded && extra == nil ? fileURL : nil,
                showsInspector: showsInspector
            )
        }
        .onAppear { [session] in
            session.commit = { action, change in edit(action, change) }
            session.takeBackDrawingEdit = {
                guard let undoManager, undoManager.canUndo, undoManager.undoActionName == DrawingEdit.action else { return false }
                undoManager.undo()
                return true
            }
            session.amend = { from, to in
                guard document.isLoaded, document.contents == from, from != to else { return false }
                document.contents = to
                return true
            }
            // What is saved is answered by the document's own window.
            guard extra == nil else { return }
            if session.status == nil { session.status = document.importSummary }
            // Answers as the model last built has them; none until it has.
            document.answering = { [weak session] contents in
                guard let session, session.hasBuilt else { return contents }
                return contents.withAnswers(measuring: session.evaluation)
            }
            // The meshes kept in the package beside what is saved.
            document.keeping = { [weak session] contents in session?.modelToKeep(for: contents) }
        }
        .fileImporter(isPresented: $isImporting, allowedContentTypes: UTType.importable) { result in
            switch result {
            case let .success(url): importFiles([url])
            case let .failure(error): problem = error.localizedDescription
            }
        }
        .fileExporter(
            isPresented: Binding(get: { exported != nil }, set: { if !$0 { exported = nil } }),
            document: exported, contentType: exported?.type ?? .stepModel, defaultFilename: exportName
        ) { result in
            if case let .failure(error) = result { problem = error.localizedDescription }
        }
        // The package changed on disk under edits that are not saved.
        .alert(
            "“\(fileName)” has been changed by another application.",
            isPresented: Binding(get: { extra == nil && document.isInConflict }, set: { _ in })
        ) {
            Button("Save Anyway") { document.resolveConflictBySaving() }
            // Two answers and no way round them, as AppKit asks it: with
            // a destructive one SwiftUI adds a Cancel, which is neither.
            Button("Revert") { Task { await document.resolveConflictByReverting() } }
        } message: {
            Text("You have changes that are not saved. Save Anyway keeps them and replaces what the other application wrote. Revert takes what is on disk and drops them.")
        }
        // A newer Dimensional wrote the package while it was open here.
        .alert(
            "“\(fileName)” was changed by a newer Dimensional.",
            isPresented: Binding(get: { extra == nil && document.newerOnDisk != nil }, set: { if !$0 { document.newerOnDisk = nil } })
        ) {
            Button("OK") {}
        } message: {
            Text(document.newerOnDisk ?? "")
        }
        .sheet(isPresented: $showsReport) {
            ImportReport(entries: document.report, summary: document.importSummary ?? "")
        }
        .sheet(isPresented: Binding(get: { session.showsRender }, set: { session.showsRender = $0 })) {
            // In a body of its own: read here, the viewpoint would have the
            // whole window follow every turn of the view.
            Watching {
                RayTracedRender(
                    model: session.model, viewpoint: session.viewpoint,
                    hiddenPart: session.editing.flatMap { session.evaluation.partID(of: $0.featureID) },
                    name: exportName
                )
            }
        }
        .alert("Dimensional", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK") { problem = nil }
        } message: {
            Text(problem ?? "")
        }
    }

    // MARK: Canvas

    /// The model, or in its place the sheet of the drawing that is open.
    @ViewBuilder
    private var canvas: some View {
        if let bom = contents.bom(session.openBOM) {
            BOMTableView(bom: bom, contents: contents, session: session)
        } else if let drawing = contents.drawing(session.openDrawing), !session.picksDrawingSources {
            // While what it draws is picked, the model is up in its place.
            DrawingSheetView(drawing: drawing, session: session, contents: contents) { action, change in changeDrawing(action, change) }
                .overlay { drawingChrome }
                .popoverTip(DrawingTip(), arrowEdge: .top)
                .background { KeyCatcher(owner: keyboard) { handleKey($0) } }
        } else {
            // A render is framed on the model itself (RenderFrame.swift).
            modelCanvas
        }
    }

    /// What floats over a sheet: the rails, and the hint while it is not
    /// at the top of the inspector.
    var drawingChrome: some View {
        ZStack {
            canvasHint
                .padding(.top, 10)
                .clearsChrome()
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            ToolRail(items: railItems, footer: railFooter)
                .padding(.bottom, 30)
                .clearsChrome()
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            ToolRail(items: viewItems, isTrailing: true)
                .padding(.bottom, 30)
                .clearsChrome()
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
        }
    }

    private var modelCanvas: some View {
        @Bindable var session = session
        // In a body of its own: binding the viewpoint reads it, and read
        // here it would have the whole window follow every turn of the view.
        return Watching {
            // While a render is open the canvas is only looked through:
            // what is picked in the list is not lit up in the picture.
            let framing = contents.render(session.openRender) != nil
            // A mate picked lights what it holds by (MateKeeping.swift).
            let mated = framing ? MateLighting() : session.mateLighting(in: contents)
            ModelCanvas(
            model: session.canvasModel,
            interim: session.interim,
            selection: framing ? [] : session.selectedParts.union(mated.parts),
            // A feature picked lights the faces it made (FeatureLighting.swift).
            // In wireframe a face picked is lit by the edges round it.
            subSelection: framing ? [] : session.lit(
                session.subSelection.union(mated.elements)
                    .union(session.featureLighting(in: contents))
            ),
            picksSubElements: !framing,
            navigatesOnly: framing,
            keyLit: framing ? nil : session.pickMenuLit?.element ?? keyLit,
            // In wireframe the face under the pointer is lit by its edges.
            hoverEdges: { session.edges(around: $0) },
            viewpoint: Binding(
                get: { session.viewpoint },
                set: { view in
                    // A locked render's view is not the hand's to turn;
                    // the canvas's shape is still told.
                    if session.holdsView { session.viewpoint.aspect = view.aspect } else { session.viewpoint = view }
                }
            ),
            onPick: { part, extending in pickOnCanvas(part: part, extending: extending) },
            onPickBody: { part, adding in pickBodyOnCanvas(part: part, adding: adding) },
            onOpen: { part, element in
                // A double-click on a sketch opens it. On a face, it takes
                // up the feature that made the face — the hole whose wall it
                // is, the pad whose end — and otherwise the solid's last.
                guard let solid = session.feature(ofPart: part), let feature = contents.feature(solid) else { return }
                if feature.isSketch {
                    session.editSketch(feature)
                    return
                }
                editFeature(maker(ofPart: part, at: element) ?? solid)
            },
            onPickSubElement: { element, extending in pickOnCanvas(element: element, extending: extending) },
            sketchPlane: session.editing?.plane,
            onSketchPoint: session.editing == nil ? nil : { point, tolerance, count in
                session.sketchClick(at: point, tolerance: tolerance, count: count)
            },
            sketchPicksModel: session.editing?.tool == .project,
            onSketchModelPick: { element, point, tolerance in
                session.projectClick(element, at: point, tolerance: tolerance)
            },
            onSketchHover: session.editing == nil ? nil : { point, tolerance in
                session.sketchHover(at: point, tolerance: tolerance)
            },
            onSketchPress: session.editing == nil ? nil : { point, tolerance in
                session.sketchPress(at: point, tolerance: tolerance)
            },
            fingerHolds: framing || erasesModel ? nil : { fingerHold(at: $0, in: $1) },
            fingerHoldsSketch: fingerHoldsSketch,
            onSketchDrag: session.editing == nil ? nil : { point, ended in
                session.sketchDrag(to: point, ended: ended, snaps: !Self.dragsFreely)
            },
            onDirectTap: erasesModel ? { point, size, element, _ in
                eraseOnModel(at: point, in: size, element: element)
                return true
            } : session.holeTool != nil ? { point, size, element, _ in
                session.holeClick(at: point, in: size, element: element)
            } : session.fastenerTool != nil ? { point, size, element, _ in
                session.fastenerClick(at: point, in: size, element: element)
            } : session.patternTool != nil ? { point, size, element, _ in
                session.patternClick(at: point, in: size, element: element)
            } : session.planePick == nil ? { point, size, element, extending in
                // With the ruler in hand, a click is what it picks. A click
                // on a decal is the decal's, and one on the gizmo keeps what
                // it stands on selected; one on a region of the sketch
                // selected, or being extruded, chooses the region.
                // A reference the inspector is picking comes before them all.
                session.referenceClick(at: point, in: size, element: element, contents: contents)
                    || session.rulerClick(at: point, in: size, element: element)
                    || session.decalClick(at: point, in: size) || session.gizmoClick(at: point, in: size, contents: contents)
                    || session.blendClick(at: point, in: size, contents: contents)
                    || session.regionClick(at: point, in: size, extending: extending)
            } : { point, size, face, _ in
                session.planeClick(at: point, in: size, face: face)
            },
            onDirectHover: session.planePick != nil ? { point, size in
                session.planeHover(at: point, in: size)
            } : { point, size in
                // A region of the sketch selected, or being extruded, lights
                // up; not while a pattern or holes are being placed.
                if session.patternTool == nil, session.holeTool == nil, session.fastenerTool == nil {
                    session.regionHover(at: point, in: size)
                }
                if !session.hasTool {
                    session.gizmoHover(at: point, in: size, contents: contents)
                    session.thermalHover(at: point, in: size)
                    session.structuralHover(at: point, in: size)
                }
            },
            // The eraser takes hold of nothing on the model, and draws no
            // rectangle there.
            onDirectPress: erasesModel ? { _, _ in true } : session.patternTool != nil ? { point, size in
                session.patternPress(at: point, in: size)
            } : session.holeTool != nil || session.fastenerTool != nil ? { _, _ in false } : session.tool == nil ? { point, size in
                // With no tool in hand, the selected decal, the gizmo on
                // what is selected, or the arrow on a fillet or a chamfer,
                // can be taken hold of; and then a solid itself, which moves
                // the thing it belongs to, unless Shift asks for the
                // rectangle that selects.
                session.decalPress(at: point, in: size, contents: contents)
                    || session.gizmoPress(at: point, in: size, contents: contents)
                    || session.blendPress(at: point, in: size, contents: contents)
                    || (!Self.dragSelects && session.thingPress(at: point, in: size, contents: contents))
            } : { point, size in
                session.toolPress(at: point, in: size)
            },
            onDirectDrag: erasesModel ? { _, _, _ in } : session.patternTool != nil ? { point, size, ended in
                session.patternDrag(to: point, in: size, ended: ended, snaps: !Self.dragsFreely)
            } : session.holeTool != nil || session.fastenerTool != nil ? { _, _, _ in } : session.tool == nil ? { point, size, ended in
                if session.gizmoHold != nil {
                    session.gizmoDrag(to: point, in: size, ended: ended, snaps: !Self.gizmoDragsFreely, keeps: Self.dragSelects)
                } else if session.blendHold != nil {
                    session.blendDrag(to: point, in: size, ended: ended, snaps: !Self.dragsFreely)
                } else if session.thingHold != nil {
                    session.thingDrag(to: point, in: size, ended: ended, snaps: !Self.dragsFreely, keeps: Self.dragSelects)
                } else {
                    session.decalDrag(to: point, in: size, ended: ended, snaps: !Self.dragsFreely)
                }
            } : { point, size, ended in
                session.toolDrag(to: point, in: size, ended: ended, snaps: !Self.dragsFreely)
            },
            onDirectPutBack: { session.putBackHeld() },
            onLasso: session.planePick != nil || session.hasTool || session.editing != nil ? nil : { parts, extending in
                let features = Set(parts.compactMap { session.feature(ofPart: $0) })
                session.subSelection = []
                if !extending { session.letGoOfOrigins() }
                session.selection = extending ? session.selection.union(features) : features
            },
            onSketchLasso: session.editing == nil || session.editing?.tool.draws == true
                || session.editing?.tool == .dimension || session.planePick != nil
                ? nil
                : { outline, extending in session.sketchLasso(outline, extending: extending) },
            onPencil: { action, point, size, element in pencil(action, at: point, in: size, element: element) },
            onSketchSecondary: session.editing == nil ? nil : { point, tolerance, screen in
                sketchSecondaryClick(at: point, tolerance: tolerance, screen: screen)
            },
            onSecondary: session.editing != nil ? nil : { point, size, clicked in
                canvasSecondaryClick(at: point, in: size, clicked: clicked)
            },
            accepts: session.picksPatternAxis || session.referencePick != nil ? { session.canPick($0) } : nil,
            hiddenPart: session.editing.flatMap { session.evaluation.partID(of: $0.featureID) },
            fadedParts: framing ? [] : session.partsOutsideScope,
            turnedParts: { session.turnedParts },
            moves: session.moves,
            dragTracksPointer: session.editing?.tool.draws == true,
            handles: framing ? CanvasHandles() : CanvasHandles(
                gizmo: session.placementGizmo(in: contents), held: session.heldHandle,
                hovered: session.gizmoHover,
                // An extrusion right through has no arrow, and nothing
                // else's is drawn in its place while its tool is up.
                arrow: session.tool.map { tool -> CanvasHandles.ToolArrow? in
                    guard tool.showsArrow else { return nil }
                    return CanvasHandles.ToolArrow(
                        center: tool.tip, axis: tool.normal, isHeld: tool.grip != nil && !tool.gripsSecond
                    )
                } ?? session.patternTool.flatMap { tool in
                    tool.arrow.map { CanvasHandles.ToolArrow(center: $0.tip, axis: $0.axis, isHeld: tool.grip != nil) }
                } ?? session.blendArrow(in: contents).map { arrow in
                    CanvasHandles.ToolArrow(center: arrow.anchor, axis: arrow.axis, isHeld: session.blendHold != nil)
                },
                secondArrow: session.tool.flatMap { tool in
                    tool.showsSecondArrow ? CanvasHandles.ToolArrow(
                        center: tool.secondTip, axis: tool.normal, isHeld: tool.grip != nil && tool.gripsSecond
                    ) : nil
                }
            )
        ) }
        .overlay {
            // What the picks measure, drawn where it is: ModelMeasuring.swift.
            // In a body of its own, as it comes in a moment after the pick.
            Watching {
                if session.editing == nil, session.openRender == nil,
                   session.measurement != nil || session.showsCenterOfMass || session.ruler != nil {
                    FollowingView(session: session) { MeasureOverlay(session: session, viewpoint: $0) }
                }
            }
        }
        .task(id: session.measureKey) { await session.remeasure() }
        .overlay {
            if let editing = session.editing {
                FollowingView(session: session) { viewpoint in
                    // Turning over onto its other side, where the turn has got to.
                    let editing = session.turning(editing)
                    SketchGridOverlay(plane: editing.plane, viewpoint: viewpoint, model: session.model)
                    SketchOverlay(
                        session: editing, pointer: session.pointer,
                        viewpoint: viewpoint, model: session.model
                    )
                    if let id = editing.editingDimension, let constraint = editing.constraints.first(where: { $0.id == id }) {
                        SketchDimensionEditor(
                            session: editing, constraint: constraint,
                            viewpoint: viewpoint, model: session.model, onPlace: bringClear
                        ) { session.finishDimensionEdit($0) }
                        .id(id)
                        .environment(\.valueContext, ValueContext(
                            contents: contents, feature: editing.featureID, report: session.values
                        ))
                    }
                    if let curve = editing.editingEquation {
                        SketchEquationEditor(
                            session: editing, curve: curve, viewpoint: viewpoint, model: session.model
                        ) { session.finishEquationEdit($0) }
                        .id(curve)
                    }
                }
            }
        }
        .overlay(alignment: .topLeading) {
            // A dimension's number right-clicked or held: its other kinds,
            // in a popover where it was asked for. The point it hangs from
            // is put there by padding, not by an offset: an offset moves
            // only what is drawn, and the popover would open from the
            // corner, where the point is laid out.
            if let request = session.dimensionMenu, let editing = session.editing,
               let constraint = editing.constraints.first(where: { $0.id == request.constraint }) {
                Color.clear
                    .frame(width: 1, height: 1)
                    .popover(isPresented: Binding(
                        get: { session.dimensionMenu == request },
                        set: { if !$0, session.dimensionMenu == request { session.dimensionMenu = nil } }
                    ), arrowEdge: .bottom) {
                        SketchDimensionMenu(
                            constraint: constraint, switches: session.working?.switches(of: constraint.id) ?? [],
                            session: session
                        )
                        .presentationCompactAdaptation(.popover)
                    }
                    .padding(.leading, max(request.at.x, 0))
                    .padding(.top, max(request.at.y, 0))
            }
        }
        .overlay(alignment: .topLeading) {
            // A solid right-clicked or held: the parts it is in, to work in.
            if let request = session.scopeMenu {
                // Hung from a point put there by padding, as above.
                Color.clear
                    .frame(width: 1, height: 1)
                    .popover(isPresented: Binding(
                        get: { session.scopeMenu == request },
                        set: { if !$0, session.scopeMenu == request { session.scopeMenu = nil } }
                    ), arrowEdge: .bottom) {
                        ScopeMenu(
                            parts: request.parts.compactMap { contents.feature($0) },
                            active: session.scope(in: contents)
                        ) { part in
                            session.scopeMenu = nil
                            session.makeActive(part: part)
                        }
                        .presentationCompactAdaptation(.popover)
                    }
                    .padding(.leading, max(request.at.x, 0))
                    .padding(.top, max(request.at.y, 0))
            }
        }
        .overlay(alignment: .topLeading) {
            // An Apple Pencil squeezed: the tools for where its tip is.
            if let at = session.pencilPalette {
                Color.clear
                    .frame(width: 1, height: 1)
                    .popover(isPresented: Binding(
                        get: { session.pencilPalette == at },
                        set: { if !$0, session.pencilPalette == at { session.pencilPalette = nil } }
                    ), arrowEdge: .bottom) {
                        PencilPalette(groups: pencilPaletteGroups) { session.pencilPalette = nil }
                            .presentationCompactAdaptation(.popover)
                    }
                    .padding(.leading, max(at.x, 0))
                    .padding(.top, max(at.y, 0))
            }
        }
        // The eraser is put down by whatever else is taken up.
        .onChange(of: workbench) { _, now in
            if now != .idle, now != .selection { session.erases = false }
        }
        .overlay(alignment: .topLeading) { ThermalProbeLabel(session: session) }
        .overlay(alignment: .topLeading) { StructuralProbeLabel(session: session) }
        .coordinateSpace(name: "canvas")
        // The canvas is a picture; what is in it is said in words: each
        // solid by name and material, to select, and the view to fit. Said
        // by a clear view laid over the canvas and not by the canvas: made
        // an accessibility container itself, the RealityView inside is
        // given no drawable for any frame (the console fills with
        // "[CAMetalLayer nextDrawable] returning nil because allocation
        // failed"), and anything then rendered off screen, as the Finder's
        // picture is, stops the application under Metal's validation.
        .overlay {
            Color.clear
                .allowsHitTesting(false)
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Model")
                .accessibilityValue(canvasDescription)
                .accessibilityChildren {
                    ForEach(drawnSolids) { feature in
                        Button(feature.label) { select(feature.id, extending: false) }
                            .accessibilityValue(feature.material?.title ?? "")
                            .accessibilityAddTraits(session.selection.contains(feature.id) ? .isSelected : [])
                    }
                }
                .accessibilityAction(named: "Fit All") { session.fitAll() }
        }
        .modifier(TurningTipPlace())
        // A render's frame, on the model it is a picture of, under the rails.
        .overlay {
            ZStack {
                if let render = contents.render(session.openRender) {
                    RenderFrameView(render: render, session: session) { action, change in
                        changeRender(render.id, action, change)
                    }
                    .clearsPanels()
                    .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.25), value: session.openRender)
        }
        .background {
            ChromeClearanceReader { toolbar, panels in
                session.renderClearance = toolbar
                session.canvasSides = panels
            }
        }
        .overlay {
            if contents.render(session.openRender) != nil { renderChrome } else { chrome }
        }
        .background { KeyCatcher(owner: keyboard) { handleKey($0) } }
        // Into a study's view and out of it, and the view kept for the
        // study while its results are up (StudyViewing.swift).
        .background {
            StudyFollower(session: session, study: contents.shownStudy, isModels: session.canvasIsModels) { id, view in
                keepStudyView(view, of: id)
            }
        }
        // The section's controls, at the foot of the right rail, where
        // Section View is turned on with the other ways of looking. There
        // while there is to be a cut: as one slides in they say where it
        // is going, and one on its way out has none.
        .overlay(alignment: .bottomTrailing) {
            if let section = session.sectionAtRest, session.section != nil, session.editing == nil, !session.hasTool,
               session.openRender == nil {
                SectionBar(
                    section: Binding(get: { session.sectionAtRest ?? section }, set: { session.section = $0 }),
                    range: session.sectionRange,
                    onClose: { session.slideSection(to: nil) },
                    datums: contents.features.filter { $0.datum?.kind == .plane && !$0.isSuppressed }.map { ($0.id, $0.label) },
                    onDatum: { if let plane = session.sectionPlane(onDatum: $0) { session.slideSection(to: plane) } }
                )
                // A position may name the document's values too.
                .environment(\.valueContext, ValueContext(contents: contents, report: session.values))
                .padding(.trailing, isUpright ? 0 : RailMetrics.width + 20)
                // And above what says what is selected, in the middle too.
                .padding(.bottom, isUpright ? 40 : 8)
                .clearsPanels()
                .frame(maxWidth: isUpright ? .infinity : nil)
            }
        }
        // That the model is being built again, small at the foot of the
        // canvas, whatever else is over it: above what is selected and the
        // ends of a tool in hand, where the foot has those, and above the
        // section's controls while they are along it.
        .overlay(alignment: .bottom) {
            Watching { BuildCapsule(session: session) }
                .padding(.bottom, 14 + buildCapsuleLift)
                .clearsPanels()
                .animation(.easeInOut(duration: 0.2), value: buildCapsuleLift)
        }
        .overlay {
            // An empty scene, ready to work in: its axes and its floor, and
            // a word on how to begin.
            if session.hasBuilt, session.model.parts.isEmpty, session.editing == nil,
               session.planePick?.hovered == nil {
                FollowingView(session: session) { viewpoint in
                    EmptySceneOverlay(viewpoint: viewpoint, model: session.model, showsAxes: session.planePick == nil)
                }
                if session.planePick == nil {
                    Text(contents.features.isEmpty
                        ? "Start with Sketch or Add, or drop a FreeCAD or STEP file here."
                        : session.evaluation.circular.first ?? "Every feature is hidden, suppressed or did not build.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        .padding(.bottom, 64)
                        .padding(.horizontal, isPhone ? 24 : 0)
                        .multilineTextAlignment(isPhone ? .center : .leading)
                        .clearsPanels()
                        .allowsHitTesting(false)
                }
            }
        }
        // A material dragged from the Materials sidebar goes to the solid
        // it is let go of over; files go where they do on the window.
        .onGeometryChange(for: CGSize.self) { $0.size } action: {
            canvasSize = $0
            // And for a render's frame, which is laid on it.
            session.renderCanvas = $0
        }
        // And where it is, for a fit to keep clear of what floats over it.
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { session.canvasFrame = $0 }
        .dropDestination(for: Dropped.self) { dropped, location in
            let files = dropped.files
            return files.isEmpty ? dropMaterial(dropped.texts, at: location, in: canvasSize) : drop(files)
        }
    }

    /// How far a legend at the foot of the right rail stands up, to clear
    /// the section's controls while they are there.
    private var legendLift: CGFloat {
        session.sectionAtRest != nil && session.editing == nil && !session.hasTool && session.openRender == nil ? (isUpright ? 128 : 48) : 0
    }

    /// How far the word that the model is being built stands up from the
    /// foot of the canvas, to clear what is in the middle of the foot: the
    /// selection bar while it says something, which it does not over a
    /// render, and the section's controls, which reach the middle in a
    /// window of an ordinary width.
    private var buildCapsuleLift: CGFloat {
        let saysSelection = contents.render(session.openRender) == nil && (session.hasTool || selectionSummary != nil)
        return (saysSelection ? 30 : 0) + legendLift
    }

    /// Everything that floats over the canvas: the rails, the hint, what is
    /// selected, and what a tool in hand draws and asks.
    var chrome: some View {
        ZStack {
            if let pick = session.planePick {
                FollowingView(session: session) { PlanePickOverlay(pick: pick, viewpoint: $0, model: session.model) }
            }
            if let (id, sketch, plane, chosen) = session.regionDisplay(),
               session.tool != nil || session.hoveredRegion != nil || !chosen.isEmpty {
                FollowingView(session: session) {
                    RegionOverlay(
                        regions: session.regions(of: id, sketch), plane: plane, chosen: chosen,
                        hovered: session.hoveredRegion, outlinesAll: session.tool != nil,
                        viewpoint: $0, model: session.model
                    )
                }
            }
            if session.datumTool != nil {
                FollowingView(session: session) { DatumCornerOverlay(session: session, viewpoint: $0) }
            }
            if let tool = session.tool {
                FollowingView(session: session) {
                    ExtrudeHandle(
                        tool: tool, viewpoint: $0, model: session.model,
                        isEditing: Binding(get: { session.editsToolDistance }, set: { session.editsToolDistance = $0 })
                    ) { session.updateTool($0) }
                    // A distance may name the document's values, as the
                    // panel's may.
                    .environment(\.valueContext, ValueContext(
                        contents: tool.contents, feature: tool.feature.id, report: session.values
                    ))
                }
            }
            if let pattern = session.patternTool {
                FollowingView(session: session) {
                    PatternHandle(tool: pattern, viewpoint: $0, model: session.model)
                }
            } else if let shown = session.selectedPatternAxis {
                FollowingView(session: session) {
                    PatternAxisMark(line: shown.line, reach: shown.reach, near: shown.near, viewpoint: $0, model: session.model)
                }
            }
            if let holes = session.holeTool {
                FollowingView(session: session) {
                    HoleMarks(tool: holes, viewpoint: $0, model: session.model)
                }
            }
            // What follows a drag, each in a body of its own: a step of
            // one makes these again and nothing else of the window.
            Watching {
                if session.holdsGizmo {
                    FollowingView(session: session) { viewpoint in
                        if let hold = session.followedGizmoHold, let gizmo = session.placementGizmo(in: contents) {
                            GizmoReadout(gizmo: gizmo, hold: hold, viewpoint: viewpoint, model: session.model)
                        }
                    }
                }
            }
            Watching {
                if session.isLinedUp {
                    FollowingView(session: session) { viewpoint in
                        if let hold = session.followedSnapHold, !hold.snaps.isEmpty {
                            SnapMarks(
                                hold: hold, words: session.snapWords, viewpoint: viewpoint, model: session.model,
                                // Under the gizmo's own pill, where a handle has it.
                                wordsBelow: session.holdsGizmo ? 34 : 0
                            )
                        }
                    }
                }
            }
            // What the pointer is on in the menu of what is under a
            // right-click, lit over whatever is in front of it.
            if let lit = session.pickMenuLit {
                FollowingView(session: session) {
                    CanvasPickLight(target: lit, session: session, contents: contents, viewpoint: $0)
                }
            }
            // The origins picked in the list, and those whose eye is open.
            if !session.pickedOrigins.isEmpty || !session.pickedOriginRows.isEmpty || !session.originsShown(in: contents).isEmpty {
                FollowingView(session: session) {
                    OriginMarks(marks: session.originMarks(in: contents), viewpoint: $0, model: session.model)
                }
            }
            // The corners and origins a mate picked holds by.
            if session.picksMate(in: contents), contents.render(session.openRender) == nil {
                FollowingView(session: session) {
                    MateMarks(lighting: session.mateLighting(in: contents), viewpoint: $0, model: session.model)
                }
            }
            Watching {
                if let offer = session.mateOffer, !session.holdsThing {
                    FollowingView(session: session) {
                        MateOfferCard(offer: offer, session: session, viewpoint: $0, model: session.model)
                    }
                }
            }
            if session.blendHold != nil, let arrow = session.blendArrow(in: contents) {
                FollowingView(session: session) {
                    BlendReadout(arrow: arrow, viewpoint: $0, model: session.model)
                }
            }
            if let placed = session.placedDecal {
                FollowingView(session: session) {
                    DecalHandles(
                        session: session, placement: placed.placement, viewpoint: $0, isHeld: session.decalHold != nil
                    )
                }
            }
            VStack(spacing: 6) {
                if let isolation = session.isolation {
                    IsolationBar(label: isolation.label(in: contents)) { session.endIsolation() }
                }
                // Where the work is, while it is not the whole document:
                // the part worked in, what a drag on a solid moves the
                // things of, the body made active in it, the sketch open;
                // unless View ▸ Breadcrumbs is off.
                let steps = showsCrumb ? session.scopeSteps(in: contents) : []
                if !steps.isEmpty {
                    ScopeCrumb(
                        document: fileURL?.deletingPathExtension().lastPathComponent ?? "Untitled", steps: steps,
                        renaming: Binding(get: { session.renamingCrumb }, set: { session.renamingCrumb = $0 }),
                        picked: steps.last { session.isPicked($0, in: contents) }?.id,
                        goOut: { session.goOut(to: $0, in: contents) },
                        pick: { session.pick($0, in: contents) },
                        rename: { rename($0, to: $1) }
                    )
                    // Where it is as wide as the window, off its edges.
                    .padding(.horizontal, 8)
                }
                // With nothing in it, the hint being in the inspector and
                // no part worked in, it takes no room and a fit keeps none
                // for it.
                canvasHint
            }
            .coversCanvas(.top, in: session)
            .onGeometryChange(for: CGFloat.self) { [isUpright] in isUpright ? $0.size.height : 0 } action: { headHeight = $0 }
            .padding(.top, 10)
            .padding(headSides)
            .clearsChrome()
            .opacity(typingFillsCanvas ? 0 : 1)
            .allowsHitTesting(!typingFillsCanvas)
            .accessibilityHidden(typingFillsCanvas)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            ToolRail(items: railItems, footer: railFooter)
                .coversCanvas(.leading, in: session)
                .padding(.top, railsAreTall ? headHeight + 10 : 0)
                .padding(.bottom, 30)
                .clearsChrome()
                // Where the keys are, beside each tool's name. From a spot the
                // size of a tile: on an iPad a tip lays a view of its own
                // over what it is from, and the rail, with room for the
                // names, is far wider than its tiles. That view would take
                // every touch on the left of the canvas.
                .background(alignment: .leading) {
                    Color.clear
                        .frame(width: RailMetrics.tile.width + 4, height: RailMetrics.tile.height)
                        .popoverTip(isPhone ? nil : ToolKeysTip(), arrowEdge: .trailing)
                        .allowsHitTesting(false)
                }
                .popover(isPresented: $showsSearch, arrowEdge: .trailing) {
                    CommandSearch(items: allCommands.filter { $0.id != "search" }) { showsSearch = false }
                        .presentationCompactAdaptation(isPhone ? .popover : .automatic)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            if showsViewCube, cubeHasRoom {
                FollowingView(session: session) { viewpoint in
                    ViewCube(viewpoint: viewpoint) { toward in
                        session.turnView(toLookFrom: toward)
                    }
                }
                // Its own picture has room round the cube, enough to keep
                // it off the edges in the very corner.
                .modifier(MovedFromCorner())
                // On its side an iPhone has no room for it above the rail.
                .padding(.trailing, phoneRoom == .sideways ? RailMetrics.width : 0)
                .padding(.top, cubeDrop)
                .clearsChrome()
            }
            ToolRail(items: viewItems + constraintItems, isTrailing: true)
                .coversCanvas(.trailing, in: session)
                .padding(.top, railsAreTall ? headHeight + 10 : 0)
                .padding(.bottom, 30)
                .clearsChrome()
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
            if !session.look.showsFinishes, let analysis = session.evaluation.structural, analysis.isShown,
               let range = analysis.range {
                StructuralLegend(analysis: analysis, range: range) { share in setHighest(share, of: analysis.study) }
                    .padding(.trailing, RailMetrics.width + 20)
                    .padding(.bottom, 16 + legendLift)
                    .clearsPanels()
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            } else if !session.look.showsFinishes, let range = session.evaluation.thermal?.range,
               session.model.parts.contains(where: { !$0.warmth.isEmpty }) {
                ThermalLegend(range: range)
                    .padding(.trailing, RailMetrics.width + 20)
                    .padding(.bottom, 16 + legendLift)
                    .clearsPanels()
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            }
            if session.look.showsFinishes {
                FinishLegend(finishes: session.model.finishLegend)
                    .padding(.trailing, RailMetrics.width + 20)
                    .padding(.bottom, 16 + legendLift)
                    .clearsPanels()
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            }
            #if os(macOS)
            CanvasFocusRing()
                .clearsPanels()
            CanvasKeyboardBadge()
                .padding(.trailing, 12)
                .padding(.bottom, 12)
                .clearsPanels()
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            #endif
            SelectionBar(
                summary: session.hasTool ? nil : selectionSummary,
                onCancel: session.hasTool ? { session.cancelAnyTool() } : nil,
                onDone: session.hasTool ? { session.finishAnyTool() } : nil
            )
            .coversCanvas(.bottom, in: session)
            .padding(.bottom, 14)
            // Beside a tool's card, which on an iPhone on its side has the
            // left of the foot.
            .padding(.trailing, phoneRoom == .sideways && session.hasTool ? 64 : 0)
            .clearsPanels()
            .frame(
                maxWidth: .infinity, maxHeight: .infinity,
                alignment: phoneRoom == .sideways && session.hasTool ? .bottomTrailing : .bottom
            )
            .opacity(typingFillsCanvas ? 0 : 1)
            .allowsHitTesting(!typingFillsCanvas)
            .accessibilityHidden(typingFillsCanvas)
            // Over the canvas only when there is no inspector beside it to
            // hold the tool's settings.
            if let tool = session.tool, !toolIsInInspector {
                ExtrudePanel(tool: tool, failure: session.toolFailure) { session.updateTool($0) }
                    .environment(\.valueContext, ValueContext(
                        contents: tool.contents, feature: tool.feature.id, report: session.values
                    ))
                    .toolCardPlace()
            }
            if let pattern = session.patternTool, !toolIsInInspector {
                PatternSettings(tool: pattern, failure: session.patternFailure, session: session, isPanel: true)
                    .environment(\.valueContext, ValueContext(
                        contents: pattern.contents, feature: pattern.feature.id, report: session.values
                    ))
                    .toolCardPlace()
            }
            if let holes = session.holeTool, !toolIsInInspector {
                HoleSettings(tool: holes, failure: session.holeFailure, session: session, isPanel: true)
                    .environment(\.valueContext, ValueContext(contents: holes.contents, report: session.values))
                    .toolCardPlace()
            }
            if let fasteners = session.fastenerTool, !toolIsInInspector {
                FastenerSettings(tool: fasteners, failure: session.fastenerFailure, session: session, isPanel: true)
                    .environment(\.valueContext, ValueContext(contents: fasteners.contents, report: session.values))
                    .toolCardPlace()
            }
            // A sketch's mirror or pattern being set up: over the canvas
            // always, since the inspector beside it holds the sketch.
            if let editing = session.editing, let edit = editing.patternEdit {
                SketchPatternPanel(edit: edit, geometry: editing.geometry, failure: session.sketchFailure, session: session)
                    .environment(\.valueContext, ValueContext(contents: contents, feature: editing.featureID, report: session.values))
                    .toolCardPlace()
            }
        }
    }

    /// The values picked in the list, for the inspector: a part that is
    /// gone has none to show, and the document's are shown instead.
    var valuesPanel: some View {
        let scope = contents.valueScopeTitles.contains { $0.scope == session.valuesScope }
            ? session.valuesScope : .document
        return ValuesPanel(
            scope: scope, text: contents.values(in: scope), report: session.values, contents: contents,
            commit: { text in edit("Change Values") { $0.setValues(text, in: scope) } },
            pick: { session.pickValues($0) },
            rename: { name, new in
                // Refused before anything is changed, with why.
                var trial = contents
                do { try trial.renameValue(name, to: new, in: scope) } catch { return error.localizedDescription }
                edit("Rename Value") { try? $0.renameValue(name, to: new, in: scope) }
                return nil
            },
            typed: { text in contents.values(asTyped: text, in: scope, measuring: session.evaluation) },
            select: { session.selection = [$0] },
            close: { session.showsValues = false },
            isInspector: true
        )
        // One panel to a scope: what was being typed into one is handed
        // over as it goes, not shown in the next.
        .id(scope)
    }

    /// Whether a tool in hand shows its settings in the inspector: when the
    /// inspector is up and is a column beside the canvas, not a sheet over
    /// it as it is in a compact window. Otherwise they float over the canvas.
    var toolIsInInspector: Bool {
        panels.inspector($showsInspector).wrappedValue && !isNarrow
    }

    /// Whether the hint — what the tool in hand expects, a sketch's with
    /// the solver's verdict under it — is at the top of the inspector
    /// rather than over the canvas: when the inspector is up beside the
    /// canvas holding the selection's inspector or a tool's, not the
    /// exports or the materials. Hidden, or a sheet, it leaves the hint
    /// where it can be seen, over the canvas.
    var hintIsInInspector: Bool {
        toolIsInInspector && (session.hasTool || (!showsExports && !showsMaterials))
    }

    /// Takes up a feature to change, as it was made (`editFeature`), with
    /// the inspector, where its settings are, opened for it if it was shut
    /// or put away, and taken back from the exports.
    func editFeature(_ feature: UUID) {
        showsExports = false
        showsMaterials = false
        #if os(iOS)
        // On an iPhone it is picked, and its settings come up from below as
        // the inspector has them for anything picked: each change goes into
        // the history as it is made, with no tool to finish or cancel.
        if isPhone {
            session.cancelAnyTool()
            session.finishSketch()
            session.planePick = nil
            session.selection = [feature]
            showDetailsOnPhone()
            return
        }
        #endif
        session.editFeature(feature, in: contents)
        panels.inspector($showsInspector).wrappedValue = true
    }

    /// The model, with the inspector over its foot for what was picked in
    /// the list. Not where the row answered a pick, of a tool in hand or a
    /// sketch's plane: the canvas is what is wanted then.
    private func showDetailsOnPhone() {
        showModelOnPhone()
        guard !session.hasTool, session.editing == nil, session.planePick == nil, session.referencePick == nil else { return }
        showsExports = false
        showsMaterials = false
        panels.inspector($showsInspector).wrappedValue = true
    }

    /// What a finger on the canvas drags, as the press it becomes would: a
    /// handle, or the part it is on. Asked where it lands, before it has gone
    /// anywhere.
    private func fingerHold(at point: CGPoint, in size: CGSize) -> FingerHold? {
        if session.isOnToolHandle(point, in: size) { return .handle }
        if let arrow = session.patternTool?.arrow { return session.isOnArrow(arrow.tip, point, in: size) ? .handle : nil }
        guard !session.hasTool else { return nil }
        if session.gizmoClick(at: point, in: size, contents: contents)
            || session.isOnArrow(session.blendArrow(in: contents)?.anchor, point, in: size) { return .handle }
        return session.thingHolds(at: point, in: size, contents: contents) ? .part : nil
    }

    /// A sketch's points and numbers are a finger's on an iPhone, which has
    /// no Pencil for them.
    private var fingerHoldsSketch: ((SIMD2<Double>, Double) -> Bool)? {
        guard isPhone else { return nil }
        return { session.sketchHolds(at: $0, tolerance: $1) }
    }

    /// Takes the inspector from over the canvas, where it lies over it, as
    /// what is done there begins: a sketch, a tool, a pick.
    private func putDetailsAway() {
        if detailsCoverModel { panels.inspector($showsInspector).wrappedValue = false }
    }

    /// Whether the inspector lies over the model: a sheet in a narrow
    /// window, as an iPhone's is and an iPad's can be made, and
    /// on a large one on its side a panel that dims the model, where the
    /// list is open too. With the list shut it is beside the model.
    private var detailsCoverModel: Bool { isNarrow || listIsBesideModel }

    /// Whether a large iPhone on its side has the list open beside the
    /// model, as an iPad does. It begins with it shut.
    private var listIsBesideModel: Bool {
        let shown = panels.columns($columns).wrappedValue
        return isPhone && !isNarrow && shown != .automatic && shown != .detailOnly
    }

    /// Slides the view to have a number typed on an iPhone's canvas clear of
    /// the hint, the rails and the keyboard, which leave little of it.
    private func bringClear(_ at: CGPoint, in size: CGSize) {
        guard isPhone, size.height > 0 else { return }
        func clear(_ value: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat { low < high ? min(max(value, low), high) : (low + high) / 2 }
        let to = CGPoint(
            x: clear(at.x, 110, size.width - 110),
            y: clear(at.y, session.renderClearance + (phoneRoom == .upright ? headHeight : 50) + 34, size.height - 60)
        )
        guard to != at else { return }
        let view = session.viewpoint.screenProjection(in: size, model: session.model)
        let step = 2 * session.viewpoint.visibleHalfHeight(in: session.model) / Float(size.height)
        let from = slid?.from ?? session.viewpoint.target
        let target = session.viewpoint.lookAt(in: session.model)
            - view.right * Float(to.x - at.x) * step + view.up * Float(to.y - at.y) * step
        session.viewpoint.target = target
        slid = (from, target)
    }

    /// Puts the view back where `bringClear` found it, unless a hand has
    /// moved it since.
    private func slideBack() {
        if let slid, session.viewpoint.target == slid.to { session.viewpoint.target = slid.from }
        slid = nil
    }

    /// How far down the view cube is, on an upright iPhone, to be under the
    /// crumb and the hint. Its picture has some room of its own at the top.
    private var cubeDrop: CGFloat { max(0, headHeight - 6) }

    /// Whether the rails are as tall as the canvas and keep under the crumb
    /// and the hint: a sketch's, where the window is as an upright iPhone's.
    private var railsAreTall: Bool { isUpright && session.editing != nil }

    /// Whether a sketch's number or equation is typed on the canvas of an
    /// iPhone on its side. The keyboard leaves room for the field alone: the
    /// crumb, the hint and what is picked wait until it is done.
    private var typingFillsCanvas: Bool {
        guard isPhone, phoneRoom != .upright, let editing = session.editing else { return false }
        return editing.editingDimension != nil || editing.editingEquation != nil
    }

    /// Whether a tool's card is on the canvas of an iPhone on its side, as
    /// tall as the canvas and at the left of the hint.
    private var cardIsBesideHint: Bool { phoneRoom == .sideways && session.hasTool && !toolIsInInspector }

    /// Whether there is room for the view cube beside the hint, the rails and
    /// a tool's card. An upright iPhone has none in a sketch, with a rail as
    /// tall as the canvas, nor has a large one on its side for the list, a
    /// tool's card and the hint as well.
    private var cubeHasRoom: Bool { !railsAreTall && !(cardIsBesideHint && listIsBesideModel) }

    /// What the crumb and the hint keep clear of at their sides, on an iPhone
    /// on its side: a tool's card, and the view cube.
    private var headSides: EdgeInsets {
        let cube = showsViewCube && cubeHasRoom
        if cardIsBesideHint { return EdgeInsets(top: 0, leading: RailMetrics.width + 308, bottom: 0, trailing: RailMetrics.width + (cube ? 116 : 8)) }
        return EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: listIsBesideModel && cube ? 110 : 0)
    }

    /// Brings the model up in place of the list, where a window has room
    /// for only one of them.
    private func showModelOnPhone() {
        if isNarrow { narrowColumn = .detail }
    }

    /// Goes from the column a narrow window shows to the other. A large
    /// iPhone being turned leaves `narrowColumn` at the one that is not
    /// shown, and set to what it is already it would do nothing.
    private func leave(_ shown: NavigationSplitViewColumn, for other: NavigationSplitViewColumn) {
        guard narrowColumn == other else { return narrowColumn = other }
        narrowColumn = shown
        Task { narrowColumn = other }
    }

    /// What the inspector's sheet is headed with, on an iPhone.
    private var inspectorTitle: String {
        switch inspectorPanel {
        case .exports: "Export"
        case .materials: "Materials"
        case .details: session.showsValues ? "Values" : "Details"
        }
    }

    func select(_ feature: UUID?, extending: Bool) {
        guard let feature else {
            if !extending { session.selection = [] }
            return
        }
        if extending {
            session.selection.formSymmetricDifference([feature])
        } else {
            session.selection = [feature]
        }
    }

    // MARK: The inspector

    /// What is in the inspector: the settings of the tool in hand, one of
    /// its other panels, or the selection's numbers.
    private var inspectorContent: some View {
        Watching {
        // The hint first, whatever the inspector holds, while it is
        // here and not over the canvas.
        Group {
        if let tool = session.tool, toolIsInInspector {
            // A tool in hand has the inspector until it is finished or
            // canceled; what was there before comes back after.
            ExtrudeInspector(
                tool: tool, failure: session.toolFailure, change: { session.updateTool($0) },
                cancel: { session.cancelTool() }, done: { session.finishTool() }
            )
            .environment(\.valueContext, ValueContext(
                contents: tool.contents, feature: tool.feature.id, report: session.values
            ))
            .inspectorColumnWidth(min: 260, ideal: 300, max: 420)
        } else if let pattern = session.patternTool, toolIsInInspector {
            PatternSettings(
                tool: pattern, failure: session.patternFailure, session: session, isPanel: false
            )
            .environment(\.valueContext, ValueContext(
                contents: pattern.contents, feature: pattern.feature.id, report: session.values
            ))
            .inspectorColumnWidth(min: 260, ideal: 300, max: 420)
        } else if let holes = session.holeTool, toolIsInInspector {
            HoleSettings(tool: holes, failure: session.holeFailure, session: session, isPanel: false)
                .environment(\.valueContext, ValueContext(contents: holes.contents, report: session.values))
                .inspectorColumnWidth(min: 260, ideal: 300, max: 420)
        } else if let fasteners = session.fastenerTool, toolIsInInspector {
            FastenerSettings(tool: fasteners, failure: session.fastenerFailure, session: session, isPanel: false)
                .environment(\.valueContext, ValueContext(contents: fasteners.contents, report: session.values))
                .inspectorColumnWidth(min: 260, ideal: 300, max: 420)
        } else if showsExports {
            exportPanel.inspectorColumnWidth(min: 260, ideal: 300, max: 420)
        } else if showsMaterials {
            materialsPanel.inspectorColumnWidth(min: 260, ideal: 300, max: 420)
        } else if session.showsValues {
            // Picked by their row in the list, alone: the document's
            // values or a part's or a body's own.
            valuesPanel.inspectorColumnWidth(min: 260, ideal: 320, max: 560)
        } else {
        InspectorView(contents: contents, session: session, update: { feature, action in
            edit(action) { contents in
                guard let index = contents.features.firstIndex(where: { $0.id == feature.id }) else { return }
                contents.features[index] = feature
            }
        }, editContents: { action, change in edit(action, change) }, editSketch: { id in contents.feature(id).map { session.editSketch($0) } },
        changeDrawing: { action, change in changeDrawing(action, change) },
        exportDrawing: { exportDrawing($0) },
        exportBOM: { exportBOM($0) },
        changeRender: { id, action, change in changeRender(id, action, change) },
        saveRender: { saveRender($0) },
        deleteRender: { deleteRender($0) },
        hasImportReport: !document.report.isEmpty, showImportReport: { showsReport = true })
        .environment(\.valueContext, ValueContext(
            contents: contents, feature: session.selection.count == 1 ? session.selection.first : nil,
            report: session.values
        ))
        .inspectorColumnWidth(min: 260, ideal: 300, max: 420)
        }
        }
        .environment(\.inspectorHint, inspectorHint)
        }
    }

    // MARK: Toolbar and menus

    /// The Model and View menus are the menu bar's alone, and their tools
    /// are on the rails: what is left here is the inspector's place, one
    /// button to each panel it holds, kept together.
    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup {
            Watching {
                Toggle("Export", systemImage: "square.and.arrow.up", isOn: showsInInspector(.exports))
                    .toggleStyle(.button)
                    .help("What the document exports and when, and the selected solid or the open drawing to send to another application")
            }
            Watching {
                Toggle("Materials", systemImage: "swatchpalette", isOn: showsInInspector(.materials))
                    .toggleStyle(.button)
                    .help("What the design is made of and what it weighs, and every material, to give to the selected solids or drag onto one")
            }
            Watching {
                Toggle("Details", systemImage: "sidebar.trailing", isOn: showsInInspector(.details))
                    .toggleStyle(.button)
                    .help("The selected feature's numbers")
            }
        }
        #if os(iOS)
        if isPhone {
            ToolbarItem {
                Watching { PhoneMenu(commands: viewCommands, sheet: $phoneSheet) }
            }
        }
        #endif
    }

    /// What View ▸ Isolate and the rail's Isolate draw alone: the bodies
    /// and parts of what is picked, in the list or on the canvas, one thing
    /// or several. None when anything picked is drawn in no body.
    var isolatable: [Isolation.Target]? { session.isolatable(session.selection, in: contents) }

    var viewCommands: ViewCommands {
        ViewCommands(
            viewpoint: ViewpointReference(get: { session.viewpoint }, set: { session.viewpoint = $0 }),
            look: session.look,
            turn: { session.turnView(to: $0) },
            fitAll: { session.fitAll() },
            fitSelection: session.fitSelection,
            isolate: isolatable.map { _ in { session.isolate(session.selection, in: contents) } },
            endIsolation: session.isolation == nil ? nil : { session.endIsolation() },
            isSectioned: session.isSectioned,
            toggleSection: session.openRender == nil ? { session.toggleSection() } : nil,
            render: { session.showsRender = true },
            zoom: canTurnByKeys && session.openRender == nil ? { zoomByKey($0) } : nil
        )
    }

    /// For the one boolean selected, its tools, each to be made the base
    /// in place of the one it has.
    private var basesToSwap: [ModelCommands.Base] {
        guard session.selection.count == 1, let id = session.selection.first, let feature = contents.feature(id),
              case let .boolean(boolean) = feature.kind else { return [] }
        return boolean.tools.map { tool in
            ModelCommands.Base(
                id: tool, title: contents.feature(tool)?.label ?? "Missing", refusal: contents.feature(tool)?.whyNotBase
            ) {
                edit("Swap Base and Tool") { $0.swapBase(of: id, with: tool) }
            }
        }
    }

    var modelCommands: ModelCommands {
        let selection = session.selection
        // Solids that can be combined: selected, drawn, and not sketches.
        let solids = contents.features.filter {
            selection.contains($0.id) && !$0.isSketch && !$0.isDecal && !$0.isNote
                && session.state(of: $0.id)?.isConsumed == false
        }
        let combined = solids.filter(\.canBeCombined)
        let picked = session.pickedEdges
        let pickedFaces = session.pickedFaces
        let pickedLoaded = session.pickedLoaded(in: contents)
        let pickedBlend = session.pickedBlend
        // Sketches to sweep or loft: the whole selection, in the order they
        // were made, none of them empty or already swept by something.
        let sketches = contents.features.filter { selection.contains($0.id) }
        let loftable = sketches.count == selection.count && sketches.count >= 2
            && sketches.allSatisfy { $0.isSketch && session.state(of: $0.id)?.isConsumed == false }
        let drawn = drawnSolids
        let exportable = solids.count == 1
            ? solids.first
            : (solids.isEmpty && drawn.count == 1 ? drawn.first : nil)

        return ModelCommands(
            insert: { insert($0) },
            boolean: combined.count >= 2 ? { operation in
                guard let boolean = Feature.Boolean(operation, of: combined) else {
                    problem = "Everything selected is an instance or a pattern of a body, which shows a solid made elsewhere and has none of its own to change. Select the solid to work on as well: the instances are then its tools."
                    return
                }
                edit(operation.title) { contents in
                    // An instance it uses is in the body from here on,
                    // given in the body's coordinates: brought into the
                    // body's part first, where it is in another, and kept
                    // where it stands either way (`keepSketchesInPlace`).
                    let partOf = contents.partOf
                    let elsewhere = boolean.tools.filter { tool in
                        contents.feature(tool)?.isInstance == true && partOf[tool] != partOf[boolean.target]
                    }
                    if !elsewhere.isEmpty { contents.move(Set(elsewhere), into: partOf[boolean.target]) }
                    let made = contents.add(
                        .boolean(boolean),
                        named: operation == .union ? "Union" : operation == .cut ? "Cut" : "Common"
                    )
                    session.selection = [made.id]
                }
            } : nil,
            bases: basesToSwap,
            fillet: pickedBlend.map { picked in { blend(picked, fillet: true) } },
            chamfer: pickedBlend.map { picked in { blend(picked, fillet: false) } },
            shell: pickedFaces.map { picked in
                { faceFeature("Shell", .shell(Feature.Shell(target: picked.target, faces: picked.faces))) }
            },
            draft: pickedFaces.map { picked in
                { faceFeature("Draft", .draft(Feature.Draft(target: picked.target, faces: picked.faces))) }
            },
            thread: pickedFaces.flatMap { picked in
                picked.faces.count == 1 ? { addThread(on: picked.target, face: picked.faces[0]) } : nil
            },
            offset: solids.count == 1 && pickedFaces == nil ? solids.first.map { solid in
                { faceFeature("Offset", .offset(Feature.Offset(target: solid.id))) }
            } : nil,
            thicken: pickedFaces.map { picked in
                { faceFeature("Thicken", .thicken(Feature.Thicken(target: picked.target, faces: picked.faces))) }
            },
            moveFaces: pickedFaces.map { picked in
                { faceFeature("Move Faces", .moveFaces(Feature.MoveFaces(target: picked.target, faces: picked.faces))) }
            },
            fullRound: pickedFaces.flatMap { picked in
                picked.faces.count == 3
                    ? { faceFeature("Full Round", .fullRound(Feature.FullRound(target: picked.target, faces: picked.faces))) }
                    : nil
            },
            // Picked faces, or with none picked the one solid selected,
            // which finishes every face of it. Polished to begin with: the
            // inspector has the rest.
            surfaceFinish: pickedFaces.map { picked in
                { faceFeature("Finish", .surface(Feature.Surface(
                    target: picked.target, faces: picked.faces, finish: SurfaceFinish(texture: .polished)
                ))) }
            } ?? (solids.count == 1 ? solids.first.map { solid in
                { faceFeature("Finish", .surface(Feature.Surface(
                    target: solid.id, finish: SurfaceFinish(texture: .polished)
                ))) }
            } : nil),
            decal: pickedFaces.flatMap { picked in
                picked.faces.count == 1 ? { addDecal(on: picked.target, face: picked.faces[0]) } : nil
            },
            note: { addNote(at: session.selection.count == 1 ? session.selection.first : nil) },
            // On the faces picked, of however many parts, or with none
            // picked on the bodies selected, whole.
            fixture: pickedLoaded.isEmpty ? nil : { stress("Fixture", .fixture(Feature.Fixture(on: pickedLoaded))) },
            load: pickedLoaded.isEmpty ? nil : { stress("Load", .load(Feature.Load(on: pickedLoaded))) },
            sweepAlongPath: loftable && sketches.count == 2 ? {
                session.finishSketch()
                edit("Sweep") { contents in
                    let body = session.startsNewBody ? nil : session.activeBody(in: contents)
                    let made = contents.sweep(sketches[0].id, along: sketches[1].id, onto: body)
                    session.selection = [made.id]
                    session.startsNewBody = false
                }
            } : nil,
            loft: loftable ? {
                session.finishSketch()
                edit("Loft") { contents in
                    let body = session.startsNewBody ? nil : session.activeBody(in: contents)
                    let made = contents.loft(sketches.map(\.id), onto: body)
                    session.selection = [made.id]
                    session.startsNewBody = false
                }
            } : nil,
            sheet: session.extrudable(in: contents).map { sketch in
                {
                    session.finishSketch()
                    edit("Sheet") { contents in
                        let made = contents.sheet(of: sketch.id)
                        session.selection = [made.id]
                    }
                }
            },
            bend: picked.flatMap { picked in
                contents.sheetThickness(of: picked.target) == nil ? nil : { bendWalls(picked) }
            },
            unfold: pickedFaces.flatMap { picked in
                guard picked.faces.count == 1, session.pickedPlane != nil,
                      contents.sheetThickness(of: picked.target) != nil
                else { return nil }
                return { unfoldSheet(from: picked.faces[0]) }
            },
            delete: selection.isEmpty ? nil : { edit("Delete") { $0.remove(session.deletion(in: $0)) } },
            toggleSuppressed: selection.isEmpty ? nil : {
                edit("Suppress or Resume") { toggle(\.isSuppressed, of: selection, in: &$0) }
            },
            newSketch: {
                session.cancelAnyTool()
                session.planePick = nil
                session.newSketch(on: $0.placement)
            },
            sketchOnFace: session.pickedPlane.map { plane in { session.newSketch(on: plane, host: session.pickedHost) } }
                ?? session.pickedDatumPlane.map { datum in { session.newSketch(onDatum: datum) } }
                ?? session.pickedOriginPlane.map { origin in { session.newSketch(onOrigin: origin) } },
            editSketch: onlySketch.map { sketch in { session.editSketch(sketch) } },
            sweep: onlySketch.map { sketch in
                { shape in
                    let body = sweepTarget(for: sketch.id)
                    // Nothing is cut from no body, or from one with nothing in it yet.
                    guard shape.isAdditive || (body != nil && contents.feature(body)?.isEmptyBody != true) else { return false }
                    session.finishSketch()
                    let regions = session.pickedRegions(of: sketch.id)
                    edit(shape.title) { contents in
                        if let made = contents.sweep(sketch.id, as: shape, onto: body, regions: regions) {
                            session.selection = [made.id]
                            session.startsNewBody = false
                            if let body = contents.body(containing: made.id)?.base { session.makeActive(body: body) }
                        }
                    }
                    return true
                }
            },
            canSweep: { shape in
                guard let sketch = onlySketch else { return false }
                if shape.isAdditive { return true }
                let body = sweepTarget(for: sketch.id)
                return body != nil && contents.feature(body)?.isEmptyBody != true
            },
            newBody: { newBody() },
            importFile: { isImporting = true },
            exportStep: exportable.map { feature in { export(feature) } },
            exportText: { exportAsOneFile() },
            addDatum: { session.addDatum($0) },
            newDrawing: drawn.isEmpty ? nil : { newDrawing() },
            newBOM: { newBOM() },
            newRender: drawn.isEmpty ? nil : { newRender() },
            exportDrawing: contents.drawing(session.openDrawing) == nil ? nil : { exportDrawing($0) },
            exportMesh: drawn.isEmpty ? nil : { exportMesh($0) },
            exportSketch: sketches.count == 1 && selection.count == 1 && sketches[0].isSketch
                ? { [sketch = sketches[0]] format in exportSketch(sketch, as: format) } : nil,
            printDocument: { printDocument() },
            toggleValues: {
                if session.showsValues { session.showsValues = false } else { session.pickValues(session.valuesScope) }
            },
            showsValues: session.showsValues
        )
    }

    /// The body a feature swept from `sketch` goes onto: the one the sketch
    /// was drawn in (`Feature.inBody`), or whose face it was started on,
    /// and otherwise the active one.
    private func sweepTarget(for sketch: UUID) -> UUID? {
        guard !session.startsNewBody else { return nil }
        // Not a body a boolean has used up, which is part of another solid.
        if let drawnIn = contents.feature(sketch)?.inBody, let body = contents.body(containing: drawnIn), body.base == drawnIn,
           !contents.features.contains(where: { $0.tools.contains(body.tip) }) {
            return body.base
        }
        if let host = session.sketchHosts[sketch], let body = contents.body(containing: host) {
            return body.base
        }
        return session.activeBody(in: contents)
    }

    /// The one sketch selected, when that is the whole selection.
    private var onlySketch: Feature? {
        guard session.selection.count == 1, let feature = contents.feature(session.selection.first),
              feature.isSketch else { return nil }
        return feature
    }

    var drawnSolids: [Feature] {
        let states = session.evaluation.states
        return contents.features.filter { Self.isDrawnSolid($0, in: states) }
    }

    /// Whether there are any, without going over them all.
    var hasDrawnSolids: Bool {
        let states = session.evaluation.states
        return contents.features.contains { Self.isDrawnSolid($0, in: states) }
    }

    /// The states are read from the session once for all the features, and
    /// not for each: reading what is observed costs more than the rest.
    private static func isDrawnSolid(_ feature: Feature, in states: [UUID: Evaluation.State]) -> Bool {
        guard !feature.isSketch, !feature.isOptical, !feature.isStudy, !feature.isPart, !feature.isDecal, !feature.isNote,
              !feature.isSuppressed, !feature.isEmptyBody, let state = states[feature.id] else { return false }
        return !state.isConsumed && state.error == nil
    }

    private func insert(_ primitive: ModelCommands.Primitive) {
        edit("Add \(primitive.title)") { contents in
            // A body with nothing in it yet, when that is the active one.
            let empty = session.activeBody(in: contents).flatMap { contents.feature($0)?.isEmptyBody == true ? $0 : nil }
            let made: Feature
            switch primitive {
            case .box: made = contents.add(.box(Feature.Box()), named: "Box")
            case .cylinder: made = contents.add(.cylinder(Feature.Cylinder()), named: "Cylinder")
            case .sphere: made = contents.add(.sphere(Feature.Sphere()), named: "Sphere")
            case .cone: made = contents.add(.cone(Feature.Cone()), named: "Cone")
            case .torus: made = contents.add(.torus(Feature.Torus()), named: "Torus")
            case .wedge: made = contents.add(.wedge(Feature.Wedge()), named: "Wedge")
            case .ellipsoid: made = contents.add(.ellipsoid(Feature.Ellipsoid()), named: "Ellipsoid")
            case .tetrahedron: made = contents.add(.polyhedron(Feature.Polyhedron(.tetrahedron)), named: "Tetrahedron")
            case .octahedron: made = contents.add(.polyhedron(Feature.Polyhedron(.octahedron)), named: "Octahedron")
            case .dodecahedron: made = contents.add(.polyhedron(Feature.Polyhedron(.dodecahedron)), named: "Dodecahedron")
            case .icosahedron: made = contents.add(.polyhedron(Feature.Polyhedron(.icosahedron)), named: "Icosahedron")
            case .fastener:
                // On the round edge picked, of the size that fits it.
                var fastener = Feature.Fastener()
                let picked = session.pickedSeat(in: contents)
                if let picked {
                    fastener.seat = picked.seat
                    fastener.fit(to: picked.circle)
                } else if let circle = session.pickedCircle {
                    fastener.fit(to: circle)
                }
                made = contents.add(.fastener(fastener), named: "Screw")
                if let picked, let index = contents.features.firstIndex(where: { $0.id == made.id }) {
                    contents.features[index].container = picked.container
                }
            case .lens:
                // At the origin, facing the light that comes along Z.
                made = contents.add(.lens(Feature.Lens()), named: "Lens")
            case .cylinderLens:
                made = contents.add(.cylinderLens(.planoConvex), named: "Cylinder Lens")
            case .lightSource:
                // Behind the origin, looking at it; the detector goes the same way in front.
                var source = Feature.LightSource()
                source.placement.position = SIMD3(0, 0, -50)
                made = contents.add(.source(source), named: "Light")
            case .detector:
                var detector = Feature.Detector()
                detector.placement.position = SIMD3(0, 0, 50)
                made = contents.add(.detector(detector), named: "Detector")
            case .thermalStudy:
                // Of the bodies, parts and instances selected, where any
                // is: otherwise of every part.
                var study = Feature.ThermalStudy.inAir
                study.parts = session.partsSelected(in: contents)
                made = contents.add(.thermal(study), named: "Thermal")
            case .structuralStudy:
                var study = Feature.StructuralStudy()
                study.parts = session.partsSelected(in: contents)
                made = contents.add(.structural(.study(study)), named: "Stress")
            case .heat:
                // The faces picked, of however many parts, or the parts
                // selected, whole, or the last one made; which can be
                // changed in the inspector.
                let picked = session.pickedLoaded(in: contents)
                if !picked.isEmpty {
                    made = contents.add(.heat(Feature.Heat(on: picked)), named: "Heat")
                    session.subSelection = []
                    break
                }
                guard let part = drawnSolids.last else { return }
                made = contents.add(.heat(Feature.Heat(part: part.id)), named: "Heat")
            }
            // A plain solid added while a body with nothing in it is the
            // active one is that body's first.
            switch primitive {
            case .box, .cylinder, .sphere, .cone, .torus, .wedge, .ellipsoid, .tetrahedron, .octahedron, .dodecahedron, .icosahedron:
                if let empty, contents.fillEmptyBody(empty, with: made.id) {
                    session.makeActive(body: made.id)
                    if session.status == Self.emptyBodyHint { session.status = nil }
                }
            default: break
            }
            session.selection = [made.id]
        }
    }

    private func blend(_ blend: Feature.Blend, fillet: Bool) {
        // Of the edges picked, or of the faces picked, whole.
        leftOut(of: fillet ? "fillet" : "chamfer", edges: session.pickedEdges != nil)
        edit(fillet ? "Fillet" : "Chamfer") { contents in
            let made = contents.add(fillet ? .fillet(blend) : .chamfer(blend), named: fillet ? "Fillet" : "Chamfer")
            // The solid the edges were on is about to be replaced by the
            // blended one, whose faces are numbered afresh.
            session.subSelection = []
            session.selection = [made.id]
        }
    }

    /// Bends a wall up along each picked edge of a sheet, to set in the
    /// inspector.
    private func bendWalls(_ picked: (target: UUID, edges: [EdgeReference])) {
        leftOut(of: "bend", edges: true)
        edit("Bend") { contents in
            guard let made = contents.bend(picked.edges, of: picked.target) else { return }
            // The sheet the edges were on is about to be replaced by the
            // bent one, whose faces are numbered afresh.
            session.subSelection = []
            session.selection = [made.id]
        }
    }

    /// Lays the sheet flat from the picked face, beside it.
    private func unfoldSheet(from face: FaceReference) {
        edit("Unfold") { contents in
            let made = contents.unfold(from: face)
            session.subSelection = []
            session.selection = [made.id]
        }
    }

    /// Says how many of the picked edges, or faces, the feature about to be
    /// made does not have, for their having no name: the pick is cleared
    /// once it is made, and what was said of it then would go with it.
    private func leftOut(of made: String, edges: Bool) {
        let count = session.unusablePicks.count { pick in
            if case .edge = pick.element { edges } else { !edges }
        }
        guard count > 0 else { return }
        let what = edges ? (count == 1 ? "edge" : "edges") : (count == 1 ? "face" : "faces")
        session.status = "\(count) picked \(what) with no name \(count == 1 ? "was" : "were") left out of the \(made)."
    }

    /// Holds or loads the picked faces, for a structural study, adding the
    /// study too where there is none yet.
    private func stress(_ name: String, _ structural: Feature.Structural) {
        leftOut(of: name.lowercased(), edges: false)
        edit(name) { contents in
            let hasStudy = contents.features.contains { if case .structural(.study) = $0.kind { true } else { false } }
            if !hasStudy { _ = contents.add(.structural(.study(Feature.StructuralStudy())), named: "Stress") }
            let made = contents.add(.structural(structural), named: name)
            session.subSelection = []
            session.selection = [made.id]
        }
    }

    /// Adds a shell or a draft of the picked faces, to set in the inspector.
    private func faceFeature(_ name: String, _ kind: Feature.Kind) {
        leftOut(of: name.lowercased(), edges: false)
        edit(name) { contents in
            let made = contents.add(kind, named: name)
            // The solid the faces were on is about to be replaced, and the
            // new one's faces are numbered afresh.
            session.subSelection = []
            session.selection = [made.id]
        }
    }

    /// Adds a thread on the picked face, where it is a cylinder: the
    /// standard size that fits its diameter, or the nearest, cosmetic and
    /// the whole length of it, to set in the inspector.
    private func addThread(on target: UUID, face: FaceReference) {
        Task {
            guard let solid = await session.evaluator.builtSolid(of: target) else { return }
            let found: ThreadFace
            do {
                found = try Kernel.threadFace(solid, face: face)
            } catch {
                problem = "A thread goes on a cylindrical face, a shaft's side or a bore's wall: \(face.title) is not one."
                return
            }
            guard let size = ThreadSize.nearest(diameter: found.diameter, isInner: found.isInner) else { return }
            faceFeature("Thread", .thread(Feature.Thread(target: target, face: face, thread: HoleThread(size: size.name))))
        }
    }

    /// Asks for a picture and puts it on the picked face, in the middle and
    /// small enough to fit, to place in the inspector.
    private func addDecal(on target: UUID, face: FaceReference) {
        // The face as it is drawn, for how much room there is on it.
        let picked = session.subSelection.compactMap { element -> (part: Int, face: Int)? in
            if case let .face(number) = element.element { (element.objectID, number) } else { nil }
        }.first
        let mesh = picked.flatMap { picked in session.model.parts.first { $0.id == picked.part }?.mesh }
        var room: SIMD2<Double>?
        if let mesh, let picked {
            guard let frame = try? DecalFrame(of: mesh, faces: [picked.face]) else {
                problem = "A decal goes on a flat face or on a cylinder, and \(face) is neither."
                return
            }
            room = frame.extent(of: mesh, faces: [picked.face])
        }
        // A picture dropped on the window is the one; otherwise ask.
        let dropped = droppedPicture
        droppedPicture = nil
        guard let chosen = dropped ?? DecalPicker.choose(problem: { problem = $0 }) else { return }
        edit("Add Decal") { contents in
            var decal = Feature.Decal(on: target, face: face, image: chosen.image)
            if let room, room.x > 0, room.y > 0 {
                // Six tenths of the way across the face, or up it,
                // whichever the picture reaches first.
                decal.width = 0.6 * min(room.x, room.y / chosen.image.aspect)
            }
            let made = contents.add(.decal(decal), named: chosen.name)
            session.subSelection = []
            session.selection = [made.id]
        }
    }

    /// Adds a note, in the part `id` or after the feature it is, to write
    /// in the Inspector.
    func addNote(at id: UUID?) {
        edit("Add Note") { contents in
            let made = contents.addNote(at: id)
            session.subSelection = []
            session.selection = [made.id]
        }
    }

    /// Hides `ids`, or shows them if they are all hidden already: a sketch
    /// something is built from counts as hidden until it is kept shown.
    func toggleShown(_ ids: Set<UUID>, in contents: inout DocumentContents) {
        contents.toggleShown(ids, used: ids.filter { session.state(of: $0)?.isConsumed == true })
    }

    func toggle(_ flag: WritableKeyPath<Feature, Bool>, of ids: Set<UUID>, in contents: inout DocumentContents) {
        // All on, unless they all already are.
        let all = contents.features.filter { ids.contains($0.id) }.allSatisfy { $0[keyPath: flag] }
        for index in contents.features.indices where ids.contains(contents.features[index].id) {
            contents.features[index][keyPath: flag] = !all
        }
    }

    // MARK: Editing

    /// Changes the history as one step that Undo takes back.
    func edit(_ action: String, _ change: (inout DocumentContents) -> Void) {
        guard document.isLoaded else { return }
        var changed = document.contents
        change(&changed)
        // A body with nothing in it is its first solid from when one is
        // made for it, and what was active as the one is active as the other.
        let filled = changed.fillEmptyBodies()
        if let chosen = session.chosenBody, let first = filled[chosen] { session.chosenBody = first }
        if !filled.isEmpty, session.status == Self.emptyBodyHint { session.status = nil }
        for (empty, first) in filled {
            // An origin shown by its eye stays shown, and the body's row
            // open or shut as it was.
            if session.shownOrigins.remove(empty) != nil { session.shownOrigins.insert(first) }
            session.hiddenEmptyOrigins.remove(empty)
            if session.pickedOriginRows.remove(empty) != nil { session.pickedOriginRows.insert(first) }
            let was = "body-\(empty.uuidString)", now = "body-\(first.uuidString)"
            if session.collapsedRows.remove(was) != nil { session.collapsedRows.insert(now) } else { session.expandedRows.insert(now) }
        }
        // Whatever name the change let go of is not given out again.
        changed.retireNames(goneSince: document.contents)
        // Each body's features together and the body built whole, which is
        // how it is written: what names it from outside finds it finished
        // now as it will when the document is opened again.
        changed = changed.inBodyOrder(since: document.contents)
        // A sketch taken into a body, or out of one, stays where it stands.
        changed.keepSketchesInPlace(since: document.contents)
        // One stress study is open at a time: one this opened shuts the rest.
        changed.keepOneStudyOpen(since: document.contents)
        // What a study is solved with is its own, and written in its braces.
        changed.keepConditionsInStudies()
        session.adopt(&changed, since: document.contents)
        // What is held goes with what it is held to, by the mates as they
        // were last built: a thing moved takes with it what is held to it,
        // in the same step.
        changed.settle(since: document.contents, with: session.evaluation.mates)
        // Each part's statements together, so that what is new in a part
        // goes at the end of that part's run in model.cadmium, not of the file.
        changed = changed.inPartOrder()
        // The numbers that are worked out from the document's values, as
        // the values and their calculations now stand.
        changed.resolveValues(since: document.contents)
        // What was made is called what nothing written beside it is, now
        // that it is in its part and its body: `Extrude` in a body with
        // none, whatever the other bodies have.
        changed.settleNames(since: document.contents)
        // What a fastener nobody has named is called follows what it is.
        changed.nameFasteners()
        guard changed != document.contents else { return }
        let before = document.contents
        replace(with: changed, action: action)
        // A mate that now holds otherwise: what it moves goes there on the
        // canvas, and does not jump (MateGlide.swift).
        if changed.hasMateChanged(since: before) { session.glideThings(from: before, to: changed) }
    }

    /// Gives a body a name, by its first feature: from its row in the list
    /// or from the crumb over the canvas.
    func renameBody(_ base: UUID, to name: String) {
        edit("Rename Body") { $0.renameBody(base, to: name) }
    }

    /// Gives a feature or a part a name: from its row in the list or from
    /// the crumb over the canvas.
    func rename(_ id: UUID, to name: String, action: String = "Rename") {
        edit(action) { $0.rename(id, to: name) }
        // The sketch open says its name under Exit Sketching.
        if session.editing?.featureID == id, let feature = document.contents.feature(id) { session.editing?.label = feature.label }
    }

    /// Gives a piece of the crumb over the canvas a name.
    func rename(_ step: ScopeStep, to name: String) {
        switch step.kind {
        case .part: rename(step.id, to: name, action: "Rename Part")
        case .body: renameBody(step.id, to: name)
        case .sketch: rename(step.id, to: name)
        }
    }

    /// Sets how much of the parts a stress study picks out at the worst
    /// end of what it colors them by (`StructuralStudy.highest`), from
    /// the legend's slider: one step Undo takes back.
    func setHighest(_ share: Double, of study: UUID) {
        edit("Change Highlight") { contents in
            guard let index = contents.features.firstIndex(where: { $0.id == study }),
                  case var .structural(.study(changed)) = contents.features[index].kind else { return }
            changed.highest = share
            contents.features[index].kind = .structural(.study(changed))
        }
    }

    /// Writes where a study is looked at from onto the study, in the
    /// document. It is no step of the history: looking at the results is
    /// not changing the model, so Undo has nothing of it to take back, and
    /// what Undo does take back leaves the look as it is (`replace`). The
    /// document is told there is something to save all the same.
    func keepStudyView(_ view: StudyView, of study: UUID) {
        guard document.isLoaded, let index = document.contents.features.firstIndex(where: { $0.id == study }),
              document.contents.features[index].studyView != view else { return }
        document.contents.features[index].studyView = view
        document.noteChange()
    }

    private func replace(with contents: DocumentContents, action: String) {
        let previous = document.contents
        document.contents = contents
        undoManager?.registerUndo(withTarget: session) { _ in
            MainActor.assumeIsolated {
                // What Undo puts back is the history as it was, looked at
                // as it is now: a study's view is kept outside the steps.
                let undone = document.contents
                replace(with: previous.lookedAt(as: document.contents), action: action)
                // What that moves goes back on the canvas, and does not
                // jump: an undo and a redo alike (MateGlide.swift).
                session.glideThings(from: undone, to: document.contents)
            }
        }
        undoManager?.setActionName(action)
    }

    // MARK: Files

    /// Brings files into the document, all of them as one step, with one
    /// report. What cannot be read is said, and the rest comes in.
    private func importFiles(_ urls: [URL]) {
        var opened = [OpenedDocument]()
        var names = [String]()
        var problems = [String]()
        for url in urls {
            let name = url.lastPathComponent
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                var one = try DocumentContents.open(url)
                if urls.count > 1 {
                    // Two files may each have a Body, and the report says
                    // whose is whose.
                    for index in one.report.indices {
                        one.report[index].object = "\(names.count) \(one.report[index].object)"
                        one.report[index].label = "\(name): \(one.report[index].label)"
                    }
                    one.summary = one.summary.map { "\(name): \($0)" }
                }
                opened.append(one)
                names.append(name)
            } catch {
                problems.append(urls.count > 1 ? "\(name): \(error.localizedDescription)" : error.localizedDescription)
            }
        }
        if !problems.isEmpty { problem = problems.joined(separator: "\n") }
        guard !opened.isEmpty else { return }
        edit(names.count == 1 ? "Import \(names[0])" : "Import \(names.count) Files") { contents in
            for one in opened { contents.merge(one.contents) }
        }
        let summaries = opened.compactMap(\.summary)
        document.report = opened.flatMap(\.report)
        document.importSummary = summaries.isEmpty ? nil : summaries.joined(separator: "\n")
        session.status = document.importSummary
        if !document.report.allSatisfy({ $0.outcome == .translated }) { showsReport = true }
    }

    /// What the canvas shows, for someone who cannot see it.
    private var canvasDescription: String {
        let solids = drawnSolids
        guard !solids.isEmpty else { return "Empty" }
        let selected = solids.filter { session.selection.contains($0.id) }.map(\.label)
        var text = solids.count == 1 ? "1 solid" : "\(solids.count) solids"
        text += ", \(session.look.drawStyle.title.lowercased())"
        if !selected.isEmpty { text += ", selected: \(selected.joined(separator: ", "))" }
        return text
    }

    /// Opens the rows and panels as they were when the document was last
    /// looked at here, and the view too if the model is up already. Not
    /// before the document has been read: its rows are known by what is in
    /// it.
    private func recall() {
        if let extra {
            // Another window starts as the one it was opened from was.
            guard document.isLoaded, kept == nil else { return }
            kept = KeptView()
            session.collapsedRows = extra.start.collapsedRows
            session.expandedRows = extra.start.expandedRows
            showsInspector = extra.start.showsInspector
            session.showsValues = extra.start.showsValues
            restoreView()
            return
        }
        guard document.isLoaded, let fileURL, kept == nil, let found = KeptView.load(for: fileURL) else { return }
        kept = found
        let rows = KeptView.rows(in: contents)
        session.collapsedRows = Set(found.collapsedRows.compactMap { rows.id[$0] })
        session.expandedRows = Set(found.expandedRows.compactMap { rows.id[$0] })
        // On an iPhone the inspector is over the model, not beside it: a
        // document opens on the model.
        if !isPhone {
            showsInspector = found.showsInspector
            session.showsValues = found.showsValues
        }
        restoreView()
    }

    /// Looks at the model as it was last looked at, once there is a model,
    /// or the meshes kept of it.
    private func restoreView() {
        if let extra {
            // The very view, where it looks at as well as from where; the
            // canvas's shape is this window's.
            guard session.hasBuilt || session.hadInterim else { return }
            var viewpoint = extra.start.viewpoint
            viewpoint.aspect = session.viewpoint.aspect
            session.viewpoint = viewpoint
            return
        }
        guard session.hasBuilt || session.hadInterim, let text = kept?.view, let stored = StoredView(text: text) else { return }
        stored.apply(to: &session.viewpoint)
    }

    /// An Apple Pencil set to go back to the last tool: in a sketch, the
    /// drawing tool is put down for the select tool, and taken up again.
    func pencilSwapped() {
        if let tool = session.editing?.tool {
            if tool == .select {
                session.editing?.tool = pencilTool
            } else {
                pencilTool = tool
                session.editing?.tool = .select
            }
        }
    }

    /// Takes in files dropped on the window. Whether any was taken.
    @discardableResult
    func drop(_ urls: [URL]) -> Bool {
        defer { urls.forEach(DroppedFile.discard) }
        guard document.isLoaded else { return false }
        var taken = false
        var models = [URL]()
        for url in urls where url.isFileURL {
            if DroppedFile.isPicture(url) {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                guard let data = try? Data(contentsOf: url), let image = DecalImage(data: data) else {
                    problem = "\(url.lastPathComponent) is not a PNG or a JPEG that can be read."
                    continue
                }
                guard let place = modelCommands.decal else {
                    problem = "Select the one face the picture goes on, then drop it."
                    continue
                }
                droppedPicture = (image, DecalPicker.name(for: url))
                place()
                taken = true
            } else if DroppedFile.isModel(url) {
                models.append(url)
                taken = true
            }
        }
        if !models.isEmpty { importFiles(models) }
        return taken
    }

    /// The whole document as one file, imports and all, for sending
    /// somewhere a folder cannot go.
    private func exportAsOneFile() {
        do {
            exportName = fileURL?.deletingPathExtension().lastPathComponent ?? "Model"
            exported = ExportedFile(data: try document.contents.encoded(), type: .dimensionalText)
        } catch {
            problem = error.localizedDescription
        }
    }

    /// Shows a body or a part again, beside itself: what the sidebar's Make
    /// an Instance does, and the Model menu's.
    func makeInstance(of id: UUID) {
        edit("Make an Instance") { contents in
            // Beside what it shows, clear of it along X, so
            // that the two are not one on top of the other.
            let across = session.extents(of: contents.feature(id)?.isPart == true
                ? Array(contents.members(of: id)) : [contents.body(containing: id)?.tip ?? id]).x
            // From where the thing itself stands in its part: a part's
            // own placement, or a body's, which an instance's replaces.
            var placement = Placement.identity
            switch contents.feature(id)?.kind {
            case let .part(part): placement = part.placement
            case let .instance(shown): placement = shown.standing { contents.feature($0) }
            default: placement = contents.feature(contents.body(containing: id)?.base ?? id)?.bodyPlacement ?? .identity
            }
            placement.position.x += across * 1.25
            guard let made = contents.instance(of: id, at: placement) else { return }
            session.selection = [made.id]
        }
    }

    // MARK: Drawings

    /// Puts a drawing's sheet up in place of the model.
    func openDrawing(_ id: UUID) {
        session.cancelAnyTool()
        session.planePick = nil
        session.exitSketch()
        session.picksProjections = false
        session.openDrawing = id
    }

    /// Makes a drawing of what is selected, named for it, or with nothing
    /// selected of every solid, named for the document's top element; with
    /// the usual four views, and opens it with the other views on offer.
    private func newDrawing() {
        let solids = Set(drawnSolids.map(\.id))
        // What is picked, as what is drawn of it: a part, a solid, or for a
        // feature in a body, the body's solid.
        var picked = [UUID]()
        for feature in contents.features where session.selection.contains(feature.id) {
            let drawn = feature.isPart || solids.contains(feature.id)
                ? feature.id : contents.body(containing: feature.id).map(\.tip).flatMap { solids.contains($0) ? $0 : nil }
            if let drawn, !picked.contains(drawn) { picked.append(drawn) }
        }
        // With nothing picked, what holds every solid, so that what is
        // added to it later is drawn too: the one part at the top, or
        // everything in the document.
        guard !picked.isEmpty || !solids.isEmpty else { return }
        let whole = picked.isEmpty ? contents.wholeDrawingSources(solids: solids) : nil
        let everything = picked.isEmpty && whole == nil
        let sources = picked.isEmpty ? whole ?? [] : picked
        let title = picked.isEmpty
            ? whole.map { $0.map(drawnName).joined(separator: ", ") } ?? topTitle
            : picked.map(drawnName).joined(separator: ", ")
        var probe = Drawing(name: "")
        probe.sources = sources
        probe.drawsEverything = everything
        let bodies = contents.bodies(drawnBy: probe)
        let extents = session.extents(of: bodies), picture = session.pictureOutline(of: bodies)
        let date = Date.now.formatted(.iso8601.year().month().day())
        var made: UUID?
        edit("New Drawing") { contents in
            made = contents.addDrawing(
                of: sources, extents: extents, title: title, date: date, picture: picture, everything: everything
            ).id
        }
        if let made {
            openDrawing(made)
            session.picksProjections = true
        }
    }

    /// Adds a body with nothing made in it yet, in the active part, and
    /// makes it the active body: a sketch drawn next is drawn in it, and the
    /// first solid made from that is the body (`fillEmptyBodies`).
    func newBody() {
        edit("New Body") { contents in
            let body = contents.addEmptyBody(in: session.activePart(in: contents))
            session.selection = []
            session.makeActive(body: body.id)
            session.status = Self.emptyBodyHint
        }
    }

    /// What is said under the canvas of a body just added, until it has a solid.
    private static let emptyBodyHint = "The new body is empty: sketch on a plane of its origin, then extrude or revolve the sketch."

    /// Adds an empty part in the active one, and makes it the active one
    /// itself: what is made next is made in it.
    func newPart() {
        edit("New Part") { contents in
            let home = session.activePart(in: contents)
            let part = contents.add(.part(Feature.Part()), named: "Part")
            contents.features[contents.features.count - 1].container = home
            session.selection = [part.id]
            session.makeActive(part: part.id)
        }
    }

    /// Adds a bill of materials of the whole document, and puts its table up.
    func newBOM() {
        var made: UUID?
        edit("New Bill of Materials") { made = $0.addBOM().id }
        if let made {
            session.cancelAnyTool()
            session.exitSketch()
            session.openBOM = made
        }
    }

    /// A bill of materials as CSV, to where the person says.
    func exportBOM(_ id: UUID) {
        guard let bom = contents.bom(id) else { return }
        exportName = bom.name
        exported = ExportedFile(data: Data(contents.table(of: bom).csv(for: bom).utf8), type: .commaSeparatedText)
    }

    /// Adds a copy of a bill of materials, under a name of its own, and
    /// puts it up.
    func duplicateBOM(_ id: UUID) {
        guard let bom = contents.bom(id) else { return }
        var made: UUID?
        edit("Duplicate Bill of Materials") { contents in
            var copy = bom
            copy.id = UUID()
            copy.name = contents.freeBOMName(bom.name)
            contents.boms.lists.append(copy)
            made = copy.id
        }
        session.openBOM = made
    }

    /// What a drawing of `id` is called: a part's name, or the name of
    /// the body whose solid it is, or its own.
    private func drawnName(_ id: UUID) -> String {
        if let body = contents.body(containing: id), body.tip == id { return body.label }
        return contents.feature(id)?.label ?? ""
    }

    /// What a drawing of the whole document is called: its one top-level
    /// part or body, or the document's name where there are several.
    private var topTitle: String {
        let solids = Set(drawnSolids.map(\.id))
        let tops = contents.tree.filter { node in
            if node.isBody { return true }
            guard case let .feature(feature) = node.content else { return false }
            return feature.isPart || solids.contains(feature.id)
        }
        if tops.count == 1, let top = tops.first {
            if case let .body(label, _, _) = top.content { return label }
            return drawnName(top.featureID)
        }
        return fileURL?.deletingPathExtension().lastPathComponent ?? drawnName(drawnSolids.first?.id ?? UUID())
    }

    /// Changes the open drawing as one step that Undo takes back.
    func changeDrawing(_ action: String, _ change: (inout Drawing) -> Void) {
        guard let id = session.openDrawing else { return }
        // What it lays out for itself is first put where it is on the
        // sheet, for a change made by where the views are; that is not
        // saved, and is worked out again whenever the sheet is drawn.
        let geometry = session.drawingGeometry
        edit(action) { contents in
            guard let index = contents.drawings.firstIndex(where: { $0.id == id }) else { return }
            contents.drawings[index].arrange(in: geometry)
            change(&contents.drawings[index])
        }
    }

    /// A sketch's profile as a flat drawing, true to size: DXF or SVG.
    func exportSketch(_ feature: Feature, as format: SketchExportFormat) {
        guard case let .sketch(sketch) = feature.kind else { return }
        // What it projects where the model now puts it, as it is drawn.
        let shown = session.state(of: feature.id)?.sketch ?? sketch
        guard shown.geometry.contains(where: { !$0.isConstruction && $0.kind != .point && $0.kind != .other }) else {
            problem = "“\(feature.label)” has nothing to export: it is all construction and points, which are not cut."
            return
        }
        exportName = feature.label
        exported = ExportedFile(
            data: Data(SketchExport.file(shown.geometry, as: format).utf8), type: format == .dxf ? .dxf : .svg
        )
    }

    /// The solids as triangles, as they are drawn: USDZ, STL or 3MF.
    func exportMesh(_ format: MeshFormat) {
        do {
            exportName = fileURL?.deletingPathExtension().lastPathComponent ?? "Model"
            let data = switch format {
            case .usdz: try MeshExport.usdz(session.model)
            case .stl: try MeshExport.stl(session.model)
            case .threeMF: try MeshExport.threeMF(session.model, names: contents.bodyNames(of: session.evaluation))
            }
            exported = ExportedFile(data: data, type: format.type)
        } catch {
            problem = error.localizedDescription
        }
    }

    /// The open sheet on paper, or with no sheet up the model as the window
    /// shows it.
    func printDocument() {
        #if os(macOS)
        if let drawing = contents.drawing(session.openDrawing) {
            guard let data = session.sheet(of: drawing).pdf(),
                  Printing.print(pdf: data, named: drawing.title) else {
                problem = "The drawing could not be printed."
                return
            }
            return
        }
        Task {
            var appearance = CanvasScene.Appearance()
            appearance.drawStyle = session.viewpoint.drawStyle
            appearance.isLight = true
            guard let image = try? await CanvasSnapshot.render(
                session.model, viewpoint: session.viewpoint, appearance: appearance,
                size: CGSize(width: 2400, height: 1800)
            ), let data = Printing.page(of: image),
                Printing.print(pdf: data, named: fileName) else {
                problem = "The model could not be printed."
                return
            }
        }
        #endif
    }

    /// The open sheet as a file, drawn from the lines on screen.
    func exportDrawing(_ format: DrawingFormat) {
        guard let drawing = contents.drawing(session.openDrawing) else { return }
        let sheet = session.sheet(of: drawing)
        exportName = drawing.title
        guard let data = sheet.data(as: format) else {
            problem = "The drawing could not be made into \(format.title)."
            return
        }
        exported = ExportedFile(data: data, type: format.type)
    }

    private func export(_ feature: Feature) {
        Task {
            do {
                exportName = feature.label
                let text = try await session.step(of: feature.id, name: feature.shortName)
                exported = ExportedFile(data: Data(text.utf8), type: .stepModel)
                // STEP has no widely read way to carry a picture placed on
                // a face, so the file is the solid alone, and says so.
                let body = contents.body(containing: feature.id)?.tip ?? feature.id
                let decals = contents.features.filter { other in
                    guard case let .decal(decal) = other.kind else { return false }
                    return (contents.body(containing: decal.on)?.tip ?? decal.on) == body
                }
                if !decals.isEmpty {
                    session.status = decals.count == 1
                        ? "The STEP file is the solid without its decal: STEP carries no pictures."
                        : "The STEP file is the solid without its \(decals.count) decals: STEP carries no pictures."
                }
            } catch {
                problem = error.localizedDescription
            }
        }
    }
}

/// What an import made of each object in the file.
private struct ImportReport: View {
    var entries: [FCStdImport.Entry]
    var summary: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Import Report").font(.headline)
            Text(summary).foregroundStyle(.secondary)
            List(entries) { entry in
                HStack(alignment: .firstTextBaseline) {
                    switch entry.outcome {
                    case .translated:
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    case .approximated:
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    case .skipped:
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(entry.label)\(Text("  \(entry.type)").foregroundStyle(.secondary).font(.caption))")
                        switch entry.outcome {
                        case .translated: EmptyView()
                        case let .approximated(why), let .skipped(why):
                            Text(why).font(.callout).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding()
        .frame(minWidth: isPhone ? nil : 560, minHeight: isPhone ? nil : 420)
    }
}

/// What Spotlight's picture of a document depends on.
private struct SpotlightKey: Equatable {
    var url: URL?
    var contents: DocumentContents
}

/// Keeps how the document is looked at, for the next time it is opened.
///
/// In a body of its own, as whatever follows the view is (`Watching`): read
/// in the window's, the viewpoint has the toolbar, the rails and the lists
/// made again at every step of a pan or a turn. And kept a moment after the
/// view last moved, not at every step, which come several to a frame.
private struct ViewKeeper: View {
    var session: DocumentSession
    var contents: DocumentContents
    /// Nil until the document has been read from it.
    var fileURL: URL?
    var showsInspector: Bool

    // Read at every step of a turn of the view, so it asks for nothing
    // here but what it is keyed by: the rows are named for keeping only
    // once the view has settled, which on a long history is no small job.
    var body: some View {
        let key = KeptKey(
            url: fileURL, hasBuilt: session.hasBuilt, view: StoredView(session.viewpoint).text,
            collapsedRows: session.collapsedRows, expandedRows: session.expandedRows,
            showsInspector: showsInspector, showsValues: session.showsValues
        )
        Color.clear
            .task(id: key) {
                // Nothing to keep until there is a model: an empty window's
                // view would be kept over the one the document was left at.
                guard let fileURL, session.hasBuilt else { return }
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled else { return }
                let rows = KeptView.rows(in: contents)
                KeptView(
                    view: key.view,
                    collapsedRows: key.collapsedRows.compactMap { rows.key[$0] }.sorted(),
                    expandedRows: key.expandedRows.compactMap { rows.key[$0] }.sorted(),
                    showsInspector: key.showsInspector, showsValues: key.showsValues
                ).save(for: fileURL)
            }
    }
}

/// When to look for how a document was last looked at: once it has a file
/// and its contents have arrived from it, its rows being known by them.
private struct RecallKey: Equatable {
    var url: URL?
    var isLoaded: Bool
}

private struct KeptKey: Equatable {
    var url: URL?
    var hasBuilt: Bool
    var view: String?
    var collapsedRows: Set<String>
    var expandedRows: Set<String>
    var showsInspector: Bool
    var showsValues: Bool
}

/// How a document was last looked at in this app: the view of the model,
/// which rows of the feature list were open and shut, and which panels
/// were up.
///
/// Kept beside the app, in Application Support, one small file for each
/// document, named for where it is. Not in the package: how one person
/// last had a document open is no part of the document, and would change
/// it, and its history, at every turn of the view. A document moved or
/// renamed opens as a new one would.
struct KeptView: Codable, Equatable {
    var view: String?
    var collapsedRows: [String] = []
    var expandedRows: [String] = []
    var showsInspector = true
    var showsValues = false

    /// The rows of the feature list by what they are kept as, and back.
    ///
    /// A row is known in the list by its feature's id, which is made anew
    /// each time the document is read; so it is kept by the feature's
    /// name, which the document keeps, and a body's by its first feature's.
    static func rows(in contents: DocumentContents) -> (key: [String: String], id: [String: String]) {
        var key = [String: String](), id = [String: String]()
        func walk(_ nodes: [FeatureNode]) {
            for node in nodes {
                let name: String? = switch node.content {
                case let .body(_, base, _): contents.feature(base).map { "body:" + $0.name }
                case let .feature(feature): feature.name
                case let .constraints(scope): "constraints:" + (scope.flatMap { contents.feature($0)?.name } ?? "")
                }
                if let name, id[name] == nil {
                    key[node.id] = name
                    id[name] = node.id
                }
                walk(node.children)
            }
        }
        walk(contents.tree)
        return (key, id)
    }

    /// The folder the files are kept in.
    static var folder: URL {
        URL.applicationSupportDirectory.appending(path: "Dimensional/Views", directoryHint: .isDirectory)
    }

    /// The file a document's is kept in: named for the document's path, so
    /// two of the same name in different places are kept apart.
    static func file(for document: URL) -> URL {
        // A package's URL may or may not end in a slash.
        var path = document.standardizedFileURL.resolvingSymlinksInPath().path(percentEncoded: false)
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        let name = SHA256.hash(data: Data(path.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
        return folder.appending(path: name + ".json")
    }

    /// Off in a run a probe, a snapshot or a scenario made, which sets one
    /// of the app's `DIMENSIONAL_` variables, and in one for a screenshot:
    /// such a run is to open the same way each time, and leave nothing
    /// behind it for the next.
    static var isOn: Bool {
        !ScreenshotMode.isOn && !ProcessInfo.processInfo.environment.keys.contains {
            $0.hasPrefix("DIMENSIONAL_") && $0 != "DIMENSIONAL_RESTORE_WINDOWS"
        }
    }

    static func load(for document: URL) -> KeptView? {
        guard isOn, let data = try? Data(contentsOf: file(for: document)) else { return nil }
        return try? JSONDecoder().decode(KeptView.self, from: data)
    }

    func save(for document: URL) {
        guard Self.isOn, let data = try? JSONEncoder().encode(self) else { return }
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        try? data.write(to: Self.file(for: document), options: .atomic)
    }
}

/// A viewpoint as the few numbers that are worth keeping with a window:
/// where it looks from and how, not what it happens to be fitted to.
struct StoredView {
    var azimuth: Float
    var elevation: Float
    var roll: Float
    var zoom: Float
    var drawStyle: Viewpoint.DrawStyle
    var projection: Viewpoint.Projection

    init(_ viewpoint: Viewpoint) {
        azimuth = viewpoint.azimuth
        elevation = viewpoint.elevation
        roll = viewpoint.roll
        zoom = viewpoint.zoom
        drawStyle = viewpoint.drawStyle
        projection = viewpoint.projection
    }

    init?(text: String) {
        let parts = text.split(separator: " ").map(String.init)
        guard parts.count == 6, let azimuth = Float(parts[0]), let elevation = Float(parts[1]),
              let roll = Float(parts[2]), let zoom = Float(parts[3]), zoom > 0,
              let drawStyle = Viewpoint.DrawStyle(rawValue: parts[4]),
              let projection = Viewpoint.Projection(rawValue: parts[5]) else { return nil }
        (self.azimuth, self.elevation, self.roll, self.zoom) = (azimuth, elevation, roll, zoom)
        (self.drawStyle, self.projection) = (drawStyle, projection)
    }

    var text: String { "\(azimuth) \(elevation) \(roll) \(zoom) \(drawStyle.rawValue) \(projection.rawValue)" }

    func apply(to viewpoint: inout Viewpoint) {
        viewpoint.azimuth = azimuth
        viewpoint.elevation = elevation
        viewpoint.roll = roll
        viewpoint.zoom = zoom
        viewpoint.drawStyle = drawStyle
        viewpoint.projection = projection
    }
}

extension View {
    /// Tells the session where this, floating over the canvas, is in the
    /// window, for a fit to keep clear of (`DocumentSession.canvasCovers`).
    func coversCanvas(_ cover: CanvasCover, in session: DocumentSession) -> some View {
        onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { session.canvasCovers[cover] = $0 }
    }
}

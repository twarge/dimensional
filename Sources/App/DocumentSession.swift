// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import QuartzCore
import simd
import SwiftUI

/// What a click on a solid in the canvas selects.
///
/// Whole solids by default: that is what the inspector and most commands act
/// on. Faces and edges are a mode rather than a modifier key because Shift and
/// Command already extend a selection, and because picking several edges for a
/// fillet is a run of clicks, not one.
/// One window's view of its document: the model the kernel last built from
/// it, what is selected, and where the camera is.
///
/// The document itself — the history — belongs to SwiftUI's `DocumentGroup`
/// and reaches here as a value each time it changes. This turns it into
/// something to look at, off the main thread, and holds on to the kernel's
/// results between edits so that each rebuild does only what the edit needs.
@MainActor
@Observable
final class DocumentSession {
    /// Whether the ray-traced still is up.
    var showsRender = false
    /// The document's exports, run in the background: see Exports.swift.
    let exporter = Exporter()
    /// The small pictures of what the studies found: see StudyPictures.swift.
    let studyPictures = StudyPictures()
    /// The rows of the feature list shut that start open, and open that
    /// start shut (see `FeatureList.startsOpen`), by `FeatureNode.id`.
    var collapsedRows = Set<String>()
    var expandedRows = Set<String>()
    /// Rows opened only to show what was picked elsewhere, in the canvas
    /// or the inspector: shut again when the pick moves on, unless the
    /// list was used meanwhile, which keeps them (`keepRevealedRows`).
    var revealedRows = Set<String>()
    /// Set by the list as it changes the selection itself, so that what it
    /// picks is not then revealed in it.
    @ObservationIgnored var selectionIsFromList = false

    /// Makes the rows opened to reveal a pick open for good: the list has
    /// been used with them open.
    func keepRevealedRows(startsOpen: (String) -> Bool) {
        guard !revealedRows.isEmpty else { return }
        for id in revealedRows {
            if startsOpen(id) { collapsedRows.remove(id) } else { expandedRows.insert(id) }
        }
        revealedRows = []
    }
    /// Whether the document's named values are picked, and in the
    /// inspector: picked on their own, by their row in the list, with
    /// nothing else selected.
    var showsValues = false
    /// Whose values they are: the document's, or a part's own.
    var valuesScope = ValueScope.document

    /// Picks the values of `scope`, alone, for the inspector to show.
    func pickValues(_ scope: ValueScope) {
        if !selection.isEmpty { selection = [] }
        if !bodySelection.isEmpty { bodySelection = [] }
        letGoOfOrigins()
        valuesScope = scope
        showsValues = true
    }
    /// The document the values were last worked out for.
    @ObservationIgnored var valuesContents: DocumentContents?
    /// What the document's values come to, and what each calculation that
    /// uses them makes of them: see Values.swift.
    var values = ValueReport()
    private(set) var evaluation = Evaluation() {
        // What is drawn moved is moved in this build from here on.
        didSet { moves.model = evaluation.model.id }
    }
    /// The values last asked to be worked out: a report that comes back
    /// for an older one is not shown.
    private var valuesAsked = 0

    /// Works out what the document's values come to, away from the main
    /// thread (a big document took 8 to 10 ms, twice an edit), and shows it
    /// if nothing has been asked since.
    func reportValues(of contents: DocumentContents, measuring evaluation: Evaluation) {
        valuesAsked += 1
        let asked = valuesAsked
        Task {
            let report = await Task.detached(priority: .userInitiated) {
                contents.valueReport(measuring: evaluation)
            }.value
            guard asked == valuesAsked, report != values else { return }
            values = report
        }
    }
    /// The history the model on screen was built from.
    private(set) var built = DocumentContents()
    private(set) var isBuilding = false
    private(set) var hasBuilt = false
    /// What the kept meshes are of, while they are what `interim` shows.
    @ObservationIgnored private var interimContents: DocumentContents?
    /// Whether `interim` was shown at all, and so whether the view was
    /// already fitted to it and set as it was last left.
    private(set) var hadInterim = false
    /// What the model on screen was cut at and rolled back to when it was
    /// built (`shownSection`, `shownUpTo` as they were then). While the
    /// view's are otherwise, the model is built again, alike or not.
    @ObservationIgnored private var builtSection: SectionPlane?
    @ObservationIgnored private var builtUpTo = Set<UUID>()
    /// Whether the model on screen is the whole of `built`: not cut by a
    /// section, nor rolled back. Only such a model's meshes are kept.
    private var builtWhole: Bool { builtSection == nil && builtUpTo.isEmpty }
    /// How far a build that is taking a while has got, from zero to one;
    /// nil while it cannot be said. Shown once `isSlow`.
    private(set) var progress: Double?
    /// The model has been waited for long enough to be worth saying so:
    /// since the first build after the last that was shown began, however
    /// many of them a newer change has stopped since (`slowAfter`). Up
    /// from then until the builds are done.
    private(set) var isSlow = false
    /// How long that is: most builds are over before anyone could read a
    /// word.
    static let slowAfter = Duration.milliseconds(400)
    /// Waiting to say so, while a build that has shown nothing yet runs.
    @ObservationIgnored private var slowWatch: Task<Void, Never>?
    /// What the user stopped from being built (`stopBuild`), while the model
    /// on screen is still the one before it: not built again until it is
    /// asked for (`buildHeld`) or something else is to be built.
    private var held: (contents: DocumentContents, fileName: String, section: SectionPlane?, upTo: Set<UUID>)?
    /// Whether the user stopped the build of what the document now is.
    var isBuildHeld: Bool { held != nil }
    /// A build, or one after another without a rest, has gone on for a
    /// quarter of a second: long enough for a spinner or a ring to be
    /// worth putting up. Kept here, and not by what shows it, so that
    /// what shows it is up exactly while this says so.
    private(set) var isBuildingAwhile = false
    @ObservationIgnored private var buildSpell = 0
    /// How far the solving of a study has got, from zero to one, while
    /// one is solved: apart from the builds (StudySolver.swift), or by a
    /// build that solves it (`solvesStudiesInBuild`); nil when nothing is.
    /// The Solve tile on the right rail shows it (`Workbench.solveItem`).
    var studyProgress: Double?
    /// Whether a part pressed on the canvas is taken hold of and dragged
    /// (Drag Parts on the right rail); off, a press on it only picks it.
    /// Kept between launches (`Preference.dragsParts`).
    var dragsParts = Preference.isOn(Preference.dragsParts) {
        didSet { UserDefaults.standard.set(dragsParts, forKey: Preference.dragsParts) }
    }
    /// Whether a part dragged lines up with what it is near and lays itself
    /// on the faces it comes to (Snap on the right rail); off, it goes
    /// wherever it is dragged, as with Command held. Its mates still hold
    /// it. Off until it is turned on, and kept between launches
    /// (`Preference.snapsParts`).
    var snapsParts = UserDefaults.standard.bool(forKey: Preference.snapsParts) {
        didSet { UserDefaults.standard.set(snapsParts, forKey: Preference.snapsParts) }
    }
    /// Whether the studies are solved: the Solve tile's play and pause. A
    /// window starts paused, and solves nothing it was not asked to; what
    /// was solved before for the parts as they are is still shown.
    var solvesStudies = false {
        didSet { if solvesStudies != oldValue { considerStudies() } }
    }
    /// Whether a build solves the studies it has no results for, and is not
    /// over until it has, rather than leaving them to be solved apart: for a
    /// run the environment asks something of (a scenario, a probe, a
    /// picture), which wants the results with the model, as a command does.
    /// A window works apart, and its model is never kept waiting on a study.
    @ObservationIgnored var solvesStudiesInBuild = DocumentSession.environmentWantsStudiesInBuild
    /// The study being solved apart from the builds, while one is: let go,
    /// it is stopped.
    @ObservationIgnored var studySolve: StudyUnderWay?
    /// Which study that is, to be seen.
    var solvingStudy: UUID?
    /// What the last builds left to solve (`Evaluation.studyWork`).
    @ObservationIgnored var studyWork: [StudyWork] = []
    /// The quiet after the builds that a study waits for before it is
    /// solved: begun again by every build.
    @ObservationIgnored var studyWaiting: Task<Void, Never>?
    /// What was found apart and handed to the evaluator, by key, for a
    /// build to draw; and what was looked for while paused and not found.
    @ObservationIgnored var studiesAnswered: [String] = []
    @ObservationIgnored var studiesNotKept: Set<String> = []
    /// What the open study was set up as apart, by key, while a build was
    /// under way that may have missed it.
    @ObservationIgnored var studySetUp: String?
    /// Whether what is being built, or was last, solves the stress study
    /// that is open in the build: the Solve tile then says a build is under
    /// way, and the inspector's spinner and the ring over the canvas leave
    /// that to it.
    private(set) var studiesStress = false
    /// Whether that tile is on screen to say it: not while a sheet or a
    /// render has the window.
    var solveTileSaysBuilding: Bool { studiesStress && openDrawing == nil && openRender == nil }
    /// What the canvas draws while a build runs with nothing on screen
    /// before it to keep showing (a document opening, which is built empty
    /// before its contents are read, or an empty one a big import goes
    /// into). The meshes kept from its last build, when there are any and
    /// they are still of its files (`MeshCache`), shown until the
    /// first build of what they are of is in; otherwise each solid as the
    /// evaluator draws it, and a box for one it has built and not drawn yet. A picture only: nothing in it is
    /// picked, measured or exported, and it is gone the moment the build is
    /// in, in the same turn as `evaluation` comes. Nil whenever there is a
    /// model on screen: then the last good model stays until the next is
    /// whole.
    private(set) var interim: DimensionalModel?
    /// What the build has told of so far, by part number.
    @ObservationIgnored private var arrived: [Int: BuildArrival] = [:]
    @ObservationIgnored private var interimShowing: Task<Void, Never>?
    #if DEBUG
    /// When the first build began, for DIMENSIONAL_FIRST_PICTURE to say how
    /// long the window was empty, and how long until it was whole.
    @ObservationIgnored private var firstBuildBegan: ContinuousClock.Instant?
    private static let timesFirstPicture = ProcessInfo.processInfo.environment["DIMENSIONAL_FIRST_PICTURE"] != nil
    private func sayFirstPicture(_ what: String) {
        guard Self.timesFirstPicture, let began = firstBuildBegan else { return }
        let elapsed = ContinuousClock.now - began
        FileHandle.standardError.write(Data("first-picture: \(what) at \(elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000) ms\n".utf8))
    }
    #endif
    /// Which build this is, so that word from an earlier one is not taken
    /// for word from this.
    @ObservationIgnored private var turn = 0

    var selection = Set<UUID>() {
        didSet {
            if !bodySelection.isSubset(of: selection) { bodySelection.formIntersection(selection) }
            // What was lit or picked of a sketch goes when it is let go.
            if selection != oldValue {
                // A reference is picked for the feature whose inspector is up.
                if let referencePick, selection != [referencePick.feature] { endReferencePick() }
                if hoveredRegion != nil, tool == nil { hoveredRegion = nil }
                if let regionPick, selection != [regionPick.sketch] { self.regionPick = nil }
                // Something else picked ends a change made in the inspector
                // to a feature back in the history; a tool's ends with it.
                if let featureEdit, !hasTool, selection != [featureEdit.feature] { endFeatureEdit() }
                // The gizmo Move/Rotate put on a sketch goes with the sketch.
                if let movingSketch, selection != [movingSketch] { self.movingSketch = nil }
                // Something picked anywhere but the list lets go of the
                // origins picked there.
                if !selectionIsFromList { letGoOfOrigins() }
            }
            // The values are picked on their own: anything picked lets
            // go of them.
            if !selection.isEmpty, showsValues { showsValues = false }
        }
    }
    /// The sidebar's section being worked in: a study's, while what it
    /// reads is what was last picked, or nil for the model. The rail offers
    /// what belongs to it, and not the rest. Picking a study's feature, in
    /// the list or on the canvas, makes its section the active one, which
    /// faces then picked on the canvas leave as it is (they are what a load
    /// or a fixture is put on); picking a row of the model goes back.
    var activeSection: StudyGroup?
    /// Those of the selected features that were picked as a body, by its
    /// row in the list: the tip of each. The canvas and the inspector see
    /// the solid selected either way; the list shows the body's row picked,
    /// and Delete takes the body, not its last feature.
    var bodySelection = Set<UUID>()
    /// The origin planes, axes and points of bodies and parts picked by
    /// their rows in the list, in the order picked (Datums.swift).
    var pickedOrigins: [OriginPick] = [] {
        didSet { if !pickedOrigins.isEmpty, showsValues { showsValues = false } }
    }
    /// The bodies and parts whose Origin rows are picked, by a part's id or
    /// a body's first feature: the axes and the point of each are drawn for
    /// as long as it is picked. Kept apart from `pickedOrigins`, since the
    /// tools and the mates make nothing from an origin picked whole.
    var pickedOriginRows = Set<UUID>() {
        didSet { if !pickedOriginRows.isEmpty, showsValues { showsValues = false } }
    }

    /// Lets go of the origins picked, whole or a piece at a time.
    func letGoOfOrigins() {
        if !pickedOrigins.isEmpty { pickedOrigins = [] }
        if !pickedOriginRows.isEmpty { pickedOriginRows = [] }
    }
    /// The bodies and parts whose origins are drawn on the canvas, by the
    /// eye on their Origin rows: by a part's id, or a body's first feature.
    var shownOrigins = Set<UUID>()
    /// The bodies with nothing in them yet whose origin was hidden by its
    /// eye: one shows its origin unasked (`originsShown`).
    var hiddenEmptyOrigins = Set<UUID>()

    /// The bodies and parts whose origins are drawn: those whose eye was
    /// opened (`shownOrigins`), and each body with nothing made or drawn in
    /// it yet (`DocumentContents.bareBodies`), which has nothing else to
    /// show and is started on its origin's planes, unless its eye was shut.
    /// That is how such a body is drawn and no setting of it: nothing of it
    /// is in the document, and it ends with the first sketch or solid in
    /// the body, after which the origin is hidden as any other is.
    func originsShown(in contents: DocumentContents) -> Set<UUID> {
        shownOrigins.union(contents.bareBodies.subtracting(hiddenEmptyOrigins))
    }

    /// Shows or hides all of a body's or a part's origin on the canvas, as
    /// the eye on its Origin row does. Hidden by hand, that of a body with
    /// nothing in it yet stays hidden; shown by hand, it stays shown when
    /// the body is drawn in.
    func toggleOriginShown(_ owner: UUID, in contents: DocumentContents) {
        if originsShown(in: contents).contains(owner) {
            shownOrigins.remove(owner)
            if contents.feature(owner)?.isEmptyBody == true { hiddenEmptyOrigins.insert(owner) }
        } else {
            shownOrigins.insert(owner)
            hiddenEmptyOrigins.remove(owner)
        }
    }

    /// Picks the whole body a feature is in, as its row in the list does:
    /// its last feature, marked as picked whole, so that the canvas lights
    /// its solid, the inspector shows the body and the gizmo moves it. A
    /// feature in no body of its own (a sketch, a lone primitive) is picked
    /// as itself. `adding` keeps what was picked and adds this, or takes it
    /// off if it was picked already.
    func selectBody(containing id: UUID, in contents: DocumentContents, adding: Bool = false) {
        let body = contents.body(containing: id)
        let tip = body?.tip ?? id
        let whole = body?.isShown == true
        subSelection = []
        if adding {
            if selection.contains(tip) {
                selection.remove(tip)
            } else {
                selection.insert(tip)
                if whole { bodySelection.insert(tip) }
            }
        } else {
            selection = [tip]
            bodySelection = whole ? [tip] : []
        }
    }

    /// What Delete removes: what is selected, and all of a body picked whole.
    func deletion(in contents: DocumentContents) -> Set<UUID> {
        var ids = selection
        guard !bodySelection.isEmpty else { return ids }
        for node in contents.tree {
            if case let .body(_, _, tip) = node.content, bodySelection.contains(tip) { ids.formUnion(node.features) }
        }
        return ids
    }
    var subSelection = Set<DimensionalSubElement>() {
        didSet {
            guard subSelection != oldValue else { return }
            subSelectionOrder = subSelectionOrder.filter(subSelection.contains)
                + subSelection.subtracting(subSelectionOrder).sorted { $0.description < $1.description }
        }
    }
    /// The faces and edges picked, in the order they were picked: a mate
    /// made from them holds the first to the second (MateFromSelection.swift).
    @ObservationIgnored private(set) var subSelectionOrder = [DimensionalSubElement]()
    /// What the faces and edges of the solids picked for a mate are, by
    /// the solid's feature, once the kernel has said.
    var mateLandmarks = [UUID: ReadLandmarks]()
    /// Those asked for, with what was known of each solid when they were.
    @ObservationIgnored var mateLandmarksAsked = [UUID: SolidInfo?]()
    /// Where the arrow keys are on the canvas (`CanvasKeyPicking.swift`):
    /// what they last stepped onto, picked or not.
    var keyCursor: KeyCursor?
    /// What was picked as the keys left it, by which the cursor is known to
    /// be where it was: a pick made any other way moves it to that.
    @ObservationIgnored var keyCursorPicks: KeyCursorPicks?
    /// What is measured of what is picked, or of what the ruler has
    /// picked, and why not where it could not be: see ModelMeasuring.swift.
    var measurement: ModelMeasurement?
    var measureProblem: String?
    /// The model's ruler, while it is in hand: what it has picked.
    var ruler: [MeasureTarget]?
    /// Whether the center of mass of what the inspector weighs is marked
    /// on the canvas.
    var showsCenterOfMass = false
    /// The unit measurements are shown in: the document's, until another
    /// is picked for them, which changes how they are shown and nothing of
    /// the document.
    var lengthUnit: LengthUnit {
        get { measureUnit ?? current.lengthUnit }
        set { measureUnit = newValue == current.lengthUnit ? nil : newValue }
    }
    /// The unit picked for measurements, where it is not the document's.
    var measureUnit: LengthUnit?
    var viewpoint = Viewpoint() {
        didSet {
            let now = ViewLook(viewpoint)
            if now != look { look = now }
        }
    }
    /// How the view is drawn, apart from where it is seen from. The window
    /// reads this and not the viewpoint, so that turning the view — which
    /// changes the viewpoint at every step — redraws the canvas and what
    /// lies over it, and not the toolbar, the rails and the lists as well.
    private(set) var look = ViewLook(Viewpoint())
    /// The move of the camera that is under way, a step each frame.
    @ObservationIgnored private let turning = FrameClock()
    /// A sketch turning over onto the other side of what it lies on, a step
    /// each frame (SketchFlip.swift): the turn, how each part it is drawn as
    /// is turned just now, and the plane an open one is drawn on meanwhile.
    /// The canvas's only: the document changed once, when it began.
    @ObservationIgnored var sketchTurn: SketchTurn?
    @ObservationIgnored let sketchTurning = FrameClock()
    var turnedParts: [Int: simd_float4x4] = [:]
    var turningSketchPlane: SketchPlane?
    /// Things going to where their mates now put them, a step each frame
    /// (MateGlide.swift). The canvas's only, as a sketch's turn is.
    @ObservationIgnored var thingGlide: ThingGlide?
    @ObservationIgnored let thingGliding = FrameClock()
    /// What a thing held by the pointer or a handle of the gizmo is drawn
    /// moved by, by part (`showHeld`, BodyDrag.swift): a drag builds
    /// nothing until it is let go, and is drawn so until that build is in.
    /// Told straight to the canvas, which moves those parts' entities and
    /// nothing else: no view is made again for a step of a drag.
    var draggedParts: [Int: simd_float4x4] {
        get { moves.parts }
        set { moves.parts = newValue }
    }
    /// What a drag moves on the canvas at each step (`CanvasMoves`).
    @ObservationIgnored let moves = CanvasMoves()
    /// The history a drag was let go into, until it is asked to be built,
    /// and then until that build, or one after it, is in.
    @ObservationIgnored private var draggedInto: DocumentContents?
    @ObservationIgnored private var draggedBuild: DocumentContents?
    /// The lining up of a held thing being worked out, the ask waiting for
    /// it, and how many have been asked (`snapLater`).
    @ObservationIgnored var snapWork: Task<Void, Never>?
    @ObservationIgnored var snapWaiting: (() -> Void)?
    @ObservationIgnored var snapAsks = 0

    /// A drag let go into the document: what it moved is drawn where it was
    /// let go until the build of it takes over.
    func keepDraggedUntilBuilt(_ contents: DocumentContents) {
        draggedInto = contents
        draggedBuild = nil
    }

    /// What was drawn moved is now built where it was let go.
    private func endDragged() {
        draggedInto = nil
        draggedBuild = nil
        if !draggedParts.isEmpty { draggedParts = [:] }
    }

    /// Turns the view to look from a direction, over a little under half a
    /// second rather than at once, so that where it went can be followed —
    /// what the view cube and the standard views do. The short way round,
    /// easing in and out (see `glide`). A second turn takes over from the
    /// first.
    func turnView(toAzimuth azimuth: Float, elevation: Float) {
        guard !holdsView else { return }
        var goal = viewpoint
        goal.look(azimuth: azimuth, elevation: elevation)
        // Arrived the short way round, perhaps from upside down: the same
        // elevation, within ±π.
        goal.elevation = remainder(goal.elevation, 2 * .pi)
        glide(to: goal, duration: Self.turnDuration)
    }

    /// Turns the view to look from `toward`, as a click on the view cube
    /// does: rolled to whichever of the document's axes up is nearest the
    /// way the view was turned, not stood upright
    /// (`Turntable.turned(toLookFrom:)`). Clicked again during a turn, it
    /// goes on from where that turn was going.
    func turnView(toLookFrom toward: SIMD3<Float>) {
        guard !holdsView else { return }
        var goal = viewpoint
        goal.turntable = (viewGoal ?? viewpoint).turntable.turned(toLookFrom: toward)
        glide(to: goal, duration: Self.turnDuration)
    }

    /// Home, on the right rail: turned to `preset`, the view chosen as
    /// home, with the whole model framed, in one glide, rolled level. In a
    /// sketch it frames the sketch as it is seen, as Fit did: turning away
    /// would leave the sketch askew, and Face Sketch is the way back to it.
    func goHome(to preset: ViewPreset) {
        guard !holdsView else { return }
        if editing != nil {
            Motion.eased { fitAll() }
            return
        }
        var goal = viewpoint
        goal.look(azimuth: preset.azimuth, elevation: preset.elevation)
        goal.elevation = remainder(goal.elevation, 2 * .pi)
        // Isolated, what is drawn: the thing isolated.
        let bounds = isolation == nil ? model.bounds : canvasModel.bounds
        if !bounds.isEmpty { goal.fit(bounds) }
        glide(to: goal, duration: Self.turnDuration)
    }

    func turnView(to preset: ViewPreset) {
        turnView(toAzimuth: preset.azimuth, elevation: preset.elevation)
    }

    /// How long a turn of the view takes, and the glide to a new sketch,
    /// at the pace Settings says (`Preference.transitionPace`).
    static var turnDuration: Double { turnDuration(pace: Preference.transitionPaceNow) }
    static var sketchGlideDuration: Double { sketchGlideDuration(pace: Preference.transitionPaceNow) }
    static func turnDuration(pace: Double) -> Double { 0.4 * pace }
    static func sketchGlideDuration(pace: Double) -> Double { 0.5 * pace }

    /// Moves the camera to `goal` — which way it looks, where, how near and
    /// how it projects — over `duration`, so that where it went can be
    /// followed: setting off and arriving at rest, with no jolt at either
    /// end (`Easing.smootherstep`), a step each frame the display draws
    /// (`FrameClock`). How it goes between the two views, the projection
    /// included, is `CameraMove`'s. The camera is the scene's own, which
    /// SwiftUI's animations do not reach, so the steps are taken here. A
    /// second move or turn takes over from wherever this one has got to.
    ///
    /// The cut through the model goes with it when `section` says where to:
    /// a plane to slide it in or along to, or `.some(nil)` to slide it out
    /// (`SectionSlide`). Left out, the cut is not this move's — but one
    /// still sliding when this move takes over goes on to where it was
    /// going, in this move's time.
    func glide(to goal: Viewpoint, section: SectionPlane?? = nil, duration: Double = DocumentSession.sketchGlideDuration) {
        turning.stop()
        // Taken over part way through a move, the field of view may be
        // narrowed; the goal is always the one the canvas rests at.
        var goal = goal
        goal.fieldOfView = restingFieldOfView
        viewGoal = goal
        let move = CameraMove(from: viewpoint, to: goal, model: model)
        var slide: SectionSlide?
        if let cut = section ?? sectionGoal, cut != self.section {
            slide = SectionSlide(from: self.section, to: cut, bounds: model.bounds)
            sectionGoal = .some(cut)
        } else {
            sectionGoal = nil
        }
        /// Puts the cut where the slide has it, unless something else has
        /// put it somewhere since: then that is where it is.
        func cut(_ fraction: Double, on session: DocumentSession) {
            guard let slide, session.sectionGoal != nil else { return }
            session.slidesSection = true
            session.section = slide.plane(at: fraction)
            session.slidesSection = false
            if fraction >= 1 { session.sectionGoal = nil }
        }
        // Given the session rather than reaching for `self`, so that the
        // move below holds it only weakly.
        func place(_ view: Viewpoint, on session: DocumentSession) {
            // Only where the camera is: how the model is drawn may have
            // changed while it moved.
            session.viewpoint.turntable = view.turntable
            session.viewpoint.target = view.target
            session.viewpoint.zoom = view.zoom
            session.viewpoint.fitRadius = view.fitRadius
            session.viewpoint.projection = view.projection
            session.viewpoint.fieldOfView = view.fieldOfView
        }
        guard !Motion.isReduced, duration > 0 else {
            viewGoal = nil
            cut(1, on: self)
            return place(goal, on: self)
        }
        // A cut coming in is one from now, standing clear of the model:
        // what asks whether the model is cut is told so at once.
        cut(0, on: self)
        let began = CACurrentMediaTime()
        turning.start { [weak self] shown in
            guard let self else { return false }
            let t = Float(min(1, max(0, (shown - began) / duration)))
            let eased = CameraMove.eased(t)
            place(move.viewpoint(at: eased), on: self)
            cut(Double(eased), on: self)
            if t >= 1 { self.viewGoal = nil }
            return t < 1
        }
    }

    /// Slides the cut to `goal`, or out of the model for none, with the
    /// camera where it is, or going where it was going.
    func slideSection(to goal: SectionPlane?) {
        glide(to: viewGoal ?? viewpoint, section: .some(goal), duration: Self.turnDuration)
    }

    /// Where the cut is on its way to, while it slides there: a plane, or
    /// none when it is on its way out. Nothing when it is not sliding.
    private(set) var sectionGoal: SectionPlane??
    /// While the glide itself is what moves the cut.
    @ObservationIgnored private var slidesSection = false
    /// The cut as it will be once any slide is over: what a control that
    /// turns the cut on and off goes by.
    var sectionAtRest: SectionPlane? {
        if let sectionGoal { sectionGoal } else { section }
    }

    /// The study whose view the canvas is in, while the results of one are
    /// on the parts (StudyViewing.swift).
    @ObservationIgnored var viewedStudy: UUID?
    /// Whether the studies have been looked at since the document opened:
    /// until then there is no telling a study just shown from one that
    /// was up when the document was last closed.
    @ObservationIgnored var followsStudy = false
    /// How the model itself was being looked at, and cut, when a study's
    /// results came up: what the canvas goes back to when they go.
    @ObservationIgnored var modelView: (view: Viewpoint, section: SectionPlane?)?
    /// Waits for the canvas to come to rest, to keep its view for a study.
    @ObservationIgnored var studyResting: Task<Void, Never>?
    /// Where the canvas stood when the results of a study with no view of
    /// its own came up, or the document opened on them: the canvas resting
    /// there still is no view to keep.
    @ObservationIgnored var studyBaseline: StudyView?
    /// Whether the study's results came up while something else had the
    /// canvas, which has still to be taken to the study's view.
    @ObservationIgnored var owesStudyView = false

    /// Where the view is on its way to, while it glides there. What is
    /// decided by how the model is looked at is decided by this where
    /// there is one: a sketch just left may still be coming round square
    /// to its plane when the next thing is begun.
    @ObservationIgnored private(set) var viewGoal: Viewpoint?
    /// The plane the section bar cuts the model open at, while it does. The
    /// view's, not the document's: nothing of it is saved or undone. While
    /// a sketch is open the model is cut at the sketch's plane instead
    /// (`shownSection`), and this is left as it is, to come back to.
    var section: SectionPlane? {
        didSet {
            // Put somewhere by anything but the slide — the section bar, a
            // datum picked — that is where it now is, and the slide is over.
            if !slidesSection, sectionGoal != nil { sectionGoal = nil }
            guard section != oldValue else { return }
            sectionChanged(from: shownSection(chosen: .some(oldValue)))
        }
    }
    /// Whether the sketch being drawn cuts the model open at its plane, so
    /// that what is in front of the plane does not hide it. Each sketch
    /// opens with what Settings says (`Preference.sketchSection`); the
    /// sketch's Section button turns it off and on until the sketch closes.
    var cutsAtSketch = true {
        didSet {
            guard cutsAtSketch != oldValue else { return }
            sectionChanged(from: shownSection(cutsAtSketch: oldValue))
        }
    }
    /// What the model is drawn cut at: the plane of the sketch being drawn,
    /// or else the section bar's (see `SectionPlane.shown`). Nothing while
    /// a render is open: a render is of the model whole, and the cut is
    /// left as it is, to come back to when the render is put away.
    var shownSection: SectionPlane? { shownSection() }
    /// The same, had any of what decides it been otherwise. A nil passed as
    /// `chosen` or `sketch` means not given; one that was nil is `.some(nil)`,
    /// or the one now is taken for it.
    private func shownSection(
        chosen: SectionPlane?? = nil, sketch: SketchPlane?? = nil, cutsAtSketch: Bool? = nil, inRender: Bool? = nil
    ) -> SectionPlane? {
        if inRender ?? (openRender != nil) { return nil }
        return SectionPlane.shown(
            chosen: chosen ?? section, sketch: sketch ?? editing?.plane, cutsAtSketch: cutsAtSketch ?? self.cutsAtSketch,
            model: model.bounds
        )
    }
    /// Whether the section control is on: for a sketch, whether it cuts the
    /// model at its plane; otherwise whether the section bar is up. Off
    /// while a render is open, which is of the model whole.
    var isSectioned: Bool {
        if openRender != nil { return false }
        return editing == nil ? sectionAtRest != nil : cutsAtSketch
    }

    /// Builds again when what the model is drawn cut at is not what it was.
    private func sectionChanged(from shown: SectionPlane?) {
        guard shownSection != shown, hasBuilt else { return }
        rebuild(current, fileName: fileName)
    }
    /// Features the view is rolled back to: the solid of each is drawn as
    /// that feature left it, and what was built on it since is not drawn.
    /// The view's, like the section: not saved, not undone, and the history
    /// itself is as it was.
    var shownUpTo = Set<UUID>() {
        didSet {
            guard shownUpTo != oldValue, hasBuilt else { return }
            rebuild(current, fileName: fileName)
        }
    }

    /// Rolls the view back to `feature`, or forward again if it is there
    /// already. One place at a time along any one solid's history.
    func toggleShownUpTo(_ feature: UUID, in contents: DocumentContents) {
        if shownUpTo.contains(feature) {
            shownUpTo.remove(feature)
            return
        }
        // Whatever this is built from, or is built from this, gives way.
        var related = contents.dependents(of: feature)
        for other in shownUpTo where contents.dependents(of: other).contains(feature) { related.insert(other) }
        shownUpTo = shownUpTo.subtracting(related).union([feature])
    }

    /// Whether `feature` is somewhere the view can be rolled back to: it
    /// made a solid, and something has built on that since.
    func canShowUpTo(_ feature: UUID) -> Bool {
        guard let state = state(of: feature) else { return false }
        return state.isConsumed && state.info != nil && state.error == nil
    }

    /// Whether Roll Back to Here does anything on `feature`: on one that
    /// made a solid, as above, and on a sketch something is built from,
    /// which is then drawn as it was before anything was. Nil for what has
    /// no such place in the history, a part or a mate, whose menu leaves
    /// it out; false where nothing came after.
    func canRollBack(to feature: UUID, in contents: DocumentContents) -> Bool? {
        guard let found = contents.feature(feature), !found.isPart, !found.isSuppressed,
              let state = state(of: feature), found.isSketch || state.info != nil else { return nil }
        return state.isConsumed && state.error == nil
    }

    /// The drawing whose sheet is up in place of the model, while one is.
    var openDrawing: UUID? {
        didSet {
            guard openDrawing != oldValue else { return }
            // One thing is up in place of the model at a time.
            if openDrawing != nil {
                openBOM = nil
                openRender = nil
            }
            drawingView = nil
            drawingDimension = nil
            drawingBreak = nil
            measuring = false
            sectionDraft = nil
            detailDraft = nil
            // The sheet as it was last worked out goes up at once, whether
            // it was open before or was worked out while it was not; what
            // has changed since is worked out again, below, and only that.
            drawingShownFrom = nil
            if let id = openDrawing, let kept = keptSheets[id] {
                show(kept.geometry, laid: kept.laid)
                drawingShownFrom = kept.madeFrom
            } else {
                drawingGeometry = DrawingGeometry()
                drawingLaidOut = nil
            }
            // Whatever was being drawn was for the sheet that was up.
            drawingWatch?.cancel()
            drawingStopped = nil
            drawingIsStopped = false
            if let drawingContents { refreshDrawing(in: drawingContents) }
        }
    }
    /// The bill of materials whose table is up in place of the model,
    /// while one is (BOMView.swift).
    var openBOM: UUID? {
        didSet {
            guard openBOM != oldValue else { return }
            bomRow = nil
            if openBOM != nil {
                openDrawing = nil
                openRender = nil
            }
        }
    }
    /// The picture each render's frame last showed, put up again when the
    /// render is opened again, and for Save Picture. Not watched: the frame
    /// takes it when it has come to rest.
    @ObservationIgnored var renderPictures = [UUID: RenderShown]()
    /// The last ray-traced picture that was not finished: one only, since
    /// it holds the model in the graphics' memory.
    @ObservationIgnored var renderTracing: RenderTracing?
    /// Whether the render just opened took the place of a sheet or a table
    /// and not of the model: there was no view for the canvas to be seen
    /// turning from, so it is put at the render's at once.
    @ObservationIgnored var opensRenderAtOnce = false
    /// How many times a render has been opened: one opened again before its
    /// frame has faded out gets the same frame back, which by this is laid
    /// again.
    private(set) var renderOpenings = 0
    /// The render that is open, while one is: its frame lies on the canvas,
    /// which has been turned to its view (RenderFrame.swift).
    var openRender: UUID? {
        didSet {
            guard openRender != oldValue else { return }
            // A render is of the model whole: a cut there was is not drawn
            // while one is open, and is drawn again when it is put away.
            defer { sectionChanged(from: shownSection(inRender: oldValue != nil)) }
            // Laid again for each render, by its frame once it is up.
            renderFraction = nil
            holdsView = false
            guard openRender != nil else { return leaveRender() }
            renderOpenings += 1
            opensRenderAtOnce = (openDrawing != nil && !picksDrawingSources) || openBOM != nil
            // One thing is up at a time.
            openDrawing = nil
            openBOM = nil
            // From the model, and not from another render: what is gone
            // back to is how the model was looked at, or is about to be
            // where the canvas is still on its way back from the last one.
            if oldValue == nil { viewBeforeRender = viewGoal ?? viewpoint }
        }
    }
    /// The part of the canvas's height the open render's frame takes; none
    /// until the canvas has been turned to the render.
    var renderFraction: CGFloat?
    /// The canvas a render's frame lies on, and how far it runs up under
    /// the toolbar: told by the canvas, for what lays a frame or reshapes
    /// one from elsewhere, and what a fit in a sketch keeps below.
    @ObservationIgnored var renderCanvas = CGSize.zero
    @ObservationIgnored var renderClearance: CGFloat = 0
    /// How far the canvas runs out under the feature list and the
    /// inspector, the same at each side (`panelClearance`), and what of it
    /// is between them: where a render's frame lies and a fit frames.
    @ObservationIgnored var canvasSides: CGFloat = 0
    var clearCanvas: CGSize {
        CGSize(width: max(renderCanvas.width - 2 * canvasSides, 0), height: renderCanvas.height)
    }
    /// Where the canvas is in the window, and what floats over it there —
    /// the rails down its sides, the hint across its top while it is there
    /// and the selection bar at its foot, by name — as the window last laid
    /// them out: what a fit in a sketch keeps clear of (`canvasRoom`).
    @ObservationIgnored var canvasFrame = CGRect.zero
    @ObservationIgnored var canvasCovers = [CanvasCover: CGRect]()
    /// Whether the view is held as it is: an open render's is locked. The
    /// hand does not turn it then, nor the view cube nor a fit.
    @ObservationIgnored var holdsView = false
    /// The field of view a move of the camera ends at: the canvas's own,
    /// but for while a render is open whose frame takes a wider one to
    /// show (`RenderFrame.opening`).
    @ObservationIgnored var restingFieldOfView = Viewpoint.standardFieldOfView
    /// How the model was looked at when a render was opened: gone back to
    /// when the render is put away.
    @ObservationIgnored private var viewBeforeRender: Viewpoint?

    /// Goes back from a render to the model as it was looked at before:
    /// drawn as it was at once, and the camera over a moment, so that
    /// where it went can be followed — or at once too, where a sheet or a
    /// table has taken the model's place and there is nothing to follow.
    private func leaveRender() {
        restingFieldOfView = Viewpoint.standardFieldOfView
        guard let before = viewBeforeRender else { return }
        viewBeforeRender = nil
        var drawn = before
        drawn.turntable = viewpoint.turntable
        drawn.target = viewpoint.target
        drawn.zoom = viewpoint.zoom
        drawn.fitRadius = viewpoint.fitRadius
        drawn.projection = viewpoint.projection
        drawn.fieldOfView = viewpoint.fieldOfView
        // The canvas's shape is as it is now, whatever it was then.
        drawn.aspect = viewpoint.aspect
        viewpoint = drawn
        var goal = before
        goal.aspect = viewpoint.aspect
        let isSeen = openDrawing == nil && openBOM == nil
        glide(to: goal, duration: isSeen ? Self.sketchGlideDuration : 0)
    }

    /// Changes the shape of a render's picture, and with it, while the
    /// render is open, its frame: the frame keeps its longer side where
    /// that fits, and the render's camera is the frame's, as ever.
    func reshape(_ render: inout ExportRender, _ change: (inout ExportRender) -> Void) {
        let before = render.aspect
        change(&render)
        guard openRender == render.id, let fraction = renderFraction, renderCanvas.height > 0,
              render.aspect != before, !model.bounds.isEmpty else { return }
        let height = renderCanvas.height
        let long = fraction * height * max(1, before)
        let wanted = (render.aspect >= 1 ? long / render.aspect : long) / height
        let laid = min(wanted, RenderFrame.fit(aspect: render.aspect, in: clearCanvas, clearance: renderClearance))
        renderFraction = laid
        render.take(camera: viewpoint.framed(fraction: Float(laid), aspect: Float(render.aspect), in: model))
    }
    /// The row picked in that table, by its id.
    var bomRow: String?
    /// The view picked on that sheet.
    var drawingView: UUID? {
        didSet {
            if drawingView != nil {
                drawingDimension = nil
                drawingBreak = nil
            }
        }
    }
    /// The dimension picked on it. A view, a dimension or a break is
    /// picked, not two.
    var drawingDimension: UUID? {
        didSet {
            // A size opened for typing over is its dimension's while that
            // is the one picked.
            if let edit = drawingEdit, edit.dimension != drawingDimension { drawingEdit = nil }
            if drawingDimension != nil {
                drawingView = nil
                drawingBreak = nil
            }
        }
    }
    /// A size on that sheet opened for typing over, to change the model
    /// (DrawingDimensionEditing.swift): its dimension, and which of the
    /// sizes the dimension says.
    var drawingEdit: DrawingEdit?
    /// A size typed over on the sheet, until the sheet is drawn again and
    /// says it: what was typed stands where its figures are meanwhile.
    var drawingTyped: DrawingTyped?
    /// Why a size on the sheet is not typed over, or was put back: said
    /// over the sheet until the next press on it.
    var drawingNotice: String?
    /// Takes back the last step, when that is a size typed over on the
    /// sheet. The window sets it.
    @ObservationIgnored var takeBackDrawingEdit: (() -> Bool)?
    /// The break picked on it.
    var drawingBreak: UUID? {
        didSet {
            if drawingBreak != nil {
                drawingView = nil
                drawingDimension = nil
            }
        }
    }
    /// Whether presses on the sheet pick edges to measure, and not views
    /// to move.
    var measuring = false {
        didSet {
            measured = []
            measurePointer = nil
            if measuring {
                sectionDraft = nil
                detailDraft = nil
            }
        }
    }
    /// The edges picked to measure so far, one or two, and the view they
    /// are on.
    var measured: [ViewShape] = []
    var measuredView: UUID?
    /// Where the pointer is over the sheet while edges are being picked,
    /// on the sheet: the edge under it is lit, and once something is
    /// picked the dimension a press there would set down is shown.
    var measurePointer: SIMD2<Double>?
    /// Whether the sheet shows where the standard views it lacks would go,
    /// each to be switched on.
    var picksProjections = false {
        didSet {
            if picksProjections {
                sectionDraft = nil
                detailDraft = nil
            }
        }
    }
    /// A section being made by pointing at the sheet, while one is: its
    /// cutting line drawn on a view, then dragged out to one side (see
    /// `DrawingSectioning.swift`).
    var sectionDraft: SectionDraft? {
        didSet {
            guard sectionDraft != nil, oldValue == nil else { return }
            measuring = false
            picksProjections = false
            detailDraft = nil
            drawingView = nil
            drawingDimension = nil
        }
    }
    /// A detail being made by pointing at the sheet, while one is: its
    /// circle's middle pressed on a view and its edge dragged out (see
    /// `DrawingSectioning.swift`).
    var detailDraft: DetailDraft? {
        didSet {
            guard detailDraft != nil, oldValue == nil else { return }
            measuring = false
            picksProjections = false
            sectionDraft = nil
            drawingView = nil
            drawingDimension = nil
        }
    }
    /// The lines of the open drawing's views, as last worked out. They
    /// follow the model a moment behind it, like the model follows the
    /// history.
    private(set) var drawingGeometry = DrawingGeometry() {
        didSet { drawingGeometryRevision += 1 }
    }
    /// Counts the times those lines have changed, for the sheet to tell by
    /// whether what it laid out from them last still stands.
    @ObservationIgnored private(set) var drawingGeometryRevision = 0
    /// Whether those lines are being worked out.
    private(set) var isProjecting = false
    /// How far along that is, from zero to one.
    private(set) var drawingProgress = 0.0
    /// Whether working them out was stopped by hand. It stays stopped
    /// until asked for again, or until what the views are of changes.
    private(set) var drawingIsStopped = false
    @ObservationIgnored private var drawingWatch: DrawingWatch?
    @ObservationIgnored private var drawingStopping = false
    /// What the views depended on when they were stopped.
    @ObservationIgnored private var drawingStopped: [UUID: String]?
    @ObservationIgnored private var drawingContents: DocumentContents?
    @ObservationIgnored private var drawingPending: (Drawing, DocumentContents)?
    @ObservationIgnored private var drawingWorker: Task<Void, Never>?
    /// What the open sheet was last worked out from, whole
    /// (`sheetMadeFrom`): nil while it is not up, or not whole.
    @ObservationIgnored private var drawingShownFrom: Int?

    /// Each drawing's sheet as last worked out whole, open or not, with
    /// what it was worked out from: what the open drawing's sheet is put up
    /// from when it is opened, and kept as it is while nothing it is drawn
    /// from has changed. The small pictures' pass works out the drawings
    /// that are not open, at low priority (`Exporter.refreshPreviews`), so
    /// that each is ready when it is opened. Of this window only, and gone
    /// with it.
    @ObservationIgnored var keptSheets: [UUID: KeptSheet] = [:]

    /// All that a drawing's sheet is drawn from: the drawing, what each
    /// view is of, the words its values fill in, and what each solid
    /// brings with it. The same, the sheet comes out the same.
    nonisolated static func sheetMadeFrom(
        _ drawing: Drawing, sources: [DrawingSource], values: [String: String]
    ) -> Int {
        var from = Hasher()
        from.combine(drawing)
        from.combine(DrawingGeometry.keys(of: drawing, sources: sources))
        from.combine(values)
        for source in sources {
            from.combine(source.label)
            from.combine(source.drivers)
            from.combine(source.holes)
            from.combine(source.boltCircles)
            from.combine(source.material)
        }
        return from.finalize()
    }

    /// Works out the open drawing's lines again, from the solids as they
    /// were last built. Views nothing has changed for are kept, so moving
    /// a view or adding one does not cost the others again.
    func refreshDrawing(in contents: DocumentContents) {
        drawingContents = contents
        // A drawing just made is opened a moment before the document that
        // has it arrives here, and one undone out of the document may yet
        // be redone into it; the sheet is up only while the drawing is there.
        guard let drawing = contents.drawing(openDrawing) else { return }
        drawingPending = (drawing, contents)
        if let watch = drawingWatch {
            // Views being worked out that this no longer wants, or wants of
            // something else, are called off, so that it is not kept
            // waiting for them; the rest go on, and are kept.
            Task {
                let sources = await evaluator.drawingSources(contents.bodies(drawnBy: drawing), in: contents)
                watch.cancel(unless: DrawingGeometry.keys(of: drawing, sources: sources))
            }
        }
        guard drawingWorker == nil else { return }
        isProjecting = true
        drawingWorker = Task {
            while let (drawing, contents) = drawingPending {
                drawingPending = nil
                let old = drawingGeometry
                let sources = await evaluator.drawingSources(contents.bodies(drawnBy: drawing), in: contents)
                // Asked again in the meantime: that is the one to do.
                if drawingPending != nil { continue }
                let keys = DrawingGeometry.keys(of: drawing, sources: sources)
                // What the sheet's words say of the values, with its lines.
                let values = contents.sheetValues(for: drawing, measuring: evaluation)
                let madeFrom = Self.sheetMadeFrom(drawing, sources: sources, values: values)
                if let kept = keptSheets[drawing.id], kept.madeFrom == madeFrom {
                    // Nothing it is drawn from has changed since it was
                    // last worked out whole: that is the sheet.
                    if openDrawing == drawing.id, drawingShownFrom != madeFrom {
                        show(kept.geometry, laid: kept.laid)
                        drawingShownFrom = madeFrom
                        drawingStopped = nil
                        drawingIsStopped = false
                    }
                    continue
                }
                if let stopped = drawingStopped {
                    if stopped == keys {
                        // The lines stay stopped; the words are no work,
                        // but the sheet is laid out again with them.
                        if openDrawing == drawing.id, drawingGeometry.values != values {
                            var geometry = drawingGeometry
                            geometry.values = values
                            let laid = await Task.detached(priority: .userInitiated) { [geometry] in
                                DrawingLaidOut(drawing, in: geometry)
                            }.value
                            if openDrawing == drawing.id {
                                show(geometry, laid: laid)
                                drawingShownFrom = nil
                            }
                        }
                        continue
                    }
                    drawingStopped = nil
                    drawingIsStopped = false
                }
                let watch = DrawingWatch { [weak self = self] done in
                    Task { @MainActor in self?.drawingProgress = done }
                }
                drawingWatch = watch
                drawingProgress = 0
                // The lines, and then the sheet laid out from them, with
                // the dimensions it works out for itself: all of it away
                // from the main thread, which goes on taking the user's
                // edits meanwhile.
                let (made, laid) = await Task.detached(priority: .userInitiated) {
                    let made = DrawingGeometry.build(drawing, sources: sources, values: values, reusing: old, watch: watch)
                    return (made, DrawingLaidOut(drawing, in: made))
                }.value
                drawingWatch = nil
                // Called off part way, the views that were finished are
                // kept, and the sheet is not kept as whole.
                let isWhole = !watch.isCancelled
                if openDrawing == drawing.id {
                    show(made, laid: laid)
                    drawingShownFrom = isWhole ? madeFrom : nil
                }
                if isWhole {
                    keptSheets[drawing.id] = KeptSheet(geometry: made, laid: laid, madeFrom: madeFrom)
                    // Its small picture is drawn from it.
                    exporter.refreshPreviews(of: self)
                }
                if drawingStopping {
                    drawingStopping = false
                    if openDrawing == drawing.id {
                        drawingStopped = keys
                        drawingIsStopped = true
                    }
                }
            }
            drawingWorker = nil
            isProjecting = false
        }
    }

    /// Puts up lines and the sheet laid out from them, together, so that
    /// what is on the sheet is never laid out from other lines than its own.
    private func show(_ geometry: DrawingGeometry, laid: DrawingLaidOut) {
        drawingGeometry = geometry
        var laid = laid
        laid.geometry = drawingGeometryRevision
        drawingLaidOut = laid
    }

    /// The open drawing as its sheet was last laid out, away from the main
    /// thread: with the dimensions it works out for itself, which on a big
    /// model take a good part of a second, and the sheet's lines and words.
    /// It is for `drawingGeometry` as it now is, and for the drawing it
    /// names, which the document may since have changed.
    private(set) var drawingLaidOut: DrawingLaidOut?

    /// `drawing` with the dimensions its sheet shows: its own, or while it
    /// dimensions itself the ones last worked out for it. Those are worked
    /// out away from the main thread, and until the ones for this drawing
    /// are in, the last ones for it stand in, on the views they are on.
    /// Its scale and the places of its views, where it works them out
    /// (`Drawing.arrange`), are as the model now is.
    func showing(_ drawing: Drawing) -> Drawing {
        guard drawing.isAutomatic || drawing.arrangesItself else { return drawing }
        guard let laid = drawingLaidOut, laid.drawing.id == drawing.id else {
            var shown = drawing
            shown.arrange(in: drawingGeometry)
            return shown
        }
        if laid.drawing == drawing { return laid.resolved }
        var shown = drawing
        shown.arrange(in: drawingGeometry)
        guard drawing.isAutomatic else { return shown }
        let views = Set(drawing.views.map(\.id))
        shown.dimensions = laid.resolved.dimensions.filter { views.contains($0.view) }
        return shown
    }

    /// What is on `drawing`'s sheet: as laid out away from the main thread,
    /// if that was of this drawing as it is, or else laid out now.
    func sheet(of drawing: Drawing) -> SheetDrawing {
        if let laid = drawingLaidOut, laid.drawing == drawing, laid.geometry == drawingGeometryRevision { return laid.sheet }
        return drawing.rendered(drawingGeometry)
    }

    /// What `dimension` of `drawing` measures: as worked out with the sheet,
    /// away from the main thread, if that was for this drawing as it is.
    func measure(_ dimension: Drawing.Dimension, of drawing: Drawing) -> DimensionMeasure? {
        if let laid = drawingLaidOut, laid.geometry == drawingGeometryRevision,
           laid.drawing == drawing || laid.resolved == drawing,
           let measure = laid.measures[dimension.id], laid.resolved.dimension(dimension.id) == dimension {
            return measure
        }
        return drawing.view(dimension.view).flatMap { drawingGeometry.measure(dimension, on: $0) }
    }

    /// The numbers driving the model that `drawing` dimensions itself by
    /// and no view shows: as worked out with its sheet, away from the main
    /// thread. Until a sheet of it is laid out, those of the last one.
    func driversNotShown(of drawing: Drawing) -> [DrawingDriver] {
        guard drawing.isAutomatic, let laid = drawingLaidOut, laid.drawing.id == drawing.id else { return [] }
        return laid.notShown
    }

    /// Gives up working out the open drawing's views. The ones already
    /// finished stay.
    func stopDrawing() {
        guard let drawingWatch else { return }
        drawingStopping = true
        drawingWatch.cancel()
    }

    /// Takes up again what `stopDrawing` gave up.
    func resumeDrawing() {
        drawingStopped = nil
        drawingIsStopped = false
        if let drawingContents { refreshDrawing(in: drawingContents) }
    }

    /// How much room `features` take up along X, Y and Z, as drawn; the
    /// whole model's, if none of them is.
    func extents(of features: [UUID]) -> SIMD3<Double> {
        let parts = Set(features.flatMap { evaluation.partIDs(of: $0) })
        var bounds = DimensionalBounds()
        for part in model.parts where parts.contains(part.id) {
            let own = partBounds[part.id].flatMap { $0.stamp == PartStamp(part) ? $0.bounds : nil }
                ?? part.bounds
            if !own.isEmpty {
                bounds.expand(to: own.min)
                bounds.expand(to: own.max)
            }
        }
        if bounds.isEmpty { bounds = model.bounds }
        guard !bounds.isEmpty else { return SIMD3(repeating: 100) }
        return SIMD3<Double>(bounds.max - bounds.min)
    }

    /// Each part's bounds, by the revision and the placement they were
    /// measured at: what a
    /// new drawing is scaled to. Measured away from the main thread after
    /// each build, as going over every vertex of a big part took longer
    /// than a frame on the turn the drawing was made.
    @ObservationIgnored private var partBounds: [Int: (stamp: PartStamp, bounds: DimensionalBounds, picture: PictureExtent)] = [:]

    /// What a part's measures are of: its mesh, and where it stands.
    struct PartStamp: Equatable {
        var revision: UInt64
        var placement: simd_float4x4?

        init(_ part: DimensionalPart) {
            revision = part.revision
            placement = part.placement
        }
    }

    private func measureParts(of model: DimensionalModel) {
        let unmeasured = model.parts.filter { partBounds[$0.id]?.stamp != PartStamp($0) }
        let kept = Set(model.parts.map(\.id))
        partBounds = partBounds.filter { kept.contains($0.key) }
        guard !unmeasured.isEmpty else { return }
        Task {
            let measured = await Task.detached(priority: .utility) {
                unmeasured.map { part in
                    let picture = PictureExtent(of: part.localMesh, placedBy: part.placement)
                    return (part.id, PartStamp(part), picture.bounds, picture)
                }
            }.value
            // A part built again or moved meanwhile is measured with that build.
            let now = Dictionary(evaluation.model.parts.map { ($0.id, PartStamp($0)) }, uniquingKeysWith: { a, _ in a })
            for (id, stamp, bounds, picture) in measured where now[id] == stamp {
                partBounds[id] = (stamp, bounds, picture)
            }
        }
    }

    /// What an isometric picture of `features` covers about its middle, as
    /// drawn: what a new drawing of them is laid out by, a part seldom
    /// filling the box round it seen cornerwise. Nil of nothing.
    func pictureOutline(of features: [UUID]) -> SheetDrawing.Extent? {
        let parts = Set(features.flatMap { evaluation.partIDs(of: $0) })
        var whole = PictureExtent()
        for part in model.parts where parts.contains(part.id) {
            whole.add(partBounds[part.id].flatMap { $0.stamp == PartStamp(part) ? $0.picture : nil }
                ?? PictureExtent(of: part.localMesh, placedBy: part.placement))
        }
        return whole.outline
    }

    /// The last thing worth telling the user, shown under the canvas.
    var status: String?

    /// The body the user made active, by the feature it starts from. Nil
    /// leaves it to `activeBody(in:)`.
    var chosenBody: UUID?
    /// The part the user made active: what a new sketch, primitive or
    /// import goes into, in whose coordinates it is given, and whose planes
    /// a new sketch is offered. None until one is chosen in the list, and
    /// none again when that one is gone. What is built onto a solid goes
    /// where the solid is, whatever is active.
    var activePart: UUID?
    /// Off while an edit puts what it makes where it wants it itself.
    @ObservationIgnored var adoptsNewFeatures = true

    /// The sidebar row whose name is to be typed over, asked for by its
    /// menu's Rename, by Return, or by a click on the name of the row
    /// already picked: a feature's, a part's, a drawing's.
    var renamingRow: UUID?
    /// And the body whose name is, by its first feature: a body has no id
    /// of its own, and its first feature has a row, and a name, as well.
    var renamingBody: UUID?
    var isRenamingRow: Bool { renamingRow != nil || renamingBody != nil }
    /// The piece of the crumb over the canvas whose name is being typed
    /// over there, by its id (`ScopeStep`): asked for by a click on the
    /// last piece, and kept apart from the list's, which would type over
    /// the same name in its row as well.
    var renamingCrumb: UUID?

    /// The part new things are made in: the one made active, or the one
    /// the active body is in, while it is still a part of `contents`.
    func activePart(in contents: DocumentContents) -> UUID? {
        if let part = chosenPart(in: contents) { return part }
        // A body made active makes things where it is, without its part
        // being active as well.
        if let chosenBody, contents.feature(chosenBody) != nil { return contents.partOf[chosenBody] }
        return nil
    }

    /// The part made active itself, which the list marks so.
    func chosenPart(in contents: DocumentContents) -> UUID? {
        guard let activePart, contents.feature(activePart)?.isPart == true else { return nil }
        return activePart
    }

    /// Makes a body, by its first feature, the one thing active: what a
    /// sketch is next built into joins it, and what is made next goes into
    /// the part it is in. A part made active before is not any more.
    func makeActive(body base: UUID) {
        chosenBody = base
        activePart = nil
        startsNewBody = false
    }

    /// Makes a part the one thing active, or none: what is made next goes
    /// into it, in its coordinates, and no body is active in it until one is
    /// made active or made.
    func makeActive(part id: UUID?) {
        activePart = id
        chosenBody = nil
    }

    /// Editing a feature or a sketch of a body makes that body active.
    func activateBody(of id: UUID, in contents: DocumentContents) {
        let base = contents.body(containing: id).flatMap { $0.isShown ? $0.base : nil } ?? contents.bodyMembership[id]
        guard let base, contents.body(containing: base)?.isShown == true else { return }
        makeActive(body: base)
    }

    /// The history as it was last handed here, built yet or not: what
    /// waits to be built, or is being built now, before what was. A view
    /// that changes while a change to the document is still being built —
    /// a study shown, whose cut slides in at once — builds that change
    /// again as the view now is, and not the document as it was before.
    var current: DocumentContents { pending ?? building ?? built }
    /// The history the worker is building just now.
    @ObservationIgnored private var building: DocumentContents?
    /// And the file, cut and roll-back it is building it for.
    @ObservationIgnored private var buildingAs: (fileName: String, section: SectionPlane?, upTo: Set<UUID>)?

    /// What an edit made, put into the active part where it belongs there.
    func adopt(_ changed: inout DocumentContents, since before: DocumentContents) {
        guard adoptsNewFeatures else { return }
        changed.adopt(into: activePart(in: changed), since: before)
    }
    /// The next sketch-based feature starts a body of its own.
    var startsNewBody = false

    /// A sketch being pulled into a solid, while one is.
    var tool: ExtrudeTool? {
        didSet {
            if tool?.feature.id != oldValue?.feature.id {
                editsToolDistance = false
                hoveredRegion = nil
            }
        }
    }
    /// A feature already made being changed, after a double-click, with the
    /// view rolled back to it (see `editFeature`).
    var featureEdit: FeatureEdit?
    /// A pattern or a mirror being set up, while one is (see FeatureTools.swift).
    var patternTool: PatternTool?
    /// What on the model as drawn can be a polar pattern's axis, while one
    /// is being picked (PatternAxisPick.swift).
    var axisCandidates: AxisCandidates?
    /// Holes being placed, while they are.
    var holeTool: HoleTool?
    /// Screws being put in a Hole feature's holes, while they are.
    var fastenerTool: FastenerTool?
    /// The last hole asked for: what the next starts as.
    var lastHoleRecipe = HoleRecipe()
    /// Whether the distance written by the pull's arrow on the canvas is
    /// open for typing (see `ExtrudeHandle`).
    var editsToolDistance = false
    /// A decal being moved, sized or turned on the canvas, while one is.
    var decalHold: DecalHold?
    /// The gizmo held by the pointer, between the press and the release.
    /// Not observed, nor is `thingHold`: they change at every step of a
    /// drag, which is the canvas's alone (`moves`). What the window is made
    /// from is what of them changes a few times in a drag (`holdsGizmo` and
    /// the rest); the few small views that follow every step read
    /// `followedGizmoHold` and `followedSnapHold`.
    var gizmoHold: GizmoHold? {
        get { heldGizmo }
        set {
            heldGizmo = newValue
            holdChanged()
        }
    }
    /// A solid pressed on the canvas, and the thing it belongs to moved by
    /// the pointer once the press has traveled (see BodyDrag.swift).
    var thingHold: ThingHold? {
        get { heldThing }
        set {
            heldThing = newValue
            holdChanged()
        }
    }
    @ObservationIgnored private var heldGizmo: GizmoHold?
    @ObservationIgnored private var heldThing: ThingHold?
    /// Whether the gizmo is held and by which handle, whether a thing is
    /// pressed and whether it has begun to move, and whether what is held
    /// is lined up with anything: each set only when it changes.
    private(set) var holdsGizmo = false
    private(set) var heldHandle: GizmoHandle?
    private(set) var holdsThing = false
    private(set) var movesThing = false
    private(set) var isLinedUp = false
    /// Counts the changes to what is held, for what follows each of them.
    private var holdStep = 0

    /// The holds, for a view that follows every step of a drag in a body
    /// of its own: the gizmo's readout, the marks of what it is lined up with.
    var followedGizmoHold: GizmoHold? {
        _ = holdStep
        return heldGizmo
    }
    var followedSnapHold: ThingHold? {
        _ = holdStep
        return snapHold
    }

    private func holdChanged() {
        if holdsGizmo != (heldGizmo != nil) { holdsGizmo = heldGizmo != nil }
        if heldHandle != heldGizmo?.handle { heldHandle = heldGizmo?.handle }
        if holdsThing != (heldThing != nil) { holdsThing = heldThing != nil }
        let moves = heldThing?.isMoving == true
        if movesThing != moves { movesThing = moves }
        let lined = snapHold?.snaps.isEmpty == false
        if isLinedUp != lined { isLinedUp = lined }
        // The gizmo goes with what its handle moves, and what the thing is
        // lined up by is lit, by the canvas alone.
        self.moves.gizmo = heldGizmo.map { $0.start.moved(by: $0.delta) }
        let elements = snapElements
        self.moves.lit = elements.isEmpty ? [] : lit(elements)
        holdStep &+= 1
    }
    /// What the thing last dropped was lined up with, offered to be kept as
    /// mates (see MateKeeping.swift).
    var mateOffer: MateOffer?
    /// The parts a solid is in, asked for by a secondary click on it: the
    /// menu that offers to work in each.
    var scopeMenu: ScopeMenuRequest?
    /// Where an Apple Pencil's palette is up on the canvas (PencilTools.swift).
    var pencilPalette: CGPoint?
    /// The eraser is in hand on the model, where a tap deletes. In a sketch
    /// it is a tool of the sketch's.
    var erases = false
    /// The sketch tool the eraser was taken up from, to go back to.
    @ObservationIgnored var toolBeforeEraser = SketchTool.select
    /// Where the eraser is in a sketch, while it is down.
    @ObservationIgnored var eraserAt: SIMD2<Double>?
    /// What the pointer is on in the menu of what is under a right-click on
    /// the canvas, lit there while it is (CanvasPickMenu.swift).
    var pickMenuLit: CanvasPickTarget?
    /// The sketch Move/Rotate has put the gizmo on, while it is selected.
    var movingSketch: UUID?
    /// The arrow on a fillet or a chamfer, held by the pointer between the
    /// press and the release (see BlendHandle.swift).
    var blendHold: BlendHold?
    /// The part of the gizmo the pointer is over, lit to say so.
    var gizmoHover: GizmoHandle?
    /// The temperature under the pointer, while parts are drawn by theirs.
    var thermalProbe: ThermalProbe?
    /// What a structural study found under the pointer, while it is shown.
    var structuralProbe: StructuralProbe?
    /// A plane being chosen for a new sketch, while one is.
    var planePick: PlanePick?
    /// The reference of a feature that clicks on the model are being taken
    /// for, asked for by the inspector (see `ReferencePick`).
    var referencePick: ReferencePick?
    /// Why the last click was not taken for it.
    var referenceRefusal: String?
    @ObservationIgnored var referenceTake: ReferencePick.Take?
    /// Where the view was rolled back to for it, while it is: to before
    /// the feature, whose solid is then as the feature finds it.
    @ObservationIgnored var referenceRollBack: ReferenceRollBack?
    /// The faces last lit for the features picked, and what they were
    /// worked out of (FeatureLighting.swift).
    @ObservationIgnored var featureLit: (key: FeatureLightingKey, elements: Set<DimensionalSubElement>)?
    /// The same for a drawing's, which is of what it draws (PickedList.swift).
    @ObservationIgnored var referenceDrawingTake: DrawingTake?
    /// The row of the history that last answered a reference being picked
    /// (`referenceRowPick`), and when: the list's own word of that click
    /// coming again, or the second click of a double-click on the row, is
    /// the same pick still, and selects and opens nothing.
    @ObservationIgnored var lastRowPick: (plane: ReferencePick.ListedPlane, at: Date)?
    /// The regions of the selected sketch picked on the canvas, for the
    /// next extrusion or revolution of it to use (SketchRegionPicking.swift).
    var regionPick: RegionPick?
    /// The region on offer under the pointer, lit to say a click takes it.
    var hoveredRegion: SketchRegionID?
    /// Each sketch's regions as last worked out, with the curves they were
    /// found from: the pointer asks for them as it moves.
    @ObservationIgnored var regionCache: [UUID: (segments: [SketchSegment], regions: SketchRegions)] = [:]
    /// A datum being picked for, while one is, and the corners picked for
    /// it: see Datums.swift.
    var datumTool: Feature.Datum.Kind?
    var pickedCorners: [PickedCorner] = []

    /// The sketch being drawn into, while one is.
    var editing: SketchSession? {
        didSet {
            // Opening, closing and moving the plane are what move the cut.
            guard editing?.plane != oldValue?.plane else { return }
            sectionChanged(from: shownSection(sketch: .some(oldValue?.plane)))
        }
    }
    /// That sketch as the editor last left it. The document catches up a
    /// moment later, so an edit made in the same breath starts from here.
    private(set) var working: Feature.Sketch?
    let pointer = SketchPointer()
    /// Why the last edit made from the sketch bar was refused.
    var sketchFailure: String?
    /// The mirror or pattern the sketch rail's Pattern tile makes on a
    /// click: the one last used in this window.
    var sketchPatternKind = SketchPatternKind.mirror
    /// What each tile that stands for a family of tools shows, and makes on
    /// a click: the member last used in this window, by the tile's id and
    /// the member's.
    var railChoices: [String: String] = [:]
    /// A dimension's number right-clicked or held on the canvas, to switch
    /// to another kind: which, and where on screen its menu opens.
    var dimensionMenu: SketchDimensionMenuRequest?
    /// For a sketch started on a face in this window, the solid the face was
    /// on. Not saved: it only chooses what Extrude offers first.
    @ObservationIgnored var sketchHosts: [UUID: UUID] = [:]
    /// Geometry being moved with the pointer, between press and release.
    @ObservationIgnored var dragging: SketchDrag?
    /// Changes the history as one undoable step. The window sets it; the
    /// session never touches the document any other way.
    @ObservationIgnored var commit: ((String, (inout DocumentContents) -> Void) -> Void)?
    /// Puts the second history in place of the first where the first is
    /// still what the document holds, as no step of its own: what a build
    /// found the mates now ask goes with the edit that asked for the build.
    /// True when it did. The window sets it.
    @ObservationIgnored var amend: ((DocumentContents, DocumentContents) -> Bool)?
    /// How many builds running have each moved what the one before put
    /// right: a history that never settles is given up on.
    @ObservationIgnored private var settleRounds = 0

    /// What builds the document, keeping what it built. The same one for
    /// as long as the window is open, unless a build is given up on
    /// (`giveUpBuild`).
    @ObservationIgnored private(set) var evaluator = Evaluator(studies: StudyCache.forWindows)
    @ObservationIgnored private var pending: DocumentContents?
    @ObservationIgnored private var fileName = ""
    @ObservationIgnored private var worker: Task<Void, Never>?
    /// The build under way, while one is: what it is stopped by, and when
    /// it began.
    @ObservationIgnored private var attempt: BuildAttempt?
    @ObservationIgnored private var attemptBegan = ContinuousClock.now
    /// Waiting to stop it for what has come since, while it is still quick
    /// (`supersede`).
    @ObservationIgnored private var superseding: Task<Void, Never>?
    /// How long a build is left to finish before a newer change stops it:
    /// as long as a build goes on before anything says one is under way
    /// (`isBuildingAwhile`). A quick model dragged through many values is
    /// so shown at each it gets to, as it was before builds could be
    /// stopped; a slow one is not kept building what is no longer wanted.
    static let quickBuild = Duration.milliseconds(250)
    /// How long a build that was told to stop is waited for before it is
    /// given up on. The kernel stops within a moment wherever it looks
    /// (`BuildStop`); one that has not in this long is in something that
    /// does not look, and may never come back.
    static let stuckBuild = Duration.seconds(10)
    #if DEBUG
    /// How many builds a newer change has stopped, and how many of those
    /// were given up on, for a check to read.
    @ObservationIgnored private(set) var buildsStopped = 0
    @ObservationIgnored private(set) var buildsGivenUp = 0
    /// How many builds the user has stopped (`stopBuild`).
    @ObservationIgnored private(set) var buildsStoppedByHand = 0
    /// When the build under way was told to stop, and how long the last
    /// one told to took to.
    @ObservationIgnored private var stopAsked: ContinuousClock.Instant?
    @ObservationIgnored private(set) var lastStopTook: Duration?
    #endif

    var model: DimensionalModel { evaluation.model }

    /// The model as the canvas draws it: the model, and with it the
    /// wireframe of any sketch that is picked and not drawn, because it is
    /// hidden or because something is built from it, so that picking one
    /// in the list shows where it is. Not to be picked there itself. While
    /// a body or part is isolated, only what is of it (Isolation.swift).
    var canvasModel: DimensionalModel { isolating(overlaidModel) }

    /// What the canvas lights as picked: `elements`, and in wireframe, where
    /// there is no surface to light, the edges round each face of them,
    /// so that a face picked there is seen to be. The edges are the
    /// kernel's own between that face and the next where it has them, and
    /// otherwise those whose every point is a corner of the face's pieces.
    func lit(_ elements: Set<DimensionalSubElement>) -> Set<DimensionalSubElement> {
        guard look.drawStyle == .wireframe else { return elements }
        return Self.lit(elements, in: canvasModel, evaluation: evaluation)
    }

    /// The same for `model`, built as `evaluation` says, in wireframe.
    nonisolated static func lit(
        _ elements: Set<DimensionalSubElement>, in model: DimensionalModel, evaluation: Evaluation
    ) -> Set<DimensionalSubElement> {
        var lit = elements
        for element in elements {
            guard case let .face(face) = element.element else { continue }
            let part = element.objectID
            for edge in edges(around: face, of: part, in: model, evaluation: evaluation) {
                lit.insert(DimensionalSubElement(objectID: part, element: .edge(edge)))
            }
        }
        return lit
    }

    /// The edges round a face on the canvas, which wireframe lights for it
    /// when it is under the pointer (`CanvasScene.Appearance.hoverEdges`);
    /// none for an edge.
    func edges(around element: DimensionalSubElement) -> Set<Int> {
        guard case let .face(face) = element.element else { return [] }
        return Self.edges(around: face, of: element.objectID, in: canvasModel, evaluation: evaluation)
    }

    /// The edges round face `face` of part `part`: the kernel's own between
    /// it and the next where the solid has them, and otherwise those whose
    /// every point is a corner of the face's pieces.
    nonisolated static func edges(
        around face: Int, of part: Int, in model: DimensionalModel, evaluation: Evaluation
    ) -> Set<Int> {
        if let topology = evaluation.featureIDs[part].flatMap({ evaluation.states[$0]?.topology }),
           !topology.edges.isEmpty {
            return Set(topology.edges.indices.filter { topology.edges[$0].faces.contains(face) }.map { $0 + 1 })
        }
        guard let mesh = model.parts.first(where: { $0.id == part })?.mesh else { return [] }
        return edges(bounding: face, of: mesh, radius: model.bounds.radius)
    }

    /// The edges whose every point is a corner of the face's pieces, for a
    /// mesh with no names behind its numbers; `radius` the model's, for how
    /// near is the same place.
    nonisolated static func edges(bounding face: Int, of mesh: DimensionalMesh, radius: Float) -> Set<Int> {
        let unit = max(radius * 1e-5, 1e-7)
        func key(_ point: SIMD3<Float>) -> SIMD3<Int32> { SIMD3<Int32>((point / unit).rounded(.toNearestOrAwayFromZero)) }
        var corners = Set<SIMD3<Int32>>()
        for vertex in mesh.vertices where vertex.faceID == UInt32(face) { corners.insert(key(vertex.position)) }
        var all = [Int: Bool]()
        for segment in 0..<mesh.edgeCount {
            guard let number = mesh.edgeID(ofSegment: segment).map(Int.init), number > 0 else { continue }
            let ends = [mesh.edgeIndices[segment * 2], mesh.edgeIndices[segment * 2 + 1]]
            let on = ends.allSatisfy { corners.contains(key(mesh.vertices[Int($0)].position)) }
            all[number] = (all[number] ?? true) && on
        }
        return Set(all.filter(\.value).keys)
    }

    /// The body or part drawn alone on the canvas, or the several, while
    /// any is, with the view to go back to (Isolation.swift). The view's,
    /// not the document's: nothing of it is saved or undone.
    var isolation: Isolation?
    /// The model last drawn isolated: the one it was drawn from, which
    /// things it is of, and what was drawn. Made again only when either is
    /// new, so that the canvas, which looks at the model again when its id
    /// is, does not at every turn of the view.
    @ObservationIgnored var isolatedModel: (of: UUID, targets: [Isolation.Target], model: DimensionalModel)?

    private var overlaidModel: DimensionalModel {
        let model = evaluation.model
        // Nearly always nothing: a turn of the view comes through here.
        let sketches = selection.filter { built.feature($0)?.isSketch == true }
        guard !sketches.isEmpty else {
            overlaid = nil
            return model
        }
        var added: [DimensionalPart] = []
        for id in sketches.sorted(by: { $0.uuidString < $1.uuidString }) {
            guard let feature = built.feature(id), case let .sketch(written) = feature.kind,
                  let number = evaluation.partID(of: id), !model.parts.contains(where: { $0.id == number })
            else { continue }
            // Where its part, and the body it is in, put it: a sketch is
            // given in their coordinates, as a shown one is drawn.
            var sketch = evaluation.states[id]?.sketch ?? written
            sketch.plane = built.frame(of: id).then(sketch.plane)
            let mesh = Evaluator.wire(sketch)
            guard !mesh.vertices.isEmpty else { continue }
            var part = DimensionalPart(
                id: number, object: DimensionalObject(name: feature.name, label: feature.label), mesh: mesh,
                revision: 0
            )
            part.isSketch = true
            part.isUnpicked = true
            added.append(part)
        }
        guard !added.isEmpty else {
            overlaid = nil
            return model
        }
        let key = added.map { "\($0.id)" }.joined(separator: ",")
        if let overlaid, overlaid.of == model.id, overlaid.key == key { return overlaid.model }
        var made = model
        made.id = UUID()
        made.parts += added
        overlaid = (model.id, key, made)
        return made
    }

    @ObservationIgnored private var overlaid: (of: UUID, key: String, model: DimensionalModel)?

    /// Whether the model last built was rolled back, short of the end of
    /// the history.
    var isBuiltRolledBack: Bool { !builtUpTo.isEmpty }
    /// Whether the model last built was cut by a section.
    var isBuiltCut: Bool { builtSection != nil }

    /// Builds `contents`. Only the newest of the edits that arrive while a
    /// build runs is built, and the build they arrived during is stopped
    /// for it, unless it is quick (`supersede`): nothing waits for a model
    /// that is no longer wanted. What that build had built is kept, and the
    /// next takes it as it is. Meanwhile the model on screen is the last
    /// one built whole.
    func rebuild(_ contents: DocumentContents, fileName: String, alikeOrNot: Bool = false) {
        // What the user stopped is not begun again by the window asking for
        // it, as it does more often than it changes; anything else to build
        // is built, and the model is then no longer what was stopped.
        if let held {
            if !alikeOrNot, held.fileName == fileName, held.section == shownSection, held.upTo == shownUpTo,
               contents.buildsAlike(held.contents) {
                return
            }
            self.held = nil
        }
        // A drawing added, moved or changed, or what the document exports,
        // builds the same model as before: built again, everything that
        // shows the model would be drawn again for nothing, which on a big
        // model keeps the main thread from the user for a moment. Not so
        // when the view is cut or rolled back otherwise than the model on
        // screen was built: that is what the section bar, a sketch's cut and
        // the roll-back build again for, from contents built alike.
        // The history let go into, or any other new one after it: what the
        // window made of it, say. The last built again is not one.
        let endsDrag = draggedInto.map { $0 == contents || contents != built } ?? false
        if !alikeOrNot, worker == nil, hasBuilt, fileName == self.fileName,
           shownSection == builtSection, shownUpTo == builtUpTo, contents.buildsAlike(built) {
            built = contents
            if endsDrag { endDragged() }
            return
        }
        if endsDrag {
            draggedInto = nil
            draggedBuild = contents
        }
        // The same again as is being built: a window asks for its model
        // more often than it changes. That build is what is wanted, and
        // it is left to finish; whatever was waiting is wanted no longer.
        if !alikeOrNot, worker != nil, attempt?.stop.isStopped != true, let building, let buildingAs,
           buildingAs.fileName == fileName,
           buildingAs.section == shownSection, buildingAs.upTo == shownUpTo, contents.buildsAlike(building) {
            pending = nil
            return
        }
        pending = contents
        self.fileName = fileName
        guard worker == nil else {
            supersede()
            return
        }
        isBuilding = true
        // A build comes before any study: one being solved goes on as
        // quietly as it can until the builds are done, and none begins.
        buildsBeforeStudies()
        buildSpell += 1
        let spell = buildSpell
        Task {
            try? await Task.sleep(for: .milliseconds(250))
            // A cut sliding is seen moving: nothing need say it is busy.
            if buildSpell == spell, isBuilding, sectionGoal == nil { isBuildingAwhile = true }
        }
        worker = Task {
            while let next = pending {
                pending = nil
                building = next
                turn += 1
                let turn = turn
                progress = nil
                let solvesInBuild = solvesStudiesInBuild
                if solvesInBuild { studyProgress = nil }
                studiesStress = solvesInBuild && next.openStressStudy != nil
                if slowWatch == nil, !isSlow {
                    slowWatch = Task {
                        try? await Task.sleep(for: Self.slowAfter)
                        // A cut sliding is seen moving: nothing need say it is busy.
                        if !Task.isCancelled, isBuilding, sectionGoal == nil { isSlow = true }
                    }
                }
                let cut = shownSection
                let upTo = shownUpTo
                buildingAs = (fileName, cut, upTo)
                // With nothing on screen meanwhile, a build shows what it
                // has as it goes, unless the meshes kept from the last are
                // already showing the whole of it.
                var arrivals: (@Sendable (BuildArrival) -> Void)?
                if evaluation.model.parts.isEmpty, interimContents == nil {
                    #if DEBUG
                    if firstBuildBegan == nil, !next.features.isEmpty { firstBuildBegan = .now }
                    #endif
                    arrivals = { (arrival: BuildArrival) in
                        Task { @MainActor in self.take(arrival, turn: turn) }
                    }
                }
                let evaluator = evaluator, fileName = fileName
                let attempt = BuildAttempt { [arrivals] stop in
                    await evaluator.evaluate(
                        next, fileName: fileName, section: cut, upTo: upTo,
                        progress: { value in
                            Task { @MainActor in
                                if self.turn == turn, self.isBuilding { self.progress = max(self.progress ?? 0, value) }
                            }
                        },
                        studyProgress: { value in
                            Task { @MainActor in
                                if self.turn == turn, self.isBuilding {
                                    self.studyProgress = max(self.studyProgress ?? 0, value)
                                }
                            }
                        },
                        solving: solvesInBuild ? .inBuild : .apart,
                        arrivals: arrivals, stop: stop
                    )
                }
                self.attempt = attempt
                attemptBegan = .now
                let made = await attempt.result()
                self.attempt = nil
                superseding?.cancel()
                superseding = nil
                // Stopped for what has come since, which is built next:
                // nothing of it is shown, and nothing of the window is as
                // though it had been.
                guard let result = made else {
                    #if DEBUG
                    if let stopAsked { lastStopTook = ContinuousClock.now - stopAsked }
                    stopAsked = nil
                    #endif
                    building = nil
                    // Stopped for something newer, or by the user; were
                    // there nothing newer and the user had not, it would be
                    // this that is still wanted.
                    if pending == nil, held == nil { pending = next }
                    continue
                }
                #if DEBUG
                stopAsked = nil
                #endif
                // Told to stop too late to: what was stopped is built after
                // all, unless it was something newer.
                if let held, held.contents.buildsAlike(next), held.section == cut, held.upTo == upTo {
                    self.held = nil
                }
                // Something is shown again: the wait for the next begins
                // with the next.
                slowWatch?.cancel()
                slowWatch = nil
                let first = !hasBuilt
                #if DEBUG
                if !result.model.parts.isEmpty, firstBuildBegan != nil {
                    sayFirstPicture("whole model, \(result.model.parts.count) parts")
                    firstBuildBegan = nil
                }
                #endif
                endInterim()
                carrySubSelection(from: evaluation, to: result)
                evaluation = result
                // Of the model as it was.
                renderTracing = nil
                // A build begun before the drag was let go is not of it,
                // unless nothing is to be built after it.
                if let dragged = draggedBuild, next == dragged || pending == nil { endDragged() }
                measureParts(of: result.model)
                built = next
                // Things on their way somewhere are drawn from where this
                // build has them, from here on.
                stepThingGlide()
                building = nil
                builtSection = cut
                builtUpTo = upTo
                // The window builds the empty document it starts with before
                // the file is read; that build does not take the kept
                // meshes' place, but one of what they are of does, or of
                // anything with something in it.
                if interim != nil, interimContents.map(next.buildsAlike) == true || !result.model.parts.isEmpty {
                    interim = nil
                    interimContents = nil
                }
                followSketchPlane()
                followProjections()
                // Whether a sketch's plane cuts the model depends on where
                // the model is, which the build may have moved.
                if shownSection != cut, pending == nil { pending = next }
                // Held things go where the mates, as this build found
                // them, now put them: a pad made longer lifts the lid that
                // sits on it. That is the same step as whatever was built,
                // and is built in its turn.
                if pending == nil, !result.mates.isEmpty {
                    let settled = next.settling(with: result.mates)
                    if !settled.changed {
                        settleRounds = 0
                    } else if settleRounds >= DocumentContents.settleRounds {
                        status = DocumentContents.unsettledMates
                    } else if amend?(next, settled.contents) == true {
                        settleRounds += 1
                        // What that moves goes there on the canvas.
                        glideThings(from: next, to: settled.contents)
                        if mateOffer?.contents == next { mateOffer?.contents = settled.contents }
                        pending = settled.contents
                    }
                }
                hasBuilt = true
                prune(to: next)
                // What a reference being picked lists is lit on the solid
                // as this build drew it, rolled back or not.
                lightListed(in: next)
                // What the model measures of itself is now this.
                if let valuesContents { reportValues(of: valuesContents, measuring: result) }
                // A size typed over on the sheet that the model cannot be
                // built with is taken back.
                if pending == nil { settleDrawingEdit(after: result) }
                // The sheet that is up follows the solids just built.
                if openDrawing != nil, let drawingContents { refreshDrawing(in: drawingContents) }
                // A view fitted to the kept meshes, and perhaps turned since,
                // is left as it is: the model fills the same space.
                if first, interim == nil, !hadInterim, !result.model.bounds.isEmpty {
                    viewpoint.fit(result.model.bounds)
                }
            }
            worker = nil
            isBuilding = false
            isBuildingAwhile = false
            isSlow = false
            slowWatch?.cancel()
            slowWatch = nil
            progress = nil
            if solvesStudiesInBuild { studyProgress = nil }
            // What is left to solve, now that the builds are done.
            studyWork = evaluation.studyWork
            considerStudies()
        }
    }

    /// Stops the build under way for what has come since it began, once it
    /// has gone on for as long as a quick one does (`quickBuild`): now, if
    /// it has already, and otherwise when it has, should it still be
    /// building and still not what is wanted. The worker builds what is
    /// waiting as soon as the build comes back stopped, which is within a
    /// moment wherever the kernel looks; where it has not in `stuckBuild`
    /// the build is given up on.
    private func supersede() {
        guard let attempt, superseding == nil, !attempt.stop.isStopped else { return }
        let left = Self.quickBuild - (ContinuousClock.now - attemptBegan)
        superseding = Task {
            if left > .zero { try? await Task.sleep(for: left) }
            guard !Task.isCancelled, self.attempt === attempt, pending != nil else { return }
            attempt.stop.stop()
            #if DEBUG
            buildsStopped += 1
            stopAsked = .now
            #endif
            try? await Task.sleep(for: Self.stuckBuild)
            guard !Task.isCancelled, self.attempt === attempt else { return }
            giveUpBuild(attempt)
        }
    }

    /// Whether there is a build the user can stop (`stopBuild`): one that
    /// has gone on long enough to be said to be under way (`isSlow`).
    var canStopBuild: Bool { isSlow && worker != nil && held == nil }

    /// Stops the build under way, and builds nothing in its place: the
    /// model on screen stays the last one built until the user asks for
    /// what was stopped (`buildHeld`) or changes something, which is built
    /// as ever. What the stopped build had built is kept, for the next.
    /// False when there is nothing to stop.
    @discardableResult
    func stopBuild() -> Bool {
        guard let attempt, let buildingAs, let wanted = pending ?? building, canStopBuild else { return false }
        held = (wanted, buildingAs.fileName, shownSection, shownUpTo)
        pending = nil
        superseding?.cancel()
        superseding = nil
        if !attempt.stop.isStopped {
            attempt.stop.stop()
            #if DEBUG
            buildsStoppedByHand += 1
            stopAsked = .now
            #endif
        }
        // Waited for as one stopped for something newer is; the worker,
        // once it comes back, has nothing to build and is done.
        superseding = Task {
            try? await Task.sleep(for: Self.stuckBuild)
            guard !Task.isCancelled, self.attempt === attempt else { return }
            giveUpBuild(attempt)
        }
        return true
    }

    #if DEBUG
    /// Builds the model again with nothing kept, as long as opening it
    /// takes: a build for a check to stop.
    func buildAgainWhole() {
        guard worker == nil, hasBuilt else { return }
        evaluator = Evaluator(studies: StudyCache.forWindows)
        rebuild(built, fileName: fileName, alikeOrNot: true)
    }
    #endif

    /// Builds what the user stopped from being built (`stopBuild`).
    func buildHeld() {
        guard let held else { return }
        self.held = nil
        rebuild(held.contents, fileName: held.fileName)
    }

    /// Lets go of a build that was told to stop and has not: the kernel is
    /// in something that does not look, and may never come out of it.
    /// What is waiting is built by a new evaluator, which has nothing kept
    /// and so builds it whole; the old one is left with its build, whose
    /// result, should it ever come, goes nowhere, and is let go of with
    /// what it kept when it does. Until then that build has one thread and
    /// what it kept, and nothing else of the window waits on it.
    private func giveUpBuild(_ attempt: BuildAttempt) {
        Trace.log.notice("a build told to stop did not within \(Self.stuckBuild): building with nothing kept")
        #if DEBUG
        buildsGivenUp += 1
        #endif
        evaluator = Evaluator(studies: StudyCache.forWindows)
        attempt.giveUp()
    }

    /// Builds again what was last built, alike or not: what a study solved
    /// apart found is drawn by the build. Not while a build is under way,
    /// whose end considers the studies again.
    func buildAgainForStudies() {
        guard worker == nil, hasBuilt, held == nil else { return }
        rebuild(built, fileName: fileName, alikeOrNot: true)
    }

    /// Draws the meshes kept from its last build until the
    /// build of `contents`, what they are of, is in, the view fitted to
    /// them. Only while nothing has been built of the document.
    func showInterim(_ kept: DimensionalModel, of contents: DocumentContents) {
        guard model.parts.isEmpty, interimContents == nil, !hadInterim, !kept.parts.isEmpty, !kept.bounds.isEmpty
        else { return }
        // The whole model as last built stands in for the parts a build has
        // got to so far, which show less of it.
        interimShowing?.cancel()
        interimShowing = nil
        arrived = [:]
        interim = kept
        interimContents = contents
        hadInterim = true
        viewpoint.fit(kept.bounds)
        Trace.log.info("drawing \(kept.parts.count) kept mesh(es) until the first build")
    }

    /// The model to keep in the package beside `contents` when it is saved:
    /// the one on screen, if it is all of what `contents` builds. None while
    /// a build is on its way, while a section or a roll-back changes what
    /// is drawn, or while a tool's preview is.
    func modelToKeep(for contents: DocumentContents) -> DimensionalModel? {
        guard hasBuilt, !isBuilding, builtWhole, built.buildsAlike(contents), !model.parts.isEmpty else { return nil }
        return model
    }

    /// How often the interim model is drawn again as solids come in, at
    /// most: each time is a new model for the canvas to go over.
    static let interimEvery = Duration.milliseconds(100)

    /// Takes in a solid the first build has got to, and has the interim
    /// model drawn again with it soon.
    private func take(_ arrival: BuildArrival, turn: Int) {
        guard self.turn == turn, evaluation.model.parts.isEmpty, interimContents == nil else { return }
        // A box does not stand in for a mesh already come.
        if arrival.mesh == nil, arrived[arrival.partID]?.mesh != nil { return }
        arrived[arrival.partID] = arrival
        // The first is shown at once: until then the window is empty.
        if interim == nil {
            showInterim()
            return
        }
        guard interimShowing == nil else { return }
        interimShowing = Task {
            try? await Task.sleep(for: Self.interimEvery)
            guard !Task.isCancelled, evaluation.model.parts.isEmpty else { return }
            interimShowing = nil
            showInterim()
        }
    }

    /// The interim model as what has come so far makes it. The view is not
    /// framed to it: a view no one has framed frames whatever is drawn
    /// (`Viewpoint.radius(in:)`), and one restored from the file already
    /// looks where the model will be.
    private func showInterim() {
        let model = DimensionalModel(interim: Array(arrived.values), fileName: fileName)
        #if DEBUG
        if interim == nil {
            sayFirstPicture("first picture, \(model.parts.count) parts (\(model.parts.count { $0.isPlaceholder }) boxes)")
        }
        #endif
        interim = model
    }

    /// The first build is in, or another has started over it: what was
    /// shown of it meanwhile goes.
    private func endInterim() {
        interimShowing?.cancel()
        interimShowing = nil
        arrived = [:]
        // The kept meshes are let go of on their own terms, below.
        if interimContents == nil { interim = nil }
    }

    /// Builds a history that is not the document's — a tool's idea of what
    /// it is about to make — and shows that instead, until the next build.
    func preview(_ contents: DocumentContents) {
        rebuild(contents, fileName: fileName)
    }

    /// Keeps the selected faces and edges on the faces and edges they were,
    /// across a rebuild that numbered them afresh, as an edit upstream does.
    /// Numbers are only how
    /// the canvas knows them; what they are is the names their features gave
    /// them. What the rebuild did away with drops out of the selection.
    private func carrySubSelection(from old: Evaluation, to new: Evaluation) {
        guard !subSelection.isEmpty else { return }
        var carried = Set<DimensionalSubElement>()
        for selected in subSelection {
            guard let feature = old.featureIDs[selected.objectID],
                  let before = old.states[feature]?.topology, let after = new.states[feature]?.topology,
                  before != after
            else {
                carried.insert(selected)
                continue
            }
            for element in before.translate(selected.element, to: after) {
                carried.insert(DimensionalSubElement(objectID: selected.objectID, element: element))
            }
        }
        subSelection = carried
    }

    /// Drops selections of things that are no longer there.
    private func prune(to contents: DocumentContents) {
        let present = Set(contents.features.map(\.id))
        // Changed only where something goes: a change is told of whether or
        // not it made a difference, and the whole window follows this one.
        if !selection.isSubset(of: present) { selection.formIntersection(present) }
        if !pickedOriginRows.isSubset(of: present) { pickedOriginRows.formIntersection(present) }
        if let activePart, !present.contains(activePart) { self.activePart = nil }
        if !shownUpTo.isSubset(of: present) { shownUpTo.formIntersection(present) }
        let drawn = Set(evaluation.model.parts.map(\.id))
        subSelection = subSelection.filter { drawn.contains($0.objectID) }
    }

    func state(of feature: UUID) -> Evaluation.State? { evaluation.states[feature] }

    /// The body new features are added to, by the feature it starts from:
    /// the one the user chose while it still stands on its own, and
    /// otherwise the last one that does. A body used up by a boolean is part
    /// of another solid now and takes nothing more.
    func activeBody(in contents: DocumentContents) -> UUID? {
        guard !startsNewBody else { return nil }
        var used = Set<UUID>()
        for feature in contents.features {
            for input in feature.tools { used.insert(input) }
        }
        // A part holds solids and an instance shows them; neither is one
        // to build onto.
        let holders = Set(contents.features.lazy.filter { $0.isPart || $0.isInstance }.map(\.id))
        let open = contents.bodies.filter { !used.contains($0.tip) && !holders.contains($0.base) }
        if let chosenBody, open.contains(where: { $0.base == chosenBody }) { return chosenBody }
        // A part made active has no body active in it until one is.
        if chosenPart(in: contents) != nil { return nil }
        return open.last?.base
    }

    // MARK: Sketching

    /// Takes in the sketch being edited as it now stands — after an edit made
    /// here, an undo, or a change in the inspector — and has the solver say
    /// what it makes of it.
    func take(_ sketch: Feature.Sketch, analyze: Bool = true) {
        guard editing != nil else { return }
        if sketch == working, editing?.solver != nil { return }
        working = sketch
        editing?.show(sketch, analyze: analyze)
    }

    /// `frame` is where the sketch's part puts it, for one the history
    /// here does not have yet.
    func beginSketch(_ id: UUID, label: String, sketch: Feature.Sketch, frame: Placement? = nil) {
        // The plane as it stands in the document: the sketch's own, in the
        // part it is in.
        let plane = (frame ?? current.frame(of: id)).then(plane(of: sketch, id: id)).drawnPlane
        cutsAtSketch = Preference.sketchSectionIsOn
        editing = SketchSession(featureID: id, label: label, plane: plane)
        editing?.lengthUnit = current.lengthUnit
        working = nil
        sketchFailure = nil
        pointer.clear()
        selection = [id]
        subSelection = []
        take(caughtUp(sketch, id: id))
        // Turned to face the plane before your eyes rather than at once,
        // with its grid showing all the way, so it is plain which plane
        // it is and how the view came round to it.
        var goal = viewpoint
        goal.align(to: plane)
        // Pin the frame: the camera otherwise follows the model's bounds,
        // which grow with every line drawn. Around the sketch itself, or
        // around a working area when there is nothing in it yet.
        var bounds = DimensionalBounds()
        for piece in sketch.geometry {
            for point in piece.polyline(segmentsPerTurn: 12) { bounds.expand(to: plane.place(point)) }
        }
        if bounds.isEmpty || sketch.geometry.count < 2 {
            if model.bounds.isEmpty {
                bounds.expand(to: plane.place(SIMD2(-35, -35)))
                bounds.expand(to: plane.place(SIMD2(35, 35)))
            } else {
                // Nothing drawn yet, but something to draw on.
                bounds = model.bounds
            }
        }
        goal.fit(bounds)
        glide(to: goal, duration: Self.sketchGlideDuration)
    }

    /// Looks straight at the sketch being edited again, as opening it did,
    /// after an orbit has turned the view off it. Where the view is and how
    /// near are left as they are.
    func squareToSketch() {
        guard let plane = editing?.plane else { return }
        var goal = viewpoint
        goal.align(to: plane)
        glide(to: goal, duration: Self.turnDuration)
    }

    func finishSketch() {
        // A mirror or a pattern being set up goes in as it stands.
        if editing?.patternEdit != nil { finishSketchPattern() }
        editing = nil
        working = nil
        dragging = nil
        sketchFailure = nil
        pointer.clear()
    }

    /// Picks a constraint in the inspector's list, which lights up what it
    /// constrains; picking it again lets it go.
    func highlightConstraint(_ constraint: SketchConstraint?) {
        guard let session = editing else { return }
        let next = session.highlighted?.id == constraint?.id ? nil : constraint
        editing?.highlighted = next
    }

    /// The canvas's numbers for the selected features that are drawn.
    var selectedParts: Set<Int> {
        var ids = selection
        // A part picked is everything in it picked, as far as the canvas
        // shows it.
        for id in selection where built.feature(id)?.isPart == true { ids.formUnion(built.members(of: id)) }
        // And an instance picked is everything it shows.
        return Set(ids.flatMap { evaluation.partIDs(of: $0) })
    }

    func feature(ofPart part: Int) -> UUID? { evaluation.featureIDs[part] }

    /// The selected edges of one drawn solid, as a fillet or chamfer takes
    /// them: the solid's feature, and each edge by the names of its faces.
    /// Nil when no edges are selected, or they are on more than one solid.
    var pickedEdges: (target: UUID, edges: [EdgeReference])? {
        let edges = subSelection.filter { if case .edge = $0.element { true } else { false } }
        let parts = Set(edges.map(\.objectID))
        guard parts.count == 1, let part = parts.first, let target = feature(ofPart: part),
              let topology = state(of: target)?.topology
        else { return nil }
        var references = [EdgeReference]()
        for edge in edges.sorted(by: { $0.description < $1.description }) {
            guard case let .edge(number) = edge.element,
                  let reference = topology.edgeReference(number) else { continue }
            if !references.contains(reference) { references.append(reference) }
        }
        return references.isEmpty ? nil : (target, references)
    }

    /// What a fillet or a chamfer rounds: the edges picked, or with only
    /// faces picked, every edge round them, those between two of them too.
    var blendEdges: (target: UUID, edges: [EdgeReference])? {
        if let picked = pickedEdges { return picked }
        guard !subSelection.contains(where: { if case .edge = $0.element { true } else { false } }) else { return nil }
        let faces = subSelection.compactMap { element -> (part: Int, number: Int)? in
            guard case let .face(number) = element.element else { return nil }
            return (element.objectID, number)
        }
        let parts = Set(faces.map(\.part))
        guard parts.count == 1, let part = parts.first, let target = feature(ofPart: part),
              let topology = state(of: target)?.topology
        else { return nil }
        let numbers = Set(faces.map(\.number))
        var references = [EdgeReference]()
        for (index, edge) in topology.edges.enumerated() where edge.faces.contains(where: numbers.contains) {
            // A seam, which joins a face to itself, has nothing to round.
            guard let reference = topology.edgeReference(index + 1) else { continue }
            if !references.contains(reference) { references.append(reference) }
        }
        return references.isEmpty ? nil : (target, references)
    }

    /// The fillet or chamfer the pick makes, of size 1: of the edges
    /// picked, or with only faces picked, of those faces whole, which says
    /// what was picked and takes every edge round them however many they
    /// come to have. Nil where `blendEdges` is: there is no edge to take.
    var pickedBlend: Feature.Blend? {
        guard let picked = blendEdges else { return nil }
        if pickedEdges == nil, let whole = pickedFaces, whole.target == picked.target {
            return Feature.Blend(target: whole.target, faces: whole.faces)
        }
        return Feature.Blend(target: picked.target, edges: picked.edges)
    }

    /// The one round edge picked, as a fastener is seated on: its center,
    /// the way out of its hole and its radius. Nil unless exactly one edge
    /// is picked and it is round.
    /// The one round edge picked, as a fastener's seat that follows it:
    /// the edge by its faces on the solid of the feature it was picked on,
    /// where that edge is, and the part that solid is in.
    func pickedSeat(in contents: DocumentContents) -> (seat: Feature.Fastener.Seat, circle: EdgeCircle, container: UUID?)? {
        guard let circle = pickedCircle, let picked = pickedEdges, picked.edges.count == 1,
              let on = contents.feature(picked.target) else { return nil }
        return (Feature.Fastener.Seat(solid: on.name, edge: picked.edges[0]), circle, on.container)
    }

    var pickedCircle: EdgeCircle? {
        let edges = subSelection.filter { if case .edge = $0.element { true } else { false } }
        guard edges.count == 1, let edge = edges.first, case let .edge(number) = edge.element,
              let part = model.parts.first(where: { $0.id == edge.objectID })
        else { return nil }
        return part.mesh.circle(ofEdge: number)
    }

    /// The one straight edge picked, in the document's coordinates, as a
    /// revolution or a helix turns about it. Nil unless exactly one edge is
    /// picked and it is straight.
    var pickedLine: EdgeLine? {
        let edges = subSelection.filter { if case .edge = $0.element { true } else { false } }
        guard edges.count == 1, let edge = edges.first, case let .edge(number) = edge.element,
              let part = model.parts.first(where: { $0.id == edge.objectID })
        else { return nil }
        return part.mesh.line(ofEdge: number)
    }

    /// The selected faces of one drawn solid, as a shell or a draft takes
    /// them: the solid's feature, and each face by every name it carries.
    /// Nil when no named faces are selected, or they are on more than one
    /// solid.
    var pickedFaces: (target: UUID, faces: [FaceReference])? {
        let faces = subSelection.filter { if case .face = $0.element { true } else { false } }
        let parts = Set(faces.map(\.objectID))
        guard parts.count == 1, let part = parts.first, let target = feature(ofPart: part),
              let topology = state(of: target)?.topology
        else { return nil }
        var names = [FaceReference]()
        for face in faces.sorted(by: { $0.description < $1.description }) {
            guard case let .face(number) = face.element,
                  let name = topology.reference(toFace: number) else { continue }
            if !names.contains(name) { names.append(name) }
        }
        return names.isEmpty ? nil : (target, names)
    }

    /// What the selected faces and edges are called.
    var subSelectionNames: [String] {
        subSelection.sorted { $0.description < $1.description }.compactMap { element in
            guard let feature = feature(ofPart: element.objectID),
                  let topology = state(of: feature)?.topology else { return nil }
            switch element.element {
            case let .face(number):
                let names = topology.names(ofFace: number)
                return names.isEmpty ? "Face \(number)" : names.joined(separator: ", ")
            case let .edge(number):
                return topology.edgeReference(number)?.title ?? "Edge \(number)"
            }
        }
    }

    /// Those of the selected faces and edges that no feature can take, for
    /// having no name to be referred to by, and why: see
    /// `SolidTopology.unusable`. `pickedEdges` and `pickedFaces` leave them
    /// out, and this is what says so.
    var unusablePicks: [(element: DimensionalElement, why: String)] {
        subSelection.sorted { $0.description < $1.description }.compactMap { picked in
            guard let feature = feature(ofPart: picked.objectID),
                  let why = state(of: feature)?.topology?.unusable(picked.element) else { return nil }
            return (picked.element, why)
        }
    }

    /// What the status line says of them: the first, and how many more.
    var unusablePickNote: String? {
        let unusable = unusablePicks
        guard let first = unusable.first else { return nil }
        return unusable.count == 1 ? first.why : first.why + " So with \(unusable.count - 1) more of what is picked."
    }

    /// The solid a feature last built to, as STEP.
    func step(of feature: UUID, name: String) async throws -> String {
        guard let solid = await evaluator.solid(of: feature) else {
            throw KernelError("There is no solid to export.")
        }
        return try Kernel.step(solid, name: name)
    }

    /// Cuts the model open through its middle, facing the camera
    /// (`SectionPlane.init(facing:through:)`), or closes it again. While a
    /// sketch is open, cuts the model at the sketch's plane or stops. Not
    /// while a render is open, where no cut is drawn.
    func toggleSection() {
        guard openRender == nil else { return }
        if editing != nil {
            cutsAtSketch.toggle()
            return
        }
        // In from outside the model and out again, with the camera's own
        // easing and in its time (`glide`): a cut that was simply there, or
        // gone, left it to be worked out what had been taken away.
        guard sectionAtRest == nil else { return slideSection(to: nil) }
        // Through the middle, square to the axis the camera looks most
        // nearly along, with the cut face turned to it: from the home view,
        // Dimetric, in front of the model, that is Y and flipped.
        let view = viewGoal ?? viewpoint
        slideSection(to: SectionPlane(facing: SIMD3<Double>(view.direction), through: SIMD3<Double>(model.bounds.center)))
    }

    /// How far a section plane square to `axis` can usefully go: the model's
    /// own extent along it.
    func sectionRange(_ axis: SectionPlane.Axis) -> ClosedRange<Double> {
        let bounds = model.bounds
        guard !bounds.isEmpty else { return -50...50 }
        let (low, high): (Float, Float) = switch axis {
        case .x: (bounds.min.x, bounds.max.x)
        case .y: (bounds.min.y, bounds.max.y)
        case .z: (bounds.min.z, bounds.max.z)
        }
        return high > low ? Double(low)...Double(high) : Double(low - 1)...Double(high + 1)
    }

    /// Fit: the whole model or, while a sketch is open, the whole sketch.
    func fitAll() {
        guard !holdsView else { return }
        if editing != nil, fitSketch() { return }
        // Isolated, what is drawn: the thing isolated.
        let bounds = isolation == nil ? model.bounds : canvasModel.bounds
        guard !bounds.isEmpty else { return }
        viewpoint.fit(bounds)
    }

    /// Fit in a sketch: all of it that is drawn — its curves, its
    /// dimensions with their numbers, its constraints' marks — in the part
    /// of the canvas the toolbar, the rails, the selection bar and the hint
    /// (while it is over the canvas, not in the inspector) leave clear,
    /// seen as the view looks now. False with nothing drawn yet, for the
    /// model to be framed instead.
    @discardableResult
    func fitSketch() -> Bool {
        guard let editing else { return false }
        let canvas = canvasFrame.isEmpty ? renderCanvas : canvasFrame.size
        var goal = viewpoint
        guard goal.frame(editing, in: canvasRoom, of: canvas, model: model) else { return false }
        viewpoint = goal
        return true
    }

    /// The part of the canvas nothing floats over, in its own coordinates,
    /// with a margin: the canvas less the strip it runs up under the
    /// toolbar and those it runs out under the feature list and the
    /// inspector, the rails at its sides, the hint at its top while there is
    /// one there and the bar at its foot, as the window last laid them out.
    /// The hint at the top of the inspector takes nothing of it.
    var canvasRoom: CGRect {
        let size = canvasFrame.isEmpty ? renderCanvas : canvasFrame.size
        // The canvas runs up under the toolbar: that strip is no room,
        // whether or not a hint hangs below it.
        let underToolbar = min(max(renderClearance, 0), size.height)
        // Nor are the strips it runs out under the panels at each side.
        let underPanels = min(max(canvasSides, 0), size.width / 2)
        var room = CGRect(
            x: underPanels, y: underToolbar, width: size.width - 2 * underPanels, height: size.height - underToolbar
        )
        for (cover, frame) in canvasCovers where !frame.isEmpty && !canvasFrame.isEmpty {
            let local = frame.offsetBy(dx: -canvasFrame.minX, dy: -canvasFrame.minY)
            guard local.intersects(room) else { continue }
            let (left, top, right, bottom) = (room.minX, room.minY, room.maxX, room.maxY)
            switch cover {
            case .leading: room = CGRect(x: max(left, local.maxX), y: top, width: right - max(left, local.maxX), height: room.height)
            case .trailing: room = CGRect(x: left, y: top, width: min(right, local.minX) - left, height: room.height)
            case .top: room = CGRect(x: left, y: max(top, local.maxY), width: room.width, height: bottom - max(top, local.maxY))
            case .bottom: room = CGRect(x: left, y: top, width: room.width, height: min(bottom, local.minY) - top)
            }
        }
        let margin: CGFloat = 20
        return room.width > 4 * margin && room.height > 4 * margin ? room.insetBy(dx: margin, dy: margin) : room
    }

    /// Absent when nothing drawn is selected.
    var fitSelection: (() -> Void)? {
        let selected = selectedParts
        let parts = model.parts.filter { selected.contains($0.id) }
        guard !parts.isEmpty else { return nil }
        return { [self] in
            var bounds = DimensionalBounds()
            for part in parts {
                let box = part.bounds
                if !box.isEmpty { bounds.expand(to: box.min); bounds.expand(to: box.max) }
            }
            viewpoint.fit(bounds)
        }
    }
}

/// What floats over the canvas, by the edge it keeps a fit off.
enum CanvasCover: Hashable {
    /// The tool rail, down the left.
    case leading
    /// The view rail, down the right.
    case trailing
    /// The hint and the crumb of the part worked in, across the top, while
    /// they are there: the hint is at the top of the inspector while that
    /// is up, and with no crumb the top then reports nothing.
    case top
    /// The selection bar, across the foot.
    case bottom
}

/// What of a viewpoint the window's controls show.
struct ViewLook: Equatable {
    var projection: Viewpoint.Projection
    var drawStyle: Viewpoint.DrawStyle
    var showsFinishes: Bool
    var lines: Viewpoint.Lines

    init(_ viewpoint: Viewpoint) {
        lines = viewpoint.lines
        projection = viewpoint.projection
        drawStyle = viewpoint.drawStyle
        showsFinishes = viewpoint.showsFinishes
    }
}

/// Something drawn over the canvas that follows the view. It reads the
/// viewpoint in a body of its own, which is then all that a turn of the
/// view runs again.
struct FollowingView<Content: View>: View {
    var session: DocumentSession
    @ViewBuilder var content: (Viewpoint) -> Content

    var body: some View { content(session.viewpoint) }
}

/// What is inside is read in a body of its own, so that what it follows
/// runs it again and not the view it is written in.
struct Watching<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View { content() }
}

/// That the model is being built again, said small at the foot of the
/// canvas: a ring that fills as the features are built, or turns while
/// there is nothing to fill it by, and a word beside it. Only once the
/// model has been waited for long enough to read it (`isSlow`), and never
/// in the way: the model around it is the last one built, to be turned,
/// picked and changed as ever. A click on it stops the build, as Escape
/// does (`DocumentSession.stopBuild`); it then says so until the next
/// change, and a click on it builds what was stopped.
struct BuildCapsule: View {
    var session: DocumentSession
    #if DEBUG
    /// Up whatever the build, at this share or turning, for a picture of
    /// it: this one, or every one in a window launched with
    /// DIMENSIONAL_BUILD_CAPSULE set to a share (0.4), to "stopped", or to
    /// anything else, which is turning.
    var shownForPicture: Double??
    static let shownForPictures: Double?? = ProcessInfo.processInfo.environment["DIMENSIONAL_BUILD_CAPSULE"]
        .flatMap { $0 == "stopped" ? nil : Double($0) }
    static let stoppedForPictures = ProcessInfo.processInfo.environment["DIMENSIONAL_BUILD_CAPSULE"] == "stopped"
    var stoppedForPicture = false
    private var pictured: Double?? { shownForPicture ?? Self.shownForPictures }
    #endif
    @State private var isHovered = false

    private var isStopped: Bool {
        #if DEBUG
        if stoppedForPicture || Self.stoppedForPictures { return true }
        if pictured != nil { return false }
        #endif
        return session.isBuildHeld
    }

    private var isBuilding: Bool {
        #if DEBUG
        if pictured != nil { return true }
        #endif
        // The Solve tile says it instead, on the right rail, where the
        // build solves the stress study that is open.
        return session.isSlow && !session.solveTileSaysBuilding
    }

    private var progress: Double? {
        #if DEBUG
        if let pictured { return pictured }
        #endif
        return session.progress
    }

    var body: some View {
        let isStopped = isStopped, isShown = isStopped || isBuilding, progress = progress
        ZStack {
            if isShown {
                Button {
                    if isStopped { session.buildHeld() } else { session.stopBuild() }
                } label: {
                    HStack(spacing: 6) {
                        if isStopped {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 9, weight: .semibold))
                                .frame(width: 11, height: 11)
                        } else if isHovered {
                            // What a click does: the ring's place, stopped.
                            Image(systemName: "stop.circle")
                                .font(.system(size: 11, weight: .medium))
                                .frame(width: 11, height: 11)
                        } else {
                            BuildRing(progress: progress)
                        }
                        Text(isStopped ? "Stopped" : session.hasBuilt ? "Rebuilding…" : "Building…")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(isHovered ? .primary : .secondary)
                    .padding(.leading, 8)
                    .padding(.trailing, 10)
                    .padding(.vertical, 5)
                    .background(.regularMaterial, in: Capsule())
                    .overlay { Capsule().strokeBorder(.separator.opacity(0.5), lineWidth: 0.5) }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                // A button would squeeze the word; the capsule is as wide as
                // what it says.
                .fixedSize()
                .onHover { isHovered = $0 }
                .help(isStopped ? "Build the model" : "Stop building (Esc)")
                .transition(.opacity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(
                    isStopped ? "Model build stopped" : session.hasBuilt ? "Rebuilding the model" : "Building the model"
                )
                .accessibilityValue(
                    isStopped ? "" : progress.map { $0.formatted(.percent.precision(.fractionLength(0))) } ?? "In progress"
                )
                .accessibilityHint(isStopped ? "Builds the model" : "Stops the build")
                .accessibilityAddTraits(.isButton)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: isShown)
    }
}

/// The ring of the build's capsule: a faint circle and over it as much of
/// one as has been done, from the top, or a quarter of one going round
/// where how much is not known. As the rail's own ring is drawn
/// (`RailRing`), in the ink of the word beside it.
private struct BuildRing: View {
    var progress: Double?
    @State private var isTurning = false

    var body: some View {
        ZStack {
            Circle().stroke(lineWidth: 1.75).opacity(0.25)
            if let progress {
                Circle()
                    // A sliver at zero, so that it is seen to have begun.
                    .trim(from: 0, to: max(0.03, min(progress, 1)))
                    .stroke(style: StrokeStyle(lineWidth: 1.75, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.linear(duration: 0.2), value: progress)
            } else {
                Circle()
                    .trim(from: 0, to: 0.25)
                    .stroke(style: StrokeStyle(lineWidth: 1.75, lineCap: .round))
                    .rotationEffect(.degrees(isTurning ? 270 : -90))
                    .animation(.linear(duration: 0.9).repeatForever(autoreverses: false), value: isTurning)
                    .onAppear { isTurning = true }
                    .onDisappear { isTurning = false }
            }
        }
        .foregroundStyle(.secondary)
        .frame(width: 11, height: 11)
    }
}

/// A drawing's sheet as it was last worked out whole: its lines, the sheet
/// laid out from them, and what they were worked out from
/// (`DocumentSession.sheetMadeFrom`).
struct KeptSheet: Sendable {
    var geometry: DrawingGeometry
    var laid: DrawingLaidOut
    var madeFrom: Int
}

/// A drawing's sheet as it was laid out away from the main thread: the
/// drawing it was laid out for, with the dimensions it worked out for
/// itself, and what that put on the sheet.
struct DrawingLaidOut: Sendable {
    /// The drawing as the document had it.
    var drawing: Drawing
    /// It with its dimensions: its own, or the ones it works out.
    var resolved: Drawing
    var sheet: SheetDrawing
    /// What each of `resolved`'s dimensions measures, by its id: nil for
    /// one whose edges are no longer on its view.
    var measures: [UUID: DimensionMeasure?] = [:]
    /// The numbers driving the model that it dimensions itself by and no
    /// view shows: each is placed among the views and named on its solid,
    /// which took 87 ms of a small model.
    var notShown: [DrawingDriver] = []
    /// The `drawingGeometryRevision` it was laid out from, set when it is
    /// put up with those lines.
    var geometry = -1

    nonisolated init(_ drawing: Drawing, in geometry: DrawingGeometry) {
        self.drawing = drawing
        resolved = drawing.resolved(in: geometry)
        var own = resolved
        own.isAutomatic = false
        sheet = own.rendered(geometry)
        for dimension in resolved.dimensions {
            measures[dimension.id] = resolved.view(dimension.view).flatMap { geometry.measure(dimension, on: $0) }
        }
        notShown = drawing.isAutomatic ? drawing.driversNotShown(in: geometry) : []
    }
}

extension DocumentContents {
    /// Whether this builds the same model as `other`: the two differ, if
    /// at all, in their drawings, what they export, and the names retired
    /// while the document has been open, none of which the model is built
    /// from.
    func buildsAlike(_ other: DocumentContents) -> Bool {
        guard format == other.format, values == other.values else { return false }
        // Nor from how a study is looked at, which changes at every turn
        // of the view while its results are up (StudyViewing.swift).
        return features == other.features
            || features.elementsEqual(other.features) { $0 == $1 || $0.withoutStudyView == $1.withoutStudyView }
    }
}

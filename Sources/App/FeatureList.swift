// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import SwiftUI

/// The document's history as a tree, the way PartDesign shows one.
///
/// A body is a solid and everything since done to it, listed in the order it
/// was done; under a feature is what it was made from — the sketch a pad
/// swept, the solids a boolean used. The tree is read from the history, not
/// kept beside it (see `DocumentContents.tree`), so the order down a body is
/// still the order things are built in.
///
/// Equatable by the history alone, and shown through `.equatable()`: the
/// window's body runs again for every step of an orbit, and without this
/// every row here ran again with it. The closures act on the document
/// through its binding, so one made earlier does what one made now would.
struct FeatureList: View, Equatable {
    nonisolated static func == (a: FeatureList, b: FeatureList) -> Bool {
        a.contents == b.contents && a.session === b.session
    }

    var contents: DocumentContents
    var session: DocumentSession
    var toggleHidden: (UUID) -> Void
    var toggleSuppressed: (Set<UUID>) -> Void
    var delete: (Set<UUID>) -> Void
    var editSketch: (UUID) -> Void = { _ in }
    /// Takes up a feature back in the history to change it: with the tool
    /// that made it, the view rolled back to it.
    var editFeature: (UUID) -> Void = { _ in }
    /// Shows what is picked in the inspector, on an iPhone.
    var showDetails: () -> Void = {}
    /// Gathers what is picked into a new part, or takes it out of the one
    /// it is in.
    var group: (Set<UUID>) -> Void = { _ in }
    var ungroup: (Set<UUID>) -> Void = { _ in }
    /// Puts what is picked into a part, or into none, where it stands; and
    /// takes a part away from round what is in it.
    var move: (Set<UUID>, UUID?) -> Void = { _, _ in }
    /// Puts rows that were dragged where they were let go of: before or
    /// after another row, or into a part or a body (TreeMoving.swift).
    var rearrange: ([String], TreeSpot) -> Void = { _, _ in }
    var dissolve: (UUID) -> Void = { _ in }
    /// Makes an empty part, in the active one, and makes it the active one.
    var newPart: () -> Void = {}
    /// Shows a body or a part again, beside itself.
    var instance: (UUID) -> Void = { _ in }
    var renameBody: (UUID, String) -> Void = { _, _ in }
    var renamePart: (UUID, String) -> Void = { _, _ in }
    /// What any other feature is called.
    var renameFeature: (UUID, String) -> Void = { _, _ in }
    /// Makes the body a feature is in of a material dropped on its row.
    var setMaterial: (PartMaterial, UUID) -> Void = { _, _ in }
    /// Takes in files dropped anywhere on the list; whether any was taken.
    var dropFiles: ([URL]) -> Bool = { _ in false }
    /// Copies rows, takes them out as well, makes them again beside
    /// themselves, and pastes what was copied (TreeClipboard.swift).
    var copyRows: (Set<UUID>) -> Void = { _ in }
    var cutRows: (Set<UUID>) -> Void = { _ in }
    var duplicateRows: (Set<UUID>) -> Void = { _ in }
    /// Adds a note on a feature, or on none, about the document.
    var addNote: (UUID?) -> Void = { _ in }
    var pasteRows: () -> Void = {}
    /// Puts a drawing's sheet up, and takes a drawing out of the document.
    var openDrawing: (UUID) -> Void = { _ in }
    var deleteDrawing: (UUID) -> Void = { _ in }
    /// Adds, renames, copies and takes out bills of materials.
    var addBOM: () -> Void = {}
    var renameBOM: (UUID, String) -> Void = { _, _ in }
    var duplicateBOM: (UUID) -> Void = { _ in }
    var deleteBOM: (UUID) -> Void = { _ in }
    /// Puts a render's picture up, has it look from where the model's
    /// canvas is looking, copies it and takes it out.
    var openRender: (UUID) -> Void = { _ in }
    var renameRender: (UUID, String) -> Void = { _, _ in }
    var renameDrawing: (UUID, String) -> Void = { _, _ in }
    var copyDrawing: (UUID, DrawingFormat) -> Void = { _, _ in }
    var duplicateRender: (UUID) -> Void = { _ in }
    var deleteRender: (UUID) -> Void = { _ in }

    // Which rows are open is the session's (`collapsedRows`,
    // `expandedRows`), kept with the document's view between launches.
    /// What a row's buttons, drags and menus do, kept as one object so a
    /// row is told the same thing each time and SwiftUI can let it be.
    @State private var actions = RowActions()
    /// Where the rows are and what a drag over them has been told
    /// (TreeDrop.swift).
    @State private var drops = TreeDropState()
    /// The row that has just answered a reference being picked, for a
    /// moment: the list lit it as its own selection, and is told so and
    /// then told what is selected, which is how it puts its light back.
    @State private var answered: Row?
    @State private var answeredTurn = 0
    /// A drawing's small picture is its sheet, a blueprint in the dark.
    @Environment(\.colorScheme) private var scheme

    /// Whose values a right-click on `rows` offers: one part's, or one
    /// body's, by the feature it starts from.
    fileprivate func calculationScope(_ rows: Set<Row>) -> ValueScope? {
        guard rows.count == 1, let row = rows.first else { return nil }
        switch row {
        case let .body(tip):
            return contents.body(containing: tip).map { .body($0.base) }
        case let .feature(id):
            return contents.feature(id)?.isPart == true ? .part(id) : nil
        case .origin, .wholeOrigin, .values:
            return nil
        }
    }

    /// The document's named values: not a feature, but picked like one, on
    /// its own, which puts them in the inspector (`ValuesPanel`).
    private var valuesRow: some View {
        // Every scope's: the document's, and those parts have of their own.
        let names = session.values.scopes.values.reduce(0) { $0 + $1.names.count }
        return Label {
            HStack(spacing: RowEndContext.spacing) {
                Text("Values")
                RowEnd {
                    if session.values.hasProblems {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                    } else if names > 0 {
                        Text("\(names)").foregroundStyle(.secondary)
                    }
                }
            }
        } icon: {
            Image(systemName: "function")
                .sidebarIconInk()
        }
        .tag(Row.values(.document))
        .help(session.values.hasProblems
            ? "Something among the values or what uses them is wrong"
            : "Named values, like peg diameter = 5 mm, that the model's numbers can be worked out from")
    }

    /// What a row of the list is, to its selection: a feature, or a body,
    /// which is known by its tip; or a plane, an axis or the point of a
    /// body's or a part's origin, which is no feature; or that origin
    /// whole, by the part or the body's first feature; or the named values
    /// of the document, a part or a body, picked on their own.
    fileprivate enum Row: Hashable {
        case feature(UUID), body(UUID), origin(OriginPick), wholeOrigin(UUID), values(ValueScope)

        var feature: UUID? {
            switch self {
            case let .feature(id), let .body(id): id
            case .origin, .wholeOrigin, .values: nil
            }
        }

        var origin: OriginPick? {
            if case let .origin(pick) = self { pick } else { nil }
        }

        var wholeOrigin: UUID? {
            if case let .wholeOrigin(owner) = self { owner } else { nil }
        }

        var values: ValueScope? {
            if case let .values(scope) = self { scope } else { nil }
        }
    }

    /// The session's selection as rows. A body picked by its row is the
    /// solid at its tip to everything else, and its own row here.
    private var rows: Binding<Set<Row>> {
        Binding(
            get: { answered.map { [$0] } ?? selectedRows },
            set: { rows in
                // While a sketch's plane is being picked, a plane's row
                // is the pick's and not a selection: a datum plane's, or
                // one of an origin's. The sketch stays the one selected.
                let added = rows.subtracting(selectedRows)
                // A row of something a reference being picked takes is
                // the pick's, as a click on it on the model would be
                // (PickedList.swift).
                if added.count == 1, let row = added.first, session.referencePick != nil {
                    let id: UUID? = switch row {
                    case let .feature(id): id
                    case let .body(tip): tip
                    case .origin, .wholeOrigin, .values: nil
                    }
                    if let id, session.referenceRowTake(id) { return answer(row) }
                }
                // An axis's row answers a polar pattern's axis being
                // picked, in its tool or by the inspector's button: a datum
                // axis's, or one of an origin's.
                if added.count == 1, let row = added.first, let axis = listedAxis(row),
                   session.patternAxisRowPick(axis) {
                    return answer(row)
                }
                if added.count == 1, let row = added.first, let plane = listedPlane(row) {
                    // The list says the same click again once it is taken.
                    let again = justAnsweredPick && session.lastRowPick?.plane == plane
                    if session.referencePick?.takesPlanes == true, session.referenceRowPick(plane) || again {
                        return answer(row)
                    }
                    if again { return answer(row) }
                }
                // An Origin row is nothing a pick takes, though what is in
                // it may be: a click on it leaves the pick going.
                if added.count == 1, added.first?.wholeOrigin != nil,
                   session.referencePick != nil || session.picksPatternAxis {
                    return answer(added.first!)
                }
                answered = nil
                keepRevealed()
                // Values are picked on their own: a click on their row
                // lets go of everything else, and a click on anything
                // else lets go of them.
                if let scope = added.compactMap(\.values).first ?? (rows.count == 1 ? rows.first?.values : nil) {
                    session.pickValues(scope)
                    return
                }
                if session.showsValues { session.showsValues = false }
                // One thing is up in place of the model at a time, and a
                // pick in the model's rows is a pick in the model: a
                // drawing's sheet is put away for it, as Close Drawing
                // does, and the model comes back with it picked. Letting
                // go of everything, or the same rows set again, leaves
                // the sheet up.
                if session.openDrawing != nil, !rows.isEmpty, rows != selectedRows {
                    session.openDrawing = nil
                }
                let picked = Set(rows.compactMap(\.feature))
                // Marked only for a change, which is what is watched for.
                if picked != session.selection { session.selectionIsFromList = true }
                session.selection = picked
                session.bodySelection = Set(rows.compactMap { if case let .body(tip) = $0 { tip } else { nil } })
                // The origins in the order they were picked: those kept,
                // then those just picked.
                let origins = rows.compactMap(\.origin)
                let kept = session.pickedOrigins.filter(origins.contains)
                let now = kept + origins.filter { !kept.contains($0) }.sorted { $0.origin.rawValue < $1.origin.rawValue }
                if now != session.pickedOrigins { session.pickedOrigins = now }
                let whole = Set(rows.compactMap(\.wholeOrigin))
                if whole != session.pickedOriginRows { session.pickedOriginRows = whole }
            }
        )
    }

    /// `rows` as an iPhone's list has them. It lets go of what is picked as
    /// the model comes up in its place, which is not to be taken for a hand
    /// that picks nothing: no touch on it does that.
    private var phoneRows: Binding<Set<Row>> {
        Binding(get: { rows.wrappedValue }, set: { if !$0.isEmpty { rows.wrappedValue = $0 } })
    }

    /// What is selected, as rows: the values that are up, alone.
    private var selectedRows: Set<Row> {
        if session.showsValues { return [.values(session.valuesScope)] }
        return Set(session.selection.map { session.bodySelection.contains($0) ? Row.body($0) : .feature($0) })
            .union(session.pickedOrigins.map(Row.origin))
            .union(session.pickedOriginRows.map(Row.wholeOrigin))
    }

    /// Has the list put its light back on what is selected, after a click
    /// on `row` that a reference being picked took: the list lit the row
    /// itself, and nothing it is bound to changed to tell it otherwise.
    private func answer(_ row: Row) {
        answered = row
        answeredTurn += 1
        let turn = answeredTurn
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(80))
            if answeredTurn == turn { answered = nil }
        }
    }

    /// The plane a row is, where it is one a sketch can lie on.
    private func listedPlane(_ row: Row) -> ReferencePick.ListedPlane? {
        switch row {
        case let .origin(pick):
            pick.origin.isPlane ? .origin(pick) : nil
        case let .feature(id):
            contents.feature(id)?.datum?.kind == .plane ? .datum(id) : nil
        case .body, .wholeOrigin, .values:
            nil
        }
    }

    /// The axis a row is, where it is one a polar pattern can turn about.
    private func listedAxis(_ row: Row) -> ListedAxis? {
        switch row {
        case let .origin(pick):
            pick.origin.isAxis ? .origin(pick) : nil
        case let .feature(id):
            contents.feature(id)?.datum?.kind == .axis ? .datum(id) : nil
        case .body, .wholeOrigin, .values:
            nil
        }
    }

    /// Whether a row has only just answered a reference being picked: a
    /// double-click on it is that pick, and opens nothing besides.
    private var justAnsweredPick: Bool {
        session.lastRowPick.map { Date.now.timeIntervalSince($0.at) < 0.6 } ?? false
    }

    var body: some View {
        let tree = contents.tree
        // Worked out once for the list, not once for each body in it.
        let active = session.activeBody(in: contents)
        let hidden = Set(contents.features.lazy.filter(\.isHidden).map(\.id))
        let empty = Set(contents.features.lazy.filter(\.isEmptyBody).map(\.id))
        let partOf = contents.partOf
        // One thing is active, and only it is marked: the part made active,
        // or the body.
        let activePart = session.chosenPart(in: contents)
        // Where the view is rolled back to, and what that leaves undrawn.
        let upTo = session.shownUpTo
        let later = upTo.reduce(into: Set<UUID>()) { $0.formUnion(contents.dependents(of: $1)) }
        // What builds the solids is the model; what only a study reads
        // (light's sources and detectors, heat's loads, stress's fixtures
        // and loads) is under its study, below.
        let (modelTree, studied) = Self.split(tree)
        // The study that is open, which is worked in until it is left
        // (StudyMode.swift): its row says so.
        let openStudy = contents.openStudy?.id
        let look = { (node: FeatureNode) in
            RowLook(node: node, session: session, active: active, activePart: activePart, openStudy: openStudy,
                    hidden: hidden, empty: empty, upTo: upTo, later: later, name: { contents.feature($0)?.label })
        }
        let (shown, head) = linked(placedRows(of: modelTree, look: look, active: active))
        let studyRows = shownRows(of: studied, look: look)
        let actions = actions
        let _ = actions.list = self
        let _ = actions.drops = drops
        let dropRows = shown.map(\.dropRow)
        let solids = Dictionary(shown.compactMap { row in row.solid.map { (row.id, $0) } }, uniquingKeysWith: { a, _ in a })
        ScrollViewReader { scroller in
        List(selection: isPhone ? phoneRows : rows) {
            valuesRow
                .linkMargin(head, id: "values", icons: actions.icons, isTop: true)
                .listRowSeparator(.hidden)
            if !modelTree.isEmpty {
                SidebarSection(
                    "Model", session: session, margin: head.passing, icons: actions.icons
                ) {
                    ForEach(shown) { row in
                        TreeRow(row: row, actions: actions)
                    }
                }
            }
            if !contents.drawings.isEmpty {
                // Not features, and not picked like them: a click opens
                // the sheet.
                SidebarSection("Drawings", session: session) {
                    ForEach(contents.drawings) { drawing in
                        let isOpen = session.openDrawing == drawing.id
                        let toggle = { if isOpen { session.openDrawing = nil } else { openDrawing(drawing.id) } }
                        let key = Exporter.previewKey(drawing: drawing.id)
                        SidebarOpenRow(
                            id: drawing.id, session: session, title: drawing.title, symbol: "doc.richtext", isOpen: isOpen,
                            preview: session.exporter.preview(key, dark: scheme == .dark),
                            coming: session.exporter.isMaking(key) ? CGFloat(drawing.sheet.extent.x / drawing.sheet.extent.y) : nil,
                            foldsPicture: true,
                            openHelp: "Open this drawing's sheet", placeholder: "Drawing",
                            toggle: toggle,
                            rename: { renameDrawing(drawing.id, $0) }
                        )
                        .showsPreview(key, of: session.exporter)
                        .contextMenu {
                            Button(isOpen ? "Back to the Model" : "Open", action: toggle)
                            Button("Rename") { session.renamingRow = drawing.id }
                            Divider()
                            DrawingCopyButtons { copyDrawing(drawing.id, $0) }
                            Divider()
                            Button("Delete Drawing", role: .destructive) { deleteDrawing(drawing.id) }
                        }
                    }
                }
            }
            BOMRows(
                contents: contents, session: session, add: addBOM, rename: renameBOM, duplicate: duplicateBOM,
                delete: deleteBOM
            )
            if !contents.exports.renders.isEmpty {
                RenderRows(
                    renders: contents.exports.renders, session: session, open: openRender, rename: renameRender,
                    duplicate: duplicateRender, delete: deleteRender
                )
            }
            StudyRows(
                contents: contents, session: session, showsFound: { showsFound(of: $0, among: studyRows) },
                previewed: { previewed(in: $0, among: studyRows) }
            ) { group, piece in
                ForEach(members(of: group, piece, among: studyRows)) { row in
                    TreeRow(row: row, actions: actions)
                }
            }
        }
        .contextMenu(forSelectionType: Row.self) { rows in
            let ids = Set(rows.compactMap(\.feature))
            if ids.count == 1, let feature = contents.feature(ids.first) {
                if feature.isSketch {
                    Button("Edit Sketch") { editSketch(feature.id) }
                } else if !feature.isPart {
                    Button("Edit \(feature.label)") { editFeature(feature.id) }
                }
            }
            if ids.count == 1, let id = ids.first {
                if upTo.contains(id) {
                    Button("Roll Forward") { session.toggleShownUpTo(id, in: contents) }
                } else if let canRollBack = session.canRollBack(to: id, in: contents) {
                    // Gray on the last one, which nothing came after.
                    Button("Roll Back to Here") { session.toggleShownUpTo(id, in: contents) }
                        .disabled(!canRollBack)
                }
            }
            if rows.count == 1, case let .feature(id)? = rows.first, contents.feature(id) != nil {
                Button("Rename") { session.renamingRow = id }
            }
            // A part's or a body's own values, in Calcium, which what is in
            // it sees first.
            if let scope = calculationScope(rows) {
                Button(contents.values(in: scope).isEmpty ? "Add Calculations" : "Open Calculations") {
                    session.pickValues(scope)
                }
            }
            if session.isolatable(ids, in: contents) != nil {
                Button("Isolate") { session.isolate(ids, in: contents) }
            }
            if ids.count == 1, let id = ids.first, contents.feature(id)?.isPart == true {
                // What is made next is made in the active part, in its
                // coordinates.
                if activePart == id {
                    Button("Stop Making Things in It") { session.makeActive(part: nil) }
                } else {
                    Button("Make Active") { session.makeActive(part: id) }
                }
            }
            if ids.isEmpty {
                Button("New Part") { newPart() }
                Button("New Bill of Materials") { addBOM() }
                Button("Add Note") { addNote(nil) }
                Button("Paste") { pasteRows() }
                    .disabled(session.editing != nil || !ModelPasteboard.holdsText)
            }
            if ids.count == 1, let id = ids.first, let feature = contents.feature(id),
               !feature.isSketch, !feature.isDecal, !feature.isNote, !feature.isOptical, !feature.isStudy {
                Button("Make an Instance") { instance(id) }
            }
            if ids.count == 1, let id = ids.first, contents.feature(id)?.isNote == false {
                Button("Add Note") { addNote(id) }
            }
            if !ids.isEmpty {
                Button("Group into a Part") { group(ids) }
                if ids.contains(where: { partOf[$0] != nil }) {
                    Button("Take out of Its Part") { ungroup(ids) }
                }
                MoveMenu(list: self, ids: ids)
                if ids.count == 1, let id = ids.first, contents.feature(id)?.isPart == true {
                    Button("Dissolve Part") { dissolve(id) }
                }
                Divider()
                ClipMenu(list: self, ids: ids)
                Divider()
                Button("Suppress or Resume") { toggleSuppressed(ids) }
                Button("Delete", role: .destructive) { delete(ids) }
            }
        } primaryAction: { rows in
            guard !justAnsweredPick else { return }
            #if os(iOS)
            // An iPhone's list has every tap as this and picks nothing of
            // itself: the first tap on a row picks it and shows what it is
            // set to, and one on a row already picked is the double-click.
            if isPhone, rows != selectedRows || rows.first?.values != nil {
                self.rows.wrappedValue = rows
                showDetails()
                return
            }
            #endif
            // A double-click on a body makes it the active one.
            if rows.count == 1, case let .body(tip) = rows.first, let body = contents.body(containing: tip) {
                session.makeActive(body: body.base)
                return
            }
            // On an origin plane it opens a sketch on it.
            if rows.count == 1, let origin = rows.first?.origin {
                if origin.origin.isPlane { session.newSketch(onOrigin: origin) }
                return
            }
            // On a feature it opens a sketch, and takes any other feature up
            // to change, as it was made.
            let ids = Set(rows.compactMap(\.feature))
            guard ids.count == 1, let feature = contents.feature(ids.first) else { return }
            if feature.isSketch {
                editSketch(feature.id)
            } else if feature.isPart {
                // On a part it makes the part the one worked in, as on a
                // body: what is made next goes into it, and a drag on the
                // canvas moves what is in it.
                session.makeActive(part: feature.id)
            } else {
                editFeature(feature.id)
            }
        }
        // The list takes what is let go of anywhere on it, and says where
        // by where its rows are: a row goes before or after another or
        // into a part or a body, a material to the solid whose row it is
        // on, and files into the document wherever they land.
        .background { TreePlace(row: nil, state: drops) }
        .onDrop(of: TreeDrag.dropTypes, delegate: TreeDropDelegate(
            session: session, state: drops, contents: { actions.list.contents }, rows: { dropRows },
            solid: { solids[$0] }, rearrange: { actions.list.rearrange($0, $1) },
            setMaterial: { actions.list.setMaterial($0, $1) }, dropFiles: { actions.list.dropFiles($0) }
        ))
        .overlay { TreeDropMarkView(mark: drops.mark) }
        #if os(macOS)
        .overlay { FileDropCatcher(take: dropFiles) }
        #endif
        .onDelete {
            if !session.selection.isEmpty { delete(session.deletion(in: contents)) }
        }
        // The arrows open and shut the row picked, as an outline's do.
        // Return types over the name of the one row picked, as the Finder
        // does a file's; so does a click on the name of a row already
        // picked (`RowName`).
        .onKeyPress(.return) { renamePicked() }
        .onKeyPress(.rightArrow) { setPickedOpen(true, among: shown) }
        .onKeyPress(.leftArrow) { setPickedOpen(false, among: shown) }
        .overlay {
            if contents.features.isEmpty, contents.drawings.isEmpty, contents.exports.renders.isEmpty {
                Text("No features yet")
                    .foregroundStyle(.secondary)
            }
        }
        .overlay { HeadingBridge(head: head, icons: actions.icons) }
        // What is picked in the canvas is shown here: the rows it is under
        // opened, and scrolled to, once they are there to scroll to.
        .onChange(of: session.selection) {
            if session.selectionIsFromList {
                session.selectionIsFromList = false
                return
            }
            guard let target = reveal(in: tree) else { return }
            Task { @MainActor in
                await Task.yield()
                withAnimation(.easeInOut(duration: 0.2)) { scroller.scrollTo(target) }
            }
        }
        }
    }

    /// Some of a group's rows (`StudyPiece`). A stress study's fixtures and
    /// loads, and a heat study's heat, are under their study (`split`), so
    /// what a study found goes straight under its row, before any study
    /// after it. Light's are the rows its results are shown after, and the
    /// rest.
    private func members(of group: StudyGroup, _ piece: StudyPiece, among rows: [ShownRow]) -> [ShownRow] {
        let rows = rows.filter { StudyGroup(of: $0.kind) == group }
        switch piece {
        case let .leading(leads):
            return rows.filter { StudyGroup.leads($0.kind) == leads }
        case let .span(after, through):
            func end(_ id: UUID?) -> Int? {
                id.flatMap { id in rows.firstIndex { $0.id == id.uuidString } }.map { $0 + 1 }
            }
            let from = end(after) ?? 0, to = end(through) ?? rows.count
            return from < to ? Array(rows[from..<to]) : []
        }
    }

    /// The rows of a group that what a study found is shown straight
    /// under, in order, none folded away: the study's that is solved, and
    /// each other stress study's that has a picture of what it found when
    /// it last was. None of light's: what it found follows its detectors
    /// (`showsFound`).
    private func previewed(in group: StudyGroup, among rows: [ShownRow]) -> [UUID] {
        let solved = group == .stress ? contents.stressStudy?.id : group == .heat ? contents.heatStudy?.id : nil
        return rows.compactMap { row in
            guard StudyGroup(of: row.kind) == group, row.isOpen, case let .feature(feature) = row.kind,
                  feature.isStudyHead, !feature.isSuppressed
            else { return nil }
            return feature.id == solved || group == .stress && session.studyPictures.pictures[feature.id] != nil
                ? feature.id : nil
        }
    }

    /// Whether what the light found is shown: not while the detector's row
    /// it is set in under is folded away.
    private func showsFound(of group: StudyGroup, among rows: [ShownRow]) -> Bool {
        members(of: group, .leading(true), among: rows).last?.isOpen ?? true
    }

    /// The tree without what only a study reads, and that, taken out from
    /// wherever it stood (at the top, or in a part), in the history's
    /// order; what a study is solved with under the study.
    nonisolated static func split(_ tree: [FeatureNode]) -> (model: [FeatureNode], studied: [FeatureNode]) {
        var studied = [FeatureNode]()
        func keep(_ nodes: [FeatureNode]) -> [FeatureNode] {
            nodes.compactMap { node in
                if case let .feature(feature) = node.content, StudyGroup(of: feature) != nil {
                    var leaf = node
                    leaf.children = []
                    studied.append(leaf)
                    return nil
                }
                var node = node
                node.children = keep(node.children)
                return node
            }
        }
        let model = keep(tree)
        return (model, nested(studied))
    }

    /// A study's rows with what each study is solved with under it: a
    /// stress study's fixtures and loads, a heat study's heat
    /// (`Feature.inStudy`). One in no study stays where it stood.
    nonisolated static func nested(_ studied: [FeatureNode]) -> [FeatureNode] {
        func feature(_ node: FeatureNode) -> Feature? {
            if case let .feature(feature) = node.content { feature } else { nil }
        }
        let heads = Set(studied.compactMap(feature).filter(\.isStudyHead).map(\.id))
        func study(_ node: FeatureNode) -> UUID? {
            feature(node).flatMap { $0.isCondition ? $0.inStudy : nil }.flatMap { heads.contains($0) ? $0 : nil }
        }
        return studied.filter { study($0) == nil }.map { node in
            let id = node.featureID
            guard heads.contains(id) else { return node }
            var node = node
            node.children = studied.filter { study($0) == id }
            return node
        }
    }

    /// What dragging a row carries: the row, or with it every row picked
    /// when it is one of them, in the history's order.
    fileprivate func dragged(_ row: String) -> [String] {
        let places = Dictionary(uniqueKeysWithValues: contents.features.enumerated().map { ($1.id, $0) })
        let picked = selectedRows.compactMap { picked -> (row: String, place: Int)? in
            switch picked {
            case let .body(tip):
                contents.body(containing: tip).map { ("body-\($0.base.uuidString)", places[$0.base] ?? 0) }
            case let .feature(id):
                (id.uuidString, places[id] ?? 0)
            case .origin, .wholeOrigin, .values:
                nil
            }
        }
        guard picked.contains(where: { $0.row == row }) else { return [row] }
        return picked.sorted { $0.place < $1.place }.map(\.row)
    }

    /// Whether a row starts open: a body or a part at the top of the tree,
    /// so a document opens showing one level under what is in it, and a
    /// study, whose fixtures and loads, or heat, are what it is made of,
    /// and a detector, whose spot is shown under it.
    /// Deeper ones, and features, which FreeCAD has closed too, start shut:
    /// what a pad was made from is a click away, not in the way.
    fileprivate nonisolated static func startsOpen(_ node: FeatureNode, depth: Int) -> Bool {
        // A body with nothing in it yet is open wherever it is: its origin
        // is under it, to sketch on.
        if node.isEmptyBody { return true }
        guard depth == 0 else { return false }
        if case let .feature(feature) = node.content {
            if case .detector = feature.kind { return true }
            return feature.isPart || feature.isStudyHead
        }
        return true
    }

    /// Whether a row is open now.
    private func isOpen(_ node: FeatureNode, depth: Int) -> Bool {
        session.revealedRows.contains(node.id) || isOpenByChoice(node, depth: depth)
    }

    /// Whether a row is open as it was left, not counting what was opened
    /// to reveal a pick.
    private func isOpenByChoice(_ node: FeatureNode, depth: Int) -> Bool {
        Self.startsOpen(node, depth: depth)
            ? !session.collapsedRows.contains(node.id) : session.expandedRows.contains(node.id)
    }

    /// The rows of the tree that are not folded away, in order, each with
    /// how deep it is.
    ///
    /// The tree is shown flat, one row after another with what is under a
    /// row indented by hand, and not as an outline of disclosure groups.
    /// SwiftUI's outline took a disclosure row that had changed out of the
    /// outline and put it back shut, and opened it again only later; and
    /// the list's body runs again at every click, the selection being the
    /// list's, and at every edit. With most of the outline gone from under
    /// where it was scrolled to, the list jumped, often to the top. A flat
    /// list puts back whatever it takes out as it was.
    ///
    /// Each row is handed only plain values, which SwiftUI can compare with
    /// the last it was handed: a click changes the selection, the list's
    /// body runs again, and a row that looks as it did is left alone, not
    /// drawn again and not taken out of the table and put back.
    private func shownRows(of tree: [FeatureNode], look: (FeatureNode) -> RowLook) -> [ShownRow] {
        placedRows(of: tree, look: look).rows
    }

    /// The rows, with the row each feature is in, or folded away under,
    /// the body each is listed in, and which of the bodies are picked or
    /// active (`active`, by the feature it starts from).
    private func placedRows(
        of tree: [FeatureNode], look: (FeatureNode) -> RowLook, active: UUID? = nil
    ) -> PlacedRows {
        var placed = PlacedRows()
        let picked = session.selection, whole = session.bodySelection
        let bareBodies = contents.bareBodies, originsShown = session.originsShown(in: contents)
        // The parts and bodies with values of their own, each of which has
        // a row for them under it, and what that row says of them: how
        // many, whether anything is wrong with them or with a number that
        // follows them, and whether they are the ones up under the canvas.
        let withValues = Self.scopesWithValues(in: contents)
        let report = withValues.isEmpty ? nil : session.values
        let valuesUp = session.showsValues ? session.valuesScope : nil
        let notFollowing = Set((report?.formulas.values.filter { $0.error != nil } ?? []).map(\.scope))
        /// Notes where a node's feature is, and gives the body what is
        /// under the node is in: the body the node is or is in; or, in no
        /// body, the feature at the top, with what is listed under it; and
        /// none yet under a part, which is not a body.
        func note(_ node: FeatureNode, row: Int, in body: String?) -> String? {
            switch node.content {
            case let .body(_, base, tip):
                if active == base || whole.contains(tip) { placed.lit.insert(node.id) }
                return node.id
            case let .feature(feature):
                placed.rowOf[feature.id] = row
                if feature.isPart { return nil }
                // In no body it is one by itself, picked as itself.
                if body == nil, active == feature.id || picked.contains(feature.id) { placed.lit.insert(node.id) }
                placed.bodyOf[feature.id] = body ?? node.id
                return body ?? node.id
            case .constraints:
                // No body: each mate under it is one by itself.
                return nil
            }
        }
        func fold(_ node: FeatureNode, into row: Int, in body: String?) {
            let body = note(node, row: row, in: body)
            for child in node.children { fold(child, into: row, in: body) }
        }
        func add(_ node: FeatureNode, depth: Int, in body: String?) {
            let owner = Self.originOwner(of: node)
            let open = Self.hasRowsUnder(node) && isOpen(node, depth: depth)
            let row = placed.rows.count
            placed.rows.append(ShownRow(node: node, depth: depth, isOpen: open, look: look(node)))
            let body = note(node, row: row, in: body)
            if open, let owner, let scope = Self.valueScope(of: node), withValues.contains(scope) {
                // Its values, first under it as they are first in its
                // braces.
                let told = report?.scopes[scope]
                placed.rows.append(ShownRow(
                    valuesOf: owner, scope: scope, depth: depth + 1, count: told?.names.count ?? 0,
                    hasProblems: told?.hasProblems == true || notFollowing.contains(scope), isUp: valuesUp == scope
                ))
            }
            if open, let owner {
                // Its origin, at the top, folded away until it is wanted.
                // That of a body with nothing in it yet is open, and drawn,
                // unasked: its planes are what the body is started on.
                let bare = bareBodies.contains(owner), id = ShownRow.originID(owner)
                let group = ShownRow(originOf: owner, depth: depth + 1,
                                     isOpen: bare ? !session.collapsedRows.contains(id) : session.expandedRows.contains(id),
                                     isShown: originsShown.contains(owner), startsOpen: bare)
                placed.rows.append(group)
                if group.isOpen {
                    for origin in Feature.Datum.Origin.listed {
                        placed.rows.append(ShownRow(origin: OriginPick(owner: owner, origin: origin), depth: depth + 2))
                    }
                }
            }
            for child in node.children {
                if open { add(child, depth: depth + 1, in: body) } else { fold(child, into: row, in: body) }
            }
        }
        for node in tree { add(node, depth: 0, in: nil) }
        return placed
    }

    /// Whether a row has a disclosure arrow: what has rows under it, a
    /// body or a part its origin whatever else, and what a study's results
    /// are shown under, a study, even with no fixtures, loads or heat, and
    /// a detector, so that they can be folded away.
    fileprivate nonisolated static func hasRowsUnder(_ node: FeatureNode) -> Bool {
        if !node.children.isEmpty || originOwner(of: node) != nil { return true }
        guard case let .feature(feature) = node.content else { return false }
        if case .detector = feature.kind { return true }
        return feature.isStudyHead
    }

    /// The thing whose origin is listed first under a row: a body's, by
    /// its first feature, or a part's. Nil for any other row.
    fileprivate nonisolated static func originOwner(of node: FeatureNode) -> UUID? {
        switch node.content {
        case let .body(_, base, _): base
        case let .feature(feature): feature.isPart ? feature.id : nil
        case .constraints: nil
        }
    }

    /// Shows or hides all of a body's or a part's origin on the canvas.
    fileprivate func toggleOriginShown(_ owner: UUID) {
        session.toggleOriginShown(owner, in: contents)
    }

    /// Whose values a row's own would be: a part's, or a body's, by the
    /// feature it starts from. Nil for any other row.
    fileprivate nonisolated static func valueScope(of node: FeatureNode) -> ValueScope? {
        switch node.content {
        case let .body(_, base, _): .body(base)
        case let .feature(feature): feature.isPart ? .part(feature.id) : nil
        case .constraints: nil
        }
    }

    /// The parts and bodies that have values of their own written:
    /// anything at all but blank lines. Found once for the list, not once
    /// for each row.
    fileprivate nonisolated static func scopesWithValues(in contents: DocumentContents) -> Set<ValueScope> {
        var scopes = Set<ValueScope>()
        for feature in contents.features {
            if case let .part(part) = feature.kind, !part.values.allSatisfy(\.isWhitespace) {
                scopes.insert(.part(feature.id))
            }
            if let values = feature.bodyValues, !values.allSatisfy(\.isWhitespace) {
                scopes.insert(.body(feature.id))
            }
        }
        return scopes
    }

    /// The rows with what other bodies are built from of a body that is
    /// picked or active marked in their margins: a line from the row of
    /// what is built from to the rows of what is built from it
    /// (`DocumentContents.buildNeeds`), which is what the order things
    /// are built in goes by and the list does not otherwise show. A body
    /// is one as the list shows it, and what is folded away is its row's.
    /// Only a picked or active body's are shown: all of them at once are
    /// more than can be followed.
    ///
    /// The shortest lines are nearest the rows, and lines that would lie
    /// on one another are side by side, up to `RowLinks.most` of them:
    /// the longest are left out past that. Room for `RowLinks.kept` is
    /// kept in a list that has any to show, whether or not they are
    /// shown, so that the rows do not move as bodies are picked.
    ///
    /// While values are up under the canvas, lines run as well from their
    /// row to the rows of what uses them (`ValueReport.users`), each arrow
    /// saying which values it brings. The document's own come from the
    /// Values row at the top, above the list's sections, whose marks, and
    /// those of the Model heading the lines pass, are `head`.
    private func linked(_ placed: PlacedRows) -> (rows: [ShownRow], head: RowLinks) {
        var rows = placed.rows
        var all = [Int: Set<Int>](), shown = [Int: Set<Int>]()
        for (needed, needing) in contents.buildNeeds {
            guard let one = placed.bodyOf[needed], let other = placed.bodyOf[needing], one != other,
                  let from = placed.rowOf[needed], let to = placed.rowOf[needing], from != to
            else { continue }
            all[from, default: []].insert(to)
            if placed.lit.contains(one) { shown[from, default: []].insert(to) }
        }
        // The values that are up: from their row, which is -1 for the
        // document's, above them all; none while the Model section is
        // folded away, with the rows they would go to.
        var brought = [Int: [String]]()
        if session.showsValues, !session.collapsedRows.contains("section.Model"),
           let from = valuesRow(of: session.valuesScope, in: placed) {
            let report = session.values, scope = session.valuesScope
            for name in report.scopes[scope]?.names ?? [] {
                for place in report.users(of: name.name, in: scope) {
                    guard let to = placed.rowOf[place.feature], to != from else { continue }
                    all[from, default: []].insert(to)
                    shown[from, default: []].insert(to)
                    if brought[to]?.contains(name.name) != true { brought[to, default: []].append(name.name) }
                }
            }
        }
        for (row, names) in brought {
            rows[row].links.brought = "Uses " + ListFormatter.localizedString(byJoining: names)
        }
        var head = RowLinks()
        guard !all.isEmpty else { return (rows, head) }
        struct Line {
            var from: Int
            var to: Set<Int>
            var top: Int
            var bottom: Int
        }
        func laid(_ takers: [Int: Set<Int>]) -> [[Line]] {
            let lines = takers
                .map { from, to in Line(from: from, to: to, top: min(from, to.min() ?? from), bottom: max(from, to.max() ?? from)) }
                .sorted { ($0.bottom - $0.top, $0.top, $0.from) < ($1.bottom - $1.top, $1.top, $1.from) }
            var lanes = [[Line]]()
            for line in lines {
                if let free = lanes.firstIndex(where: { lane in !lane.contains { $0.top <= line.bottom && line.top <= $0.bottom } }) {
                    lanes[free].append(line)
                } else if lanes.count < RowLinks.most {
                    lanes.append([line])
                }
            }
            return lanes
        }
        let lanes = laid(shown)
        let room = max(lanes.count, min(laid(all).count, RowLinks.kept))
        for index in rows.indices {
            rows[index].links.marks = [RowLinks.Mark?](repeating: nil, count: room)
        }
        head.marks = [RowLinks.Mark?](repeating: nil, count: room)
        for (lane, lines) in lanes.enumerated() {
            for line in lines {
                if line.from < 0 { head.marks[lane] = RowLinks.Mark(down: true, end: .from) }
                for row in max(line.top, 0) ... line.bottom {
                    rows[row].links.marks[lane] = RowLinks.Mark(
                        up: row > line.top, down: row < line.bottom,
                        end: row == line.from ? .from : line.to.contains(row) ? .to(fromAbove: line.from < row) : nil
                    )
                }
            }
        }
        return (rows, head)
    }

    /// The row the values of `scope` are listed in: their own, or, folded
    /// away, the row of what they are of; -1 for the document's, at the
    /// top above the tree.
    private func valuesRow(of scope: ValueScope, in placed: PlacedRows) -> Int? {
        let owner: UUID
        switch scope {
        case .document: return -1
        case let .part(id), let .body(id): owner = id
        }
        let own = placed.rows.firstIndex {
            if case let .values(listed, _, _, _) = $0.kind { listed == scope } else { false }
        }
        return own ?? placed.rowOf[owner]
    }

    /// The list has been used: what was opened to reveal a pick stays open.
    private func keepRevealed() {
        guard !session.revealedRows.isEmpty else { return }
        var startsOpen = Set<String>()
        func walk(_ nodes: [FeatureNode], depth: Int) {
            for node in nodes {
                if Self.startsOpen(node, depth: depth) { startsOpen.insert(node.id) }
                walk(node.children, depth: depth + 1)
            }
        }
        walk(contents.tree, depth: 0)
        session.keepRevealedRows { startsOpen.contains($0) }
    }

    /// Opens what the rows picked elsewhere are under, and only that, and
    /// gives the first of them to scroll to. Rows opened for an earlier
    /// pick and not needed for this one shut again, so a pick let go of
    /// leaves the list as it was.
    private func reveal(in tree: [FeatureNode]) -> String? {
        let picked = session.selection, asBodies = session.bodySelection
        var needed = Set<String>()
        var first: String?
        func walk(_ nodes: [FeatureNode], depth: Int, path: [(FeatureNode, Int)]) {
            for node in nodes {
                let isPicked = switch node.content {
                case let .body(_, _, tip): asBodies.contains(tip)
                case let .feature(feature): picked.contains(feature.id) && !asBodies.contains(feature.id)
                case .constraints: false
                }
                if isPicked {
                    if first == nil { first = node.id }
                    for (above, aboveDepth) in path where !isOpenByChoice(above, depth: aboveDepth) {
                        needed.insert(above.id)
                    }
                }
                walk(node.children, depth: depth + 1, path: path + [(node, depth)])
            }
        }
        walk(tree, depth: 0, path: [])
        if session.revealedRows != needed { session.revealedRows = needed }
        return first
    }

    /// Opens or shuts the one row picked, if there is anything under it.
    /// Starts typing over the name of the one row picked.
    private func renamePicked() -> KeyPress.Result {
        // Return in the name being typed is the field's, to keep it.
        guard !session.isRenamingRow else { return .ignored }
        let picked = selectedRows
        guard picked.count == 1, let row = picked.first else { return .ignored }
        switch row {
        case let .body(tip):
            guard let base = contents.body(containing: tip)?.base else { return .ignored }
            session.renamingBody = base
        case let .feature(id):
            guard contents.feature(id) != nil else { return .ignored }
            session.renamingRow = id
        case .origin, .wholeOrigin, .values:
            return .ignored
        }
        return .handled
    }

    private func setPickedOpen(_ open: Bool, among shown: [ShownRow]) -> KeyPress.Result {
        // The arrows move through a name being typed, not the tree.
        guard !session.isRenamingRow else { return .ignored }
        let picked = selectedRows
        guard picked.count == 1, let index = shown.firstIndex(where: { $0.tag.map(picked.contains) == true }) else {
            return .ignored
        }
        let row = shown[index]
        if row.hasChildren, row.isOpen != open {
            setExpanded(row, open)
            return .handled
        }
        // A row's Constraints are not picked themselves, so that the arrows
        // pass them by: → on the row, open already, opens them where they
        // are shut, and ← on what is in them shuts them.
        if open, row.isOpen {
            let under = shown[(index + 1)...].prefix { $0.depth > row.depth }.filter { $0.depth == row.depth + 1 }
            if let group = under.first(where: { $0.tag == nil && $0.hasChildren && !$0.isOpen }) {
                setExpanded(group, true)
                return .handled
            }
        }
        if !open, let group = shown[..<index].last(where: { $0.depth < row.depth }), group.tag == nil, group.isOpen {
            setExpanded(group, false)
            return .handled
        }
        return .ignored
    }

    fileprivate func setExpanded(_ row: ShownRow, _ isExpanded: Bool) {
        keepRevealed()
        let id = row.id
        if row.startsOpen {
            if isExpanded { session.collapsedRows.remove(id) } else { session.collapsedRows.insert(id) }
        } else {
            if isExpanded { session.expandedRows.insert(id) } else { session.expandedRows.remove(id) }
        }
    }
}

/// A section of the sidebar, folded away by its disclosure triangle and
/// kept so with the document's view (`DocumentSession.collapsedRows`), its
/// rows without lines between them. Its heading is gray, whichever
/// section is being worked in.
struct SidebarSection<Content: View>: View {
    var title: String
    var session: DocumentSession
    @ViewBuilder var content: Content
    /// The lines that pass its heading on their way from the Values row
    /// above it to the rows under it, and the icon column they keep to.
    fileprivate var margin: RowLinks?
    fileprivate var icons: IconColumn?

    init(_ title: String, session: DocumentSession, @ViewBuilder content: () -> Content) {
        self.title = title
        self.session = session
        self.content = content()
    }

    fileprivate init(
        _ title: String, session: DocumentSession, margin: RowLinks, icons: IconColumn,
        @ViewBuilder content: () -> Content
    ) {
        self.init(title, session: session, content: content)
        self.margin = margin
        self.icons = icons
    }

    var body: some View {
        let id = "section." + title
        Section(isExpanded: Binding(
            get: { !session.collapsedRows.contains(id) },
            set: { open in
                if open { session.collapsedRows.remove(id) } else { session.collapsedRows.insert(id) }
            }
        )) {
            content.listRowSeparator(.hidden)
        } header: {
            let title = Text(title).foregroundStyle(.secondary)
            if let margin, let icons, !margin.marks.isEmpty {
                HStack(spacing: RowEndContext.spacing) {
                    title
                    RowEnd {}
                }
                .linkMargin(margin, id: "section." + self.title, icons: icons, isHeading: true)
            } else {
                title
            }
        }
    }
}

/// A row of the tree as the list shows it: plain values, all of them
/// compared, so a row whose values are as they were is not drawn again.
fileprivate struct ShownRow: Identifiable, Equatable {
    enum Kind: Equatable {
        case feature(Feature)
        /// `features` is every feature in the body, which deleting it or
        /// showing all of it is about.
        case body(label: String, base: UUID, tip: UUID, features: [UUID])
        /// A part's or a body's own values: how many it defines, whether
        /// anything is wrong with them or with a number that follows
        /// them, and whether they are the ones up under the canvas.
        case values(scope: ValueScope, count: Int, hasProblems: Bool, isUp: Bool)
        /// A body's or a part's origin, and whether its eye is open.
        case originGroup(owner: UUID, isShown: Bool)
        /// One plane, axis or point of it.
        case origin(OriginPick)
        /// The mates of a part or of the document, at the end of it.
        case constraints(mates: [UUID])
    }

    var id: String
    var kind: Kind
    /// How many rows it is under.
    var depth: Int
    var hasChildren: Bool
    var isOpen: Bool
    /// Whether it is open unless shut: a body's or a part's row at the top.
    var startsOpen: Bool
    var look: RowLook
    /// What its margin shows of what is built from what between bodies.
    var links = RowLinks()

    init(node: FeatureNode, depth: Int, isOpen: Bool, look: RowLook) {
        id = node.id
        switch node.content {
        case let .feature(feature): kind = .feature(feature)
        case let .body(label, base, tip): kind = .body(label: label, base: base, tip: tip, features: node.features)
        case .constraints: kind = .constraints(mates: node.features)
        }
        self.depth = depth
        hasChildren = FeatureList.hasRowsUnder(node)
        self.isOpen = isOpen
        startsOpen = FeatureList.startsOpen(node, depth: depth)
        self.look = look
    }

    /// A Values row, under the row of the part or the body whose they are.
    init(valuesOf owner: UUID, scope: ValueScope, depth: Int, count: Int, hasProblems: Bool, isUp: Bool) {
        id = "values-\(owner.uuidString)"
        kind = .values(scope: scope, count: count, hasProblems: hasProblems, isUp: isUp)
        self.depth = depth
        hasChildren = false
        isOpen = false
        startsOpen = false
        look = RowLook(plain: ())
    }

    /// An Origin row, under the body's or part's row.
    init(originOf owner: UUID, depth: Int, isOpen: Bool, isShown: Bool, startsOpen: Bool = false) {
        id = Self.originID(owner)
        kind = .originGroup(owner: owner, isShown: isShown)
        self.depth = depth
        hasChildren = true
        self.isOpen = isOpen
        self.startsOpen = startsOpen
        look = RowLook(plain: ())
    }

    /// A plane's, an axis's or the point's row, under its Origin.
    init(origin pick: OriginPick, depth: Int) {
        id = Self.originID(pick.owner) + "-" + pick.origin.rawValue
        kind = .origin(pick)
        self.depth = depth
        hasChildren = false
        isOpen = false
        startsOpen = false
        look = RowLook(plain: ())
    }

    /// The id of a thing's Origin row, which its being open is kept by.
    static func originID(_ owner: UUID) -> String { "origin-\(owner.uuidString)" }

    /// The row as a drag over the list sees it (TreeDrop.swift): a
    /// feature's row or a body's is one things are let go of beside, but
    /// not a mate's, which is listed at the end of what it is in; a part's
    /// and a body's are ones things go into.
    var dropRow: TreeDropRow {
        let (isTarget, takesInto): (Bool, Bool) = switch kind {
        case let .feature(feature): (!feature.isMate, feature.isPart)
        case .body: (true, true)
        case .values, .originGroup, .origin, .constraints: (false, false)
        }
        return TreeDropRow(id: id, depth: depth, frame: nil, isTarget: isTarget, takesInto: takesInto)
    }

    /// The solid a material let go of on the row is given to: a body's,
    /// or a feature's that makes one.
    var solid: UUID? {
        switch kind {
        case let .feature(feature):
            feature.isSketch || feature.isDecal || feature.isNote || feature.isDatum || feature.isPart || feature.isMate ? nil : feature.id
        case let .body(_, _, tip, _): tip
        case .values, .originGroup, .origin, .constraints: nil
        }
    }

    /// What picking it picks: nothing, for a Constraints row.
    var tag: FeatureList.Row? {
        switch kind {
        case let .body(_, _, tip, _): .body(tip)
        case let .feature(feature): .feature(feature.id)
        case let .values(scope, _, _, _): .values(scope)
        case let .originGroup(owner, _): .wholeOrigin(owner)
        case .constraints: nil
        case let .origin(pick): .origin(pick)
        }
    }
}

/// The rows of a tree as the list shows them, with where each feature is
/// among them: its own row, or the one it is folded away under; and the
/// body it is listed in, by its row's id, a feature in none being one by
/// itself with what is listed under it. `lit` are the bodies that are
/// picked or active, whose lines the margin shows.
fileprivate struct PlacedRows {
    var rows = [ShownRow]()
    var rowOf = [UUID: Int]()
    var bodyOf = [UUID: String]()
    var lit = Set<String>()
}

/// What a row's margin shows of what other bodies are built from of a
/// body that is picked or active: lines that run up and down beside the
/// rows, each from the row of what is built from, where it starts flat,
/// to the rows of what is built from it, where it ends in an arrow.
fileprivate struct RowLinks: Equatable {
    struct Mark: Equatable {
        enum End: Equatable {
            /// What is built from is in this row: the line starts here.
            case from
            /// What is built from it is: the line ends here in an arrow,
            /// having come from above or from below.
            case to(fromAbove: Bool)
        }

        /// The line goes on past this row: up, down.
        var up = false
        var down = false
        /// What of it is at this row, where it is more than passing.
        var end: End?
    }

    /// The most lines side by side, and how many there is always room
    /// for where there are any to show. None is kept on an iPad or an
    /// iPhone, whose sidebar is narrow for its larger type: there the
    /// names have the room until there are lines.
    static let most = 6
    #if os(macOS)
    static let kept = 3
    #else
    static let kept = 0
    #endif

    /// What each line shows in this row, nearest the rows first: as many
    /// in every row, so the margin is as wide all the way down.
    var marks = [Mark?]()
    /// The values the lines that end here bring, said over their arrow.
    var brought: String?

    /// What a row the lines starting in this one pass straight by shows:
    /// the Model heading, under the Values row at the top.
    var passing: RowLinks {
        RowLinks(marks: marks.map { $0.map { _ in Mark(up: true, down: true) } })
    }
}

extension StudyGroup {
    fileprivate init?(of kind: ShownRow.Kind) {
        guard case let .feature(feature) = kind else { return nil }
        self.init(of: feature)
    }

    fileprivate static func leads(_ kind: ShownRow.Kind) -> Bool {
        guard case let .feature(feature) = kind else { return false }
        return leads(feature)
    }
}

/// How a row looks besides what it is: worked out by the list once for the
/// whole tree.
fileprivate struct RowLook: Equatable {
    /// The active body, or for a part the active part.
    var isActive: Bool
    /// A stress study's: whether it is the one open, and worked in.
    var isOpen = false
    var state: RowState?
    /// A body's: whether its solid is hidden.
    var isHidden: Bool
    /// A body's: whether nothing is made in it yet.
    var isEmpty = false
    /// Rolled back past: still there, and looking it.
    var isLater: Bool
    /// The view is rolled back to here, or in here: it can be shown whole.
    var canShowAll: Bool

    /// Of a row that is no feature: an origin's.
    init(plain: ()) {
        isActive = false
        isHidden = false
        isLater = false
        canShowAll = false
    }

    @MainActor
    init(node: FeatureNode, session: DocumentSession, active: UUID?, activePart: UUID?, openStudy: UUID? = nil,
         hidden: Set<UUID>, empty: Set<UUID> = [], upTo: Set<UUID>, later: Set<UUID>,
         name: (UUID) -> String? = { _ in nil }) {
        switch node.content {
        case let .feature(feature):
            isActive = feature.id == activePart
            isOpen = openStudy != nil && feature.id == openStudy
            isHidden = false
            isLater = later.contains(feature.id)
            canShowAll = upTo.contains(feature.id)
        case let .body(_, base, tip):
            isActive = active == base
            isHidden = hidden.contains(tip)
            isEmpty = empty.contains(base)
            isLater = false
            canShowAll = !upTo.isDisjoint(with: node.features)
        case .constraints:
            isActive = false
            isHidden = false
            isLater = false
            canShowAll = false
        }
        if case .constraints = node.content {
            // Folded away, a mate that does not hold is still to be seen.
            state = node.features.lazy.compactMap { id in
                session.state(of: id).flatMap { $0.error == nil ? nil : RowState($0) }
            }.first
        } else {
            state = session.state(of: node.featureID).map(RowState.init)
        }
        // A body says when any feature in it did not build, and which: the
        // first, which the rest usually follow from. Folded, it was said
        // only when its last one failed.
        if case .body = node.content,
           let failed = node.features.first(where: { session.state(of: $0)?.error != nil }),
           let error = session.state(of: failed)?.error {
            var said = state ?? RowState(error: nil, warning: nil, isConsumed: false)
            said.error = "\(name(failed) ?? "A feature") did not build. \(error)"
            state = said
        }
    }
}

/// What the list shows of a feature's build.
fileprivate struct RowState: Equatable {
    var error: String?
    var warning: String?
    var isConsumed: Bool

    init(_ state: Evaluation.State) {
        error = state.error
        warning = state.warning
        isConsumed = state.isConsumed
    }

    init(error: String?, warning: String?, isConsumed: Bool) {
        self.error = error
        self.warning = warning
        self.isConsumed = isConsumed
    }
}

/// What the rows do, by way of the list as it last ran: one object for
/// every row, the same from one run to the next, where closures made anew
/// each time would make SwiftUI draw every row again.
@MainActor
fileprivate final class RowActions {
    var list: FeatureList!
    /// How wide the rows' icons at their ends are, shared by all of them.
    let icons = IconColumn()

    var session: DocumentSession { list.session }
    func toggleHidden(_ id: UUID) { list.toggleHidden(id) }
    func toggleOriginShown(_ owner: UUID) { list.toggleOriginShown(owner) }
    func setExpanded(_ row: ShownRow, _ open: Bool) { list.setExpanded(row, open) }
    /// What a drag of a row carries (TreeDrop.swift).
    func dragged(_ row: String) -> NSItemProvider { TreeDrag.provider(list.dragged(row), of: list.session) }
    /// Where the rows are, which a drag over the list is placed by.
    var drops: TreeDropState! {
        didSet {
            #if DEBUG
            if oldValue !== drops { TreeDropState.shown = drops }
            #endif
        }
    }
}

/// One row of the tree: indented as deep as it is, with a disclosure arrow
/// when there is anything under it.
private struct TreeRow: View {
    var row: ShownRow
    var actions: RowActions

    /// How far in each level is set, which is also how wide the arrow is.
    private static let indent: CGFloat = 14

    /// The indent and the arrow, before what the row shows.
    private func indented(_ content: some View) -> some View {
        HStack(spacing: 2) {
            Color.clear.frame(width: CGFloat(row.depth) * Self.indent, height: 1)
            if row.hasChildren {
                Button {
                    actions.setExpanded(row, !row.isOpen)
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .rotationEffect(.degrees(row.isOpen ? 90 : 0))
                        .frame(width: Self.indent, height: Self.indent)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help(row.isOpen ? "Fold away what is under it" : "Show what is under it")
            } else {
                Color.clear.frame(width: Self.indent, height: 1)
            }
            content
        }
        .linkMargin(row.links, id: row.id, icons: actions.icons)
    }

    /// A row that can be dragged about the tree, with a view behind it
    /// that is asked where the row is by what is dragged over the list.
    private func dragged(_ content: some View) -> some View {
        let id = row.id, actions = actions
        return content
            .onDrag { actions.dragged(id) }
            .background { TreePlace(row: id, state: actions.drops) }
    }

    @ViewBuilder
    var body: some View {
        let look = row.look
        switch row.kind {
        case let .feature(feature):
            dragged(indented(
                FeatureRow(
                    feature: feature, state: look.state,
                    isActive: look.isActive, isOpen: look.isOpen,
                    toggleHidden: { actions.toggleHidden(feature.id) },
                    showAll: look.canShowAll ? { actions.session.shownUpTo.remove(feature.id) } : nil,
                    rename: {
                        if feature.isPart {
                            actions.list.renamePart(feature.id, $0)
                        } else {
                            actions.list.renameFeature(feature.id, $0)
                        }
                    },
                    renameRequested: actions.session.renamingRow == feature.id,
                    renameEnded: { actions.session.renamingRow = nil },
                    isPickedAlone: {
                        actions.session.selection == [feature.id] && actions.session.bodySelection.isEmpty
                    },
                    askRename: { actions.session.renamingRow = feature.id }
                )
                // What the view is rolled back past is still there, and looks it.
                .opacity(look.isLater ? 0.4 : 1)
            ))
            .tag(row.tag!)
        case let .body(label, base, tip, features):
            dragged(indented(
                BodyRow(
                    label: label,
                    isActive: look.isActive,
                    isEmpty: look.isEmpty,
                    state: look.state,
                    isHidden: look.isHidden,
                    toggleHidden: { actions.toggleHidden(tip) },
                    showAll: look.canShowAll ? { actions.session.shownUpTo.subtract(features) } : nil,
                    rename: { actions.list.renameBody(base, $0) },
                    renameRequested: actions.session.renamingBody == base,
                    renameEnded: { actions.session.renamingBody = nil },
                    isPickedAlone: {
                        actions.session.selection == [tip] && actions.session.bodySelection == [tip]
                    },
                    askRename: { actions.session.renamingBody = base }
                )
            ))
            // A body is not in the history; picked, it is its solid, which
            // is its tip, with the row to show for it.
            .tag(row.tag!)
            .contextMenu {
                Button("Rename") { actions.session.renamingBody = base }
                Button("Make Active") { actions.session.makeActive(body: base) }
                Button("Isolate") { actions.session.isolate(base, in: actions.list.contents) }
                Button("Make an Instance") { actions.list.instance(base) }
                Button("Add Note") { actions.list.addNote(tip) }
                Button("Group into a Part") { actions.list.group([tip]) }
                Button("Take out of Its Part") { actions.list.ungroup([tip]) }
                MoveMenu(list: actions.list, ids: [tip])
                Divider()
                ClipMenu(list: actions.list, ids: [tip])
                Divider()
                Button("Delete Body", role: .destructive) { actions.list.delete(Set(features)) }
            }
        case let .values(_, count, hasProblems, _):
            // Picked on its own, as the document's row at the top is,
            // which puts the values in the inspector.
            indented(ScopeValuesRow(count: count, hasProblems: hasProblems))
                .tag(row.tag!)
        case let .originGroup(owner, isShown):
            // Picked, it draws its axes and its point (Datums.swift).
            indented(OriginGroupRow(isShown: isShown) { actions.toggleOriginShown(owner) })
                .tag(row.tag!)
        case let .constraints(mates):
            // Not picked itself: the mates in it are.
            indented(ConstraintsRow(count: mates.count, problem: look.state?.error))
                .selectionDisabled()
        case let .origin(pick):
            indented(
                HStack(spacing: RowEndContext.spacing) {
                    Label {
                        Text(pick.origin.rowTitle)
                    } icon: {
                        Image(symbol: pick.origin.symbolName)
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(pick.origin.axisColor ?? .secondary)
                    }
                    .help(pick.origin.isPlane
                        ? "Pick it to sketch on it, with Sketch, or to make a plane, an axis or a point from it, with Construct. A double-click sketches on it."
                        : "Pick it to make a plane, an axis or a point from it, with Construct")
                    RowEnd {}
                }
            )
            .tag(row.tag!)
        }
    }
}

/// A part's or a body's own values, first under it: shown only when it
/// has some written, with how many names they define, or that something
/// among them or what follows them is wrong. Picking it puts them in the
/// inspector.
private struct ScopeValuesRow: View {
    var count: Int
    var hasProblems: Bool

    var body: some View {
        HStack(spacing: 6) {
            Label {
                Text("Values")
            } icon: {
                Image(systemName: "function")
                    .sidebarIconInk()
            }
            RowEnd {
                if hasProblems {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.yellow)
                        .accessibilityLabel("Something is wrong")
                } else if count > 0 {
                    // As the document's Values row says its count.
                    Text("\(count)").foregroundStyle(.secondary)
                }
            }
        }
        .help(hasProblems
            ? "Something among its values or what uses them is wrong"
            : "Its own values, which what is in it sees before those around it")
    }
}

/// The mates of a part or of the document, at the end of it: what holds
/// its bodies and parts to one another, apart from them.
private struct ConstraintsRow: View {
    var count: Int
    /// What the first mate in it that does not hold says.
    var problem: String?

    var body: some View {
        HStack(spacing: 6) {
            Label {
                Text("Constraints").foregroundStyle(.secondary)
            } icon: {
                Image(systemName: "link")
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.secondary)
            }
            .help("The mates made here, which hold its bodies and parts to one another")
            RowEnd {
                if let problem {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                        .help(problem)
                        .accessibilityLabel(problem)
                }
                // As the Values rows say their counts.
                Text("\(count)").foregroundStyle(.secondary)
            }
        }
    }
}

/// A body's or a part's Origin: its three axes, three planes and point
/// under it, and an eye that draws them on the canvas. Picked, it draws
/// the axes and the point until it is let go of.
private struct OriginGroupRow: View {
    var isShown: Bool
    var toggle: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Label {
                Text("Origin").foregroundStyle(.secondary)
            } icon: {
                Image(systemName: "move.3d")
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.secondary)
            }
            .help("The planes, axes and point of its own coordinates, to sketch on and build from")
            RowEnd {
                Button(isShown ? "Hide" : "Show", systemImage: isShown ? "eye" : "eye.slash", action: toggle)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .foregroundStyle(isShown ? .secondary : .tertiary)
                    .help(isShown ? "Hide its planes, axes and point" : "Draw its planes, axes and point on the canvas")
            }
        }
    }
}

/// A row's margin: what other bodies are built from of a body that is
/// picked or active, as lines that run up and down past the rows between.
/// A line starts flat at the row of what is built from (↦), turns a
/// rounded corner into the margin, and turns again into each row built
/// from it, where it ends in an open arrow (→).
private struct LinkMargin: View {
    var links: RowLinks
    /// In a section's heading, not a row.
    var isHeading = false

    /// Where a line meets its row, where the first line runs and how far
    /// apart the lines are; how round a corner is, how long an arrow's
    /// head is and how far it and a flat start reach to each side; and
    /// how far past a row the lines are drawn to meet those of the rows
    /// above and below: on a Mac over what the list leaves between them,
    /// and elsewhere hardly at all, as a row there is as tall as its cell
    /// (`FilledCell`); but a heading is not, and reaches into the row
    /// under it, which its lines run on in.
    private nonisolated static let edge: CGFloat = 1.5
    #if os(macOS)
    private nonisolated static let first: CGFloat = 10.5
    private nonisolated static let pitch: CGFloat = 6
    #else
    private nonisolated static let first: CGFloat = 8.5
    private nonisolated static let pitch: CGFloat = 5
    #endif
    nonisolated static let corner: CGFloat = 4
    private nonisolated static let head: CGFloat = 4
    private nonisolated static let half: CGFloat = 3
    #if os(macOS)
    private var reach: CGFloat { 8 }
    #else
    private var reach: CGFloat { isHeading ? 20 : 1 }
    #endif

    /// How far above the middle of the row its arrows are: a little,
    /// where lines also start in it.
    private var arrowsLift: CGFloat {
        let ends = links.marks.compactMap { $0?.end }
        let both = ends.contains(.from) && ends.contains { $0 != .from }
        return both ? -(Self.half + 1.5) : 0
    }

    /// Where the line of a lane runs, from the margin's leading edge.
    nonisolated static func x(of lane: Int) -> CGFloat { first + CGFloat(lane) * pitch }

    static func width(of links: RowLinks) -> CGFloat {
        first + CGFloat(max(links.marks.count, 1) - 1) * pitch + 2.5
    }

    var body: some View {
        Canvas { context, size in
            let middle = (size.height / 2).rounded()
            // A row that lines both start at and end at has the arrows a
            // little above its middle and the starts a little below, so
            // that neither is taken for the other.
            let ends = links.marks.compactMap { $0?.end }
            let both = ends.contains(.from) && ends.contains { $0 != .from }
            var lines = Path()
            for (lane, mark) in links.marks.enumerated() {
                guard let mark else { continue }
                let x = Self.first + CGFloat(lane) * Self.pitch
                guard let end = mark.end else {
                    lines.move(to: CGPoint(x: x, y: 0))
                    lines.addLine(to: CGPoint(x: x, y: size.height))
                    continue
                }
                let y = !both ? middle : end == .from ? middle + Self.half + 1.5 : middle - Self.half - 1.5
                /// From the row out to its line, round the corner and off
                /// the top or the bottom.
                func turn(up: Bool) {
                    lines.move(to: CGPoint(x: Self.edge, y: y))
                    lines.addLine(to: CGPoint(x: x - Self.corner, y: y))
                    lines.addQuadCurve(
                        to: CGPoint(x: x, y: up ? y - Self.corner : y + Self.corner), control: CGPoint(x: x, y: y)
                    )
                    lines.addLine(to: CGPoint(x: x, y: up ? 0 : size.height))
                }
                switch end {
                case .from:
                    lines.move(to: CGPoint(x: Self.edge, y: y - Self.half))
                    lines.addLine(to: CGPoint(x: Self.edge, y: y + Self.half))
                    if mark.up { turn(up: true) }
                    if mark.down { turn(up: false) }
                case let .to(fromAbove):
                    lines.move(to: CGPoint(x: Self.edge + Self.head, y: y - Self.half))
                    lines.addLine(to: CGPoint(x: Self.edge, y: y))
                    lines.addLine(to: CGPoint(x: Self.edge + Self.head, y: y + Self.half))
                    turn(up: fromAbove)
                    // And on past, to what else is built from it.
                    if fromAbove ? mark.down : mark.up {
                        lines.move(to: CGPoint(x: x, y: fromAbove ? y - Self.corner : y + Self.corner))
                        lines.addLine(to: CGPoint(x: x, y: fromAbove ? size.height : 0))
                    }
                }
            }
            context.stroke(
                lines, with: .color(.gray), style: StrokeStyle(lineWidth: 1, lineCap: .round, lineJoin: .round)
            )
        }
        .frame(width: Self.width(of: links))
        .help(
            "What other bodies are built from of the body that is picked or active, or what uses the values that are up: "
                + "a line starts flat at what is built from and ends in an arrow at what is built from it"
        )
        .accessibilityHidden(true)
        // Over the arrows that end here, which values they bring.
        .overlay {
            if let brought = links.brought {
                Color.clear
                    .frame(height: 2 * Self.half + 6)
                    .contentShape(Rectangle())
                    .offset(y: arrowsLift)
                    .help(brought)
                    .accessibilityLabel(brought)
            }
        }
        .padding(.vertical, -reach)
    }
}

/// The end of a row of the tree: room for its margin (`LinkMargin`, which
/// the row draws over it), as wide as the most lines side by side, and
/// then its icons, an eye, a count, a warning, in a column as wide in
/// every row, so that the margins of the rows line up into lines that run
/// on from one to the next.
private struct RowEnd<Icons: View>: View {
    @ViewBuilder var icons: Icons
    @Environment(\.rowEnd) private var context

    var body: some View {
        // After a tag beside the name (`RowTag`), which is shown if it fits.
        Spacer(minLength: 0).layoutPriority(-1)
        if let context, !context.links.marks.isEmpty {
            Color.clear.frame(width: LinkMargin.width(of: context.links), height: 1)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { room in
                    if context.isHeading {
                        context.icons.headingEdge = room.maxX
                        context.icons.headingRoom = room
                    } else {
                        context.icons.rowEdge = room.maxX
                        if context.isTop { context.icons.topRoom = room }
                    }
                }
                .onDisappear {
                    if context.isHeading { context.icons.headingRoom = nil }
                    if context.isTop { context.icons.topRoom = nil }
                }
                // The spacer before it has space on both its sides: once
                // is enough where the names are short of it.
                #if !os(macOS)
                .padding(.leading, -RowEndContext.spacing)
                #endif
        }
        HStack(spacing: RowEndContext.spacing) { icons }
            .fixedSize()
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                if let context { context.icons.set(width, for: context.id) }
            }
            .frame(minWidth: context?.icons.width ?? 0, alignment: .trailing)
            .onDisappear {
                if let context { context.icons.set(nil, for: context.id) }
            }
    }
}

private extension View {
    /// A row's margin, drawn over the room its `RowEnd` keeps for it,
    /// between the name and the icons at the end, which are as wide in
    /// every row.
    ///
    /// A section's heading is set out by the list with another inset at
    /// its end than a row's, so its lines are moved by however far the
    /// room it keeps is from the rows': `IconColumn.headingShift`.
    func linkMargin(_ links: RowLinks, id: String, icons: IconColumn, isHeading: Bool = false, isTop: Bool = false) -> some View {
        modifier(FilledCell(isOn: !isHeading)).overlay(alignment: .trailing) {
            if !links.marks.isEmpty {
                LinkMargin(links: links, isHeading: isHeading)
                    .padding(.trailing, icons.width + RowEndContext.spacing)
                    .offset(x: isHeading ? icons.headingShift : 0)
            }
        }
        .environment(\.rowEnd, RowEndContext(links: links, id: id, icons: icons, isHeading: isHeading, isTop: isTop))
    }
}

/// Makes a row as tall as the cell the list puts it in, on an iPad and an
/// iPhone. The list there sets a row in by a good deal above and below,
/// more for one kind of row than for another, and a line drawn over the
/// row broke off at each; so the row has that space in itself instead.
/// It is set in less at its end too, which puts its eye under the arrow
/// of the section's heading and leaves the name more room, and is one
/// line of text. On a Mac it is as it was.
private struct FilledCell: ViewModifier {
    var isOn: Bool
    #if !os(macOS)
    @Environment(\.defaultMinListRowHeight) private var minHeight
    #endif

    func body(content: Content) -> some View {
        #if os(macOS)
        content
        #else
        if isOn {
            content
                .lineLimit(1)
                .labelIconToTitleSpacing(8)
                .padding(.vertical, 15)
                .frame(minHeight: minHeight)
                .listRowInsets(.vertical, 0)
                .listRowInsets(.trailing, 8)
        } else {
            content
        }
        #endif
    }
}

/// A word after a row's name: that it is the active one, or empty. On an
/// iPad and an iPhone the name comes first (`namePriority`), and the word
/// is shown where there is room for it after the whole of the name: the
/// active one's name is bold as well.
private struct RowTag: View {
    var title: String

    #if os(macOS)
    static let namePriority: Double = 0
    #else
    static let namePriority: Double = 1
    #endif

    init(_ title: String) { self.title = title }

    var body: some View {
        let word = Text(title).font(.caption2).foregroundStyle(.secondary)
        #if os(macOS)
        word
        #else
        ViewThatFits(in: .horizontal) {
            word.fixedSize()
            Color.clear.frame(width: 0, height: 0)
                .accessibilityElement()
                .accessibilityLabel(title)
                // Nor does it take the space beside it.
                .padding(.leading, -RowEndContext.spacing)
        }
        #endif
    }
}

/// The lines from the Values row at the top across the space the list
/// leaves above the Model heading, which neither of them can draw in:
/// drawn over the list, where the two rows' margins are found to be.
private struct HeadingBridge: View {
    var head: RowLinks
    var icons: IconColumn

    var body: some View {
        if let top = icons.topRoom, let heading = icons.headingRoom, top.maxY < heading.minY {
            GeometryReader { list in
                let origin = list.frame(in: .global).origin
                // In a canvas, as the rows' own lines are: a shape over
                // the sidebar is drawn vibrant, a lighter gray than theirs
                // and lighter still where it lies on them.
                Canvas { context, _ in
                    var lines = Path()
                    for (lane, mark) in head.marks.enumerated() where mark?.down == true {
                        let x = top.minX - origin.x + LinkMargin.x(of: lane)
                        // From past the turn in the top row to the
                        // middle of the heading, where its own line is.
                        lines.move(to: CGPoint(x: x, y: top.midY - origin.y + LinkMargin.corner))
                        lines.addLine(to: CGPoint(x: x, y: heading.midY - origin.y))
                    }
                    context.stroke(lines, with: .color(.gray), style: StrokeStyle(lineWidth: 1, lineCap: .butt))
                }
            }
            // Only where the list is, below the title bar.
            .clipped()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

/// What a row's end is told by the tree.
private struct RowEndContext {
    var links: RowLinks
    var id: String
    var icons: IconColumn
    /// A section's heading, not a row.
    var isHeading = false
    /// The document's Values row at the top, above the sections.
    var isTop = false

    /// Between the margin and the icons, and between them and the name.
    static let spacing: CGFloat = 6
}

/// How wide the icons at the ends of the rows are: as wide as those of the
/// widest row shown.
@MainActor @Observable
fileprivate final class IconColumn {
    private(set) var width: CGFloat = 0
    @ObservationIgnored private var widths = [String: CGFloat]()
    /// Where in the window the room for the margins ends: in the rows,
    /// and in a section's heading.
    @ObservationIgnored var rowEdge: CGFloat? { didSet { if rowEdge != oldValue { shift() } } }
    @ObservationIgnored var headingEdge: CGFloat? { didSet { if headingEdge != oldValue { shift() } } }
    /// How far a heading's lines are moved to meet the rows'.
    private(set) var headingShift: CGFloat = 0
    /// Where in the window the room for the margin is in the Values row at
    /// the top and in the heading under it, while they are shown: the
    /// list leaves space between them that neither can draw in.
    var topRoom: CGRect?
    var headingRoom: CGRect?

    private func shift() {
        guard let rowEdge, let headingEdge else { return }
        let shift = rowEdge - headingEdge
        if abs(shift - headingShift) > 0.5 { headingShift = shift }
    }

    func set(_ width: CGFloat?, for row: String) {
        widths[row] = width
        let widest = widths.values.max() ?? 0
        if widest != self.width { self.width = widest }
    }
}

private struct RowEndKey: EnvironmentKey {
    static let defaultValue: RowEndContext? = nil
}

private extension EnvironmentValues {
    var rowEnd: RowEndContext? {
        get { self[RowEndKey.self] }
        set { self[RowEndKey.self] = newValue }
    }
}

/// Cut, Copy, Paste and Duplicate of the rows a menu was opened on: a body
/// whole, a part with all that is in it (TreeClipboard.swift). Not while a
/// sketch is being drawn in.
private struct ClipMenu: View {
    var list: FeatureList
    var ids: Set<UUID>

    var body: some View {
        let isDrawing = list.session.editing != nil
        Button("Cut") { list.cutRows(ids) }
            .disabled(isDrawing)
        Button("Copy") { list.copyRows(ids) }
            .disabled(isDrawing)
        Button("Paste") { list.pasteRows() }
            .disabled(isDrawing || !ModelPasteboard.holdsText)
        Button("Duplicate") { list.duplicateRows(ids) }
            .disabled(isDrawing)
    }
}

/// The parts what is picked can go into, as a menu: the drag between parts,
/// for when a drag is not to hand.
private struct MoveMenu: View {
    var list: FeatureList
    var ids: Set<UUID>

    var body: some View {
        let contents = list.contents
        let partOf = contents.partOf
        let parts = contents.features.filter { $0.isPart && contents.canMove(ids, into: $0.id) }
        if !parts.isEmpty {
            Menu("Move into Part") {
                ForEach(parts) { part in
                    Button(part.label) { list.move(ids, part.id) }
                        .disabled(ids.allSatisfy { partOf[$0] == part.id })
                }
            }
        }
    }
}

/// A body: its name, and whether what it has come to is shown.
private struct BodyRow: View {
    var label: String
    /// The body new features are added to.
    var isActive: Bool
    /// Nothing is made in it yet.
    var isEmpty = false
    var state: RowState?
    var isHidden: Bool
    var toggleHidden: () -> Void
    /// Rolls the view forward again, while it is rolled back in this body.
    var showAll: (() -> Void)?
    var rename: (String) -> Void
    /// The menu's Rename, or Return, asked for the name to be typed over;
    /// told when that is over.
    var renameRequested = false
    var renameEnded: () -> Void = {}
    /// Whether this is the one row picked, asked when its name is clicked;
    /// and the asking a click on it then does.
    var isPickedAlone: (() -> Bool)?
    var askRename: () -> Void = {}

    var body: some View {
        HStack(spacing: 6) {
            Label {
                // A double-click makes the body active (the list's), so a
                // name is typed over from the menu's Rename, by Return, or
                // by a click on the name of the row already picked.
                RowName(
                    label: label, placeholder: "Body", isActive: isActive,
                    requested: renameRequested, ended: renameEnded, rename: rename, isPickedAlone: isPickedAlone,
                    ask: askRename
                )
            } icon: {
                Image(symbol: .body)
                    .sidebarIconInk(layered: true)
            }
            .layoutPriority(RowTag.namePriority)
            if isActive {
                RowTag("Active")
            }
            if isEmpty {
                RowTag("Empty")
                    .help("Nothing is made in it yet: draw a sketch in it, then extrude or revolve the sketch")
            }
            RowEnd {
                if let showAll {
                    Button("Show All of It", systemImage: "arrow.uturn.forward", action: showAll)
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .foregroundStyle(.tint)
                        .help("Shown as it was part-way through; show all of it")
                }
                if state?.error != nil {
                    Image(systemName: "exclamationmark.octagon.fill")
                        .foregroundStyle(.red)
                        .help(state?.error ?? "A feature in it did not build")
                }
                // An error stands beside the eye, not in its place: a body
                // with a feature that did not build can still be hidden.
                if state?.isConsumed == false, !isEmpty {
                    Button(isHidden ? "Show" : "Hide", systemImage: isHidden ? "eye.slash" : "eye") {
                        toggleHidden()
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .foregroundStyle(isHidden ? .tertiary : .secondary)
                }
            }
        }
    }
}

/// A feature row's name in gray when what it is of is not drawn. One that
/// is drawn is given no style of its own, as a body's row is: any style
/// set on it, `.primary` included, takes it out of the sidebar's own,
/// which is what dims the names in a window that is not the active one,
/// and it stayed bright there while the rest faded.
private struct UndrawnInk: ViewModifier {
    var isOn: Bool

    func body(content: Content) -> some View {
        if isOn { content.foregroundStyle(.secondary) } else { content }
    }
}

private struct FeatureRow: View {
    var feature: Feature
    var state: RowState?
    /// For a part: the one new sketches and solids are made in.
    var isActive = false
    /// For a stress study: the one that is open, its name set as an open
    /// drawing's is.
    var isOpen = false
    var toggleHidden: () -> Void
    /// Rolls the view forward again, on the feature it is rolled back to.
    var showAll: (() -> Void)?
    /// Its name typed over: from its menu's Rename, by Return, or by a
    /// click on the name of the row already picked.
    var rename: ((String) -> Void)?
    var renameRequested = false
    var renameEnded: () -> Void = {}
    var isPickedAlone: (() -> Bool)?
    var askRename: () -> Void = {}

    /// A sketch something is built from: used up by that and not drawn,
    /// unless it is kept shown.
    private var isUsedSketch: Bool {
        feature.isSketch && state?.isConsumed == true && state?.error == nil && !feature.isSuppressed
    }

    private var isDrawn: Bool {
        (state?.isConsumed == false || (isUsedSketch && feature.isShown)) && state?.error == nil && !feature.isSuppressed
    }

    /// Whether it has an eye. One that did not build keeps the eye it
    /// would have, beside its error, so it can be hidden or shown again
    /// while it is wrong; one used up by another feature has none.
    /// Whether it says something of itself at its end: an error or a
    /// warning.
    private var hasMark: Bool { state?.error != nil || state?.warning != nil }

    private var hasEye: Bool {
        guard !feature.isMate, !feature.isNote else { return false }
        if isDrawn || isUsedSketch { return true }
        return state?.error != nil && state?.isConsumed != true && !feature.isSuppressed
    }

    var body: some View {
        HStack(spacing: 6) {
            Label {
                RowName(
                    label: feature.label, placeholder: feature.kindTitle, isActive: isActive || isOpen, isStruck: feature.isSuppressed,
                    requested: renameRequested, ended: renameEnded, rename: rename, isPickedAlone: isPickedAlone,
                    ask: askRename
                )
            } icon: {
                Image(symbol: feature.symbolName)
                    .sidebarIconInk(layered: true)
            }
            .modifier(UndrawnInk(isOn: !isDrawn))
            .layoutPriority(RowTag.namePriority)
            if isActive {
                RowTag("Active")
            }

            RowEnd {
                if let error = state?.error {
                    Image(systemName: "exclamationmark.octagon.fill")
                        .foregroundStyle(.red)
                        .help(error)
                } else if let warning = state?.warning {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .help(warning)
                        .accessibilityLabel(warning)
                }
                if let showAll {
                    Button("Roll Forward", systemImage: "arrow.uturn.forward", action: showAll)
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .foregroundStyle(.tint)
                        .help("The view is rolled back to here; show what came after")
                }
                // A mate that does not hold says so: lost, in conflict, a ring.
                if feature.isMate, !feature.isSuppressed, let problem = state?.error {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                        .help(problem)
                        .accessibilityLabel(problem)
                }
                // Only what is drawn can be hidden: the rest is not shown anyway,
                // and a mate is nothing to see. A sketch something is built
                // from is the one thing not drawn that can be: its eye is shut
                // until it is asked for. An error stands beside the eye.
                if hasEye {
                    let isHidden = !feature.isDrawn(used: isUsedSketch)
                    Button(isHidden ? "Show" : "Hide", systemImage: isHidden ? "eye.slash" : "eye") {
                        toggleHidden()
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .foregroundStyle(isHidden ? .tertiary : .secondary)
                    .help(
                        isUsedSketch
                            ? (isHidden ? "Show the sketch along with what is built from it" : "Hide the sketch again")
                            : feature.isStressStudy
                            ? (isHidden ? "Open the study: its results on the parts, and its tools on the rail"
                                : "Leave the study, and take its results off the parts")
                            : (isHidden ? "Show" : "Hide")
                    )
                } else if hasMark {
                    // The eyes keep their column: what a row with no eye
                    // says of itself stands beside it, as it would with one.
                    Image(systemName: "eye").hidden().accessibilityHidden(true)
                }
            }
        }
        // The line a history is rolled back to, drawn under where it stops.
        .overlay(alignment: .bottom) {
            if showAll != nil {
                Rectangle().fill(.tint).frame(height: 2).offset(y: 3)
            }
        }
    }
}

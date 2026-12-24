// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import SwiftUI

// What the rails over the canvas offer, worked out from what the window is
// doing: nothing in hand, a plane being chosen, a sketch open, something
// selected, or an extrusion under way. One list, so that the button, its
// key and the command search are always the same thing.

/// What the window is in the middle of, which decides what the rail shows.
enum Workbench {
    case idle, planePick, sketch, selection, tool, drawing, render
}

extension DocumentView {
    var workbench: Workbench {
        if contents.drawing(session.openDrawing) != nil { return .drawing }
        if contents.render(session.openRender) != nil { return .render }
        if session.hasTool { return .tool }
        if session.planePick != nil { return .planePick }
        if session.editing != nil { return .sketch }
        if !session.selection.isEmpty || !session.subSelection.isEmpty || !session.pickedOrigins.isEmpty { return .selection }
        return .idle
    }

    /// The selected features that are solids on screen.
    var selectedSolids: [Feature] {
        let selection = session.selection
        return contents.features.filter {
            selection.contains($0.id) && !$0.isSketch && session.state(of: $0.id)?.isConsumed == false
        }
    }

    /// "1 sketch", "2 bodies", "1 face & 2 edges".
    var selectionSummary: String? {
        func count(_ number: Int, _ one: String, _ many: String) -> String? {
            number == 0 ? nil : "\(number) \(number == 1 ? one : many)"
        }
        let selection = session.selection
        let features = contents.features.filter { selection.contains($0.id) }
        let sketches = features.filter(\.isSketch).count
        var faces = 0, edges = 0
        for element in session.subSelection {
            if case .face = element.element { faces += 1 } else { edges += 1 }
        }
        let origins = session.pickedOrigins.map(\.origin)
        let parts = [
            count(sketches, "sketch", "sketches"),
            count(features.count - sketches, "body", "bodies"),
            count(faces, "face", "faces"),
            count(edges, "edge", "edges"),
            count(origins.count { $0.isPlane }, "origin plane", "origin planes"),
            count(origins.count { $0.isAxis }, "origin axis", "origin axes"),
            count(origins.count { $0 == .origin }, "origin point", "origin points"),
            count(session.pickedOriginRows.count, "origin", "origins"),
        ].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " & ")
    }

    // MARK: The left rail

    var railItems: [RailItem] {
        switch workbench {
        case .tool:
            if let pattern = session.patternTool {
                return PatternKind.allCases.map { kind in
                    RailItem(
                        id: "pattern." + kind.rawValue, title: kind == .mirror ? "Mirror" : kind.title,
                        symbol: kind == .mirror ? .mirrored : kind == .linear ? .linearPattern
                            : kind == .polar ? .polarPattern : "arrow.up.left.and.arrow.down.right",
                        isOn: pattern.draft.kind == kind, help: "Repeat \(pattern.subject) this way"
                    ) { session.setPatternKind(kind) }
                }
            }
            if let fasteners = session.fastenerTool {
                return [RailItem(
                    id: "fasten", title: "Fasten", symbol: "screwdriver", isOn: true,
                    help: fasteners.holeFeature.map { "Screws in the holes of \($0.feature.label)" } ?? "Click a hole for screws"
                )]
            }
            if session.holeTool != nil {
                return [RailItem(
                    id: "hole", title: "Hole", symbol: .hole, isOn: true,
                    help: session.holeTool?.driving.map { "Placing holes at the circles of \($0.label)" } ?? "Placing holes on a face"
                )]
            }
            return [RailItem(
                id: "extrude", title: "Extrude", symbol: .pad,
                shownKeys: ["E"], isOn: true, help: "Pulling a sketch into a solid"
            )]
        case .planePick:
            return [
                RailItem(id: "exit", title: "Exit Sketching", symbol: "xmark", shownKeys: ["Esc"]) {
                    session.planePick = nil
                },
                RailItem(id: "plane", title: "No active plane", symbol: .sketch, isEnabled: false),
            ]
        case .sketch:
            return sketchItems
        case .selection:
            if let section = activeSection { return studyItems(section) }
            return selectionItems
        case .idle:
            if let section = activeSection { return studyItems(section) }
            return idleItems
        case .drawing:
            return drawingItems
        case .render:
            return renderItems
        }
    }

    /// What can be done to the sheet that is up.
    private var drawingItems: [RailItem] {
        guard let drawing = contents.drawing(session.openDrawing) else { return [] }
        let picked = drawing.view(session.drawingView)
        // A section is cut on the view picked, or on Front with none picked.
        let parent = picked?.section == nil ? picked ?? drawing.view(showing: .front) : nil
        let axes = drawing.sectionAxes(of: parent?.id)
        // A break is made on the view picked, or on Front with none picked.
        let breakView = picked ?? drawing.view(showing: .front)
        let breakAxes = drawing.breakAxes(of: breakView?.id)
        var items = [
            // Said as what it does: the sheet is put away, and the model is
            // up again.
            RailItem(
                id: "done", title: "Close Drawing", symbol: "xmark", shownKeys: ["Esc"], subtitle: "Return to model",
                help: "Close the drawing and go back to the model"
            ) {
                session.openDrawing = nil
            },
            RailItem(
                id: "name", title: drawing.title, symbol: "doc.richtext",
                subtitle: "\(drawing.sheet.size.title) · \(Drawing.scaleText(drawing.scale))", isEnabled: false
            ),
            RailItem(
                id: "projections", title: "Projections", symbol: "square.grid.3x3",
                shortcut: RailShortcut(key: "p"), subtitle: session.picksProjections ? "Choosing" : nil,
                isOn: session.picksProjections,
                help: session.picksProjections
                    ? "Return or Esc keeps the views the sheet has"
                    : "Show where each standard view goes, to add or take off"
            ) { session.picksProjections.toggle() },
            RailItem(
                id: "section", title: "Section", symbol: .section,
                subtitle: session.sectioning ? "Drawing" : parent.map { "Of \($0.name)" }, isOn: session.sectioning,
                isEnabled: drawing.views.contains { !drawing.sectionAxes(of: $0.id).isEmpty },
                help: "Cut the model open and draw the cut face",
                menu: [
                    RailItem(
                        id: "section.line", title: "Draw Cutting Line", symbol: "line.diagonal",
                        shortcut: RailShortcut(key: "s"), isOn: session.sectioning,
                        help: "Draw a line across a view where it is to be cut, then drag the section out to one side"
                    ) { session.toggleSectioning() },
                ] + axes.enumerated().map { index, axis in
                    RailItem(
                        id: "section." + axis.rawValue, title: "Cut \(parent?.name.capitalized ?? "") Square to \(axis.title)",
                        symbol: .section, startsGroup: index == 0
                    ) {
                        guard let parent else { return }
                        let geometry = session.drawingGeometry
                        changeDrawing("Add Section") { drawing in
                            if let added = drawing.addSection(of: parent.id, axis: axis, in: geometry) {
                                session.drawingView = added.id
                            }
                        }
                    }
                }
            ),
            RailItem(
                id: "break", title: "Break", symbol: "scissors",
                subtitle: breakView.map { "Of \($0.name)" },
                isEnabled: !breakAxes.isEmpty,
                help: "Leave a stretch out of a long part's views and close them up, so that it can be drawn larger",
                menu: breakAxes.map { axis in
                    RailItem(id: "break." + axis.rawValue, title: "Break Along \(axis.title)", symbol: "scissors") {
                        guard let breakView else { return }
                        let geometry = session.drawingGeometry
                        changeDrawing("Add Break") { drawing in
                            if let made = drawing.addBreak(on: breakView.id, along: axis, in: geometry) {
                                session.drawingBreak = made.id
                            }
                        }
                    }
                } + breakAxes.enumerated().map { index, axis in
                    RailItem(
                        id: "break.fit." + axis.rawValue, title: "Break Along \(axis.title) to Fit",
                        symbol: "arrow.up.left.and.arrow.down.right", startsGroup: index == 0
                    ) {
                        guard let breakView else { return }
                        let geometry = session.drawingGeometry
                        changeDrawing("Break to Fit") { drawing in
                            guard drawing.breakToFit(breakView.id, along: axis, in: geometry) != nil else { return }
                            drawing.arrangeDimensions(in: geometry)
                            session.drawingBreak = drawing.breaks.last { $0.axis == axis && $0.views.contains(breakView.id) }?.id
                        }
                    }
                }
            ),
            RailItem(
                id: "detail", title: "Detail", symbol: "plus.magnifyingglass", shortcut: RailShortcut(key: "l"),
                subtitle: session.detailing ? "Placing" : nil, isOn: session.detailing,
                isEnabled: drawing.views.contains { $0.detail == nil },
                help: "Circle a small part of a view and draw it again larger, lettered, beside the views"
            ) { session.toggleDetailing() },
            // One name for one idea: D is the dimension that what is clicked
            // calls for, here as in a sketch, by the same placement rule.
            // M, its key before, still takes it up.
            RailItem(
                id: "measure", title: "Dimension", symbol: SketchTool.dimension.symbol, shortcut: RailShortcut(key: "d"),
                otherShortcuts: [RailShortcut(key: "m")],
                subtitle: session.measuring ? "Picking" : "Smart", isOn: session.measuring,
                help: "Dimension (D): pick an edge or a circle, or two, and click where the dimension goes; the kind follows from what was picked and where"
            ) { session.measuring.toggle() },
            // The drawing dimensioning itself, beside dimensioning by hand. D
            // was this switch's; now it is the Dimension tool's, as in a
            // sketch, and ⇧D is this.
            RailItem(
                id: "dimension", title: "Automatic", symbol: "bolt.badge.automatic", shortcut: RailShortcut(key: "d", shift: true),
                subtitle: drawing.isAutomatic ? "On" : "By hand", isOn: drawing.isAutomatic,
                isEnabled: !drawing.dimensionable().isEmpty,
                help: "Have the drawing dimension itself: sizes, holes and where they are, each given once, following the model. Changing one by hand turns this off; turning it on again replaces them all"
            ) {
                let geometry = session.drawingGeometry
                let isOn = !drawing.isAutomatic
                changeDrawing(isOn ? "Dimension Automatically" : "Dimension by Hand") { $0.setAutomatic(isOn, in: geometry) }
                session.drawingDimension = nil
            },
            RailItem(
                id: "hidden", title: "Hidden Lines", symbol: "square.dashed", subtitle: drawing.showsHidden ? "Dashed" : "Off",
                isOn: drawing.showsHidden, help: "Draw the edges that are behind something, dashed"
            ) { changeDrawing("Show or Hide Hidden Lines") { $0.showsHidden.toggle() } },
            RailItem(
                id: "exportDrawing", title: "Export", symbol: "square.and.arrow.up", help: "The sheet as a file, at its true size",
                menu: DrawingFormat.allCases.map { format in
                    RailItem(id: "exportDrawing." + format.rawValue, title: "As \(format.title)…", symbol: "doc") {
                        exportDrawing(format)
                    }
                }
            ),
        ]
        if let picked = drawing.breakItem(session.drawingBreak) {
            items.append(RailItem(
                id: "delete", title: "Remove Break", symbol: "trash", shortcut: RailShortcut(key: "delete"),
                isDestructive: true
            ) {
                let geometry = session.drawingGeometry
                changeDrawing("Remove Break") { drawing in
                    drawing.changeBreaks(in: geometry) { $0.breaks.removeAll { $0.id == picked.id } }
                }
                session.drawingBreak = nil
            })
        } else if session.drawingDimension != nil, let dimension = session.showing(drawing).dimension(session.drawingDimension) {
            // Asked of the dimensions only with one picked: they are worked
            // out away from the main thread, and the window is not to be
            // made again each time they come in.
            items.append(RailItem(
                id: "delete", title: "Remove Dimension", symbol: "trash", shortcut: RailShortcut(key: "delete"),
                isDestructive: true
            ) {
                let geometry = session.drawingGeometry
                changeDrawing("Remove Dimension") {
                    $0.ownDimensions(in: geometry)
                    $0.remove(dimension: dimension.id)
                }
                session.drawingDimension = nil
            })
        } else if let picked, picked.projection != .front {
            items.append(RailItem(
                id: "delete", title: "Remove View", symbol: "trash", shortcut: RailShortcut(key: "delete"),
                isDestructive: true
            ) {
                changeDrawing("Remove View") { $0.remove(view: picked.id) }
                session.drawingView = nil
            })
        }
        return items
    }

    /// The model's ruler: measures between what it picks, corners too.
    /// Named apart from a drawing's Measure, which places dimensions. On
    /// the right rail, with the other ways of looking at the model, while
    /// there is a model to measure and nothing is in hand: not in a
    /// sketch, where a click is the sketch's.
    var rulerItem: RailItem {
        RailItem(
            id: "ruler", title: "Ruler", symbol: "ruler", shortcut: RailShortcut(key: "r"),
            subtitle: session.ruler != nil ? "Measuring" : nil, isOn: session.ruler != nil,
            help: "Measure between two things in the model: faces, edges, corners or solids. Picking anything measures it too"
        ) { session.toggleRuler() }
    }

    private var idleItems: [RailItem] {
        let commands = modelCommands
        var items = [
            RailItem(
                id: "search", title: "Search", symbol: "magnifyingglass",
                shortcut: RailShortcut(key: "f", command: true), help: "Find a command by name"
            ) { showsSearch = true },
            RailItem(
                id: "sketch", title: "Sketch", symbol: .sketch, shortcut: RailShortcut(key: "s"),
                help: "Draw on a plane or a flat face"
            ) { session.startSketch() },
            RailItem(
                id: "add", title: "Add", symbol: "plus.square.fill",
                help: "A solid to start from, or a file to bring in",
                menu: addMenu(commands)
            ),
        ]
        if hasDrawnSolids {
            items.append(holeItem)
        }
        if contents.features.contains(where: \.isHoleFeature) { items.append(fastenItem) }
        items += datumRailItems
        if let newBody = commands.newBody { items.append(newBodyItem(newBody)) }
        return items
    }

    /// New Body: a body with nothing in it yet, made the active one. With
    /// nothing selected it is on the rail always, and with one part
    /// selected, as a part just added is, where the body is made in that
    /// part. Any other selection has the rail for what is done to it.
    private func newBodyItem(_ action: @escaping () -> Void) -> RailItem {
        RailItem(
            id: "newBody", title: "New Body", symbol: .body,
            help: "A body with nothing in it yet, made the active one, with its origin shown to sketch on", action: action
        )
    }

    /// What Add offers with nothing selected: the solids to start from, and
    /// a file to bring in. What is made from the model and listed beside
    /// it (a drawing, a bill of materials, a render, a study) is added
    /// from the + at the head of the sidebar, where it then is.
    private func addMenu(_ commands: ModelCommands) -> [RailItem] {
        var menu = ModelCommands.Primitive.allCases.filter { $0.section == nil && !$0.beginsStudy }.map { primitive in
            RailItem(id: "add." + primitive.rawValue, title: primitive.title, symbol: primitive.symbol) {
                commands.insert(primitive)
            }
        }
        menu.append(RailItem(
            id: "import", title: "Import from a File…", symbol: "square.and.arrow.down", help: "A FreeCAD or STEP file",
            startsGroup: true
        ) { commands.importFile() })
        return menu
    }

    /// A tile that stands for a family of tools: it shows, and runs on a
    /// click, the member in use, or else the one last used in this window,
    /// or else the first; the whole family is in its menu, a right-click, a
    /// held click or a long press away. Every member keeps its key, and
    /// taking one up, by its key or from the menu, makes it the one shown.
    /// A member that cannot be used just now is not shown while another
    /// can.
    func family(_ id: String, _ members: [RailItem], current: String? = nil, help: String? = nil) -> RailItem {
        let remembered = session.railChoices[id]
        let usable = members.filter(\.isEnabled)
        let shown = members.first { $0.id == current }
            ?? usable.first { $0.id == remembered } ?? usable.first ?? members[0]
        func noted(_ member: RailItem) -> RailItem {
            var member = member
            let run = member.action
            member.action = { [session] in
                session.railChoices[id] = member.id
                run()
            }
            return member
        }
        let entries = members.map(noted)
        var tile = noted(shown)
        tile.id = id
        tile.isOn = members.contains(where: \.isOn)
        tile.isEnabled = !usable.isEmpty
        tile.subtitle = shown.subtitle ?? members.map { $0.shortTitle ?? $0.title }.joined(separator: " · ")
        tile.help = (help ?? shown.help ?? shown.title) + ". Right-click or hold for "
            + members.filter { $0.id != shown.id }.map(\.title).joined(separator: ", ") + "."
        tile.menu = entries
        tile.isSplit = true
        return tile
    }

    /// Deselect All, while something is picked in the model or in a
    /// study: no tile of the rail's, since Escape and a click on nothing
    /// already let go of what is picked, but ⇧⌘A, the Mac's own key for
    /// it, still does, and the Tools menu lists it with that key.
    var deselectCommand: [RailItem] {
        guard workbench == .selection || workbench == .idle,
              !session.selection.isEmpty || !session.subSelection.isEmpty || !session.pickedOrigins.isEmpty
                || !session.pickedOriginRows.isEmpty
        else { return [] }
        return [RailItem(
            id: "deselect", title: "Deselect All", symbol: "xmark",
            shortcut: RailShortcut(key: "a", shift: true, command: true)
        ) {
            session.selection = []
            session.subSelection = []
            session.letGoOfOrigins()
        }]
    }

    private var selectionItems: [RailItem] {
        let commands = modelCommands
        let solids = selectedSolids
        var items = [RailItem]()
        if commands.sketchOnFace != nil {
            items.append(RailItem(
                id: "sketch", title: "Sketch", symbol: .sketch, shortcut: RailShortcut(key: "s"),
                help: session.pickedOriginPlane != nil ? "Draw on this plane" : "Draw on this face"
            ) { session.startSketch() })
        }
        items += datumRailItems
        if let assemble = assembleItem { items.append(assemble) }
        if let anchor = anchorItem { items.append(anchor) }
        // One part picked and nothing else: a body in it is what comes next.
        if let newBody = commands.newBody, session.subSelection.isEmpty, session.pickedOrigins.isEmpty,
           session.selection.count == 1, let part = session.selection.first, contents.feature(part)?.isPart == true {
            items.append(newBodyItem {
                session.makeActive(part: part)
                newBody()
            })
        }
        if let editSketch = commands.editSketch {
            items.append(RailItem(
                id: "editSketch", title: "Edit Sketch", symbol: "pencil.and.outline", action: editSketch
            ))
            // Extrude and Revolve each a tile of its own, as both are used
            // a lot and neither can be told from the other; each variant
            // under its parent, which a click always makes.
            let extrudable = session.extrudable(in: contents) != nil
            let extrude = RailItem(
                id: "extrude", title: "Extrude", symbol: .pad,
                shortcut: RailShortcut(key: "e"), isEnabled: extrudable,
                help: extrudable ? "Pull this sketch into a solid" : "Something has already swept this sketch, or it is empty"
            ) { session.beginExtrude(in: contents) }
            if let sheet = commands.sheet {
                var tile = extrude
                tile.isSplit = true
                tile.help = (extrude.help ?? "") + ". Right-click or hold for Sheet."
                tile.menu = [extrude, RailItem(
                    id: "sheet", title: "Sheet", symbol: .sheet,
                    help: "Give this sketch a thickness, to bend walls from", action: sheet
                )]
                items.append(tile)
            } else {
                items.append(extrude)
            }
            let revolve = RailItem(
                id: "revolve", title: "Revolve", symbol: .revolution,
                shortcut: RailShortcut(key: "v"), isEnabled: commands.canSweep(.revolution),
                help: "Turn this sketch about its own Y axis, or another line set in the inspector"
            ) { _ = commands.sweep?(.revolution) }
            var revolveTile = revolve
            revolveTile.isSplit = true
            revolveTile.isEnabled = revolve.isEnabled || commands.canSweep(.helix)
            revolveTile.help = (revolve.help ?? "") + ". Right-click or hold for Helix."
            revolveTile.menu = [revolve, RailItem(
                id: "helix", title: "Helix", symbol: .helix, isEnabled: commands.canSweep(.helix),
                help: "Screw this sketch about its own Y axis, or another line, as a thread or a spring, to set in the inspector"
            ) { _ = commands.sweep?(.helix) }]
            items.append(revolveTile)
        }
        if let fillet = commands.fillet, let chamfer = commands.chamfer {
            let what = session.pickedEdges != nil ? "the picked edges" : "every edge round the picked faces"
            items.append(family("blend", [
                RailItem(id: "fillet", title: "Fillet", symbol: .fillet, help: "Round \(what)", action: fillet),
                RailItem(id: "chamfer", title: "Chamfer", symbol: .chamfer, help: "Bevel \(what)", action: chamfer),
            ]))
        }
        if let bend = commands.bend {
            items.append(RailItem(
                id: "bend", title: "Bend", symbol: .bend,
                help: "Bend a wall up along each picked edge of the sheet, to set in the inspector", action: bend
            ))
        }
        if let unfold = commands.unfold {
            items.append(RailItem(
                id: "unfold", title: "Unfold", symbol: .unfold,
                help: "Lay the sheet flat from this face, beside it", action: unfold
            ))
        }
        if let thread = commands.thread {
            items.append(RailItem(
                id: "thread", title: "Thread", symbol: .helix,
                help: "Put a screw thread on the picked cylindrical face, a shaft's or a bore's, its size the one that fits it: cosmetic or modeled, to set in the inspector",
                action: thread
            ))
        }
        if let shell = commands.shell, let draft = commands.draft {
            items.append(RailItem(
                id: "shell", title: "Shell", symbol: .shell,
                help: "Hollow the solid, open through the picked faces", action: shell
            ))
            items.append(RailItem(
                id: "draft", title: "Draft", symbol: .draft,
                help: "Tilt the picked faces, to set in the inspector", action: draft
            ))
        }
        // Push and pull: the faces picked moved, or the solid selected
        // grown, whichever the selection is; thickening in the menu.
        var pushPull = [RailItem]()
        if let moveFaces = commands.moveFaces, let thicken = commands.thicken {
            pushPull.append(RailItem(
                id: "moveFaces", title: "Move Faces", symbol: "arrow.up.and.down.square",
                help: "Push or pull the picked faces along their normals, the faces round them following", action: moveFaces
            ))
            pushPull.append(RailItem(
                id: "thicken", title: "Thicken", symbol: "square.stack.3d.up",
                help: "Make a solid of the slab the picked faces sweep as they move out", action: thicken
            ))
        }
        if let offset = commands.offset {
            pushPull.append(RailItem(
                id: "offset", title: "Offset", symbol: "square.on.square.dashed",
                help: "Grow the selected solid all round, or shrink it, to set in the inspector", action: offset
            ))
        }
        if pushPull.count > 1 {
            items.append(family("pushPull", pushPull, current: pushPull[0].id))
        } else {
            items += pushPull
        }
        if commands.moveFaces != nil, let fullRound = commands.fullRound {
            items.append(RailItem(
                id: "fullRound", title: "Full Round", symbol: "rectangle.roundedtop",
                help: "Make the middle of the three picked faces a round tangent to all three", action: fullRound
            ))
        }
        var looks = [RailItem]()
        if let finish = commands.surfaceFinish {
            looks.append(RailItem(
                id: "surfaceFinish", title: "Finish", symbol: .surfaceFinish,
                help: "Say how the picked faces, or the whole solid, are finished: texture, polish, coating",
                action: finish
            ))
        }
        if let decal = commands.decal {
            looks.append(RailItem(
                id: "decal", title: "Decal", symbol: .decal,
                help: "Put a picture on the picked face: a logo, a label", action: decal
            ))
        }
        items += looks.count > 1 ? [family("looks", looks)] : looks
        // Sweep and Loft: through three sketches or more only a loft goes;
        // with two, either, and a click sweeps.
        var through = [RailItem]()
        if let sweep = commands.sweepAlongPath {
            through.append(RailItem(
                id: "sweepAlongPath", title: "Sweep", symbol: .sweep,
                help: "Carry the earlier sketch along the later one", action: sweep
            ))
        }
        if let loft = commands.loft {
            through.append(RailItem(
                id: "loft", title: "Loft", symbol: .loft,
                help: "A solid through these sketches, in the order they were made", action: loft
            ))
        }
        items += through.count > 1 ? [family("sweepLoft", through, current: through[0].id)] : through
        // Nothing about two solids says which of the three is meant: a list.
        if let boolean = commands.boolean {
            items.append(RailItem(
                id: "combine", title: "Combine", symbol: .union, help: "Join the selected solids, cut one from the other, or keep what they share",
                menu: [
                    RailItem(id: "union", title: "Union", symbol: .union) { boolean(.union) },
                    RailItem(id: "subtract", title: "Subtract", symbol: .subtract) { boolean(.cut) },
                    RailItem(id: "intersect", title: "Intersect", symbol: .intersect) { boolean(.intersect) },
                ]
            ))
        }
        // Which of a boolean's solids is worked on and which is the tool was
        // a guess, the first made being the base: here is the other way.
        if let base = commands.bases.first {
            let several = commands.bases.count > 1
            items.append(RailItem(
                id: "swapBase", title: "Swap Base", symbol: "arrow.up.arrow.down",
                isEnabled: commands.bases.contains { $0.refusal == nil },
                help: several
                    ? "Work on one of the tools instead, with the base a tool in its place"
                    : base.refusal ?? "Work on \(base.title) instead, with the base as the tool",
                menu: several ? commands.bases.map { base in
                    RailItem(
                        id: "swapBase.\(base.id)", title: base.title, symbol: "cube", isEnabled: base.refusal == nil,
                        help: base.refusal, action: base.take
                    )
                } : [],
                action: base.take
            ))
        }
        // A body picked whole is moved by the gizmo already on it, and so
        // is what stands somewhere of its own, a part, an instance, a
        // primitive or a move. What is moved is a solid: a Move of a part,
        // which is no solid, would not build.
        if solids.count == 1, let solid = solids.first, !session.bodySelection.contains(solid.id),
           solid.movablePlacement == nil, !solid.isPart, session.state(of: solid.id)?.info != nil {
            items.append(RailItem(
                id: "move", title: "Move/Rotate", symbol: "move.3d",
                shortcut: RailShortcut(key: "m"), help: "Adds a move, to drag by its handles or set in the inspector"
            ) {
                edit("Move") { contents in
                    let made = contents.add(.move(Feature.Move(target: solid.id, placement: .identity)), named: "Move")
                    session.selection = [made.id]
                }
            })
        }
        // A sketch is moved where it is, by the gizmo on it, and what is
        // built from it goes with it: no Move is added to the history.
        if session.selection.count == 1, let id = session.selection.first, contents.feature(id)?.isSketch == true {
            let isMoving = session.movingSketch == id
            items.append(RailItem(
                id: "move", title: "Move/Rotate", symbol: "move.3d", shortcut: RailShortcut(key: "m"), isOn: isMoving,
                help: isMoving
                    ? "Put away the sketch's handles"
                    : "Move or turn the sketch by handles on the canvas, and what is built from it with it"
            ) {
                session.movingSketch = isMoving ? nil : id
            })
        }
        // A sketch, and a face picked as well: the sketch put on the face.
        if session.selection.count == 1, let id = session.selection.first, contents.feature(id)?.isSketch == true,
           session.subSelection.count == 1, session.pickedFaceName != nil {
            let refused = session.whyNotOnFace(id)
            items.append(RailItem(
                id: "moveToFace", title: "Move to Face", symbol: "arrow.down.square", isEnabled: refused == nil,
                help: refused ?? "Put the sketch on the face picked, as though drawn there, and have it follow the face"
            ) {
                session.attachSketch(id, action: "Move to Face")
            })
        }
        if let exportSketch = commands.exportSketch {
            items.append(RailItem(
                id: "exportSketch", title: "Export Sketch", symbol: "square.and.arrow.up",
                help: "The sketch's profile, true to size: DXF for a laser, a waterjet or a CAD program, SVG for a cutter or a drawing program",
                menu: SketchExportFormat.allCases.map { format in
                    RailItem(id: "exportSketch." + format.rawValue, title: format.title, symbol: "doc") { exportSketch(format) }
                }
            ))
        }
        // A hole goes on into what is under its body.
        if session.selection.count == 1, let id = session.selection.first, contents.feature(id)?.isHoleFeature == true {
            items.append(RailItem(
                id: "continueHole", title: "Continue Hole", symbol: "arrow.down.to.line",
                help: "Carry the hole on into the next body along it, at the same places, with a size and a depth of its own there"
            ) { session.continueHole(id, in: contents) })
        }
        items += featureToolItems
        if !session.selection.isEmpty {
            let ids = session.selection
            items.append(RailItem(id: "hide", title: "Hide", symbol: "eye.slash", shortcut: RailShortcut(key: "h")) {
                edit("Show or Hide") { toggleShown(ids, in: &$0) }
                session.selection = []
            })
        }
        if !solids.isEmpty, let newDrawing = commands.newDrawing {
            items.append(RailItem(
                id: "newDrawing", title: "Drawing", symbol: "doc.richtext",
                help: "A sheet of standard views of what is selected", action: newDrawing
            ))
        }
        // Export STEP was here; it is in the File menu, and found by name
        // (`exportStepItem`).
        if let isolate = isolateItem { items.append(isolate) }
        if let delete = commands.delete {
            items.append(RailItem(
                id: "delete", title: "Delete", symbol: "trash", shortcut: RailShortcut(key: "delete"),
                isDestructive: true, action: delete
            ))
        }
        return items
    }

    /// Draws the bodies and parts of what is picked alone, one or several:
    /// there while everything picked is in a body or is a part. On while
    /// they are what is drawn alone already, when it is the way back out.
    var isolateItem: RailItem? {
        guard let targets = isolatable else { return nil }
        let isOn = session.isolation?.targets == targets
        let what = targets.count > 1 ? "these" : targets.first?.isPart == true ? "this part" : "this body"
        return RailItem(
            id: "isolate", title: "Isolate", symbol: "scope", shownKeys: ["⌥", "⌘", "I"], isOn: isOn,
            help: isOn
                ? "Show everything again, from where the view was"
                : "Draw \(what) alone, with everything else out of the way, and frame \(targets.count > 1 ? "them" : "it")"
        ) {
            if isOn { session.endIsolation() } else { session.isolate(session.selection, in: contents) }
        }
    }

    /// The selected solid as a STEP file: no tile in the rail, where
    /// Isolate has its place, but still found by name, as in the File menu.
    var exportStepItem: RailItem? {
        guard workbench == .selection, activeSection == nil, let exportStep = modelCommands.exportStep else { return nil }
        return RailItem(
            id: "export", title: "Export STEP", symbol: "square.and.arrow.up",
            help: "The solid as a STEP file, which has its shape and not its decals", action: exportStep
        )
    }

    /// The sidebar section worked in, while it is still there to work in.
    /// Stress's and heat's are worked in exactly while a study of theirs
    /// is open, whatever is picked meanwhile; light's, which has no study
    /// to open, from when a source or a detector is picked until it is
    /// left (StudyMode.swift).
    var activeSection: StudyGroup? {
        if let open = contents.openStudy { return StudyGroup(of: open) }
        guard session.activeSection == .light,
              contents.features.contains(where: { StudyGroup(of: $0) == .light }) else { return nil }
        return .light
    }

    /// What a study's section offers: what adds to the study, and what is
    /// done to what is picked of it. Nothing that builds the model.
    private func studyItems(_ section: StudyGroup) -> [RailItem] {
        let commands = modelCommands
        // The way out first, as in a sketch and on a sheet. A stress study
        // is left by it, its results going off the parts.
        var items = [RailItem(
            id: "done", title: "Done", symbol: "xmark", shownKeys: ["Esc"],
            subtitle: contents.openStudy?.label ?? section.title,
            help: section == .light
                ? "Back to building the model, and its tools"
                : "Leave the study: its results go off the parts, and the model's tools are back"
        ) { leaveStudy(section) }]
        func add(_ primitive: ModelCommands.Primitive, help: String) {
            items.append(RailItem(id: "add." + primitive.rawValue, title: primitive.title, symbol: primitive.symbol, help: help) {
                commands.insert(primitive)
            })
        }
        switch section {
        case .light:
            add(.lightSource, help: "Where light comes from: a point, a beam, or the bar of a laser diode")
            add(.detector, help: "Where the light is caught, and its spot looked at")
            add(.lens, help: "A glass lens with spherical faces, in the light's way")
            add(.cylinderLens, help: "A glass lens curved one way only, which focuses light to a line")
        case .heat:
            add(.heat, help: "Heat the picked faces, or the selected part: a power, a temperature held, or a film")
        case .stress:
            let picked = "Pick faces of a part on the canvas first"
            items.append(RailItem(
                id: "fixture", title: "Fixture", symbol: "pin", isEnabled: commands.fixture != nil,
                help: commands.fixture != nil ? "Hold the picked faces still" : picked
            ) { commands.fixture?() })
            items.append(RailItem(
                id: "load", title: "Load", symbol: "arrow.down", isEnabled: commands.load != nil,
                help: commands.load != nil ? "Push on the picked faces: a force or a pressure" : picked
            ) { commands.load?() })
        }
        if !session.selection.isEmpty {
            let ids = session.selection
            items.append(RailItem(id: "hide", title: "Hide", symbol: "eye.slash", shortcut: RailShortcut(key: "h")) {
                edit("Show or Hide") { toggleShown(ids, in: &$0) }
                session.selection = []
            })
        }
        if let delete = commands.delete {
            items.append(RailItem(
                id: "delete", title: "Delete", symbol: "trash", shortcut: RailShortcut(key: "delete"),
                isDestructive: true, action: delete
            ))
        }
        return items
    }

    /// Pattern, Mirror and Hole, offered with something selected.
    private var featureToolItems: [RailItem] {
        let canPattern = session.canPattern(in: contents)
        let why = "Select features that add to or cut from a solid, a face of one, or a solid"
        // Mirror is one of the pattern tool's kinds once it is in hand, so
        // it starts from the same tile; a click makes the one last used.
        let kinds = [PatternKind.linear, .polar, .scaled].map { kind in
            RailItem(
                id: "pattern." + kind.rawValue, title: kind.title,
                symbol: kind == .linear ? .linearPattern : kind == .polar ? .polarPattern : "arrow.up.left.and.arrow.down.right",
                shortcut: kind == .linear ? RailShortcut(key: "p") : nil, isEnabled: canPattern,
                help: canPattern ? "Repeat what is selected \(kind == .linear ? "in a row" : kind == .polar ? "round an axis" : "growing")" : why
            ) { session.beginPattern(kind, in: contents) }
        } + [RailItem(
            id: "mirror", title: "Mirror", symbol: .mirrored, shortcut: RailShortcut(key: "i"), isEnabled: canPattern,
            help: canPattern ? "Repeat what is selected on the other side of a plane" : why
        ) { session.beginPattern(.mirror, in: contents) }]
        var items = [family("pattern", kinds)]
        if hasDrawnSolids { items.append(holeItem) }
        if contents.features.contains(where: \.isHoleFeature) { items.append(fastenItem) }
        return items
    }

    /// Fasten: a screw in every hole of a Hole feature, with washers and a nut.
    private var fastenItem: RailItem {
        RailItem(
            id: "fasten", title: "Fasten", symbol: "screwdriver", shortcut: RailShortcut(key: "f"),
            help: "Put a screw in every hole of a Hole feature, the size the holes are for: a socket head cap screw unless another head is chosen, with washers under it and, through holes not threaded, a nut"
        ) { session.beginFasteners(in: contents) }
    }

    /// Hole: placed by clicking a flat face.
    private var holeItem: RailItem {
        RailItem(
            id: "hole", title: "Hole", symbol: .hole, shortcut: RailShortcut(key: "o"),
            help: "Drill standard holes where a flat face is clicked, or at the circles of a selected sketch, whatever their size: tapped or clearance, counterbored or countersunk"
        ) { session.beginHoles(in: contents) }
    }

    /// The Polygon tool with as many sides as each of its choices, and the
    /// Slot, on one tile. The hexagon is `tool.polygon`, as it was when it
    /// was the only one; the key is the one's last taken up.
    private func polygonItem(_ editing: SketchSession, key: String?, slot: RailItem) -> RailItem {
        func id(_ sides: Int) -> String { sides == 6 ? "tool.polygon" : "tool.polygon.\(sides)" }
        let remembered = session.railChoices["family.polygon"]
        let keyed = SketchTool.polygonSides.first { id($0) == remembered } ?? editing.polygonSides
        let polygons = SketchTool.polygonSides.map { sides in
            RailItem(
                id: id(sides), title: SketchTool.polygonTitle(sides), symbol: SketchTool.polygonSymbol(sides),
                shortcut: sides == keyed ? key.map { RailShortcut(key: $0) } : nil,
                isOn: editing.tool == .polygon && editing.polygonSides == sides,
                help: "A regular \(SketchTool.polygonTitle(sides).lowercased()) from its middle to a corner"
            ) {
                session.editing?.polygonSides = sides
                session.editing?.tool = .polygon
            }
        }
        let current: String? = switch editing.tool {
        case .polygon: id(editing.polygonSides)
        case .slot: slot.id
        default: nil
        }
        var tile = family("family.polygon", polygons + [slot], current: current)
        // Not every choice of sides by name: the two kinds of thing it draws.
        tile.subtitle = "Polygon · Slot"
        return tile
    }

    private var sketchItems: [RailItem] {
        guard let editing = session.editing else { return [] }
        let keys: [SketchTool: String] = [
            .line: "l", .polyline: "p", .rectangle: "r", .centerRectangle: "e", .circle: "c", .arc: "a",
            .spline: "s", .polygon: "g", .trim: "t", .offset: "o", .fillet: "f", .chamfer: "m",
        ]
        func tool(_ tool: SketchTool, short: String? = nil) -> RailItem {
            RailItem(
                id: "tool." + tool.rawValue, title: tool.title, shortTitle: short, symbol: tool.symbol,
                shortcut: keys[tool].map { RailShortcut(key: $0) }, isOn: editing.tool == tool
            ) { session.editing?.tool = tool }
        }
        /// Near-twins on one tile, showing the one in hand or last used:
        /// nothing about where a shape is to go says which was meant.
        func tools(_ id: String, _ members: [(SketchTool, String?)]) -> RailItem {
            let current = members.map(\.0).contains(editing.tool) ? "tool." + editing.tool.rawValue : nil
            return family(id, members.map { tool($0.0, short: $0.1) }, current: current)
        }
        let status = editing.geometry.isEmpty ? "Empty" : editing.solver.map { SolverStatus.describe($0).0 }
        var items = [
            // The sketch's name and how constrained it is go with the way
            // out of it, under its name.
            RailItem(
                id: "exit", title: "Exit Sketching", symbol: "xmark",
                subtitle: [editing.label, status].compactMap { $0 }.joined(separator: " · "),
                help: "Leave \(editing.label) as it is"
            ) {
                session.exitSketch()
            },
            tool(.select),
            tools("family.line", [(.line, nil), (.polyline, nil)]),
            tools("family.rectangle", [(.rectangle, "Corner"), (.centerRectangle, "Center")]),
            tools("family.circle", [(.circle, nil), (.ellipse, nil)]),
            tool(.arc),
            polygonItem(editing, key: keys[.polygon], slot: tool(.slot)),
            tool(.spline),
            tool(.point),
            constructionItem(editing),
            dimensionItem(editing),
            tools("family.fillet", [(.fillet, nil), (.chamfer, nil)]),
            tools("family.trim", [(.trim, nil), (.erase, nil)]),
            tool(.offset),
            tool(.project),
        ]
        // Mirror, Linear Pattern and Circular Pattern on one tile: a click
        // makes the one last used, and the rest are in its menu.
        let shown = editing.patternEdit?.kind ?? session.sketchPatternKind
        items.append(RailItem(
            id: "pattern", title: shown.title, symbol: shown.symbol,
            shortcut: RailShortcut(key: shown.key),
            subtitle: SketchPatternKind.allCases.map(\.shortTitle).joined(separator: " · "), isOn: editing.patternEdit != nil,
            help: shown.help + ". Right-click or hold for the others.",
            menu: SketchPatternKind.allCases.map { kind in
                RailItem(
                    id: "pattern." + kind.rawValue, title: kind.title, symbol: kind.symbol,
                    shortcut: RailShortcut(key: kind.key), isOn: editing.patternEdit?.kind == kind, help: kind.help
                ) { session.beginSketchPattern(kind) }
            },
            isSplit: true
        ) { session.beginSketchPattern(shown) })
        let deletable = editing.patternEdit == nil && (!editing.deletableGeometry.isEmpty || !editing.pickedConstraints.isEmpty)
        items.append(RailItem(
            id: "delete", title: "Delete", symbol: "trash", shortcut: RailShortcut(key: "delete"),
            isEnabled: deletable, isDestructive: true
        ) { session.deleteSketchSelection() })
        return items
    }

    /// Construction: with pieces selected, turns them to construction or
    /// back; with none, turns every drawing tool to drawing construction
    /// until pressed again. Beside the tools it changes, Q.
    private func constructionItem(_ editing: SketchSession) -> RailItem {
        // What is selected, when there is a selection to change;
        // otherwise what the tools draw.
        let pieces = editing.tool == .select ? editing.deletableGeometry : []
        let isOn = pieces.isEmpty
            ? editing.drawsConstruction
            : pieces.allSatisfy { editing.geometry.piece(at: $0)?.isConstruction == true }
        return RailItem(
            id: "construction", title: "Construction", symbol: "square.dashed",
            shortcut: RailShortcut(key: "q"),
            subtitle: pieces.isEmpty ? (isOn ? "Drawing" : "Off") : (isOn ? "Selected" : "Off"), isOn: isOn,
            help: pieces.isEmpty
                ? (isOn ? "The tools draw construction geometry, which guides the sketch and is not part of its profile. Press to draw the profile again."
                    : "Draw construction geometry with every tool: lines and curves that guide the sketch and are not part of its profile")
                : (isOn ? "Make the selected construction part of the profile again" : "Make the selected pieces construction geometry, which guides the sketch and is not part of its profile")
        ) { session.toggleConstruction() }
    }

    /// Dimension: the kind that what is clicked calls for, and in its menu
    /// any kind on purpose, and Lock. D takes it up; ⇧D, which was
    /// Distance's, still does.
    private func dimensionItem(_ editing: SketchSession) -> RailItem {
        let isInHand = editing.tool == .dimension
        let asked = isInHand ? editing.dimensionKind : nil
        let selected = editing.patternEdit == nil ? editing.selected : []
        let possible = Set(SketchConstraintRules.dimensionChoices(for: selected, in: editing.geometry).map(\.command))
        let applicable = editing.patternEdit == nil ? editing.applicableConstraints : []
        let lockRefusal = applicable.contains(.lock) ? editing.refusal(of: .lock) : nil
        let smart = RailItem(
            id: "dimension.smart", title: "Smart Dimension", symbol: SketchTool.dimension.symbol,
            shortcut: RailShortcut(key: "d"), isOn: isInHand && asked == nil,
            help: "The kind that what is clicked calls for"
        ) { session.takeUpDimension() }
        let kinds = SketchConstraintRules.dimensionKinds.enumerated().map { index, command in
            let usable = selected.isEmpty || possible.contains(command)
            return RailItem(
                id: "dimension." + command.rawValue, title: command.title, symbol: command.dimensionSymbol,
                isOn: asked == command, isEnabled: editing.patternEdit == nil && usable,
                help: usable
                    ? (selected.isEmpty ? "The next dimension is to be a \(command.title.lowercased())" : command.title)
                    : "What is selected cannot take a \(command.title.lowercased())",
                startsGroup: index == 0
            ) { session.takeUpDimension(command) }
        }
        let lock = RailItem(
            id: "constraint.lock", title: "Lock Point", symbol: "lock", shortcut: RailShortcut(key: "l", shift: true),
            isEnabled: applicable.contains(.lock) && lockRefusal == nil,
            help: lockRefusal ?? "Hold the selected point where it is, by its distances across and up from the origin",
            startsGroup: true
        ) { session.constrain(.lock) }
        return RailItem(
            id: "tool.dimension", title: "Dimension", symbol: asked?.dimensionSymbol ?? SketchTool.dimension.symbol,
            shortcut: RailShortcut(key: "d"), otherShortcuts: [RailShortcut(key: "d", shift: true)],
            subtitle: asked.map { "\($0.title), once" } ?? "Smart", isOn: isInHand,
            isEnabled: editing.patternEdit == nil,
            help: "Dimension (D): picks the kind from what you click. Right-click or hold for a particular kind.",
            menu: [smart] + kinds + [lock], isSplit: true
        ) { session.takeUpDimension() }
    }

    /// Switches at the foot of the left rail.
    var railFooter: [RailItem] {
        switch workbench {
        case .tool, .planePick:
            return []
        case .drawing:
            // Automatic was here; it is beside Dimension, in the rail itself.
            return []
        case .sketch, .idle, .selection, .render:
            // Section View was here; it is a way of looking at the model,
            // and is with the rest of those on the right (`sectionItem`).
            return []
        }
    }

    /// Cuts the model open to look inside it: with the other ways of
    /// looking at it, on the right. In a sketch it is the cut at the
    /// sketch's plane, which keeps what is in front from hiding the sketch.
    var sectionItem: RailItem {
        if session.editing != nil {
            return RailItem(
                id: "section", title: "Section View", symbol: .section,
                shownKeys: ["⇧", "⌘", "X"], subtitle: session.cutsAtSketch ? "On" : "Off", isOn: session.cutsAtSketch,
                help: "Cut the model open at the sketch's plane, so that what is in front of it does not hide the sketch"
            ) { session.toggleSection() }
        }
        let isSectioned = session.sectionAtRest != nil
        return RailItem(
            id: "section", title: "Section View", symbol: .section,
            shownKeys: ["⇧", "⌘", "X"], subtitle: isSectioned ? "On" : "Off", isOn: isSectioned,
            help: "Cut the model open on a plane, to look inside it"
        ) { session.toggleSection() }
    }

    /// What of the parts is at the worst end of what the stress study that
    /// is open colors them by, drawn solid inside them, the parts
    /// see-through; or, off, that much of them ringed. Beside the study,
    /// while one is open. How much of them is the study's `highest`, set
    /// on the legend or in the Inspector.
    var isosurfaceItem: RailItem? {
        guard let study = contents.openStressStudy, case let .structural(.study(settings)) = study.kind else { return nil }
        let id = study.id, isOn = settings.isosurface
        let share = StructuralReport.share(settings.highest)
        return RailItem(
            id: "isosurface", title: "Isosurface", symbol: "cube.transparent",
            subtitle: isOn ? share : "Off", isOn: isOn,
            help: isOn
                ? "The parts are see-through, with the \(share) of them at the worst end of the colors solid inside. Click to ring that much of them instead."
                : "Draw the parts see-through, with the \(share) of them at the worst end of the colors solid inside: bounded by the surface where that begins and by the parts' own faces beyond it. The slider on the legend sets how much."
        ) {
            edit(isOn ? "Hide Isosurface" : "Show Isosurface") { contents in
                guard let index = contents.features.firstIndex(where: { $0.id == id }),
                      case var .structural(.study(changed)) = contents.features[index].kind else { return }
                changed.isosurface = !isOn
                contents.features[index].kind = .structural(.study(changed))
            }
        }
    }

    /// Playing a study of how the parts move, or holding it still, while
    /// one that plays is open: a mode swung to and fro, a shock or a drop
    /// played over and over. Stopped, the parts play on to where they are
    /// drawn still, moved the most, and hold there (`PartMotion.rest`);
    /// started, they play from there. The study's Swing or Play.
    var animateItem: RailItem? {
        guard let study = contents.openStressStudy, case let .structural(.study(settings)) = study.kind,
              settings.analysis == .modes || settings.analysis == .drop
              || settings.analysis == .shock && settings.spectrum.count < 2
        else { return nil }
        let id = study.id, isOn = settings.animates, blocked = settings.isosurface
        let still = settings.analysis == .modes ? "swung full out"
            : settings.time == nil ? "at the moment of the most stress" : "at the moment picked"
        return RailItem(
            id: "animate", title: "Animate", symbol: "film",
            subtitle: blocked ? "Not with Isosurface" : isOn ? "Playing" : "Paused", isOn: isOn && !blocked,
            isEnabled: !blocked,
            help: blocked ? "The parts do not play while the isosurface is shown"
                : isOn ? "The parts play over and over. Click to pause them where they are moved the most, \(still)."
                : "The parts are held where they are moved the most, \(still). Click to play them over and over."
        ) {
            edit(isOn ? "Pause Animation" : "Animate") { contents in
                guard let index = contents.features.firstIndex(where: { $0.id == id }),
                      case var .structural(.study(changed)) = contents.features[index].kind else { return }
                changed.animates = !isOn
                contents.features[index].kind = .structural(.study(changed))
            }
        }
    }

    /// The stress study that is open, with its results on the parts: with
    /// the other ways of looking at the model, while one is, and a click
    /// leaves it. A study is opened by its row in the sidebar
    /// (StudyMode.swift).
    var stressItem: RailItem? {
        guard let study = contents.openStressStudy else { return nil }
        let title = study.analysisTitle
        return RailItem(
            id: "stress", title: title == "Random Vibration" ? "Vibration" : title, symbol: ModelCommands.Primitive.structuralStudy.symbol,
            subtitle: "Shown", isOn: true,
            help: "The \(title.lowercased()) study's results are on the parts. Click to leave the study."
        ) { closeStudy() }
    }

    /// Solving the studies, or not: beside the study that is open, and how
    /// far its solving has got, in place of the inspector's spinner and the
    /// ring over the canvas. Paused, nothing is solved (StudySolver.swift).
    /// The ring fills as the open study is solved, and turns while the
    /// history is built before that, where a build solves it.
    var solveItem: RailItem? {
        guard let study = contents.openStudy else { return nil }
        let session = session
        let isSolving = session.solvesStudies
        let isUnsolved = session.isUnsolved(study.id)
        // Which study is being solved, where it is another: the one open is
        // solved first, so this one is up to date, or is about to be.
        let other = session.solvingStudy.flatMap { $0 == study.id ? nil : contents.feature($0)?.label }
        let subtitle = if session.solvingStudy == study.id, isSolving {
            "Solving"
        } else if isSolving {
            isUnsolved ? other.map { "Waiting on \($0)" } ?? "Waiting" : other.map { "Solving \($0)" } ?? "Up to Date"
        } else {
            isUnsolved ? "Out of Date" : "Paused"
        }
        return RailItem(
            id: "solve", title: isSolving ? "Pause" : "Solve", symbol: isSolving ? "pause.fill" : "play.fill",
            subtitle: subtitle, isOn: isSolving,
            help: isSolving
                ? "Solving the studies as the model changes: the open one first, the rest quietly. Click to pause."
                : "Solving is paused: what is shown was solved for the parts as they are, or nothing is. Click to solve the studies as the model changes.",
            progress: RailProgressSource {
                if session.solveTileSaysBuilding {
                    // Not for a build over before a ring could be read.
                    return session.isBuildingAwhile ? session.studyProgress.map(RailProgress.share) ?? .busy : nil
                }
                guard session.solvingStudy == study.id, session.solvesStudies else { return nil }
                return session.studyProgress.map(RailProgress.share) ?? .busy
            }
        ) { session.solvesStudies.toggle() }
    }

    /// The heat study's tile, as the stress study's is: it opens the study,
    /// with its temperatures on the parts, or leaves it. Only while a heat
    /// study is picked, in the sidebar say, or open, so that it can be left.
    var heatItem: RailItem? {
        let open = contents.openStudy.flatMap { $0.isHeatStudy ? $0 : nil }
        let picked = session.selection.count == 1
            ? contents.feature(session.selection.first).flatMap { $0.isHeatStudy ? $0 : nil } : nil
        guard let study = picked ?? open else { return nil }
        let id = study.id, isShown = contents.openStudy?.id == id
        return RailItem(
            id: "heat", title: "Heat", symbol: ModelCommands.Primitive.thermalStudy.symbol,
            subtitle: isShown ? "Shown" : "Hidden", isOn: isShown,
            help: "Open the heat study, with its temperatures on the parts, or leave it."
        ) { if isShown { closeStudy() } else { openStudy(id) } }
    }

    // MARK: The right rail

    /// A sketch's constraints, each offered when what is selected can take it.
    /// The dimensions are the Dimension tool's, on the left.
    var constraintItems: [RailItem] {
        guard let editing = session.editing, session.planePick == nil else { return [] }
        // Nothing to constrain while a mirror or a pattern is being set up:
        // what is selected then is what it repeats.
        let applicable = editing.patternEdit == nil ? editing.applicableConstraints : []
        func item(_ command: SketchConstraintCommand, _ symbol: Symbol, _ key: String?) -> RailItem {
            let refusal = applicable.contains(command) ? editing.refusal(of: command) : nil
            return RailItem(
                id: "constraint." + command.rawValue, title: command.title, symbol: symbol,
                shortcut: key.map { RailShortcut(key: $0, shift: true) },
                isEnabled: applicable.contains(command) && refusal == nil,
                help: refusal ?? (applicable.contains(command) ? command.title : "Select what it should hold between")
            ) { session.constrain(command) }
        }
        // Coincident and Point on Object are never both offered: two points
        // or more are one, a point and a curve the other. One tile, named
        // for whichever the selection takes.
        let coincident = item(.coincident, "smallcircle.filled.circle", nil)
        let onObject = item(.pointOnObject, "point.topleft.down.to.point.bottomright.curvepath", nil)
        var join = onObject.isEnabled ? onObject : coincident
        join.id = "constraint.join"
        join.shortcut = RailShortcut(key: "n", shift: true)
        join.isEnabled = coincident.isEnabled || onObject.isEnabled
        join.help = join.isEnabled ? join.title + ". Right-click or hold for Coincident or Point on Object."
            : coincident.help == onObject.help ? coincident.help : (applicable.contains(.coincident) ? coincident.help : onObject.help)
        join.menu = [coincident, onObject]
        join.isSplit = true
        // Horizontal and Vertical: one tile, each line made whichever its
        // slope is nearer; ⇧H and ⇧V still force each.
        let horizontal = item(.horizontal, "arrow.left.and.right", "h")
        let vertical = item(.vertical, "arrow.up.and.down", "v")
        let squaring = applicable.contains(.horizontal)
            ? Result { try SketchConstraintRules.squaringSpecs(for: editing.selected, in: editing.geometry, constraints: editing.constraints) }
            : nil
        let squaringRefusal: String? = switch squaring {
        case .failure(let error)?: error.localizedDescription
        case nil: horizontal.help
        case .success: editing.refusal(of: .horizontal)
        }
        let level = RailItem(
            id: "constraint.levelOrPlumb",
            title: SketchConstraintRules.squaringTitle(for: editing.selected, in: editing.geometry, constraints: editing.constraints),
            symbol: "arrow.up.and.down.and.arrow.left.and.right",
            subtitle: "By slope",
            isEnabled: squaringRefusal == nil || horizontal.isEnabled || vertical.isEnabled,
            help: (squaringRefusal ?? "Make each selected line level or plumb, whichever it is nearer")
                + ". Right-click or hold for Horizontal or Vertical.",
            menu: [horizontal, vertical], isSplit: true
        ) { session.squareSelection() }
        return [
            // How constrained the sketch is, at the head of what
            // constrains it.
            statusItem(editing),
            join,
            level,
            item(.parallel, "equal", "a"),
            item(.perpendicular, .perpendicular, "p"),
            item(.tangent, .tangent, "t"),
            item(.equal, "equal.square", "e"),
            item(.symmetric, "arrow.left.and.right.righttriangle.left.righttriangle.right", "s"),
            item(.equation, "function", nil),
        ]
    }

    /// How constrained the sketch is, in the solver's colors. When the
    /// solver flags constraints — ones that conflict, take no freedom away
    /// or are malformed — a click picks them all, for Delete to take out
    /// and the inspector's list to show lit; a second click lets them go.
    private func statusItem(_ editing: SketchSession) -> RailItem {
        guard let solver = editing.solver, !editing.geometry.isEmpty else {
            return RailItem(
                id: "sketch.status", title: "Empty", symbol: "circle.dashed", help: "Nothing is drawn yet to constrain"
            )
        }
        let (words, color) = SolverStatus.describe(solver)
        let symbol: Symbol = switch solver.status {
        case .fullyConstrained: "checkmark.circle.fill"
        case .underConstrained: "circle.dashed"
        case .redundant: "exclamationmark.circle.fill"
        case .overConstrained, .conflicting, .malformed: "exclamationmark.triangle.fill"
        }
        let flagged = editing.flaggedConstraints
        let help: String = switch solver.status {
        case .fullyConstrained: "Nothing in the sketch can move"
        case .underConstrained: "Dimensions and constraints fix what can still move"
        default: flagged.isEmpty
            ? "The solver names no constraint for it"
            : SolverStatus.detail(solver) + "\nA click picks them all, for Delete to take out"
        }
        return RailItem(
            id: "sketch.status", title: words, symbol: symbol,
            subtitle: flagged.isEmpty ? nil : flagged.count == 1 ? "1 to pick" : "\(flagged.count) to pick",
            isOn: !flagged.isEmpty && editing.pickedConstraints.map(\.id) == flagged.map(\.id),
            tint: color == .primary ? nil : color,
            help: help
        ) { session.editing?.pickFlagged() }
    }

    /// How the model is looked at.
    var viewItems: [RailItem] {
        // A sheet is looked at one way, and a render's picture as the
        // render says: there is nothing on the right for them.
        if workbench == .drawing || workbench == .render { return [] }
        let viewpoint = session.look
        let isPerspective = viewpoint.projection == .perspective
        // In a sketch, a way back to looking straight at it, and how dim
        // the rest of the model is behind it.
        let square = session.editing == nil ? [] : [
            RailItem(
                id: "sketch.square", title: "Face Sketch", symbol: "viewfinder",
                help: "Look straight at the sketch again"
            ) { session.squareToSketch() },
            RailItem(
                id: "sketch.dim", title: "Dim Model", symbol: "circle.lefthalf.filled", subtitle: "Behind the sketch",
                help: "How dim the rest of the model is behind the sketch",
                panel: { AnyView(SketchDimmingControl()) }
            ),
        ]
        // While the gizmo is up, the sizes of the steps its handles go by.
        let steps = session.editing != nil || session.placementGizmo(in: contents) == nil ? [] : [
            RailItem(
                id: "gizmo.steps", title: "Drag Steps", symbol: "lines.measurement.horizontal", subtitle: "Of the handles",
                help: "How far the handles slide and turn at a time. Hold Option to move freely.",
                panel: { AnyView(GizmoStepsControl()) }
            ),
        ]
        let fitSelection = session.fitSelection
        return square + steps + [
            // A click turns to the home view and frames the model, in one
            // glide; held, the home view is chosen from the standard ones,
            // and the fits that leave the view turned as it is. In a sketch
            // it frames the sketch as it is seen (`goHome(to:)`).
            RailItem(
                id: "home", title: "Home", symbol: "house",
                subtitle: session.editing == nil ? homeView.title : "The sketch",
                help: session.editing == nil
                    ? "Turn to the home view, \(homeView.title), and frame the whole model. Right-click or hold to choose the home view, or to fit without turning."
                    : "Frame the sketch. Right-click or hold to choose the home view, or for Fit All and Fit Selection.",
                menu: [
                    RailItem(
                        id: "fit.all", title: "Fit All", symbol: "arrow.up.left.and.arrow.down.right",
                        shownKeys: ["⇧", "⌘", "F"]
                    ) { Motion.eased { session.fitAll() } },
                    RailItem(
                        id: "fit.selection", title: "Fit Selection", symbol: "viewfinder.rectangular",
                        shownKeys: ["⌥", "⌘", "F"], isEnabled: fitSelection != nil
                    ) { Motion.eased { fitSelection?() } },
                ] + ViewPreset.allCases.enumerated().map { index, preset in
                    RailItem(
                        id: "home." + preset.rawValue, title: preset.title, symbol: preset.symbol,
                        isOn: homeView == preset, startsGroup: index == 0
                    ) {
                        homeView = preset
                        session.goHome(to: preset)
                    }
                },
                isSplit: true
            ) {
                session.goHome(to: homeView)
            },
            // How it is drawn, all in one list: the shader, what it draws
            // besides, color by finish, and the projection.
            RailItem(
                id: "display", title: "Display", symbol: viewpoint.drawStyle.symbol,
                subtitle: "\(viewpoint.drawStyle.title) · \(isPerspective ? "Perspective" : "Orthographic")",
                help: "How the model is drawn: the shader, edges, finishes and the projection",
                menu: Viewpoint.DrawStyle.allCases.map { style in
                    RailItem(
                        id: "display." + style.rawValue, title: style.title, symbol: style.symbol,
                        isOn: viewpoint.drawStyle == style
                    ) {
                        session.viewpoint.drawStyle = style
                    }
                } + (viewpoint.drawStyle.choosesEdges ? [
                    RailItem(
                        id: "display.edges", title: "Edges", symbol: "square", isOn: viewpoint.lines.edges,
                        startsGroup: true
                    ) { session.viewpoint.lines.edges.toggle() },
                ] : []) + (viewpoint.drawStyle.choosesHiddenEdges ? [
                    RailItem(
                        id: "display.hidden", title: "Hidden Edges", symbol: "square.dashed",
                        isOn: viewpoint.lines.edges && viewpoint.lines.hiddenEdges, isEnabled: viewpoint.lines.edges,
                        startsGroup: !viewpoint.drawStyle.choosesEdges
                    ) { session.viewpoint.lines.hiddenEdges.toggle() },
                ] : []) + (viewpoint.drawStyle.choosesSketches ? [
                    RailItem(
                        id: "display.sketches", title: "Sketches", symbol: .sketch, isOn: viewpoint.lines.sketches
                    ) { session.viewpoint.lines.sketches.toggle() },
                ] : []) + (viewpoint.drawStyle == .visualized && LiveRayTracer.isAvailable ? [
                    RailItem(
                        id: "display.rays", title: "Ray Tracing", symbol: "rays", isOn: tracesRays,
                        help: "Reflections and shadows followed ray by ray as the view is worked in"
                    ) { tracesRays.toggle() },
                ] : []) + (viewpoint.drawStyle == .visualized ? CanvasLighting.allCases.map { choice in
                    RailItem(
                        id: "display.lighting." + choice.rawValue, title: choice.title + " Lighting",
                        symbol: Symbol(stringLiteral: choice.symbolName), isOn: lighting == choice,
                        startsGroup: choice == .studio
                    ) { lighting = choice }
                } + [
                    RailItem(
                        id: "display.lighting.turnsModel", title: "Turn Model in Fixed Lighting", symbol: "rotate.3d",
                        isOn: lightingTurnsModel,
                        help: "The lights stay where the eye is, and turning the view turns the model under them as on a turntable"
                    ) { lightingTurnsModel.toggle() },
                ] : []) + (viewpoint.drawStyle == .visualized ? [
                    RailItem(
                        id: "display.floor", title: "Floor", symbol: "square.bottomthird.inset.filled", isOn: showsFloor,
                        help: "The floor the model stands on, which is not drawn while the view is from under it",
                        startsGroup: true
                    ) { showsFloor.toggle() },
                ] : []) + [
                    RailItem(
                        id: "display.grid", title: "Grid", symbol: "grid",
                        isOn: viewpoint.drawStyle == .visualized ? gridInVisualized : gridElsewhere,
                        help: "The grid under the model, which follows the zoom as a sketch's does",
                        startsGroup: viewpoint.drawStyle != .visualized
                    ) {
                        if viewpoint.drawStyle == .visualized { gridInVisualized.toggle() } else { gridElsewhere.toggle() }
                    },
                ] + (viewpoint.drawStyle.choosesDecals ? [
                    RailItem(
                        id: "display.decals", title: "Decals", symbol: .decal, isOn: viewpoint.lines.decals
                    ) { session.viewpoint.lines.decals.toggle() },
                ] : []) + [
                    RailItem(
                        id: "finishes", title: "Color by Finish", symbol: "sparkles", isOn: viewpoint.showsFinishes,
                        help: "Color each face by how it is finished", startsGroup: true
                    ) { session.viewpoint.showsFinishes.toggle() },
                    RailItem(
                        id: "projection.perspective", title: "Perspective", symbol: "perspective", isOn: isPerspective,
                        startsGroup: true
                    ) { session.viewpoint.projection = .perspective },
                    RailItem(
                        id: "projection.orthographic", title: "Orthographic", symbol: "square.split.diagonal.2x2",
                        isOn: !isPerspective
                    ) { session.viewpoint.projection = .orthographic },
                ]
            ),
        ] + (workbench == .tool || workbench == .planePick ? [] : [sectionItem])
            + ((workbench == .idle || workbench == .selection) && !session.model.parts.isEmpty ? [rulerItem] : [])
            + (erasesModel ? [eraserItem] : [])
            + partsItems
            // Render was here: a render is a thing the document keeps now,
            // added from the sidebar's + and listed under Renders. So was
            // the inspector, which the toolbar's own buttons show and hide.
            + [heatItem, stressItem, isosurfaceItem, animateItem, solveItem].compactMap { $0 }
    }

    /// Whether a part pressed is dragged, and whether it lines up with
    /// what it is near as it goes: on the right rail after the ways of
    /// looking, in its run of tiles. Not in a sketch, whose own pieces are
    /// dragged, nor on a sheet or a render, where nothing is.
    var partsItems: [RailItem] {
        if workbench == .drawing || workbench == .render || session.editing != nil { return [] }
        return [
            RailItem(
                id: "parts.drag", title: "Drag Parts", symbol: "hand.draw", subtitle: session.dragsParts ? "On" : "Off",
                isOn: session.dragsParts,
                help: session.dragsParts
                    ? "Press a part and move the pointer to drag it. Click so that a press only picks a part."
                    : "Parts are not dragged: a press only picks one. Click to drag parts again.",
                startsGroup: true
            ) { session.dragsParts.toggle() },
            RailItem(
                id: "parts.snap", title: "Snap", symbol: "rectangle.connected.to.line.below",
                subtitle: session.snapsParts ? "On" : "Off", isOn: session.snapsParts, isEnabled: session.dragsParts,
                help: session.snapsParts
                    ? "A dragged part lines up with what it is near and lies on the faces it comes to. Hold Command to drag it freely once; click to always."
                    : "A dragged part goes wherever it is dragged; its mates still hold it. Click to line parts up again."
            ) { session.snapsParts.toggle() },
        ]
    }

    /// Showing and hiding the inspector: no tile on the right, where it
    /// said over again what the toolbar's buttons do, but still found by
    /// name.
    var inspectorItem: RailItem {
        RailItem(
            id: "inspector", title: "Inspector", symbol: "sidebar.trailing", isOn: showsInspector,
            help: workbench == .render ? "The render's view, style and size"
                : workbench == .drawing ? "The sheet, its views and its notes" : "The selected feature's numbers"
        ) { showsInspector.toggle() }
    }

    /// Everything that can be run by name or by key just now.
    var allCommands: [RailItem] {
        (railItems + deselectCommand + railFooter + constraintItems + viewItems + [inspectorItem] + [exportStepItem].compactMap { $0 })
            .flatMap(\.commands)
    }

    // MARK: The hint

    /// What the tool in hand expects, as a card over the canvas: what the
    /// scenarios' pictures of the canvas draw. The window shows it at the
    /// top of the inspector instead while that is up beside the canvas
    /// (`canvasHint`, `inspectorHint`).
    @ViewBuilder
    var hint: some View {
        if let card = hintCard { card }
    }

    /// The hint as the canvas shows it: none while it is at the top of the
    /// inspector. Read in a body of its own (`HintSlot`), so that what
    /// changes it, every edit of a sketch among them, draws only it again.
    @ViewBuilder
    var canvasHint: some View {
        if !hintIsInInspector {
            HintSlot(source: HintSource { hintCard })
        }
    }

    /// The hint for the top of the inspector, while it is there and not
    /// over the canvas: what `InspectorHint` shows first in the inspector.
    var inspectorHint: HintSource? {
        hintIsInInspector ? HintSource { hintCard } : nil
    }

    /// What the tool in hand expects; nil when there is nothing to say.
    var hintCard: HintCard? {
        if erasesModel {
            return HintCard(symbol: SketchTool.erase.symbol, text: "The eraser: touch a face to delete the feature that made it, or a sketch.")
        }
        if let pick = session.referencePick {
            // An iPhone has no Return or Escape, and the inspector's button
            // that ends the picking is away while the model is picked on.
            if isPhone {
                return HintCard(
                    symbol: "scope", text: pick.prompt + (session.referenceRollBackNote ?? ""), failure: session.referenceRefusal,
                    button: (pick.isMany ? "Done" : "Cancel", { session.endReferencePick() })
                )
            }
            return HintCard(
                symbol: "scope",
                text: pick.prompt + (pick.isMany ? " Return or Escape when they are all picked." : " Escape leaves it as it is.")
                    + (session.referenceRollBackNote ?? ""),
                failure: session.referenceRefusal
            )
        }
        return toolHintCard
    }

    /// What the tool in hand expects.
    private var toolHintCard: HintCard? {
        switch workbench {
        case .tool:
            if let pattern = session.patternTool {
                return HintCard(symbol: pattern.symbol, text: pattern.prompt, failure: session.patternFailure ?? session.status)
            } else if let fasteners = session.fastenerTool {
                return HintCard(symbol: "screwdriver", text: fasteners.prompt, failure: session.fastenerFailure ?? session.status)
            } else if let holes = session.holeTool {
                return HintCard(
                    symbol: .hole,
                    text: holes.driving.map { driving in
                        if let continuing = driving.continuing {
                            return holes.target == nil
                                ? "Click the solid \(continuing.label) goes on into."
                                : "\(continuing.label) goes on into this body, at the same places. Click another solid to drill it instead. Return finishes."
                        }
                        return holes.target == nil
                            ? "Click the solid the holes at \(driving.label)'s circles go into."
                            : "Holes at \(driving.label)'s circles, whatever their size, and its points. Click another solid to drill it instead. Return finishes."
                    } ?? (holes.isEmpty
                        ? "Click a flat face where a hole goes."
                        : "Click again on the face for another hole. Return finishes."),
                    failure: session.holeFailure ?? session.status
                )
            } else {
                return HintCard(
                    symbol: .pad,
                    text: "Drag the arrow to pull the sketch into a solid, or type a distance. Click a region to pull it alone; Shift-click for more. Return finishes.",
                    failure: session.toolFailure
                )
            }
        case .planePick:
            return HintCard(symbol: .sketch, text: "Select a plane or a flat face to sketch on.")
        case .sketch:
            return session.editing.flatMap { HintCard.sketch($0, failure: session.sketchFailure) }
        case .selection:
            guard session.extrudable(in: contents) != nil else { return nil }
            return HintCard(
                symbol: .pad,
                text: session.chosenRegions.isEmpty
                    ? "Extrude pulls this sketch into a solid; Revolve turns it. Click a region to use it alone; Shift-click for more."
                    : "Extrude or Revolve uses the regions picked. Shift-click to add or take off; click beside them for all."
            )
        case .idle, .render:
            return nil
        case .drawing:
            if session.picksProjections {
                return HintCard(symbol: "square.grid.3x3", text: "Add the views to draw, or take one off; the arrows about Front turn the part. Return or Esc when the sheet has what it needs.")
            } else if session.sectioning {
                return HintCard(symbol: .section, text: session.sectionPrompt)
            } else if session.detailing {
                return HintCard(symbol: "plus.magnifyingglass", text: session.detailPrompt)
            } else if session.measuring {
                return HintCard(
                    symbol: SketchTool.dimension.symbol,
                    text: session.measured.isEmpty
                        ? "Click an edge or a circle to dimension it."
                        : session.measured.count == 1
                        ? "Click beside it to set its dimension down, or click a second edge to dimension between the two."
                        : "Click where the dimension goes: above or below for across, beside for up, between for straight."
                )
            }
            // How a sheet's views and dimensions are moved is a tip, said
            // once (`DrawingTip`), and no card that is always there.
            return nil
        }
    }

    // MARK: Keys

    /// Escape, one step at a time: the tool in hand, the plane being
    /// chosen, a shape half drawn, the selection, and only then the sketch.
    func stepBack() -> Bool {
        // A reference being picked for the inspector is left as it is.
        if session.referencePick != nil {
            session.endReferencePick()
            return true
        }
        if session.putBackHeld() { return true }
        if erasesModel {
            session.erases = false
            return true
        }
        if session.ruler != nil, workbench == .selection || workbench == .idle {
            session.rulerEscape()
            return true
        }
        // A build said to be under way is stopped, before anything picked
        // is let go or anything is left; a tool, a plane being chosen or a
        // sketch being drawn is in hand, and is stepped back from first.
        switch workbench {
        case .tool, .planePick, .sketch: break
        default: if session.stopBuild() { return true }
        }
        switch workbench {
        case .tool:
            session.cancelAnyTool()
        case .planePick:
            session.planePick = nil
        case .sketch:
            guard let editing = session.editing else { return false }
            if editing.patternEdit != nil {
                session.sketchEscape()
            } else if editing.pending.isEmpty, editing.selected.isEmpty, editing.pickedConstraints.isEmpty,
                      editing.dimensionPicks.isEmpty, editing.dimensionKind == nil {
                if editing.tool != .select {
                    session.editing?.tool = .select
                } else {
                    session.exitSketch()
                }
            } else {
                session.sketchEscape()
            }
        case .selection:
            session.selection = []
            session.subSelection = []
            session.letGoOfOrigins()
        case .idle:
            // An origin picked whole, which no tool takes, leaves the
            // rails as they are with nothing picked, and is let go first.
            if !session.pickedOriginRows.isEmpty {
                session.letGoOfOrigins()
                return true
            }
            // With nothing picked, out of the study being worked in.
            if let section = activeSection {
                leaveStudy(section)
                return true
            }
            // With nothing else in hand, out of the part being worked in,
            // one part at a time.
            return session.leaveScope(in: contents)
        case .drawing:
            // What is being chosen, what is picked, and only then the sheet.
            if session.picksProjections {
                session.picksProjections = false
            } else if session.sectioning {
                // The section in hand, the line drawn, and then the tool.
                session.sectionEscape()
            } else if session.detailing {
                // The circle begun, and then the tool.
                session.detailEscape()
            } else if session.measuring {
                // The edges picked, and then the picking.
                if session.measured.isEmpty { session.measuring = false } else { session.measured = [] }
            } else if session.drawingView != nil || session.drawingDimension != nil || session.drawingBreak != nil {
                session.drawingView = nil
                session.drawingDimension = nil
                session.drawingBreak = nil
            } else {
                session.openDrawing = nil
            }
        case .render:
            session.openRender = nil
        }
        return true
    }

    /// Return: the tool in hand is finished, or the choosing of a drawing's
    /// views.
    func confirm() -> Bool {
        // What has been picked for the inspector is all there is to pick.
        if session.referencePick != nil {
            session.endReferencePick()
            return true
        }
        switch workbench {
        case .tool:
            session.finishAnyTool()
            return true
        case .sketch:
            // A mirror or a pattern being set up goes in.
            if session.editing?.patternEdit != nil {
                session.finishSketchPattern()
                return true
            }
            // A polyline ends where it is, and so does a run of lines.
            guard let editing = session.editing, editing.endsOnReturn else {
                return false
            }
            session.sketchEscape()
            return true
        case .drawing:
            // The views chosen are the sheet's as they are picked: Return
            // says that is all of them, as Escape does.
            guard session.picksProjections else { return false }
            session.picksProjections = false
            return true
        default:
            return false
        }
    }

    /// Whether Return would do something just now, for the Tools menu:
    /// `confirm`, and the offer `handleKey` keeps before it.
    var canConfirm: Bool {
        if session.mateOffer != nil || session.referencePick != nil { return true }
        switch workbench {
        case .tool: return true
        // Return opens what is picked (`openPicked`), on the canvas: the
        // list's Return types over a name.
        case .selection: return keyboard.holder == .canvas && session.selection.count + session.subSelection.count == 1
        case .sketch: return session.editing?.patternEdit != nil || session.editing?.endsOnReturn == true
        case .drawing: return session.picksProjections
        default: return false
        }
    }

    /// Whether Tab would: a dimension being placed has another kind it can
    /// be, or a thing held over a face another face to go down on.
    var canTakeNextChoice: Bool {
        if workbench == .sketch, let editing = session.editing, editing.tool == .dimension, !editing.dimensionPicks.isEmpty {
            return true
        }
        return session.movesThing
    }

    /// Whether Space would show or hide what is selected.
    var canShowOrHideSelection: Bool {
        workbench != .tool && workbench != .drawing && session.editing == nil && !session.selection.isEmpty
    }

    /// A key pressed over the canvas, on either platform (`KeyCatcher`
    /// passes none while something is being typed into); true when it was
    /// used.
    func handleKey(_ stroke: KeyStroke) -> Bool {
        let plain = stroke.modifiers.isEmpty
        if plain {
            if stroke.key == .escape { return stepBack() }
            // Return, with what a dropped thing was lined up with on offer:
            // it is kept.
            if stroke.key == .return, session.mateOffer != nil { return session.keepOffer() }
            // Return with nothing to finish opens what is picked, as a
            // double-click on it does (`CanvasKeyPicking.swift`).
            // Not from the list, whose Return types over the row's name.
            if stroke.key == .return {
                return confirm() || (keyboard.holder == .canvas && (openPicked() || takePlaneByKey()))
            }
            // Space, choosing a plane for a sketch: the one the arrows lit.
            if stroke.key == .space, session.planePick != nil, takePlaneByKey() { return true }
            // Space, picking a reference for the inspector: it takes what the
            // arrow keys are on, as a click on it would.
            if stroke.key == .space, session.referencePick != nil, takeKeyCursorForReference() { return true }
            // Tab, placing a dimension: the next kind it can be.
            if stroke.key == .tab, workbench == .sketch { return session.nextDimensionKind() }
            // Tab, with a thing held over a face: the next of its faces down.
            if stroke.key == .tab, session.thingHold?.isMoving == true { return session.nextSnapChoice() }
        }
        // ⌘↓ opens what is picked, from the list or the canvas, as the
        // Finder's does (`KeyboardReach.swift`).
        if stroke.key == .down, stroke.modifiers == [.command] { return openPickedRow() }
        // The arrows step through what can be picked, and with Option turn
        // the view (`CanvasKeyPicking.swift`).
        if stroke.key.isArrow { return handleArrow(stroke) }
        // E, with an extrusion under way, is already what is happening.
        guard workbench != .tool else { return false }
        // Space shows or hides what is selected, and leaves it selected, so
        // that a second press brings it back.
        if plain, stroke.key == .space, session.editing == nil, workbench != .drawing, !session.selection.isEmpty {
            let ids = session.selection
            // On a feature part-way through a solid's history, what is shown
            // or not is everything since: the view rolled back to it.
            if ids.count == 1, let id = ids.first, session.shownUpTo.contains(id) || session.canShowUpTo(id) {
                session.toggleShownUpTo(id, in: contents)
                return true
            }
            edit("Show or Hide") { toggleShown(ids, in: &$0) }
            return true
        }
        for item in allCommands where item.isEnabled {
            if item.shortcut?.matches(stroke) == true || item.otherShortcuts.contains(where: { $0.matches(stroke) }) {
                item.action()
                return true
            }
        }
        return false
    }
}

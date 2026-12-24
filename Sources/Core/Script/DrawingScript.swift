// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

// A drawing as text, in the document's own syntax: one statement, with the
// views in a block after it.
//
//     @cadmium(version = 1)
//
//     Sheet = drawing(of = [Bracket, Screw], size = A2, scale = "1:2", projection = third, title = "Bracket") {
//       front = view(front, at = [150, 160])
//       top = view(top, at = [150, 95])
//       iso = view(isometric, at = [330, 230], scale = "1:4")
//       A = section(front, plane = YZ, offset = 12.5, at = [260, 160])
//       B = detail(front, center = [40, 0, 18], radius = 6, at = [330, 120], scale = "4:1")
//       break(along = X, from = 15, to = 25, on = [front, top])
//       note("Break all sharp edges", at = [20, 30])
//       width = dimension(horizontal, on = front, between = [left, right], labelOffset = [0, -22])
//       step = dimension(horizontal, on = front, between = [left, edge(Pad.e2, Pad.top)], labelOffset = [-8, -15])
//       holes = dimension(diameter, on = top, between = [edge(Hole.side, Pad.top)], labelOffset = [14, 14], count = 4, class = "H7")
//       thick = dimension(vertical, on = front, between = [bottom, top], labelOffset = [-40, 0], reference = true)
//     }
//
// What a drawing would have anyway it need not say, and is not written:
//
//     `Drawing 2` = drawing(of = [`Widget Assembly`.`Turned Base`], date = "2026-12-11") {
//       front = view(front)
//       top = view(top)
//       right = view(right)
//       dimetric = view(dimetric)
//     }
//
// is an A3 sheet (`size`), read first angle as an ISO sheet is and third
// angle as an ANSI one is (`projection`), at the largest standard scale its
// views fit at (`scale`), each view where it goes about Front and the
// views together in the middle of the sheet (`at`), dimensioned
// automatically (`dimensions`; `none` for no dimensions, and one that gives
// its own needs say nothing), titled for what it is of (`title`). The scale
// and the places are worked out each time the sheet is drawn, and so follow
// the model; moving a view by hand puts the scale and every view where they
// are then, and they are written. `of` names a body by its name, as it ends
// up, a part, which stands for everything in it, or a feature; a name that
// does not read as one in backquotes or in quotes. A drawing that leaves `of` out draws
// everything in the document, and so whatever is added to it later. A picture
// of the part is `view(isometric)`, `view(dimetric)` or `view(trimetric)`,
// with no hidden lines unless it says `hiddenLines = true`.
//
// A sheet-metal body's flat pattern is `flat = flat(at = [150, 90])`: the
// body laid flat as an `unfold` of it would lay it, seen square on from the
// face kept, a line where each bend goes and a note on it. It lays flat the
// drawing's first body that is sheet metal unless it names another first,
// `flat(Bracket, at = …)`; from the face and at the K-factor of the
// document's `unfold` of it, or its sheet's `end` at 0.5, unless it says
// `face = Base.start` or `kFactor = 0.4`. `bends = table` numbers the bends
// and gives them in a table beside it, and `bends = lines` says nothing of
// them; `tangents = true` draws where each bend begins and ends. Like a
// section it stands where it is put, and like a picture it shows no hidden
// lines unless it says. A dimension measures to a bend line as `bend(1)`,
// the bends numbered in the order the history makes them.
//
// A drawing that has the part turned, so that another face is its Front,
// says which of the model's directions Front shows to the right and which
// up: `orientation = [[0, 1, 0], [1, 0, 0]]`. The model itself is not moved.
//
// A break leaves a stretch of the model out of the views it lists, `from`
// one place `to` another `along` an axis, the pieces closed up to `gap`
// millimeters apart on the sheet (6 unless the drawing says otherwise);
// `style` is how its lines are drawn, a gentle `curve` unless it says
// `zigzag`, `smallZigzag`, `straight` or `jagged`. A dimension across a
// break wears a small S in its line unless the drawing says `marks = false`.
//
// A drawing that dimensions itself says `dimensions = automatic` and has no
// dimensions written in it: they are worked out from the views whenever it
// is drawn. `lengths = chain` or `ordinate` is how it sets lengths out.
//
// A dimension is between edges, named as a fillet names its edges; the
// sides of what its view shows, `left`, `right`, `bottom` and `top`; or,
// the outline of a round face, `outline(Ball.side)`, and the second of a
// ring's two, `outline(Ring.side, 2)`; an edge or such a face by its number
// on a body where it has no name, `edge(Body, 12, near = [x, y, z])` and
// `outline(Body, 3)`, with where it was when it was picked, which finds it
// again if the body numbers its edges anew; or a place in the model,
// `[x, y, z]`.
//
// It names the features it draws as the history names them, and a section's
// plane by where it is in the model, so it says what to look at and nothing
// about what was seen: opened after the model has changed, it draws the
// model as it is now.
//
// In a document's package each drawing is a file of its own,
// `Drawings/Sheet.cadmium`, beside `model.cadmium`, unless it was read
// from another file of the package, and then it is kept there
// (`DocumentLayout`). Inside the package, because a drawing is nothing
// without the features it names and should travel, be renamed and be
// versioned with them; a file of its own, because laying a sheet out is a
// different piece of work from changing the part, and should not show up
// as a change to the history. Someone who would have it in `model.cadmium`
// puts it there, and it stays. A document exported as one file has its
// drawings after its features, in the same words.

extension Drawing {
    /// The folder a drawing is kept in, in a document's package.
    static let folder = "Drawings"

    /// The drawing as one statement. `named` gives a feature's name as
    /// the text writes it, and `shown` the same without its backticks;
    /// `drawn` what a source is written as in `of`, a body by its name,
    /// where that is not its feature's.
    ///
    /// What it would have anyway is left out: the sheet it would have, the
    /// angle its sheet is read at, the scale it fits at, the places of
    /// views that go where they go, a picture's hidden lines, dimensions
    /// while it works them out, a title that is what it is of.
    func script(
        _ named: @escaping (UUID?) -> String, shown: ((UUID?) -> String)? = nil, drawn: (UUID) -> String? = { _ in nil },
        written: ((UUID) -> String)? = nil
    ) -> String {
        let shown = shown ?? named
        func place(_ point: SIMD2<Double>) -> String { ScriptNumber.list(point.array) }
        /// A body as it is named from outside everything.
        func body(_ id: UUID) -> String { written?(id) ?? ScriptName.text(drawn(id) ?? shown(id)) }
        func ratio(_ scale: Double) -> String { ScriptName.string(Drawing.scaleText(scale)) }

        // One of everything in the document says nothing of what it is of.
        let of = drawsEverything ? [] : sources.map { drawn($0) ?? shown($0) }
        // Each as it is named from outside everything, `Fixture.Lid`,
        // where the text says how (`written`).
        let paths = written.map { sources.map($0) } ?? of.map { ScriptName.text($0) }
        var arguments = drawsEverything ? [] : ["of = [" + paths.joined(separator: ", ") + "]"]
        if sheet.size != DrawingSheet().size { arguments.append("size = \(sheet.size.rawValue)") }
        if sheet.isPortrait { arguments.append("portrait = true") }
        if !scalesToFit { arguments.append("scale = \(ratio(scale))") }
        if angle != (sheet.size.isISO ? .first : .third) { arguments.append("projection = \(angle.rawValue)") }
        if !orientation.isStandard {
            let axes = [orientation.right, orientation.up].map { ScriptNumber.list([$0.x, $0.y, $0.z]) }
            arguments.append("orientation = [" + axes.joined(separator: ", ") + "]")
        }
        if !showsHidden { arguments.append("hiddenLines = false") }
        if showsDecals { arguments.append("decals = true") }
        if showsShading { arguments.append("shaded = true") }
        // Automatic unless it has its own; one with none says so.
        if !isAutomatic, dimensions.isEmpty { arguments.append("dimensions = none") }
        if scheme != .baseline { arguments.append("lengths = \(scheme.rawValue)") }
        if valueNames != .none { arguments.append("valueNames = \(valueNames.rawValue)") }
        if dimensionsFrom != .history { arguments.append("dimensionsFrom = \(dimensionsFrom.rawValue)") }
        if units != ScriptNumber.unit { arguments.append("units = \(units.symbol)") }
        if let decimals { arguments.append("decimals = \(decimals)") }
        if ordinates.isOn { arguments.append("ordinates = true") }
        switch ordinates.datum {
        case .origin: break
        case .corner: arguments.append("ordinatesFrom = corner")
        case let .point(point): arguments.append("ordinatesFrom = \(ScriptNumber.lengths([point.x, point.y, point.z]))")
        }
        if breakGap != Drawing.defaultBreakGap { arguments.append("gap = \(ScriptNumber.text(breakGap))") }
        if !marksBrokenDimensions { arguments.append("marks = false") }
        // Titled for what it is of, or, of nothing named, by its own name.
        if title != of.joined(separator: ", "), !(of.isEmpty && title == name) {
            arguments.append("title = \(ScriptName.string(title))")
        }
        for key in fields.keys.sorted() {
            arguments.append("\(ScriptName.text(key)) = \(ScriptName.string(fields[key] ?? ""))")
        }

        var names = [UUID: String]()
        for view in views { names[view.id] = ScriptName.text(view.name) }
        var lines = [String]()
        for view in views {
            var inner = [String]()
            let function: String
            switch view.kind {
            case .projection(.isometric):
                // A picture by the picture it is.
                function = "view"
                inner.append((view.pictorial ?? .isometric).rawValue)
            case let .projection(projection):
                function = "view"
                inner.append(projection.rawValue)
            case let .section(section):
                function = "section"
                inner.append(names[section.parent] ?? "missing")
                inner.append("plane = \(section.axis.plane)")
                inner.append("offset = \(ScriptNumber.length(section.position))")
                if section.isFlipped { inner.append("flipped = true") }
                if section.tilt != 0 { inner.append("tilt = \(ScriptNumber.degrees(section.tilt))") }
            case let .detail(detail):
                // Its center and radius are of the model, in its numbers.
                function = "detail"
                inner.append(names[detail.parent] ?? "missing")
                inner.append("center = \(ScriptNumber.lengths([detail.center.x, detail.center.y, detail.center.z]))")
                inner.append("radius = \(ScriptNumber.length(detail.radius))")
            case let .flat(flat):
                // The body by its name, where it is not the first of the
                // drawing's that is sheet metal; and how it is laid flat
                // and said, where that is not as it would be.
                function = "flat"
                if let of = flat.body { inner.append(body(of)) }
                if let face = flat.face { inner.append("face = \(ScriptName.face(face))") }
                if let k = flat.kFactor { inner.append("kFactor = \(ScriptNumber.exact(k))") }
                if flat.bends != .notes { inner.append("bends = \(flat.bends.rawValue)") }
                if flat.showsTangents { inner.append("tangents = true") }
            }
            if view.isPlaced || view.projection == nil { inner.append("at = \(place(view.position))") }
            if let scale = view.scale { inner.append("scale = \(ratio(scale))") }
            if view.isIsometric || view.flat != nil {
                // A picture shows none unless it says, nor a flat pattern.
                if showsHidden(in: view) { inner.append("hiddenLines = true") }
            } else if let showsHidden = view.showsHidden {
                inner.append("hiddenLines = \(showsHidden)")
            }
            if let ordinates = view.ordinates { inner.append("ordinates = \(ordinates)") }
            if let showsDecals = view.showsDecals { inner.append("decals = \(showsDecals)") }
            if let showsShading = view.showsShading { inner.append("shaded = \(showsShading)") }
            lines.append("\(ScriptName.text(view.name)) = \(function)(" + inner.joined(separator: ", ") + ")")
        }
        // Each break after the views it shortens: its stretch is of the
        // model, in its numbers.
        for item in breaks {
            var inner = ["along = \(item.axis.title)"]
            inner.append("from = \(ScriptNumber.length(item.from))")
            inner.append("to = \(ScriptNumber.length(item.to))")
            inner.append("on = [" + item.views.map { names[$0] ?? "missing" }.joined(separator: ", ") + "]")
            if item.style != .curve { inner.append("style = \(item.style.rawValue)") }
            lines.append("break(" + inner.joined(separator: ", ") + ")")
        }
        // One that dimensions itself says so above, and no more.
        for dimension in isAutomatic ? [] : dimensions {
            let anchors = dimension.anchors.map { anchor in
                switch anchor {
                case let .edge(edge):
                    "edge(\(ScriptName.face(edge.a)), \(ScriptName.face(edge.b))"
                        + (edge.exact ? "" : ", exact = false") + ")"
                case let .side(side): side.rawValue
                case let .outline(face, part):
                    "outline(\(ScriptName.face(face))" + (part == 0 ? "" : ", \(part + 1)") + ")"
                case let .numbered(feature, number, at):
                    "edge(\(body(feature)), \(number)" + (at.map { ", near = " + ScriptNumber.lengths([$0.x, $0.y, $0.z]) } ?? "") + ")"
                case let .numberedOutline(feature, number, part, at):
                    "outline(\(body(feature)), \(number)" + (part == 0 ? "" : ", \(part + 1)")
                        + (at.map { ", near = " + ScriptNumber.lengths([$0.x, $0.y, $0.z]) } ?? "") + ")"
                case let .vertex(vertex):
                    "vertex(" + (vertex.faces.map { ScriptName.face($0) }
                        + (vertex.near.map { ["near = " + ScriptNumber.lengths([$0.x, $0.y, $0.z])] } ?? [])).joined(separator: ", ") + ")"
                case let .point(point): ScriptNumber.lengths([point.x, point.y, point.z])
                case .origin: "ORIGIN"
                case let .bend(number): "bend(\(number))"
                }
            }
            var inner = [dimension.kind.rawValue, "on = \(names[dimension.view] ?? "missing")"]
            inner.append("between = [" + anchors.joined(separator: ", ") + "]")
            if dimension.labelOffset != .zero { inner.append("labelOffset = \(place(dimension.labelOffset))") }
            if dimension.count != 1 { inner.append("count = \(dimension.count)") }
            if dimension.isOrdinate { inner.append("ordinate = true") }
            if dimension.isReference { inner.append("reference = true") }
            if !dimension.fit.isEmpty { inner.append("class = \(ScriptName.string(dimension.fit))") }
            if let angle = dimension.chamferAngle { inner.append("chamfer = \(ScriptNumber.degrees(angle))") }
            lines.append("\(ScriptName.text(dimension.name)) = dimension(" + inner.joined(separator: ", ") + ")")
        }
        for note in notes {
            var inner = [ScriptName.string(note.text), "at = \(place(note.position))"]
            if note.height != 3.5 { inner.append("height = \(ScriptNumber.text(note.height))") }
            lines.append("note(" + inner.joined(separator: ", ") + ")")
        }
        return "drawing(" + arguments.joined(separator: ", ") + ") {\n" + lines.map { "  \($0)\n" }.joined() + "}"
    }

    /// The name of its file in a package: its own name, made plain.
    var fileName: String { DocumentPackage.fileName(name) }

    /// The file it is kept in unless it was read from another.
    var standardPath: String {
        DocumentPackage.standardPath(in: Drawing.folder, named: name, extension: Cadmium.fileExtension)
    }
}

extension ScriptReader {
    /// A length on the sheet, which is in millimeters whatever unit the
    /// model's own numbers are in.
    private func sheetLength(_ value: ScriptValue) throws -> Double {
        guard case let .number(number, unit) = value.kind else {
            throw ScriptError(line: value.line, "Expected a length.")
        }
        guard let unit else { return number }
        return try Self.millimeters(number, unit, line: value.line)
    }

    private func sheetPoint(_ value: ScriptValue) throws -> SIMD2<Double> {
        let items = try list(value)
        guard items.count == 2 else { throw ScriptError(line: value.line, "Expected a place on the sheet: [x, y].") }
        return SIMD2(try sheetLength(items[0]), try sheetLength(items[1]))
    }

    /// `"1:2"`, or `"0.5"`.
    private func ratio(_ value: ScriptValue) throws -> Double {
        if case let .string(text) = value.kind, let scale = Drawing.scale(fromText: text) { return scale }
        throw ScriptError(line: value.line, "Expected a scale in quotes: \"1:2\", or \"0.5\".")
    }

    /// An edge by number, `edge(Body, 3)`, and not by the faces it is
    /// between: its second argument is a number.
    static func isNumbered(_ call: ScriptCall) -> Bool {
        guard let second = call.arguments.filter({ $0.label == nil }).dropFirst().first else { return true }
        if case .number = second.value.kind { return true }
        return false
    }

    func word(_ value: ScriptValue, _ what: String) throws -> String {
        guard case let .path(path) = value.kind, path.count == 1 else {
            throw ScriptError(line: value.line, "Expected \(what).")
        }
        return path[0]
    }

    /// Reads `Name = drawing(...) { ... }`.
    mutating func readDrawing(_ statement: ScriptStatement) throws {
        let call = statement.call
        var arguments = Arguments(call)
        guard let name = statement.name, !name.isEmpty, !name.contains(".") else {
            throw ScriptError(line: statement.line, "A drawing needs a name: Sheet = drawing(…).")
        }
        try Self.refuseOrigin(name, line: statement.line)
        guard isFree(name) else {
            throw ScriptError(line: statement.line, "There is already something named '\(name)'.")
        }
        var drawing = Drawing(name: name)
        // The document's unit, unless it says another.
        drawing.units = lengthUnit
        // What it is of, by name: a feature, or a body as it ends up.
        // Without `of`, everything in the document, as it is then.
        var drawnNames = [String]()
        let of = arguments.labeled("of")
        drawing.drawsEverything = of == nil
        for item in try of.map({ try list($0) }) ?? [] {
            // A body in a part is named through the part, `Fixture.Lid`,
            // and titled for what it is called itself.
            var said: String?
            if case let .path(path) = item.kind { said = path.last }
            if let body = body(item), let tip = scopes[body].tip {
                drawing.sources.append(tip)
            } else {
                drawing.sources.append(try feature(item))
            }
            drawnNames.append(said ?? "")
        }
        if let value = arguments.labeled("size") {
            drawing.sheet.size = try OptionWord.word(value, "size")
        }
        drawing.sheet.isPortrait = try bool(arguments.labeled("portrait"))
        // A drawing that gives no scale fits the sheet at whatever its
        // model comes to, and views that say no place go where they go.
        if let value = arguments.labeled("scale") { drawing.scale = try ratio(value) } else { drawing.scalesToFit = true }
        // ISO sheets are read first angle and ANSI ones third, unless it says.
        drawing.angle = drawing.sheet.size.isISO ? .first : .third
        if let value = arguments.labeled("projection") {
            drawing.angle = try OptionWord.word(value, "projection")
        }
        if let value = arguments.labeled("orientation") {
            let axes = try list(value)
            let turned = axes.count == 2
                ? DrawingOrientation(right: try vector(axes[0], .direction), up: try vector(axes[1], .direction))
                : nil
            guard let turned, turned.isValid else {
                throw ScriptError(
                    line: value.line,
                    "A drawing's orientation is the model's directions Front shows to the right and up, two of x, y and z: [[1, 0, 0], [0, 0, 1]]."
                )
            }
            drawing.orientation = turned
        }
        if let value = arguments.labeled("hiddenLines") { drawing.showsHidden = try bool(value) }
        if let value = arguments.labeled("decals") { drawing.showsDecals = try bool(value) }
        if let value = arguments.labeled("shaded") { drawing.showsShading = try bool(value) }
        // Automatic, unless it gives its own or says it has none.
        var saysDimensions = false
        if let value = arguments.labeled("dimensions") {
            drawing.isAutomatic = try OptionWord.word(value, "dimensions", ["automatic", "none"]) == "automatic"
            saysDimensions = true
        }
        if let value = arguments.labeled("lengths") {
            drawing.scheme = try OptionWord.word(value, "lengths")
        }
        if let value = arguments.labeled("valueNames") {
            drawing.valueNames = try OptionWord.word(value, "valueNames")
        }
        if let value = arguments.labeled("dimensionsFrom") {
            drawing.dimensionsFrom = try OptionWord.word(value, "dimensionsFrom")
        }
        if let value = arguments.labeled("units") {
            drawing.units = try OptionWord.word(value, "units")
        }
        if let value = arguments.labeled("decimals") {
            let places = try number(value)
            guard places >= 0, places <= 6, places == places.rounded() else {
                throw ScriptError(line: value.line, "Decimals are how many places after the point a length is said to, 0 to 6.")
            }
            drawing.decimals = Int(places)
        }
        if let value = arguments.labeled("ordinates") { drawing.ordinates.isOn = try bool(value) }
        if let value = arguments.labeled("ordinatesFrom") {
            if case .list = value.kind {
                drawing.ordinates.datum = .point(try vector(value))
            } else {
                let said = try OptionWord.word(value, "ordinatesFrom", ["ORIGIN", "corner"])
                drawing.ordinates.datum = said == "ORIGIN" ? .origin : .corner
            }
        }
        // Titled for what it is of, unless it says.
        if let value = arguments.labeled("title") {
            drawing.title = try OptionWord.title(value, "title")
        } else if !drawnNames.isEmpty, !drawnNames.contains("") {
            drawing.title = drawnNames.joined(separator: ", ")
        }
        if let value = arguments.labeled("gap") {
            let gap = try sheetLength(value)
            guard gap >= 0 else { throw ScriptError(line: value.line, "A break's gap is a length on the sheet, 0 or more.") }
            drawing.breakGap = gap
        }
        if let value = arguments.labeled("marks") { drawing.marksBrokenDimensions = try bool(value) }
        for key in ["author", "number", "revision", "date", "tolerance", "material"] {
            if let value = arguments.labeled(key) { drawing.fields[key] = try string(value) }
        }
        try arguments.finish()

        var views = [String: UUID]()
        for inner in call.body ?? [] {
            try Self.noBraces(inner)
            if let name = inner.name, ["break", "note"].contains(inner.call.name) {
                throw ScriptError(line: inner.line, "A \(inner.call.name) is not named: '\(name) =' would name nothing.")
            }
            var arguments = Arguments(inner.call)
            func view(_ value: ScriptValue) throws -> UUID {
                let said = try word(value, "the name of a view")
                guard let id = views[said] else {
                    throw ScriptError(line: value.line, "There is no view named '\(said)' before this one.")
                }
                return id
            }
            switch inner.call.name {
            case "view", "section", "detail", "flat":
                guard let name = inner.name, views[name] == nil else {
                    throw ScriptError(
                        line: inner.line,
                        inner.name == nil ? "A view needs a name: front = view(front)." : "There is already a view named '\(inner.name!)'."
                    )
                }
                let kind: Drawing.View.Kind
                var picture: Drawing.Pictorial?
                if inner.call.name == "view" {
                    let said = try word(try arguments.first(), "a direction")
                    // A picture of the part by the picture it is.
                    picture = Drawing.Pictorial(rawValue: said)
                    guard let projection = picture != nil ? .isometric : DrawingProjection(rawValue: said) else {
                        throw ScriptError(
                            line: inner.line,
                            "'\(said)' is not a view. There are: "
                                + (DrawingProjection.allCases.filter { $0 != .isometric }.map(\.rawValue)
                                    + Drawing.Pictorial.allCases.map(\.rawValue)).joined(separator: ", ") + "."
                        )
                    }
                    kind = .projection(projection)
                } else if inner.call.name == "flat" {
                    // Of the drawing's first body that is sheet metal,
                    // unless it names another, as `of` names it.
                    var flat = Drawing.View.Flat()
                    if let item = arguments.positional(0) {
                        if let body = body(item), let tip = scopes[body].tip {
                            flat.body = tip
                        } else {
                            flat.body = try feature(item)
                        }
                    }
                    if let value = arguments.labeled("face") { flat.face = try face(value) }
                    if let value = arguments.labeled("kFactor") {
                        let k = try number(value)
                        guard k >= 0, k <= 1 else {
                            throw ScriptError(line: value.line, "A K-factor is how far through the thickness the neutral line lies: 0 to 1.")
                        }
                        flat.kFactor = k
                    }
                    if let value = arguments.labeled("bends") { flat.bends = try OptionWord.word(value, "bends") }
                    flat.showsTangents = try bool(arguments.labeled("tangents"))
                    kind = .flat(flat)
                } else if inner.call.name == "detail" {
                    let parent = try view(try arguments.first())
                    guard drawing.view(parent)?.detail == nil else {
                        throw ScriptError(line: inner.line, "A detail is drawn from a view or a section, not from another detail.")
                    }
                    let center = try vector(try arguments.required("center"))
                    let radius = try arguments.required("radius")
                    let reach = try length(radius)
                    guard reach > 0 else { throw ScriptError(line: radius.line, "A detail's radius is more than nothing.") }
                    kind = .detail(Drawing.View.Detail(parent: parent, center: center, radius: reach))
                } else {
                    let parent = try view(try arguments.first())
                    let plane = try arguments.required("plane")
                    let axis = SectionPlane.Axis(plane: try OptionWord.word(plane, "plane", SectionPlane.Axis.planes))!
                    // Where the plane is, is a place in the model.
                    let position = try length(try arguments.required("offset"))
                    kind = .section(Drawing.View.Section(
                        parent: parent, axis: axis, position: position, isFlipped: try bool(arguments.labeled("flipped")),
                        tilt: try arguments.labeled("tilt").map { try degrees($0) } ?? 0
                    ))
                }
                var made = Drawing.View(name: name, kind: kind)
                made.pictorial = picture == .isometric ? nil : picture
                // A standard view or a picture that says no place goes
                // where it goes about Front, wherever that comes to.
                if let value = arguments.labeled("at") {
                    made.position = try sheetPoint(value)
                } else if made.projection != nil {
                    made.isPlaced = false
                } else if made.flat != nil {
                    throw ScriptError(line: inner.line, "A flat pattern stands where it is put: \(name) = flat(at = [x, y]).")
                }
                if let value = arguments.labeled("scale") { made.scale = try ratio(value) }
                // A detail is larger than what it is of unless it says.
                if let detail = made.detail, made.scale == nil, let parent = drawing.view(detail.parent) {
                    made.scale = drawing.detailScale(of: parent, radius: detail.radius)
                }
                // A picture is of the part, and not to measure from: it
                // shows no hidden lines unless it says.
                if let value = arguments.labeled("hiddenLines") {
                    made.showsHidden = try bool(value)
                } else if made.isIsometric || made.flat != nil {
                    made.showsHidden = false
                }
                if let value = arguments.labeled("decals") { made.showsDecals = try bool(value) }
                if let value = arguments.labeled("shaded") { made.showsShading = try bool(value) }
                if let value = arguments.labeled("ordinates") {
                    guard !made.isIsometric, made.flat == nil else { throw ScriptError(line: value.line, "An isometric view has no ordinates.") }
                    made.ordinates = try bool(value)
                }
                views[name] = made.id
                drawing.views.append(made)
            case "break":
                let along = try arguments.required("along")
                let axis = SectionPlane.Axis(title: try OptionWord.word(along, "along", SectionPlane.Axis.titles))!
                // Where it starts and stops are places in the model.
                let from = try length(try arguments.required("from"))
                let to = try length(try arguments.required("to"))
                guard to > from else {
                    throw ScriptError(line: inner.line, "A break leaves out from one place to a further one: 'to' is past 'from'.")
                }
                let on = try arguments.required("on")
                let shortened = try list(on).map { try view($0) }
                for id in shortened {
                    guard let shown = drawing.view(id), drawing.canBreak(shown, along: axis) else {
                        let named = drawing.view(id)?.name ?? "?"
                        throw ScriptError(
                            line: on.line,
                            "A break along \(axis.title) can't shorten '\(named)', whose sheet does not show \(axis.title)."
                        )
                    }
                }
                var style = Drawing.Break.Style.curve
                if let value = arguments.labeled("style") {
                    style = try OptionWord.word(value, "style")
                }
                drawing.breaks.append(Drawing.Break(axis: axis, from: from, to: to, views: shortened, style: style))
            case "dimension":
                guard !drawing.isAutomatic else {
                    throw ScriptError(
                        line: inner.line,
                        "This drawing's dimensions are automatic. Take out 'dimensions = automatic' to give them yourself."
                    )
                }
                let said = try word(try arguments.first(), "what to measure")
                guard let kind = Drawing.Dimension.Kind(rawValue: said) else {
                    throw ScriptError(
                        line: inner.line,
                        "'\(said)' is not a dimension. There are: "
                            + Drawing.Dimension.Kind.allCases.map(\.rawValue).joined(separator: ", ") + "."
                    )
                }
                let on = try view(try arguments.required("on"))
                let anchors = try list(try arguments.required("between")).map { item -> Drawing.Dimension.Anchor in
                    switch item.kind {
                    case let .path(path) where path == ["ORIGIN"]:
                        return .origin
                    case let .path(path) where path.count == 1:
                        guard let side = Drawing.Dimension.Side(rawValue: path[0]) else {
                            throw ScriptError(
                                line: item.line, "'\(path[0])' is not a side of a view. There are: "
                                    + Drawing.Dimension.Side.allCases.map(\.rawValue).joined(separator: ", ") + "."
                            )
                        }
                        return .side(side)
                    case let .call(call) where call.name == "edge" && !Self.isNumbered(call):
                        // Where two faces meet.
                        return .edge(try edge(item))
                    case let .call(call) where call.name == "edge" || call.name == "outline":
                        // By number on a body, or an outline by its face's name.
                        var inner = Arguments(call)
                        let first = try inner.first()
                        /// A whole number from 1, as edges, faces and the
                        /// outlines of a face are counted.
                        func count(_ value: ScriptValue, _ what: String) throws -> Int {
                            guard case let .number(number, nil) = value.kind, number >= 1, number == number.rounded() else {
                                throw ScriptError(line: value.line, "Expected the number of the \(what).")
                            }
                            return Int(number)
                        }
                        var name: FaceReference?
                        switch first.kind {
                        // A face's name, and not a body's through its
                        // part, `outline(Fixture.Lid, 3)`.
                        case let .path(path) where path.count > 1 && !names(first): name = FaceReference(try faceName(first))
                        case let .call(call) where call.name == "face": name = try face(first)
                        default: break
                        }
                        if let name {
                            guard call.name == "outline" else {
                                throw ScriptError(line: item.line, "An edge by number is edge(Body, 3).")
                            }
                            let part = try inner.positional(1).map { try count($0, "outline") } ?? 1
                            try inner.finish()
                            return .outline(name, part: part - 1)
                        }
                        guard let second = inner.positional(1) else {
                            throw ScriptError(line: item.line, "Expected outline(Ball.side), or \(call.name)(Body, 3).")
                        }
                        let number = try count(second, call.name == "edge" ? "edge" : "face")
                        let body = try self.part(first)
                        var part = 1
                        if call.name == "outline", let third = inner.positional(2) { part = try count(third, "outline") }
                        let at = try inner.labeled("near").map { try vector($0) }
                        try inner.finish()
                        return call.name == "edge" ? .numbered(feature: body, edge: number, at: at)
                            : .numberedOutline(feature: body, face: number, part: part - 1, at: at)
                    case let .call(call) where call.name == "bend":
                        // A flat view's bend line, by its number.
                        var inner = Arguments(call)
                        let said = try inner.first()
                        guard case let .number(number, nil) = said.kind, number >= 1, number == number.rounded() else {
                            throw ScriptError(line: said.line, "A bend is said by its number on its flat view: bend(1).")
                        }
                        try inner.finish()
                        return .bend(Int(number))
                    case let .call(call) where call.name == "vertex":
                        // A corner, by the faces that meet at it.
                        var inner = Arguments(call)
                        var faces = [FaceReference]()
                        while let value = inner.positional(faces.count) { faces.append(try face(value)) }
                        guard faces.count >= 3 else {
                            throw ScriptError(
                                line: item.line,
                                "A corner is where three faces meet, or more: vertex(Pad.e0, Pad.e1, Pad.end)."
                            )
                        }
                        let near = try inner.labeled("near").map { try vector($0) }
                        try inner.finish()
                        return .vertex(VertexReference(faces: faces, near: near))
                    case .call:
                        return .edge(try edge(item))
                    default:
                        // A place in the model, in the model's own unit.
                        return .point(try vector(item))
                    }
                }
                var dimension = Drawing.Dimension(
                    name: inner.name ?? "dimension\(drawing.dimensions.count + 1)", kind: kind, view: on,
                    anchors: anchors
                )
                if let value = arguments.labeled("labelOffset") { dimension.labelOffset = try sheetPoint(value) }
                if let value = arguments.labeled("count") {
                    guard case let .number(count, nil) = value.kind, count >= 1, count == count.rounded() else {
                        throw ScriptError(line: value.line, "Expected how many: a whole number.")
                    }
                    dimension.count = Int(count)
                }
                dimension.isOrdinate = try bool(arguments.labeled("ordinate"))
                dimension.isReference = try bool(arguments.labeled("reference"))
                // What a size may be out by is the model's to say, after
                // the number that gives it; a sheet shows it and has none
                // of its own.
                if let value = arguments.labeled("tolerance") {
                    throw ScriptError(
                        line: value.line,
                        "A dimension on a drawing takes no tolerance: write it in the model after the size, as 60 ± 0.1, and the drawing shows it."
                    )
                }
                if let value = arguments.labeled("class") { dimension.fit = try string(value, "class", example: "H7") }
                if let value = arguments.labeled("chamfer") { dimension.chamferAngle = try degrees(value) }
                drawing.dimensions.append(dimension)
            case "note":
                var note = Drawing.Note(text: try string(try arguments.first()), position: .zero)
                if let value = arguments.labeled("at") { note.position = try sheetPoint(value) }
                if let value = arguments.labeled("height") { note.height = try sheetLength(value) }
                drawing.notes.append(note)
            default:
                throw ScriptError(
                    line: inner.line,
                    "A drawing has views, sections, details, flat patterns, breaks, dimensions and notes; there is no '\(inner.call.name)'."
                )
            }
            try arguments.finish()
        }
        if !saysDimensions { drawing.isAutomatic = drawing.dimensions.isEmpty }
        drawings.append(drawing)
    }
}

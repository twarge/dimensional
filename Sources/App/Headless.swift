// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import CoreGraphics
import DimensionalCore
import Foundation
import ImageIO
import PDFKit
import simd
import UniformTypeIdentifiers

/// What can be done to a document with no window: build it, write a solid
/// as STEP, a drawing as PDF, a picture of the model, change a named value.
///
/// The command line (`CommandLineTool`) and the Shortcuts actions
/// (`DocumentIntents`) are both this, asked two ways.
struct Headless {
    struct Failure: LocalizedError {
        var message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }

    var contents: DocumentContents
    var name: String
    let evaluator: Evaluator
    /// How a study is solved: in the build, which then waits for it, unless
    /// said; apart, it is left in the evaluation's `studyWork` for whoever
    /// asked to solve, as the MCP server does (MCPStudies.swift).
    var studies = StudySolving.inBuild
    private var evaluation: Evaluation?
    /// The things the mates moved from where the document had them when it
    /// was last built, and whether they came to rest: see `built()`.
    private(set) var moved = Set<Thing>()
    private(set) var isSettled = true
    /// What the FreeCAD document last written holds as facets: a line for
    /// each solid that could not go into it as the surfaces it has, and why.
    var faceted = [String]()

    /// Reads whatever Dimensional opens: a document, one exported as one
    /// file, a FreeCAD document, a STEP file. `kept` is where the answers
    /// to its studies are kept between runs, if anywhere.
    init(opening url: URL, kept: StudyCache? = nil) throws {
        contents = try DocumentContents.open(url).contents
        name = url.deletingPathExtension().lastPathComponent
        evaluator = Evaluator(studies: kept)
    }

    init(contents: DocumentContents, name: String, kept: StudyCache? = nil) {
        self.contents = contents
        self.name = name
        evaluator = Evaluator(studies: kept)
    }

    /// The history built, once, with every held thing where its mates put
    /// it, as a window comes to show it (`Evaluator.evaluate(settling:)`):
    /// `contents` is from then on the document with those things there,
    /// which is what a window would save. A document whose text only
    /// roughs a held thing in is so drawn, measured and exported as it is
    /// in a window.
    mutating func built() async -> Evaluation {
        if let evaluation { return evaluation }
        let made = await evaluator.evaluate(settling: contents, fileName: name, solving: studies)
        contents = made.contents
        moved.formUnion(made.moved)
        isSettled = made.isSettled
        evaluation = made.evaluation
        return made.evaluation
    }

    /// Builds again at the next `built()`: after `contents` changes, or a
    /// study's answer is given to the evaluator. What has not changed is
    /// taken as it was.
    mutating func forget() { evaluation = nil }

    /// What failed to build, a line for each feature, and that the mates
    /// never came to rest, where they did not.
    mutating func errors() async -> [String] {
        let evaluation = await built()
        return contents.features.compactMap { feature in
            evaluation.states[feature.id]?.error.map { "\(feature.label): \($0)" }
        } + (isSettled ? [] : [DocumentContents.unsettledMates])
    }

    // MARK: Solids

    /// The solids that stand at the end of the history, by what the
    /// sidebar calls them.
    mutating func solids() async -> [(label: String, feature: Feature)] {
        let evaluation = await built()
        return contents.bodies.compactMap { body in
            guard let feature = contents.feature(body.tip), let state = evaluation.states[feature.id],
                  state.error == nil, !state.isConsumed, !feature.isSketch, !feature.isEmptyBody else { return nil }
            return (body.label, feature)
        }
    }

    /// One solid as STEP: the one of that name, or the only one.
    mutating func step(body wanted: String? = nil) async throws -> Data {
        let feature = try await solid(named: wanted)
        guard let solid = await evaluator.solid(of: feature.id) else { throw Failure("There is no solid to export.") }
        return Data(try Kernel.step(solid, name: feature.shortName).utf8)
    }

    private mutating func solid(named wanted: String?) async throws -> Feature {
        let solids = await solids()
        if let wanted {
            guard let found = solids.first(where: { $0.label == wanted || $0.feature.name == wanted }) else {
                throw Failure("There is no solid called \(wanted). There \(solids.count == 1 ? "is" : "are"): \(solids.map(\.label).joined(separator: ", ")).")
            }
            return found.feature
        }
        guard let only = solids.first else { throw Failure("The document has no solid.") }
        guard solids.count == 1 else {
            throw Failure("The document has \(solids.count) solids; name one of: \(solids.map(\.label).joined(separator: ", ")).")
        }
        return only.feature
    }

    // MARK: Drawings

    /// A drawing's sheet as PDF, or every drawing's, a page each.
    /// One drawing's sheet as DXF, in millimeters at 1:1: the one titled
    /// `wanted`, or the document's only one. A DXF is one sheet, so a
    /// document of several says which.
    mutating func drawingDXF(titled wanted: String? = nil) async throws -> Data {
        let titles = contents.drawings.map(\.title).joined(separator: ", ")
        guard !contents.drawings.isEmpty else { throw Failure("The document has no drawing.") }
        let found = wanted.map { wanted in contents.drawings.filter { $0.title == wanted } } ?? contents.drawings
        guard let drawing = found.first else {
            throw Failure("There is no drawing called \(wanted ?? ""). There \(contents.drawings.count == 1 ? "is" : "are"): \(titles).")
        }
        guard found.count == 1 else {
            throw Failure("A DXF is one sheet, and the document has \(found.count) drawings: say which with --drawing, one of \(titles).")
        }
        let evaluation = await built()
        let sources = await evaluator.drawingSources(contents.bodies(drawnBy: drawing), in: contents)
        let geometry = DrawingGeometry.build(
            drawing, sources: sources, values: contents.sheetValues(for: drawing, measuring: evaluation)
        )
        return Data(drawing.rendered(geometry).dxf().utf8)
    }

    mutating func drawingPDF(titled wanted: String? = nil) async throws -> Data {
        let evaluation = await built()
        var drawings = contents.drawings
        if let wanted {
            drawings = drawings.filter { $0.title == wanted }
            guard !drawings.isEmpty else {
                throw Failure("There is no drawing called \(wanted). There \(contents.drawings.count == 1 ? "is" : "are"): \(contents.drawings.map(\.title).joined(separator: ", ")).")
            }
        }
        guard !drawings.isEmpty else { throw Failure("The document has no drawing.") }
        let whole = PDFDocument()
        for drawing in drawings {
            let sources = await evaluator.drawingSources(contents.bodies(drawnBy: drawing), in: contents)
            let geometry = DrawingGeometry.build(
                drawing, sources: sources, values: contents.sheetValues(for: drawing, measuring: evaluation)
            )
            guard let data = drawing.rendered(geometry).pdf(), let sheet = PDFDocument(data: data),
                  let page = sheet.page(at: 0) else {
                throw Failure("\(drawing.title) could not be made into a PDF.")
            }
            if drawings.count == 1 { return data }
            whole.insert(page.copy() as! PDFPage, at: whole.pageCount)
        }
        guard let data = whole.dataRepresentation() else { throw Failure("The drawings could not be made into a PDF.") }
        return data
    }

    // MARK: Pictures

    struct Picture {
        var width = 1600
        var height = 1200
        var style = Viewpoint.DrawStyle.shaded
        var view = ViewPreset.isometric
        var isLight = true
        /// Where it is seen from in place of `view`: the way from the
        /// model to the eye, in the document's coordinates, of any length.
        var from: SIMD3<Float>?
        /// A parallel view rather than one in perspective.
        var isParallel = false
        /// Framed so that the model's box just fills the picture, rather
        /// than its sphere, which leaves a flat thing small.
        var fills = false
        /// How many times larger than that it is drawn.
        var magnification: Float = 1
        /// What is at the middle of the picture, in place of the model's
        /// middle.
        var lookAt: SIMD3<Float>?
        /// A plane the model is cut at, with what is in front of it left
        /// out.
        var section: SectionPlane?
        /// How the plane is turned for where it is seen from: to leave
        /// out the side the eye is on, so that the cut is seen, or the far
        /// side; as it is given unless said.
        var sectionLeavesOut: SectionSide?
        /// The one solid drawn, by what the sidebar calls it or its
        /// feature's name, in place of all of them.
        var body: String?
        /// What is drawn over the surfaces, in place of what the style
        /// draws by itself.
        var lines: Viewpoint.Lines?
    }

    enum SectionSide { case near, far }

    /// Where a picture is seen from and how much of the model it shows, as
    /// the command line and the MCP server's `render` are both asked it:
    /// `from` a direction in place of the picture's view, `at` the place at
    /// its middle, `zoom` how many times larger than filling it, `section`
    /// the axis a plane through the model is square to, cut `sectionAt`
    /// along it or through the middle of the model, leaving out the side
    /// nearer the eye unless `sectionFlipped`. The picture is framed to fill
    /// with the model. Gives where it is seen from, in words.
    mutating func aim(
        _ picture: inout Picture, from: SIMD3<Double>? = nil, at: SIMD3<Double>? = nil, zoom: Double? = nil,
        parallel: Bool = false, section: String? = nil, sectionAt: Double? = nil, sectionFlipped: Bool = false
    ) async throws -> String {
        var seen = picture.view.rawValue
        if let from {
            guard simd_length(from) > 0, from.x.isFinite, from.y.isFinite, from.z.isFinite else {
                throw Failure("from is a direction: not [0, 0, 0].")
            }
            picture.from = SIMD3<Float>(from)
            seen = "from [\(Self.text(from.x)), \(Self.text(from.y)), \(Self.text(from.z))]"
        }
        if let at { picture.lookAt = SIMD3<Float>(at) }
        if let zoom {
            guard zoom.isFinite, zoom > 0.01, zoom < 1000 else {
                throw Failure("zoom is how many times larger: more than 0.01 and less than 1000.")
            }
            picture.magnification = Float(zoom)
        }
        picture.isParallel = parallel
        picture.fills = true
        if let section {
            guard let axis = SectionPlane.Axis(rawValue: section) else {
                throw Failure("section is one of: \(SectionPlane.Axis.allCases.map(\.rawValue).joined(separator: ", ")).")
            }
            var position = sectionAt
            if position == nil {
                // Through the middle of what there is to cut.
                let bounds = await built().model.bounds
                guard !bounds.isEmpty else { throw Failure("There is nothing to draw.") }
                position = Double(bounds.center[axis.index])
            }
            picture.section = SectionPlane(axis: axis, position: position ?? 0)
            picture.sectionLeavesOut = sectionFlipped ? .far : .near
            seen += ", cut at \(section) = \(Self.text(position ?? 0))"
        } else if sectionAt != nil || sectionFlipped {
            throw Failure("Say which axis it is cut square to, as section.")
        }
        return seen
    }

    /// A number as a person writes it: no more figures than it has.
    private static func text(_ value: Double) -> String {
        let rounded = (value * 1000).rounded() / 1000
        return rounded == rounded.rounded() ? String(Int(rounded)) : String(rounded)
    }

    /// The model as the canvas would draw it, as a PNG.
    @MainActor
    mutating func render(_ picture: Picture = Picture()) async throws -> Data {
        try Self.png(try await image(picture))
    }

    /// A picture as a PNG.
    static func png(_ image: CGImage) throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
        else { throw Failure("The picture could not be written.") }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw Failure("The picture could not be written.") }
        return data as Data
    }

    @MainActor
    mutating func image(_ picture: Picture = Picture()) async throws -> CGImage {
        var viewpoint = Viewpoint()
        viewpoint.apply(picture.view)
        if let from = picture.from, simd_length(from) > 0 {
            // The way to the eye as the turn about Z and the height above
            // the XY plane (`Turntable.direction`).
            let way = simd_normalize(from)
            viewpoint.elevation = asin(max(-1, min(1, way.z)))
            if abs(way.x) > 1e-6 || abs(way.y) > 1e-6 { viewpoint.azimuth = atan2(way.x, -way.y) }
            viewpoint.roll = 0
        }
        var section = picture.section
        if let plane = section, let side = picture.sectionLeavesOut {
            // A plane leaves out what its normal points to.
            let toEye = simd_dot(SIMD3<Double>(viewpoint.direction), plane.normal)
            if side == .near ? toEye < -1e-6 : toEye > 1e-6 { section = plane.flipped }
        }
        // Built first, so that what is cut is each held thing where its
        // mates put it. Cut, the solids are those already built, and only
        // their meshes are made again.
        // The one solid asked for, found before anything is cut.
        var alone: Feature?
        if let body = picture.body { alone = try await solid(named: body) }
        let whole = await built()
        let made = if let section {
            await evaluator.evaluate(contents, fileName: name, section: section, solving: studies)
        } else {
            whole
        }
        var model = made.model
        if let alone {
            // Its own parts, and the faces a cut leaves on it.
            let own = Set(made.partIDs(of: alone.id) + made.featureIDs.filter { $0.value == alone.id }.map(\.key))
            model = model.hiding(Set(model.parts.map(\.id)).subtracting(own))
        }
        guard !model.bounds.isEmpty else {
            throw Failure(section == nil ? "There is nothing to draw." : "The section leaves nothing to draw.")
        }
        if picture.isParallel { viewpoint.projection = .orthographic }
        viewpoint.drawStyle = picture.style
        viewpoint.fit(model.bounds)
        // A little room round it: the near corner of a box stands
        // forward of the sphere a fit goes by.
        viewpoint.fitRadius = model.bounds.radius * 1.25
        if picture.fills { Self.fill(&viewpoint, with: model, width: picture.width, height: picture.height) }
        if picture.magnification > 0 { viewpoint.zoom = 1 / picture.magnification }
        if let lookAt = picture.lookAt { viewpoint.target = lookAt }
        var appearance = CanvasScene.Appearance()
        appearance.drawStyle = picture.style
        appearance.isLight = picture.isLight
        if let lines = picture.lines { appearance.lines = lines }
        return try await CanvasSnapshot.render(
            model, viewpoint: viewpoint, appearance: appearance,
            size: CGSize(width: picture.width, height: picture.height)
        )
    }

    /// Frames `model` so that it just fills a picture of `width` by
    /// `height`, with a little room round it, as seen from where `viewpoint`
    /// looks. A fit goes by the sphere round the model's box, which leaves
    /// a plate or a rod a third of the picture; this goes by the model's
    /// own points, or for a very large one its box's corners.
    private static func fill(_ viewpoint: inout Viewpoint, with model: DimensionalModel, width: Int, height: Int) {
        let (low, high) = (model.bounds.min, model.bounds.max)
        var corners = (0..<8).map { SIMD3($0 & 1 == 0 ? low.x : high.x, $0 & 2 == 0 ? low.y : high.y, $0 & 4 == 0 ? low.z : high.z) }
        let meshes = model.parts.isEmpty ? [model.mesh] : model.parts.filter { !$0.isPlaceholder }.map(\.mesh)
        let count = meshes.reduce(0) { $0 + $1.vertices.count }
        if count > 0, count <= 2_000_000 { corners = meshes.flatMap { $0.vertices.map(\.position) } }
        let canvas = CGSize(width: width, height: height)
        viewpoint.aspect = Float(canvas.width / max(canvas.height, 1))
        let room = CGRect(origin: .zero, size: canvas).insetBy(dx: canvas.width * 0.05, dy: canvas.height * 0.05)
        viewpoint.frame(corners, in: room, of: canvas, model: model)
        guard viewpoint.projection == .perspective else { return }
        // In perspective that is right at the depth of the box's middle,
        // and its near corners stand larger: back off until they are in.
        for _ in 0..<4 {
            let (eye, up) = viewpoint.camera(in: model)
            let forward = simd_normalize(viewpoint.lookAt(in: model) - eye)
            let right = simd_normalize(simd_cross(forward, up))
            let screenUp = simd_cross(right, forward)
            var reach: Float = 0
            for corner in corners {
                let depth = simd_dot(corner - eye, forward)
                guard depth > 1e-6 else { continue }
                let half = depth * viewpoint.perspectiveHalf
                reach = max(reach, abs(simd_dot(corner - eye, right)) / (half * viewpoint.aspect), abs(simd_dot(corner - eye, screenUp)) / half)
            }
            guard reach > 0, let radius = viewpoint.fitRadius else { return }
            viewpoint.fitRadius = radius * reach / 0.9
        }
    }

    // MARK: Values

    /// The named values and what each comes to: the document's, then
    /// those parts have of their own, each of those as `Part: name`.
    ///
    /// A value worked out from what the model measures is what it comes
    /// to with the model as built, so that is built first.
    mutating func values() async -> [(name: String, value: String)] {
        let report = contents.valueReport(measuring: await built())
        var found = [(name: String, value: String)]()
        for (scope, title) in contents.valueScopeTitles {
            for value in report.scopes[scope]?.names ?? [] {
                found.append((scope == .document ? value.name : "\(title): \(value.name)", value.error ?? value.value))
            }
        }
        // What an instance says over again, as written.
        for feature in contents.features {
            guard case let .instance(instance) = feature.kind else { continue }
            for (name, text) in instance.overrides.sorted(by: { $0.key < $1.key }) {
                found.append(("\(feature.label): \(name)", text))
            }
        }
        return found
    }

    /// What is wrong with a line of the values that names nothing, and so
    /// is in none of `values()`: one Calcium cannot read, and an answer it
    /// cannot work out. Each with where it is, `Document` or the part's or
    /// body's label, and its line there, counted from 1. Nothing written in
    /// the values goes without a word: it comes to something or it is here.
    mutating func valueProblems() async -> [(scope: String, line: Int, problem: String)] {
        let report = contents.valueReport(measuring: await built())
        var found = [(scope: String, line: Int, problem: String)]()
        for (scope, title) in contents.valueScopeTitles {
            guard let told = report.scopes[scope] else { continue }
            let named = Set(told.names.map(\.line))
            let said = told.problems.map { ($0.line, $0.message) }
                + told.answers.filter { $0.error && !named.contains($0.line) }.map { ($0.line, $0.text) }
            for (line, problem) in said.sorted(by: { $0.0 < $1.0 }) { found.append((title, line + 1, problem)) }
        }
        return found
    }

    /// What the model measures of itself, once built: `volume of Peg` and
    /// the rest, each with what it is or why it is not known.
    mutating func measured() async -> [(name: String, value: String)] {
        let evaluation = await built()
        return contents.valueReport(measuring: evaluation).measured.map { ($0.name, $0.value ?? $0.error ?? "") }
    }

    /// Gives a named value a new definition — `8 mm`, `2 * wall` — and
    /// works out again everything that follows from it.
    ///
    /// `name` alone is the document's value of that name, or, when the
    /// document has none, the one part's or body's that has. `Part: name`
    /// is that part's own, by the part's label or its name, and a body's
    /// likewise. A value two of them each have, and the document does not,
    /// has to say which.
    mutating func set(_ name: String, to definition: String) async throws {
        // As built before the change: enough to know what is measured.
        let measured = await built()
        let report = contents.valueReport(measuring: measured)
        let scopes = contents.valueScopeTitles
        func has(_ scope: ValueScope, _ name: String) -> Bool {
            report.scopes[scope]?.names.contains { $0.name == name } == true
        }
        var scope = ValueScope.document
        var wanted = name.trimmingCharacters(in: .whitespaces)
        if let colon = wanted.firstIndex(of: ":") {
            let part = wanted[..<colon].trimmingCharacters(in: .whitespaces)
            wanted = wanted[wanted.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            // An instance: the value as that one showing has it.
            let instances = contents.features.indices.filter {
                contents.features[$0].isInstance && (contents.features[$0].label == part || contents.features[$0].name == part)
            }
            if instances.count == 1, !scopes.contains(where: { $0.title == part }),
               case var .instance(instance) = contents.features[instances[0]].kind {
                let before = contents
                instance.overrides[wanted] = definition
                contents.features[instances[0]].kind = .instance(instance)
                evaluation = nil
                if let problem = contents.variants().problems[contents.features[instances[0]].id] {
                    contents = before
                    throw Failure("\(name) = \(definition): \(problem)")
                }
                return
            }
            // A part, or a body, by the feature it starts from.
            let named = scopes.filter { item in
                switch item.scope {
                case let .part(id), let .body(id): item.title == part || contents.feature(id)?.name == part
                case .document: false
                }
            }
            guard named.count == 1 else {
                throw Failure(named.isEmpty
                    ? "There is no part or body called \(part)." : "More than one part or body is called \(part); use its name.")
            }
            scope = named[0].scope
        } else if !has(.document, wanted) {
            let parts = scopes.filter { $0.scope != .document && has($0.scope, wanted) }
            if parts.count == 1 {
                scope = parts[0].scope
            } else if parts.count > 1 {
                throw Failure("\(wanted) is a value of \(parts.map(\.title).joined(separator: " and ")). Say which, as PART: \(wanted).")
            }
        }
        guard let found = report.scopes[scope]?.names.first(where: { $0.name == wanted }) else {
            let names = await values().map(\.name)
            throw Failure(names.isEmpty
                ? "The document has no named values."
                : "There is no value called \(name). There \(names.count == 1 ? "is" : "are"): \(names.joined(separator: ", ")).")
        }
        var lines = contents.values(in: scope).components(separatedBy: "\n")
        guard lines.indices.contains(found.line) else { throw Failure("\(name) could not be found in the values.") }
        // Where it stood, so that a text set out in a block stays one.
        let indent = lines[found.line].prefix { $0 == " " || $0 == "\t" }
        lines[found.line] = "\(indent)\(wanted) = \(definition)"
        let before = contents
        contents.setValues(lines.joined(separator: "\n"), in: scope)
        contents.resolveValues(since: before)
        contents.nameFasteners()
        evaluation = nil
        let after = contents.valueReport(measuring: measured)
        if let problem = after.scopes[scope]?.names.first(where: { $0.name == wanted })?.error {
            contents = before
            throw Failure("\(name) = \(definition): \(problem)")
        }
    }

    // MARK: Saving

    /// The document as a package's files.
    func package() -> [String: Data] {
        DocumentPackage(contents).files
    }
}

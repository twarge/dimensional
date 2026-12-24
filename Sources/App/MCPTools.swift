// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import CryptoKit
import DimensionalCore
import Foundation
import simd

/// What `dimensional mcp` offers (MCPServer.swift), each tool a function of
/// a document's path: the document as its files hold it now, opened again
/// whenever they have changed, so that what the application saves and
/// what an agent writes are both what the next call sees.
///
/// A document's revision is a digest of its files. `read` gives it, and
/// `edit` and `write` take it back and refuse when the files are no longer
/// what was read: the application may have saved in between, rewriting
/// the text as it writes it.
@MainActor
final class MCPTools {
    struct Failure: LocalizedError {
        var message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }

    private let defaultDocument: String?
    /// The last document opened at each path, with the revision it was
    /// opened at, so that asking twice of an unchanged document builds it
    /// once.
    var opened = [String: (revision: String, document: Headless)]()
    /// The studies being solved, and solved, by document and study
    /// (MCPStudies.swift).
    var studyJobs = [String: StudyJob]()
    /// Sends a notification to the client, between a call and its answer:
    /// how far a study has got. Set by the server.
    var notify: (([String: Any]) -> Void)?

    init(defaultDocument: String?) {
        self.defaultDocument = defaultDocument.flatMap { $0.isEmpty ? nil : $0 }
    }

    // MARK: The tools

    static var names: Set<String> { Set(list.compactMap { $0["name"] as? String }) }

    static let list: [[String: Any]] = [
        tool(
            "check",
            title: "Check a document",
            """
            Read a Dimensional document and build it, as the app would. Says whether the text reads (and if \
            not, the line and what is wrong), which features failed to build and why, each sketch that is not \
            fully constrained, the solids it ends with (volume, box, in mm; for an instance or a pattern of \
            bodies that shows several, how many it `shows`), where its mates put what they \
            hold if the text has it elsewhere, its named values and any line of them Calcium cannot read, and the \
            revision of its files. Run it after every change.
            """,
            ["document": documentProperty, "verbose": boolean("List every feature, not only those with something to say.")]
        ),
        tool(
            "inspect",
            title: "Inspect a solid's faces, edges and corners",
            """
            Every face, edge and corner of one solid, each with the exact Cadmium text that picks it \
            (`plate.end`, `face(Pad.e3, Shell.inner)`, `edge(plate.e0, plate.end)`, \
            `vertex(…)`) and what it is: a plane's point and normal, a cylinder's axis and radius and whether \
            it is a hole, an edge's ends or circle. Copy references from here rather than working them out. \
            Coordinates are in mm, in the solid's own frame; a reference's `near = […]` is written in the \
            document's unit, as its text takes it.
            """,
            [
                "document": documentProperty,
                "solid": string("The solid, by the name the sidebar shows or its last feature's name. Needed when there is more than one."),
                "filter": string("Only what carries a name containing this, as `Pocket` or `plate.e2`."),
                "limit": integer("At most this many of each kind; 200 unless said."),
            ]
        ),
        tool(
            "render",
            title: "Render the model",
            """
            A picture of the model as the app's canvas draws it, as a PNG. Returned as an image, and also \
            written to `path` when one is given. With `sketch`, a picture of that one sketch instead, as its \
            editor shows it: square on, its pieces, dimensions and constraint marks, green where nothing is \
            left free. Look at one after editing a sketch.
            """,
            [
                "document": documentProperty,
                "view": choice(ViewPreset.allCases.map(\.rawValue), "Where it is seen from; isometric unless said."),
                "from": numbers(
                    "Where it is seen from in place of `view`: the way from the model to the eye, [x, y, z] in the model's coordinates, of any length. [1, -1, -0.6] is from the front right, below."
                ),
                "zoom": ["type": "number", "description": "How many times larger than filling the picture; 1 unless said. With `at`, for a close look at one place."],
                "at": numbers("What is at the middle of the picture, [x, y, z] in mm; the middle of the model unless said."),
                "parallel": boolean("A parallel view, with no perspective."),
                "section": choice(
                    SectionPlane.Axis.allCases.map(\.rawValue),
                    "Cut the model square to this axis and leave out the side the eye is on, to see inside: a wall's thickness, a pocket's floor."
                ),
                "sectionAt": ["type": "number", "description": "Where along that axis it is cut, in mm; through the middle of the model unless said."],
                "sectionFlipped": boolean("Leave out the far side rather than the near one."),
                "style": choice(Viewpoint.DrawStyle.allCases.map(\.rawValue), "How it is drawn; shaded unless said."),
                "sketch": string(
                    "Draw this sketch in place of the model, by its name in the text, as `check` gives it: `Plate.Outline`. Takes `zoom`, `width`, `height`, `dark` and `model`, and none of the rest."
                ),
                "model": boolean("With `sketch`: the model drawn behind the sketch, faded back, as the editor has it."),
                "width": integer("Pixels across, 1024 unless said."),
                "height": integer("Pixels down, 768 unless said."),
                "dark": boolean("On a dark background."),
                "path": string("Also write the PNG here: an absolute path."),
            ]
        ),
        tool(
            "read",
            title: "Read a document's files",
            """
            The text of a document's files, with the revision `edit` and `write` need. A package \
            (`.dimensional`) is a folder: model.cadmium holds what is in no part, Parts/*.cadmium each part, \
            Drawings/*.cadmium each drawing, Studies/*.cadmium each study, values.calcium its named values; \
            every .cadmium file is read as more of one document. Without `file`, every text file is returned.
            """,
            ["document": documentProperty, "file": string("One file of the package, as `Parts/Fixture.cadmium`.")]
        ),
        tool(
            "edit",
            title: "Edit a document's text",
            """
            Replace text in one file of a document: `old_text` must occur exactly once (or pass \
            `replace_all`). Nothing is written if the result does not read, unless `force`; the reply then \
            says why, with the line. After writing, the document is checked and the check returned, with the \
            new revision. The app, if it has the document open and unchanged, shows the change at once.
            """,
            [
                "document": documentProperty,
                "file": string("The file to change; model.cadmium, or the document itself when it is one .cadmium file, unless said."),
                "old_text": string("The text to replace, exactly as the file has it."),
                "new_text": string("What to put in its place."),
                "replace_all": boolean("Replace every occurrence of old_text."),
                "revision": string("The revision `read` or the last change gave. Refused if the files have changed since."),
                "force": boolean("Write even though the document will not read, for a change made in several steps."),
            ],
            required: ["old_text", "new_text", "revision"]
        ),
        tool(
            "write",
            title: "Write a document's file",
            """
            Write a whole file of a document, or make a new document: a path ending .dimensional makes a \
            package (write its model.cadmium first), one ending .cadmium a document of one file. Nothing is \
            written if the result does not read, unless `force`. Returns the check of the document as written.
            """,
            [
                "document": documentProperty,
                "file": string("The file to write; model.cadmium unless said."),
                "text": string("The whole file."),
                "revision": string("The revision `read` or the last change gave; needed unless the document is new."),
                "force": boolean("Write even though the document will not read."),
            ],
            required: ["text"]
        ),
        tool(
            "reference",
            title: "How Cadmium is written",
            "How a document's text is written: files, statements, bodies, sketches, constraints, face names, named values. Read it before writing a document.",
            [:]
        ),
        tool(
            "status",
            title: "Which Dimensional is answering",
            """
            The Dimensional build serving these tools: its version, where it is, whether it is sandboxed, the \
            kernel's revision, and whether it is older than the source it was built from or than the build now \
            at its own path, and if so how to bring it up to date.
            """,
            [:]
        ),
    ] + studyTools

    static let instructions = """
        Dimensional is a parametric CAD app. A document is text in Cadmium, the app's own notation: a \
        history of features (sketches, extrusions, fillets, holes, patterns) that the app builds. Change a \
        document by changing its text, then `check` it. Call `reference` once to learn the notation. \
        Workflow: `read` (keep the revision) → `edit` or `write` → read the check in the reply → `inspect` a \
        solid to get the exact names of faces and edges before filleting, chamfering or sketching on them \
        → `render` to see it. Faces are named by the features that made them, so references survive edits \
        upstream; copy them from `inspect`. A sketch's positions need only be rough: its constraints place it. \
        When the app saves, it rewrites the text in its own form (comments dropped, defaults left out): after \
        a refused edit, read again. Every tool takes `document`, the path to a .dimensional \
        package or a .cadmium file; `documents` lists those open in the app. A thermal or structural study is \
        solved by `solve`, which can take minutes and is called again until it is done, and read by `studies`.
        """

    /// Runs one tool: what it says, and whether that is a failure.
    func call(_ name: String, _ arguments: [String: Any], progressToken: Any? = nil) async -> (content: [[String: Any]], isError: Bool) {
        if name != "status", let refusal = AgentAccess.refusal {
            return ([["type": "text", "text": refusal]], true)
        }
        do {
            switch name {
            case "check": return (try await text(check(arguments)), false)
            case "inspect": return (try await text(inspect(arguments)), false)
            case "render": return (try await render(arguments), false)
            case "read": return (try text(read(arguments)), false)
            case "edit": return (try await text(edit(arguments)), false)
            case "write": return (try await text(write(arguments)), false)
            case "reference": return ([["type": "text", "text": Self.reference]], false)
            case "status": return (try text(Self.status()), false)
            case "studies": return (try await text(studies(arguments)), false)
            case "solve": return (try await text(solve(arguments, progressToken: progressToken)), false)
            case "documents": return (try text(documents()), false)
            default: throw Failure("There is no tool called \(name).")
            }
        } catch {
            return ([["type": "text", "text": error.localizedDescription]], true)
        }
    }

    // MARK: check

    private func check(_ arguments: [String: Any]) async throws -> [String: Any] {
        let url = try documentURL(arguments)
        return await check(url, verbose: arguments["verbose"] as? Bool ?? false)
    }

    /// What the document at `url` comes to, as `check` reports it.
    private func check(_ url: URL, verbose: Bool) async -> [String: Any] {
        var report: [String: Any] = ["document": url.path]
        let found: (String, Headless)
        do {
            found = try open(url)
        } catch {
            // None for a path with no document: the digest of nothing would
            // read as a revision of something.
            let files = FileManager.default.fileExists(atPath: url.path) ? try? Self.files(of: url) : nil
            report["revision"] = files.map { Self.revision(of: $0) } ?? NSNull()
            report["reads"] = false
            report["error"] = error.localizedDescription + (error is Failure ? "" : Self.behind)
            return report
        }
        let revision = found.0
        var document = found.1
        report["revision"] = revision
        report["reads"] = true

        let evaluation = await document.built()
        let contents = document.contents
        // Every feature as the text names it, which is what to write.
        let names = contents.textNames
        func written(_ feature: Feature) -> String { names.name(of: feature.id) ?? feature.shortName }
        var failed = [[String: Any]]()
        var warned = [[String: Any]]()
        var every = [[String: Any]]()
        for feature in contents.features {
            let state = evaluation.states[feature.id]
            var entry: [String: Any] = ["feature": written(feature)]
            // A fastener with no name of its own goes by what it is.
            if !feature.isNamed { entry["shownAs"] = feature.label }
            if feature.isSuppressed { entry["suppressed"] = true }
            if let error = state?.error {
                entry["error"] = error
                failed.append(entry)
            } else if let warning = state?.warning {
                entry["warning"] = warning
                warned.append(entry)
            }
            if verbose { every.append(entry) }
        }
        report["features"] = contents.features.count
        report["failed"] = failed
        if !warned.isEmpty { report["warnings"] = warned }
        if verbose { report["every"] = every }

        // Each sketch as the solver finds it, where that is not done.
        var sketches = [[String: Any]]()
        var whole = 0
        for feature in contents.features {
            guard case var .sketch(sketch) = feature.kind else { continue }
            if let built = evaluation.states[feature.id]?.sketch { sketch = built }
            guard let state = try? sketch.solve() else {
                sketches.append(["sketch": written(feature), "status": "could not be solved"])
                continue
            }
            let status: String
            switch state.status {
            case .fullyConstrained:
                whole += 1
                continue
            case let .underConstrained(free): status = "\(free) degree\(free == 1 ? "" : "s") of freedom left"
            case .overConstrained: status = "over-constrained"
            case .conflicting: status = "conflicting constraints: " + state.conflicting.map { "#\($0 + 1)" }.joined(separator: ", ")
            case .redundant: status = "redundant constraints: " + state.redundant.map { "#\($0 + 1)" }.joined(separator: ", ")
            case .malformed: status = "malformed constraints: " + state.malformed.map { "#\($0 + 1)" }.joined(separator: ", ")
            }
            sketches.append(["sketch": written(feature), "status": status])
        }
        if whole + sketches.count > 0 {
            report["sketches"] = ["fullyConstrained": whole, "others": sketches] as [String: Any]
        }

        var solids = [[String: Any]]()
        // What has a shape: not a part or a study, which are listed among
        // the bodies too.
        for (label, feature) in await document.solids() {
            guard let info = evaluation.states[feature.id]?.info else {
                // An instance or a pattern of bodies that shows several
                // solids has no one shape: how many it shows.
                if feature.showsAgain, let shown = evaluation.shownParts[feature.id], !shown.isEmpty {
                    var entry: [String: Any] = ["name": label, "shows": shown.count]
                    if written(feature) != label { entry["feature"] = written(feature) }
                    solids.append(entry)
                }
                continue
            }
            var entry: [String: Any] = ["name": label]
            if written(feature) != label { entry["feature"] = written(feature) }
            entry["volume"] = Self.number(info.volume)
            entry["area"] = Self.number(info.area)
            entry["box"] = ["min": Self.point(info.min), "max": Self.point(info.max)]
            solids.append(entry)
        }
        report["solids"] = solids

        // Where the mates put what they hold, where the text has it
        // somewhere else: all that is built, drawn and measured here is
        // with the things there, and the text is left as it was written.
        if !document.moved.isEmpty || !document.isSettled {
            let known = contents.things
            var mates = [String: Any]()
            let moved = contents.features.compactMap { feature in document.moved.first { $0.id == feature.id } }
            if !moved.isEmpty {
                mates["moved"] = moved.map { thing -> [String: Any] in
                    let placement = known.placement(of: thing)
                    var entry: [String: Any] = ["name": known.label(of: thing), "position": Self.point(placement.position)]
                    if simd_length(placement.rotation.imag) > 1e-12 {
                        entry["axis"] = Self.point(placement.axis)
                        entry["angle"] = Self.number(placement.angle)
                    }
                    return entry
                }
            }
            if !document.isSettled { mates["problem"] = DocumentContents.unsettledMates }
            report["mates"] = mates
        }

        // Its studies, which are not solved here: `studies` and `solve`.
        let studies = contents.features.filter(\.isStudyHead)
        if !studies.isEmpty {
            report["studies"] = studies.map { study -> [String: Any] in
                var entry: [String: Any] = ["study": written(study), "kind": Self.kind(of: study)]
                if study.isSuppressed { entry["suppressed"] = true }
                return entry
            }
        }

        let values = await document.values()
        if !values.isEmpty {
            report["values"] = values.map { ["name": $0.name, "value": $0.value] }
        }
        // A line of the values that names nothing, which Calcium cannot read.
        let valueProblems = await document.valueProblems()
        if !valueProblems.isEmpty {
            report["valueProblems"] = valueProblems.map { ["in": $0.scope, "line": $0.line, "problem": $0.problem] }
        }
        report["ok"] = failed.isEmpty && document.isSettled && valueProblems.isEmpty
        opened[url.path] = (revision, document)
        return report
    }

    // MARK: inspect

    private func inspect(_ arguments: [String: Any]) async throws -> [String: Any] {
        let url = try documentURL(arguments)
        let found = try open(url)
        let revision = found.0
        var document = found.1
        let evaluation = await document.built()
        let solids = await document.solids().filter { evaluation.states[$0.feature.id]?.topology != nil }
        opened[url.path] = (revision, document)
        guard !solids.isEmpty else { throw Failure("The document has no solid. `check` says why.") }

        // Named as the text names things: a face by its feature as that is
        // said in the braces the solid's own statement is in.
        let names = document.contents.textNames
        let feature: Feature
        if let wanted = arguments["solid"] as? String, !wanted.isEmpty {
            let plain = wanted.replacingOccurrences(of: "`", with: "")
            guard let found = solids.first(where: { $0.label == wanted || $0.feature.name == wanted })
                ?? solids.first(where: {
                    $0.feature.shortName == plain || names.name(of: $0.feature.id)?.replacingOccurrences(of: "`", with: "") == plain
                })
            else {
                throw Failure("There is no solid called \(wanted). There \(solids.count == 1 ? "is" : "are"): \(solids.map(\.label).joined(separator: ", ")).")
            }
            feature = found.feature
        } else {
            guard solids.count == 1 else {
                throw Failure("The document has \(solids.count) solids; say which, as `solid`: \(solids.map(\.label).joined(separator: ", ")).")
            }
            feature = solids[0].feature
        }
        guard let topology = evaluation.states[feature.id]?.topology else {
            throw Failure("\(feature.label) has no faces to list.")
        }
        let landmarks = await document.evaluator.landmarks(of: [feature.id])[feature.id]?.landmarks
        let filter = (arguments["filter"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let limit = max(1, (arguments["limit"] as? Int) ?? 200)
        func said(_ name: String) -> String { names.said(beside: feature.id) { names.face(name) } }
        func kept(_ names: [String]) -> Bool {
            guard let filter else { return true }
            return names.contains { $0.contains(filter) || said($0).contains(filter) }
        }

        let references = topology.references()
        var faces = [[String: Any]]()
        var faceCount = 0
        for index in topology.faces.indices {
            let face = topology.faces[index]
            guard kept(face.names) else { continue }
            faceCount += 1
            guard faces.count < limit else { continue }
            var entry: [String: Any] = ["names": face.names.map(said)]
            entry["reference"] = names.said(beside: feature.id) { references.faces[index]?.scriptText } ?? NSNull()
            if let landmarks, landmarks.faces.indices.contains(index) {
                entry.merge(Self.describe(landmarks.faces[index])) { first, _ in first }
            }
            if entry["at"] == nil, let at = face.at { entry["at"] = Self.point(at) }
            faces.append(entry)
        }

        var edges = [[String: Any]]()
        var edgeCount = 0
        for index in topology.edges.indices {
            let between = topology.edges[index].faces.compactMap {
                topology.faces.indices.contains($0 - 1) ? topology.faces[$0 - 1].names : nil
            }.flatMap { $0 }
            guard kept(between) else { continue }
            edgeCount += 1
            guard edges.count < limit else { continue }
            var entry: [String: Any] = ["reference": names.said(beside: feature.id) { references.edges[index]?.scriptText } ?? NSNull()]
            if let landmarks, landmarks.edges.indices.contains(index) {
                entry.merge(Self.describe(landmarks.edges[index])) { first, _ in first }
            }
            edges.append(entry)
        }

        var corners = [[String: Any]]()
        var cornerCount = 0
        for index in topology.vertices.indices {
            let vertex = topology.vertices[index]
            let meeting = vertex.faces.compactMap {
                topology.faces.indices.contains($0 - 1) ? topology.faces[$0 - 1].names : nil
            }.flatMap { $0 }
            guard kept(meeting) else { continue }
            cornerCount += 1
            guard corners.count < limit else { continue }
            corners.append([
                "reference": names.said(beside: feature.id) { topology.reference(toVertex: index + 1)?.scriptText } ?? NSNull(),
                "at": Self.point(vertex.at),
            ])
        }

        var report: [String: Any] = [
            "document": url.path, "revision": revision, "solid": feature.label,
            "faces": faces, "edges": edges, "corners": corners,
        ]
        if let written = names.name(of: feature.id), written != feature.label { report["feature"] = written }
        if faceCount > faces.count || edgeCount > edges.count || cornerCount > corners.count {
            report["truncated"] = ["faces": faceCount, "edges": edgeCount, "corners": cornerCount]
        }
        return report
    }

    private static func describe(_ face: SolidLandmarks.Face) -> [String: Any] {
        switch face {
        case let .plane(at, normal):
            ["kind": "plane", "at": point(at), "normal": point(normal)]
        case let .cylinder(at, axis, radius, isInner):
            ["kind": "cylinder", "at": point(at), "axis": point(axis), "radius": number(radius), "hole": isInner]
        case let .cone(at, axis, isInner):
            ["kind": "cone", "at": point(at), "axis": point(axis), "hole": isInner]
        case let .sphere(at, radius, isInner):
            ["kind": "sphere", "at": point(at), "radius": number(radius), "hole": isInner]
        case let .torus(at, axis):
            ["kind": "torus", "at": point(at), "axis": point(axis)]
        case .other:
            ["kind": "other"]
        }
    }

    private static func describe(_ edge: SolidLandmarks.Edge) -> [String: Any] {
        switch edge {
        case let .line(from, to):
            ["kind": "line", "from": point(from), "to": point(to), "length": number(simd_length(to - from))]
        case let .circle(at, axis, radius, isFull):
            ["kind": isFull ? "circle" : "arc", "center": point(at), "axis": point(axis), "radius": number(radius)]
        case .other:
            ["kind": "other"]
        }
    }

    // MARK: render

    private func render(_ arguments: [String: Any]) async throws -> [[String: Any]] {
        let url = try documentURL(arguments)
        let found = try open(url)
        let revision = found.0
        var document = found.1
        var picture = Headless.Picture()
        picture.width = arguments["width"] as? Int ?? 1024
        picture.height = arguments["height"] as? Int ?? 768
        guard (16...4096).contains(picture.width), (16...4096).contains(picture.height) else {
            throw Failure("width and height are 16 to 4096 pixels.")
        }
        if let view = arguments["view"] as? String {
            guard let found = ViewPreset(rawValue: view) else {
                throw Failure("view is one of: \(ViewPreset.allCases.map(\.rawValue).joined(separator: ", ")).")
            }
            picture.view = found
        }
        if let style = arguments["style"] as? String {
            guard let found = Viewpoint.DrawStyle(rawValue: style) else {
                throw Failure("style is one of: \(Viewpoint.DrawStyle.allCases.map(\.rawValue).joined(separator: ", ")).")
            }
            picture.style = found
        }
        picture.isLight = !(arguments["dark"] as? Bool ?? false)
        if let sketch = arguments["sketch"] as? String, !sketch.isEmpty {
            // Seen one way and drawn one way: what says otherwise is
            // refused, not passed over.
            let model = ["view", "from", "at", "section", "sectionAt", "style"].filter { arguments[$0] != nil }
                + ["parallel", "sectionFlipped"].filter { arguments[$0] as? Bool == true }
            guard model.isEmpty else {
                throw Failure(
                    "\(model.joined(separator: ", ")) \(model.count == 1 ? "is" : "are") for a picture of the model. A sketch is drawn square on, as its editor shows it, and takes zoom, width, height, dark and model."
                )
            }
            var drawing = Headless.SketchPicture(sketch: sketch)
            (drawing.width, drawing.height) = (picture.width, picture.height)
            drawing.isLight = picture.isLight
            drawing.magnification = (arguments["zoom"] as? NSNumber)?.doubleValue ?? 1
            drawing.showsModel = arguments["model"] as? Bool ?? false
            let (png, drawn) = try await document.render(drawing)
            opened[url.path] = (revision, document)
            return try pictured(
                png, "\(url.lastPathComponent), sketch \(drawn.name), \(drawn.status.lowercased()), revision \(revision)", arguments
            )
        }
        guard arguments["model"] as? Bool != true else {
            throw Failure("model draws the model behind a sketch: say which, as sketch.")
        }
        /// Three numbers given as `name`.
        func three(_ name: String) throws -> SIMD3<Double>? {
            guard let given = arguments[name] else { return nil }
            guard let list = given as? [Any], list.count == 3 else { throw Failure("\(name) is three numbers: [x, y, z].") }
            let read = list.compactMap { ($0 as? NSNumber)?.doubleValue }
            guard read.count == 3, read.allSatisfy(\.isFinite) else { throw Failure("\(name) is three numbers: [x, y, z].") }
            return SIMD3(read[0], read[1], read[2])
        }
        let seen = try await document.aim(
            &picture, from: try three("from"), at: try three("at"), zoom: (arguments["zoom"] as? NSNumber)?.doubleValue,
            parallel: arguments["parallel"] as? Bool ?? false, section: arguments["section"] as? String,
            sectionAt: (arguments["sectionAt"] as? NSNumber)?.doubleValue,
            sectionFlipped: arguments["sectionFlipped"] as? Bool ?? false
        )
        let png = try await document.render(picture)
        opened[url.path] = (revision, document)
        return try pictured(png, "\(url.lastPathComponent), \(seen), \(picture.style.rawValue), revision \(revision)", arguments)
    }

    /// A picture as `render` answers with it: the image, and what it is
    /// of; written to `path` too where one is given.
    private func pictured(_ png: Data, _ what: String, _ arguments: [String: Any]) throws -> [[String: Any]] {
        var said = what
        if let path = arguments["path"] as? String, !path.isEmpty {
            let out = Self.url(path)
            try png.write(to: out, options: .atomic)
            said += "; written to \(out.path)"
        }
        return [
            ["type": "image", "data": png.base64EncodedString(), "mimeType": "image/png"],
            ["type": "text", "text": said],
        ]
    }

    // MARK: read, edit, write

    private func read(_ arguments: [String: Any]) throws -> [String: Any] {
        let url = try documentURL(arguments)
        let files = try Self.files(of: url)
        var report: [String: Any] = ["document": url.path, "revision": Self.revision(of: files)]
        if let file = arguments["file"] as? String, !file.isEmpty {
            let path = try Self.path(file, in: url, files: files)
            guard let data = files[path] else {
                throw Failure("The document has no \(file). It has: \(files.keys.sorted().joined(separator: ", ")).")
            }
            guard let text = String(data: data, encoding: .utf8) else {
                throw Failure("\(file) is not text (\(data.count) bytes).")
            }
            report["files"] = [["file": path, "text": text]]
            return report
        }
        var listed = [[String: Any]]()
        for path in files.keys.sorted() {
            let data = files[path]!
            if Self.isText(path), let text = String(data: data, encoding: .utf8) {
                listed.append(["file": path, "text": text])
            } else {
                listed.append(["file": path, "bytes": data.count])
            }
        }
        report["files"] = listed
        // The text is there to read; the document is not, by this one.
        do {
            try Cadmium.refuseNewer(files)
        } catch let newer as NewerCadmium {
            report["refused"] = newer.localizedDescription
        } catch {}
        return report
    }

    private func edit(_ arguments: [String: Any]) async throws -> [String: Any] {
        let url = try documentURL(arguments)
        guard let old = arguments["old_text"] as? String, !old.isEmpty else { throw Failure("Say what to replace, as old_text.") }
        guard let new = arguments["new_text"] as? String else { throw Failure("Say what to put in its place, as new_text.") }
        var files = try Self.files(of: url)
        try Self.expect(arguments["revision"] as? String, of: files)
        let path = try Self.path(arguments["file"] as? String, in: url, files: files)
        guard let data = files[path], let text = String(data: data, encoding: .utf8) else {
            throw Failure("The document has no text file \(path). It has: \(files.keys.sorted().joined(separator: ", ")).")
        }
        let count = text.components(separatedBy: old).count - 1
        guard count > 0 else { throw Failure("\(path) does not contain old_text. Read it again: it may have been saved in the app's own form.") }
        let replaceAll = arguments["replace_all"] as? Bool ?? false
        guard count == 1 || replaceAll else {
            throw Failure("old_text occurs \(count) times in \(path). Give more of the text round it, or pass replace_all.")
        }
        let changed: String
        if replaceAll {
            changed = text.replacingOccurrences(of: old, with: new)
        } else {
            let range = text.range(of: old)!
            changed = text.replacingCharacters(in: range, with: new)
        }
        files[path] = Data(changed.utf8)
        return try await commit(files, changing: path, at: url, force: arguments["force"] as? Bool ?? false)
    }

    private func write(_ arguments: [String: Any]) async throws -> [String: Any] {
        let url = try documentURL(arguments)
        guard let text = arguments["text"] as? String else { throw Failure("Say what to write, as text.") }
        let exists = FileManager.default.fileExists(atPath: url.path)
        var files = [String: Data]()
        if exists {
            files = try Self.files(of: url)
            try Self.expect(arguments["revision"] as? String, of: files)
        } else {
            guard ["dimensional", "cadmium"].contains(url.pathExtension.lowercased()) else {
                throw Failure("A new document's path ends in .dimensional (a package) or .cadmium (one file).")
            }
        }
        let path = try Self.path(arguments["file"] as? String, in: url, files: files)
        files[path] = Data(text.utf8)
        return try await commit(files, changing: path, at: url, force: arguments["force"] as? Bool ?? false)
    }

    /// Writes the file at `path` of `files` into the document at `url`, if
    /// the document then reads, and checks it.
    private func commit(_ files: [String: Data], changing path: String, at url: URL, force: Bool) async throws -> [String: Any] {
        let isPackage = Self.isPackage(url)
        // Not even with force: what a newer Dimensional wrote is not this
        // one's to write over, nor is a newer version this one's to write.
        do {
            try Cadmium.refuseNewer(at: url)
            try Cadmium.refuseNewer(files)
        } catch let newer as NewerCadmium {
            throw Failure("Not written: \(newer.localizedDescription)")
        } catch {}
        do {
            if isPackage {
                _ = try DocumentPackage(files: files).contents()
            } else {
                _ = try DocumentContents.open(files[path]!, fileExtension: "cadmium", name: url.deletingPathExtension().lastPathComponent)
            }
        } catch {
            if !force { throw Failure("Not written: the document would not read. \(error.localizedDescription)\(Self.behind)") }
        }
        let target = isPackage ? url.appendingPathComponent(path) : url
        try Self.coordinatedWrite(files[path]!, to: target)
        opened[url.path] = nil
        var report = await check(url, verbose: false)
        report["written"] = path
        return report
    }

    /// Writes as the system's file coordination has a writer do it, so
    /// that the application, if it has the document open, is told.
    private static func coordinatedWrite(_ data: Data, to url: URL) throws {
        var coordination: NSError?
        var failure: Error?
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: url, options: .forReplacing, error: &coordination) { url in
            do {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: url, options: .atomic)
            } catch {
                failure = error
            }
        }
        if let error = coordination ?? failure { throw error }
    }

    // MARK: status

    static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown"
    }

    private static func status() throws -> [String: Any] {
        let bundle = Bundle.main
        return [
            "server": "dimensional",
            "version": appVersion,
            "build": bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown",
            "bundle": bundle.bundleURL.path,
            "bundleIdentifier": bundle.bundleIdentifier ?? NSNull(),
            "executable": bundle.executablePath ?? CommandLine.arguments[0],
            "sandboxed": isSandboxed,
            "kernel": Kernel.version,
            "mode": "disk",
            "agents": AgentAccess.refusal ?? "on",
        ].merging(age()) { first, _ in first }
    }

    /// How old the running build is, and what to do where it is behind.
    private static func age() -> [String: Any] {
        let age = BuildAge.report
        var report: [String: Any] = ["upToDate": !age.isStale]
        let format = ISO8601DateFormatter()
        format.timeZone = .current
        if let running = age.running { report["built"] = format.string(from: running) }
        if let source = age.source { report["source"] = source.path }
        if let replaced = age.replaced { report["builtSince"] = format.string(from: replaced) }
        if age.newer > 0 {
            report["sourceChangedSince"] = age.newer
            if let newest = age.newest { report["newestChange"] = "\(newest.path), \(format.string(from: newest.date))" }
        }
        if let advice = age.advice { report["advice"] = advice }
        return report
    }

    /// What a refusal to read adds where the server is behind its source:
    /// the text may be what a newer Dimensional writes.
    static var behind: String {
        BuildAge.report.advice.map { " (\($0))" } ?? ""
    }

    // MARK: Documents

    func documentURL(_ arguments: [String: Any]) throws -> URL {
        guard let path = (arguments["document"] as? String).flatMap({ $0.isEmpty ? nil : $0 }) ?? defaultDocument else {
            throw Failure("Say which document, as `document`: the path to a .dimensional package or a .cadmium file.")
        }
        return Self.url(path)
    }

    /// A path as the agent means it. `~` is the user's home: inside the App
    /// Sandbox the process's own home is its container, and a path there
    /// would be another document than the one asked for.
    private static func url(_ path: String) -> URL {
        var expanded = path
        if path == "~" || path.hasPrefix("~/") {
            let home = getpwuid(getuid()).map { String(cString: $0.pointee.pw_dir) } ?? NSHomeDirectory()
            expanded = home + path.dropFirst()
        }
        let base = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
        return URL(fileURLWithPath: expanded, relativeTo: base).standardizedFileURL
    }

    static var isSandboxed: Bool { ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil }

    /// Refuses, saying why, a document the App Sandbox keeps this process
    /// from: there a folder it may not read looks empty rather than failing,
    /// and would be reported as a document with no model.cadmium.
    static func reach(_ url: URL) throws {
        guard isSandboxed else { return }
        var isDirectory: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
        let readable: Bool
        if exists {
            readable = isDirectory.boolValue
                ? (try? FileManager.default.contentsOfDirectory(atPath: url.path)) != nil
                : FileManager.default.isReadableFile(atPath: url.path)
        } else {
            readable = FileManager.default.isWritableFile(atPath: url.deletingLastPathComponent().path)
        }
        guard !readable else { return }
        throw Failure("""
            This Dimensional is sandboxed (the App Store build), and the sandbox keeps it from \(url.path). \
            It can reach only its own folders and iCloud Drive's Dimensional folder. Use the Developer ID or a \
            source build of Dimensional for documents elsewhere.
            """)
    }

    /// The document at `url` as its files hold it now, and their revision:
    /// the one opened last if they have not changed since.
    func open(_ url: URL) throws -> (String, Headless) {
        try Self.reach(url)
        guard FileManager.default.fileExists(atPath: url.path) else { throw Failure("There is no document at \(url.path).") }
        let revision = Self.revision(of: try Self.files(of: url))
        if let last = opened[url.path], last.revision == revision { return last }
        // Its studies are not solved here, which can take minutes, but by
        // `solve` (MCPStudies.swift).
        var document = try Headless(opening: url, kept: Self.kept)
        document.studies = .apart
        opened[url.path] = (revision, document)
        return (revision, document)
    }

    private static func isPackage(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) { return isDirectory.boolValue }
        return url.pathExtension.lowercased() == "dimensional"
    }

    /// The document's files: a package's own (not a README or a `.git`
    /// someone keeps in it), or the one file a document of one file is.
    static func files(of url: URL) throws -> [String: Data] {
        try reach(url)
        guard FileManager.default.fileExists(atPath: url.path) else { return [:] }
        if let missing = notDownloaded(url) { throw Failure(missing) }
        do {
            if isPackage(url) { return DocumentPackage.document(try DocumentPackage(directory: url).files) }
            return [url.lastPathComponent: try Data(contentsOf: url)]
        } catch {
            throw unreadable(url, error)
        }
    }

    /// The file `file` names in the document, or the one it has by default.
    private static func path(_ file: String?, in url: URL, files: [String: Data]) throws -> String {
        guard isPackage(url) else {
            if let file, !file.isEmpty, file != url.lastPathComponent {
                throw Failure("\(url.lastPathComponent) is a document of one file; it has no \(file).")
            }
            return url.lastPathComponent
        }
        guard let file = file.flatMap({ $0.isEmpty ? nil : $0 }) else { return DocumentPackage.modelFile }
        let path = file.hasPrefix("/") ? String(file.drop { $0 == "/" }) : file
        guard !path.split(separator: "/").contains(where: { $0 == ".." || $0 == "." }) else {
            throw Failure("\(file) is not a file of the package.")
        }
        return path
    }

    private static func isText(_ path: String) -> Bool {
        ["cadmium", "calcium", "txt", "md"].contains((path as NSString).pathExtension.lowercased())
    }

    /// A digest of the files, which changes when any of them does.
    static func revision(of files: [String: Data]) -> String {
        var hash = SHA256()
        for path in files.keys.sorted() {
            hash.update(data: Data(path.utf8))
            hash.update(data: Data([0]))
            hash.update(data: files[path]!)
            hash.update(data: Data([0]))
        }
        return hash.finalize().prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    private static func expect(_ given: String?, of files: [String: Data]) throws {
        let now = revision(of: files)
        guard let given, !given.isEmpty else {
            throw Failure("Pass the revision `read` gave (it is now \(now)), so that nothing saved since is written over.")
        }
        guard given == now else {
            throw Failure("The document has changed since revision \(given); it is now \(now). Read it again before changing it.")
        }
    }

    // MARK: Answers

    private func text(_ report: [String: Any]) throws -> [[String: Any]] {
        try Self.text(report)
    }

    static func text(_ report: [String: Any]) throws -> [[String: Any]] {
        let data = try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys, .withoutEscapingSlashes])
        return [["type": "text", "text": String(decoding: data, as: UTF8.self)]]
    }

    /// To a ten-thousandth of a millimeter, and written as short as that
    /// allows: JSONSerialization writes a Double to seventeen figures,
    /// 0.40000000000000002 for 0.4, and a decimal number as it is.
    static func number(_ value: Double) -> NSNumber {
        let rounded = (value * 10_000).rounded() / 10_000
        return NSDecimalNumber(string: "\(rounded == 0 ? 0 : rounded)")
    }

    static func point(_ value: SIMD3<Double>) -> [NSNumber] {
        [number(value.x), number(value.y), number(value.z)]
    }

    static let documentProperty: [String: Any] = [
        "type": "string",
        "description": "The document: a path to a .dimensional package or a .cadmium file, absolute or from the server's folder. DIMENSIONAL_DOCUMENT, where set, is used when this is left out.",
    ]

    static func string(_ description: String) -> [String: Any] { ["type": "string", "description": description] }
    static func integer(_ description: String) -> [String: Any] { ["type": "integer", "description": description] }
    static func boolean(_ description: String) -> [String: Any] { ["type": "boolean", "description": description] }
    /// Three numbers: a point or a direction.
    static func numbers(_ description: String) -> [String: Any] {
        ["type": "array", "items": ["type": "number"], "minItems": 3, "maxItems": 3, "description": description]
    }
    private static func choice(_ values: [String], _ description: String) -> [String: Any] {
        ["type": "string", "enum": values, "description": description]
    }

    static func tool(
        _ name: String, title: String, _ description: String, _ properties: [String: Any], required: [String] = []
    ) -> [String: Any] {
        var schema: [String: Any] = ["type": "object", "properties": properties]
        if !required.isEmpty { schema["required"] = required }
        let readOnly = !["edit", "write"].contains(name)
        return [
            "name": name, "title": title, "description": description, "inputSchema": schema,
            "annotations": ["readOnlyHint": readOnly, "destructiveHint": false, "openWorldHint": false],
        ]
    }
}

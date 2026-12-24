// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import Foundation
import SwiftUI

/// Where the program starts: as a command, when its first word is one, and
/// otherwise as the application.
@main
enum Main {
    static func main() {
        let arguments = Array(CommandLine.arguments.dropFirst())
        if let first = arguments.first, CommandLineTool.commands.contains(first) {
            Task { @MainActor in
                exit(await CommandLineTool.run(arguments))
            }
            // The command is run by the main thread itself, in its run
            // loop, not by whichever thread `dispatchMain` would hand the
            // main queue to: a sketch's picture is drawn by SwiftUI
            // (`Headless.image(_: SketchPicture)`), which waits for the
            // process's own main thread and would wait for ever.
            while true { RunLoop.main.run(mode: .default, before: .distantFuture) }
        }
        // A word that is neither a command nor a document is a command
        // mistyped, or one there is not: said so, where the application
        // opening instead would leave a script waiting for it.
        if let first = arguments.first, CommandLineTool.isMistaken(first) {
            CommandLineTool.complain("There is no command '\(first)', nor a file of that name. 'dimensional help' lists the commands.")
            exit(2)
        }
        #if DEBUG && !os(visionOS)
        ScreenshotMode.start()
        #endif
        Onboarding.start()
        DimensionalApp.main()
    }
}

/// Dimensional from a shell or a script, with no window:
///
///     dimensional export Bracket.dimensional
///     dimensional export-step Bracket.dimensional -o Bracket.step
///     dimensional set Bracket.dimensional "wall=3 mm" -o Thick.dimensional
///
/// `dimensional` is the application's own executable,
/// `Dimensional.app/Contents/MacOS/Dimensional`, by whatever name it is
/// linked under. Nothing is printed but what was asked for and what went
/// wrong, and the exit status is 0 only when all of it worked.
@MainActor
enum CommandLineTool {
    nonisolated static let commands: Set<String> = [
        "export", "export-step", "export-pdf", "export-usdz", "export-stl", "export-3mf", "export-dxf", "render", "set", "save", "values", "solids", "bom", "mcp", "help",
    ]

    /// Whether the program's first word was meant for a command and is
    /// none. A setting, `-agentAccess NO`, is not, and nor is what is a
    /// file, or is written as one: a path, or a name with an extension.
    nonisolated static func isMistaken(_ word: String) -> Bool {
        !word.isEmpty && !word.hasPrefix("-") && !word.contains("/") && !word.contains(".")
            && !commands.contains(word) && !FileManager.default.fileExists(atPath: word)
    }

    static let usage = """
    usage: dimensional COMMAND FILE [OPTIONS]

    FILE is anything Dimensional opens: .dimensional, a document as one .cadmium, .FCStd, .step,
    or a mesh as .stl, .obj or .3mf.

      export      FILE [--into DIR] [--all]          what the document's Export sidebar chooses:
                                   the model as STEP, FreeCAD and 3MF, drawings as PDF
                                   or what each is exported as (SVG, DXF, PNG, JPEG),
                                   renders as JPEG, bills of materials as CSV. One file goes beside FILE, named
                                   after it; more go in "NAME Exports/" beside it.
                                   --into DIR places them as if FILE were in DIR;
                                   --all exports everything, chosen or not. Prints
                                   each file written; exits 1 if any could not be
                                   made or a feature failed to build
      export-step FILE -o OUT.step [--body NAME]     one solid as STEP
      export-stl  FILE -o OUT.stl  [--body NAME]     the solids, or one, as binary STL
      export-3mf  FILE -o OUT.3mf  [--body NAME]     the solids, or one, as 3MF: millimeters,
                                   each body named and colored, an instance placed
      export-usdz FILE -o OUT.usdz                   the model as USDZ, with its materials
      export-pdf  FILE -o OUT.pdf  [--drawing TITLE] a drawing, or all of them, as PDF
      export-dxf  FILE -o OUT.dxf  [--drawing TITLE] a drawing as DXF: the sheet at 1:1 in
                                   millimeters, a layer for each kind of line
      render      FILE -o OUT.png  [--size WxH] [--style shaded|visualized|wireframe|xray]
                                   [--view isometric|front|top|right|rear|bottom|left] [--dark]
                                   [--lines none|edges,hidden,sketches]
                                   [--from X,Y,Z] [--at X,Y,Z] [--zoom N] [--parallel]
                                   [--section x|y|z [--section-at N] [--section-flipped]]
                                   [--body NAME]
                                   [--sketch NAME [--model]]
                                   a picture of the model, as the canvas draws it:
                                   --from looks from that way in place of --view (1,-1,0.6
                                   is from the front right, above), framed so the model
                                   fills it; --at puts that place in the middle and
                                   --zoom draws it N times larger; --parallel takes the
                                   perspective out; --section cuts the model square to an
                                   axis, through its middle or at --section-at, leaving out
                                   the side toward the eye, or with --section-flipped the
                                   far side; --body draws that solid alone; --lines says which
                                   lines are drawn over it. --sketch draws one sketch in place
                                   of the model, as its editor shows it: square on and filling
                                   the picture, its pieces, dimensions and constraint marks,
                                   named as the text names it (Plate.Outline); --model draws
                                   the model behind it, faded back. Of the rest a sketch
                                   takes --size, --zoom and --dark
      set         FILE NAME=VALUE… [-o OUT.dimensional]
                                   change named values and save, in place without -o;
                                   a part's own value is "PART: NAME=VALUE", and what
                                   one instance changes is "INSTANCE: NAME=VALUE"
      save        FILE -o OUT.dimensional            save as a document, with its Finder pictures
      values      FILE                               the named values and what they come to,
                                                     a part's own as PART: NAME, and then
                                                     what the model measures: volume of BODY…
      solids      FILE                               the solids the history ends with
      bom         FILE [--bom NAME] [-o OUT.csv]     a bill of materials as CSV, printed without -o:
                                   the one named, or the document's first, or with
                                   none, one of the whole document
      mcp                                            serve the Model Context Protocol on standard
                                   input and output, for Claude and Codex: check, inspect,
                                   render, read and edit documents (no FILE; each tool
                                   names its document, or DIMENSIONAL_DOCUMENT does)
    """

    static func run(_ arguments: [String]) async -> Int32 {
        var words = arguments
        let command = words.removeFirst()
        if command == "help" {
            print(usage)
            return 0
        }
        if command == "mcp" { return await MCPServer.run() }
        // Options that take a word, then what is left.
        var options = [String: String]()
        var flags = Set<String>()
        var rest = [String]()
        var index = 0
        while index < words.count {
            let word = words[index]
            if ["-o", "--body", "--drawing", "--size", "--style", "--view", "--lines", "--into", "--bom", "--from", "--at", "--zoom", "--section",
                "--section-at", "--sketch"].contains(word), index + 1 < words.count {
                options[word] = words[index + 1]
                index += 2
            } else if word.hasPrefix("--") {
                flags.insert(word)
                index += 1
            } else {
                rest.append(word)
                index += 1
            }
        }
        guard let path = rest.first else {
            complain(usage)
            return 2
        }
        let url = URL(fileURLWithPath: path)
        do {
            var document = try Headless(opening: url)
            // No file an export writes has a study's results in it, and
            // solving them can take minutes.
            if command.hasPrefix("export") { document.studies = .apart }
            func output() throws -> URL {
                guard let out = options["-o"] else { throw Headless.Failure("Say where to write, with -o.") }
                return URL(fileURLWithPath: out)
            }
            switch command {
            case "export":
                /// The document with what is to be exported chosen.
                func chosen(_ contents: DocumentContents) -> DocumentContents {
                    guard flags.contains("--all") else { return contents }
                    var contents = contents
                    contents.exports.step = true
                    contents.exports.fcstd = true
                    contents.exports.threeMF = true
                    contents.exports.drawings = Set(contents.drawings.map(\.name))
                    contents.exports.boms = Set(contents.boms.lists.map(\.name))
                    for index in contents.exports.renders.indices { contents.exports.renders[index].isEnabled = true }
                    return contents
                }
                let asked = chosen(document.contents)
                let plan = ExportPlan(asked.exports, contents: asked, name: document.name)
                guard !plan.jobs.isEmpty else {
                    throw Headless.Failure("It exports nothing. Choose exports in the app's Export sidebar, or pass --all.")
                }
                let besides = options["--into"].map {
                    URL(fileURLWithPath: $0, isDirectory: true).appendingPathComponent(url.lastPathComponent)
                } ?? url
                // What is exported is of the document as built, its held
                // things where their mates put them.
                _ = await document.built()
                let contents = chosen(document.contents)
                let result = await ExportWriter.write(plan, contents: contents, besides: besides, from: document)
                for output in result.outputs { print(output.path) }
                for note in result.notes { complain(note) }
                for failure in result.failures { complain(failure) }
                if !result.failures.isEmpty {
                    for error in await document.errors() { complain(error) }
                    return 1
                }
            case "export-step":
                try await document.step(body: options["--body"]).write(to: try output())
            case "export-stl":
                try await document.stl(body: options["--body"]).write(to: try output())
            case "export-3mf":
                try await document.threeMF(body: options["--body"]).write(to: try output())
            case "export-usdz":
                try await document.usdz().write(to: try output())
            case "export-pdf":
                try await document.drawingPDF(titled: options["--drawing"]).write(to: try output())
            case "export-dxf":
                try await document.drawingDXF(titled: options["--drawing"]).write(to: try output())
            case "render":
                var picture = Headless.Picture()
                if let size = options["--size"] {
                    let parts = size.lowercased().split(separator: "x").compactMap { Int($0) }
                    guard parts.count == 2, parts.allSatisfy({ (16...8192).contains($0) }) else {
                        throw Headless.Failure("--size is WIDTHxHEIGHT in pixels, as in 1600x1200.")
                    }
                    (picture.width, picture.height) = (parts[0], parts[1])
                }
                if let style = options["--style"] {
                    guard let found = Viewpoint.DrawStyle(rawValue: style) else {
                        throw Headless.Failure("--style is one of: \(Viewpoint.DrawStyle.allCases.map(\.rawValue).joined(separator: ", ")).")
                    }
                    picture.style = found
                }
                if let view = options["--view"] {
                    guard let found = ViewPreset(rawValue: view) else {
                        throw Headless.Failure("--view is one of: \(ViewPreset.allCases.map(\.rawValue).joined(separator: ", ")).")
                    }
                    picture.view = found
                }
                if let lines = options["--lines"] {
                    let words = Set(lines.split(separator: ",").map(String.init))
                    guard words == ["none"] || words.isSubset(of: ["edges", "hidden", "sketches"]) else {
                        throw Headless.Failure("--lines is none, or any of edges, hidden, sketches, as in edges,sketches.")
                    }
                    picture.lines = Viewpoint.Lines(
                        edges: words.contains("edges"), hiddenEdges: words.contains("hidden"), sketches: words.contains("sketches")
                    )
                }
                picture.isLight = !flags.contains("--dark")
                /// Three numbers given as X,Y,Z.
                func three(_ option: String) throws -> SIMD3<Double>? {
                    guard let given = options[option] else { return nil }
                    let read = given.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
                    guard read.count == 3, read.allSatisfy(\.isFinite) else { throw Headless.Failure("\(option) is three numbers: X,Y,Z.") }
                    return SIMD3(read[0], read[1], read[2])
                }
                func number(_ option: String) throws -> Double? {
                    guard let given = options[option] else { return nil }
                    guard let read = Double(given), read.isFinite else { throw Headless.Failure("\(option) is a number.") }
                    return read
                }
                if let sketch = options["--sketch"] {
                    // A sketch is seen one way, square on, and drawn one
                    // way: what says otherwise is refused, not passed over.
                    let model = ["--style", "--view", "--lines", "--from", "--at", "--section", "--section-at", "--body"]
                        .filter { options[$0] != nil } + ["--parallel", "--section-flipped"].filter(flags.contains)
                    guard model.isEmpty else {
                        throw Headless.Failure(
                            "\(model.joined(separator: ", ")) \(model.count == 1 ? "is" : "are") for a picture of the model. A sketch is drawn square on, as its editor shows it, and takes --size, --zoom, --dark and --model."
                        )
                    }
                    var drawing = Headless.SketchPicture(sketch: sketch)
                    (drawing.width, drawing.height) = (picture.width, picture.height)
                    drawing.isLight = picture.isLight
                    drawing.magnification = try number("--zoom") ?? 1
                    drawing.showsModel = flags.contains("--model")
                    try await document.render(drawing).png.write(to: try output())
                    break
                }
                guard !flags.contains("--model") else {
                    throw Headless.Failure("--model draws the model behind a sketch: say which, with --sketch.")
                }
                // Framed to fill only where it is aimed, so that a plain
                // render is the picture it always was.
                if options["--from"] != nil || options["--at"] != nil || options["--zoom"] != nil || flags.contains("--parallel")
                    || options["--section"] != nil || options["--section-at"] != nil || flags.contains("--section-flipped") {
                    _ = try await document.aim(
                        &picture, from: try three("--from"), at: try three("--at"), zoom: try number("--zoom"),
                        parallel: flags.contains("--parallel"), section: options["--section"],
                        sectionAt: try number("--section-at"), sectionFlipped: flags.contains("--section-flipped")
                    )
                }
                picture.body = options["--body"]
                try await document.render(picture).write(to: try output())
            case "set":
                let settings = rest.dropFirst()
                guard !settings.isEmpty else { throw Headless.Failure("Say what to set, as NAME=VALUE.") }
                for setting in settings {
                    guard let equals = setting.firstIndex(of: "=") else {
                        throw Headless.Failure("\(setting) is not NAME=VALUE.")
                    }
                    let name = setting[..<equals].trimmingCharacters(in: .whitespaces)
                    let value = setting[setting.index(after: equals)...].trimmingCharacters(in: .whitespaces)
                    try await document.set(name, to: value)
                }
                // Saved as a window would save it: what the values moved
                // takes what is held to it along.
                _ = await document.built()
                let out = options["-o"].map { URL(fileURLWithPath: $0) } ?? url
                try Cadmium.refuseNewer(at: out)
                switch out.pathExtension.lowercased() {
                case "dimensional": try DocumentPackage(files: document.package()).update(out)
                case "cadmium": try document.contents.encoded().write(to: out, options: .atomic)
                default: throw Headless.Failure("A changed document is saved as a .dimensional or as one .cadmium; say where with -o.")
                }
            case "save":
                let out = try output()
                // With its held things where their mates put them.
                _ = await document.built()
                // Not over a document a newer Dimensional wrote.
                try Cadmium.refuseNewer(at: out)
                switch out.pathExtension.lowercased() {
                case "dimensional": try DocumentPackage(files: document.package()).update(out)
                case "cadmium": try document.contents.encoded().write(to: out, options: .atomic)
                default: throw Headless.Failure("A document is saved as a .dimensional, or as one file, a .cadmium.")
                }
            case "values":
                for value in await document.values() { print("\(value.name) = \(value.value)") }
                // And what the model measures of itself, which is read and not set.
                for value in await document.measured() { print("\(value.name) = \(value.value)") }
                // And every line that names nothing and comes to nothing.
                for problem in await document.valueProblems() {
                    print("\(problem.scope), line \(problem.line): \(problem.problem)")
                }
            case "solids":
                for solid in await document.solids() { print(solid.label) }
            case "bom":
                // Counted from the history alone: nothing need be built.
                let contents = document.contents
                let bom: BillOfMaterials
                if let name = options["--bom"] {
                    guard let found = contents.boms.list(named: name) else {
                        let names = contents.boms.lists.map(\.name)
                        throw Headless.Failure(names.isEmpty
                            ? "It has no bill of materials named \(name), nor any other."
                            : "It has no bill of materials named \(name). It has: \(names.joined(separator: ", ")).")
                    }
                    bom = found
                } else {
                    bom = contents.boms.lists.first ?? BillOfMaterials(name: "Bill of Materials")
                }
                let text = contents.table(of: bom).csv(for: bom)
                if options["-o"] != nil {
                    try Data(text.utf8).write(to: try output(), options: .atomic)
                } else {
                    FileHandle.standardOutput.write(Data(text.utf8))
                }
                return 0
            default:
                complain(usage)
                return 2
            }
            let errors = await document.errors()
            for error in errors { complain(error) }
            return errors.isEmpty ? 0 : 1
        } catch {
            complain("\(url.lastPathComponent): \(error.localizedDescription)")
            return 1
        }
    }

    nonisolated fileprivate static func complain(_ message: String) {
        FileHandle.standardError.write(Data((message + "\n").utf8))
    }
}

// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Compression
import CryptoKit
import Foundation

/// What a document exports and where, as the Export sidebar sets it out:
/// the model as STEP, as a FreeCAD document and as a 3MF for printing, each
/// drawing as a PDF, and pictures of the model as JPEG. It is the document's own, said in its
/// text, so that it goes where the document goes: to another Mac, into a
/// repository, to the command line a build machine runs (`dimensional
/// export`).
///
///     Hero = render(azimuth = 45deg, elevation = 35.264deg, size = [2048, 2048])
///     export(step)
///     export(threemf)
///     export(Sheet)
///     export(Detail, format = svg)
///     export(Hero)
///     updateExports(onClose = true)
///
/// One `export(…)` to a thing exported, so that ticking a box is a line:
/// `step`, `fcstd` and `threemf` are the model, and any other word is a
/// drawing (a PDF, unless it says another `format`: svg, dxf, png or jpeg), a bill of
/// materials (a CSV) or a render (a JPEG) by its name. A render that no
/// line names is kept and not exported; a drawing that is itself called
/// `step` says what it is, `export(drawing = step)`. They
/// are statements of Cadmium like the rest (ScriptReader.swift,
/// ScriptWriter.swift), kept in `exports.cadmium` beside the history
/// unless they were read from another file of the package: a camera is
/// turned far more often than the part is changed, and should not show up
/// as a change to the history.
public struct ExportSettings: Hashable, Sendable {
    /// The solids as one STEP file.
    public var step = false
    /// The model as a FreeCAD document: its bodies, sketches and features.
    public var fcstd = false
    /// The solids as triangles in a 3MF, for a slicer (`ThreeMF`).
    public var threeMF = false
    /// The drawings exported, each as a PDF of its own, by name: what the
    /// document's text calls each, which stays as it is from one reading of
    /// the document to the next.
    public var drawings: Set<String> = []
    /// What each of those is exported as, by name, where that is not a PDF.
    public var drawingFormats: [String: DrawingFormat] = [:]
    /// The bills of materials exported, each as a CSV file of its own, by name.
    public var boms: Set<String> = []
    /// Pictures of the model, each from a view kept for it.
    public var renders: [ExportRender] = []

    /// Whether closing the window first brings exports that are out of
    /// date up to date.
    public var updatesOnClose = false
    /// Whether they are written again a moment after each change.
    public var keepsUpdated = false

    public init() {}

    /// Whether nothing is chosen that a default would not choose: then
    /// nothing is written to the package.
    public var isDefault: Bool { self == ExportSettings() }

    /// What the drawing of this name is exported as.
    public func format(ofDrawing name: String) -> DrawingFormat { drawingFormats[name] ?? .pdf }

    /// Whether anything at all is to be exported.
    public func hasExports(in contents: DocumentContents) -> Bool {
        !ExportPlan(self, contents: contents, name: "Model").jobs.isEmpty
    }
}

/// What a drawing's sheet is written as: at its true size as PDF, SVG and
/// DXF, or a picture of it as PNG and JPEG (`SheetDrawing.data(as:)`).
public enum DrawingFormat: String, CaseIterable, Hashable, Sendable {
    case pdf, svg, dxf, png, jpeg

    /// What a file of it ends in.
    public var fileExtension: String { self == .jpeg ? "jpg" : rawValue }
}

/// A picture of the model an export writes: the view it was taken from in
/// the window, kept as the camera had it, and the size of the picture,
/// whose shape is the shape of the window it was taken in until it is
/// given another.
public struct ExportRender: Hashable, Sendable, Identifiable {
    public var id = UUID()
    public var name: String { didSet { if !name.isOneLine { name = name.oneLine } } }
    public var isEnabled = true
    /// The camera, as `Viewpoint` has it.
    public var azimuth: Float
    public var elevation: Float
    public var roll: Float = 0
    public var zoom: Float = 1
    /// What the camera turns about; nil for the middle of the model.
    public var target: [Float]?
    /// The radius the view was fitted to; nil for the model's own.
    public var fitRadius: Float?
    /// By `Viewpoint.Projection`'s raw value.
    public var projection = "perspective"
    /// By `Viewpoint.DrawStyle`'s raw value, one of `styles`.
    public var style = "shaded"
    public static let styles = ["shaded", "visualized", "wireframe", "xray"]
    /// Whether the picture is ray traced, with true reflections and glass,
    /// and not drawn as the canvas draws: then `style` is only what it
    /// falls back to where there is nothing to ray trace with.
    public var isRayTraced = false
    public var isLight = true
    public var width = 1920
    public var height = 1080
    /// The camera's field of view up and down, in degrees, where it is a
    /// perspective one: the canvas's own, unless the render is of a frame
    /// laid on the canvas, which sees a part of what the canvas does from
    /// where the canvas's camera stands — a longer lens, not a nearer eye.
    public var fieldOfView: Float = ExportRender.standardFieldOfView
    /// Whether its view is kept as it is: turning the canvas while it is
    /// open then leaves the render alone.
    public var isLocked = false
    /// Whether the picture's shape is whatever its frame is dragged to,
    /// and not held to a ratio.
    public var isFreeform = false

    /// The canvas's field of view (`Viewpoint.standardFieldOfView`).
    public static let standardFieldOfView: Float = 45

    public init(name: String, azimuth: Float, elevation: Float) {
        self.name = name.oneLine
        self.azimuth = azimuth
        self.elevation = elevation
    }

    /// What of it makes a different picture: all but its name and whether it is on.
    public var key: String {
        "\(azimuth) \(elevation) \(roll) \(zoom) \(target ?? []) \(fitRadius ?? 0) \(projection) \(style) \(isLight) \(width)x\(height)"
            + (isRayTraced ? " traced" : "") + (fieldOfView != Self.standardFieldOfView ? " lens \(fieldOfView)" : "")
    }
}

/// One file an export writes.
public struct ExportJob: Hashable, Sendable, Identifiable {
    public enum Kind: Hashable, Sendable {
        case step
        case fcstd
        case threeMF
        /// The drawing of this name.
        case drawing(String)
        /// A picture, from the view the render of this id keeps.
        case render(UUID)
        /// The bill of materials of this name, as CSV.
        case bom(String)
    }

    public var kind: Kind
    /// Its name, extension and all, in the folder it is written to.
    public var fileName: String
    /// What a drawing is written as.
    public var format = DrawingFormat.pdf
    /// What it writes, where that is not the design and the settings: a
    /// bill of materials' text, which follows what is said of its items.
    var detail = ""

    public var id: String { fileName }

    public var fileExtension: String {
        switch kind {
        case .step: "step"
        case .fcstd: "FCStd"
        case .threeMF: "3mf"
        case .drawing: format.fileExtension
        case .render: "jpg"
        case .bom: "csv"
        }
    }

    /// What the job is, settings and all, apart from the design: two jobs
    /// with the same key and the same design write the same file.
    func key(_ settings: ExportSettings) -> String {
        switch kind {
        case .step: "step"
        case .fcstd: "fcstd"
        case .threeMF: "3mf"
        case let .drawing(name): "drawing \(name)" + (format == .pdf ? "" : " as \(format.rawValue)")
        case let .render(id):
            "render \(settings.renders.first { $0.id == id }?.key ?? "")"
        case let .bom(name): "bom \(name) \(detail)"
        }
    }
}

/// The files a document's export settings come to, and where they go.
///
/// One file is written beside the document, named after it:
/// `Bracket.dimensional` exports `Bracket.step`. More than one go in a
/// folder beside it, `Bracket Exports/`, so that a dozen drawings and
/// pictures do not spill out among the documents.
public struct ExportPlan: Sendable {
    public var settings: ExportSettings
    /// The document's name, without its extension.
    public var name: String
    public var jobs: [ExportJob]

    public init(_ settings: ExportSettings, contents: DocumentContents, name: String) {
        self.settings = settings
        self.name = name
        var kinds = [ExportJob.Kind]()
        if settings.step { kinds.append(.step) }
        if settings.fcstd { kinds.append(.fcstd) }
        if settings.threeMF { kinds.append(.threeMF) }
        // In the order the document has them, and only those it still has.
        for drawing in contents.drawings where settings.drawings.contains(drawing.name) {
            kinds.append(.drawing(drawing.name))
        }
        for render in settings.renders where render.isEnabled {
            kinds.append(.render(render.id))
        }
        for bom in contents.boms.lists where settings.boms.contains(bom.name) {
            kinds.append(.bom(bom.name))
        }
        jobs = kinds.compactMap { Self.job($0, settings: settings, contents: contents, name: name) }
        // Alone, a file is named after the document, whatever it is.
        if jobs.count == 1 { jobs[0].fileName = "\(Self.plain(name)).\(jobs[0].fileExtension)" }
        var taken = Set<String>()
        for index in jobs.indices {
            let ending = ".\(jobs[index].fileExtension)"
            let base = jobs[index].fileName.dropLast(ending.count)
            var number = 2
            while !taken.insert(jobs[index].fileName.lowercased()).inserted {
                jobs[index].fileName = "\(base) \(number)\(ending)"
                number += 1
            }
        }
    }

    /// One thing exported for itself, to be copied or shared, whether or
    /// not the settings have it on: named after what it is, as it would be
    /// among others in the exports' folder. Nil where the document no
    /// longer has it.
    public static func job(
        _ kind: ExportJob.Kind, settings: ExportSettings, contents: DocumentContents, name: String
    ) -> ExportJob? {
        var job = ExportJob(kind: kind, fileName: "")
        let base: String
        switch kind {
        case .step, .fcstd, .threeMF:
            base = name
        case let .drawing(drawingName):
            guard let drawing = contents.drawings.first(where: { $0.name == drawingName }) else { return nil }
            base = drawing.title.isEmpty ? drawing.name : drawing.title
            job.format = settings.format(ofDrawing: drawingName)
        case let .render(id):
            guard let render = settings.renders.first(where: { $0.id == id }) else { return nil }
            base = render.name.isEmpty ? name : render.name
        case let .bom(bomName):
            guard let text = contents.bomCSV(named: bomName) else { return nil }
            base = bomName
            job.detail = SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
        }
        job.fileName = "\(plain(base)).\(job.fileExtension)"
        return job
    }

    /// The folder the plan's files go in, for a document at `document`.
    public func folder(besides document: URL) -> URL {
        Self.folder(besides: document, count: jobs.count, name: name)
    }

    /// Beside the document for one file, in `NAME Exports/` beside it for more.
    public static func folder(besides document: URL, count: Int, name: String) -> URL {
        let beside = document.deletingLastPathComponent()
        return count > 1 ? beside.appendingPathComponent("\(plain(name)) Exports", isDirectory: true) : beside
    }

    /// Where each of the plan's files goes.
    public func destinations(besides document: URL) -> [(job: ExportJob, url: URL)] {
        let folder = folder(besides: document)
        return jobs.map { ($0, folder.appendingPathComponent($0.fileName)) }
    }

    /// A name made fit for a file: no `/` or `:`, which the Finder and the
    /// shell take for something else, and none of the edges' spaces.
    public static func plain(_ name: String) -> String {
        let made = String(name.oneLine.map { $0 == "/" || $0 == ":" || $0 == "\\" ? "-" : $0 })
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return made.isEmpty ? "Export" : made
    }
}

/// What an exported file was made from: the design, as a digest of the
/// document's files, and the job's own settings. It is kept on each file
/// written, as an extended attribute, and an export is up to date when
/// every file it would write is there and carries the fingerprint it would
/// give it.
///
/// The files themselves can't be compared: a STEP file and a PDF carry the
/// time they were written. The document's files change when the design
/// does, and only then.
public enum ExportFingerprint {
    /// The extended attribute it is kept in.
    public static let attribute = "com.twarge.dimensional.export"

    /// The digest of the design: every file of the document as it would be
    /// laid out with nothing said of what it exports, which says nothing
    /// of what a file holds, nor of its bills of materials, which are no
    /// part of the shape (a bill's own CSV carries a digest of its text,
    /// `ExportJob.detail`); and with everything where its kind is put, so
    /// that moving a drawing from one file of the package to another makes
    /// nothing out of date.
    public static func design(_ contents: DocumentContents) -> String {
        var design = contents
        design.exports = ExportSettings()
        design.boms = BOMSettings()
        design.layout = DocumentLayout()
        var hash = SHA256()
        for (path, data) in DocumentPackage(design).files.sorted(by: { $0.key < $1.key }) {
            hash.update(data: Data(path.utf8))
            hash.update(data: Data([0]))
            hash.update(data: data)
            hash.update(data: Data([0]))
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// The fingerprint a job's file carries.
    public static func of(_ job: ExportJob, design: String, settings: ExportSettings) -> String {
        "\(design) \(job.key(settings))"
    }

    public static func read(_ url: URL) -> String? {
        let size = getxattr(url.path, attribute, nil, 0, 0, 0)
        guard size > 0 else { return nil }
        var bytes = [UInt8](repeating: 0, count: size)
        guard getxattr(url.path, attribute, &bytes, size, 0, 0) == size else { return nil }
        return String(decoding: bytes, as: UTF8.self)
    }

    public static func write(_ fingerprint: String, to url: URL) {
        let bytes = Array(fingerprint.utf8)
        _ = setxattr(url.path, attribute, bytes, bytes.count, 0, 0)
    }

    /// The files of `plan` that are missing or were made from something
    /// else than `contents`, for a document at `document`: none when the
    /// export is up to date.
    public static func stale(
        _ plan: ExportPlan, contents: DocumentContents, besides document: URL
    ) -> [ExportJob] {
        let design = design(contents)
        return plan.destinations(besides: document).compactMap { job, url in
            read(url) == of(job, design: design, settings: plan.settings) ? nil : job
        }
    }
}

/// Several STEP files as one: the solids of each, side by side, as products
/// of their own. The entities of each file after the first are numbered on
/// from where the one before stopped.
public enum StepMerge {
    public static func merge(_ files: [String]) -> String {
        guard files.count > 1 else { return files.first ?? "" }
        var out = ""
        var offset = 0
        for (index, file) in files.enumerated() {
            guard let data = section(of: file) else { continue }
            if index == 0 {
                out += file[..<data.lowerBound]
            }
            let (text, highest) = renumbered(String(file[data]), by: offset)
            out += text
            offset = max(offset, highest)
        }
        out += "ENDSEC;\nEND-ISO-10303-21;\n"
        return out
    }

    /// The entities of a file's DATA section, from just after `DATA;` to
    /// just before the `ENDSEC;` that ends it.
    static func section(of file: String) -> Range<String.Index>? {
        guard let start = file.range(of: "DATA;") else { return nil }
        guard let end = file.range(of: "ENDSEC;", range: start.upperBound..<file.endIndex) else { return nil }
        return start.upperBound..<end.lowerBound
    }

    /// Every `#N` outside a quoted string made `#(N + offset)`, and the
    /// highest number that comes to.
    static func renumbered(_ text: String, by offset: Int) -> (String, Int) {
        var out = String.UnicodeScalarView()
        var highest = offset
        var inString = false
        var scalars = Array(text.unicodeScalars)[...]
        while let scalar = scalars.popFirst() {
            if scalar == "'" {
                // `''` inside a string is a quote, and goes on with it.
                inString.toggle()
                out.append(scalar)
            } else if !inString, scalar == "#", let first = scalars.first, ("0"..."9").contains(first) {
                var digits = ""
                while let next = scalars.first, ("0"..."9").contains(next) {
                    digits.unicodeScalars.append(next)
                    scalars.removeFirst()
                }
                let number = (Int(digits) ?? 0) + offset
                highest = max(highest, number)
                out.append(contentsOf: "#\(number)".unicodeScalars)
            } else {
                out.append(scalar)
            }
        }
        return (String(out), highest)
    }
}

extension ZipArchive {
    /// A zip archive of `entries`, in their order, stored without
    /// compression: what FreeCAD reads, and a picture or a shape a few
    /// times larger than it might be is no matter beside a STEP file.
    public static func stored(_ entries: [(name: String, data: Data)]) -> Data {
        archive(entries, deflating: false)
    }

    /// A zip archive of `entries`, in their order, each deflated where that
    /// makes it smaller: what a 3MF is, whose triangles are written out as
    /// XML several times the size it deflates to.
    public static func deflated(_ entries: [(name: String, data: Data)]) -> Data {
        archive(entries, deflating: true)
    }

    private static func archive(_ entries: [(name: String, data: Data)], deflating: Bool) -> Data {
        var archive = Data()
        var directory = Data()
        func le<T: FixedWidthInteger>(_ value: T, _ into: inout Data) {
            withUnsafeBytes(of: value.littleEndian) { into.append(contentsOf: $0) }
        }
        for entry in entries {
            let name = Data(entry.name.utf8)
            let crc = checksum(entry.data)
            let offset = UInt32(archive.count)
            let size = UInt32(entry.data.count)
            let packed = deflating ? deflate(entry.data) : nil
            let method: UInt16 = packed == nil ? 0 : 8
            let payload = packed ?? entry.data
            let packedSize = UInt32(payload.count)
            // Local header.
            le(UInt32(0x0403_4B50), &archive)
            le(UInt16(20), &archive)        // version needed
            le(UInt16(0x0800), &archive)    // UTF-8 names
            le(method, &archive)
            le(UInt16(0), &archive)         // time
            le(UInt16(0x21), &archive)      // date: 1980-01-01
            le(crc, &archive)
            le(packedSize, &archive)
            le(size, &archive)
            le(UInt16(name.count), &archive)
            le(UInt16(0), &archive)
            archive.append(name)
            archive.append(payload)
            // Its line in the central directory.
            le(UInt32(0x0201_4B50), &directory)
            le(UInt16(20), &directory)      // made by
            le(UInt16(20), &directory)
            le(UInt16(0x0800), &directory)
            le(method, &directory)
            le(UInt16(0), &directory)
            le(UInt16(0x21), &directory)
            le(crc, &directory)
            le(packedSize, &directory)
            le(size, &directory)
            le(UInt16(name.count), &directory)
            le(UInt16(0), &directory)       // extra
            le(UInt16(0), &directory)       // comment
            le(UInt16(0), &directory)       // disk
            le(UInt16(0), &directory)       // internal attributes
            le(UInt32(0), &directory)       // external attributes
            le(offset, &directory)
            directory.append(name)
        }
        let directoryOffset = UInt32(archive.count)
        archive.append(directory)
        le(UInt32(0x0605_4B50), &archive)
        le(UInt16(0), &archive)
        le(UInt16(0), &archive)
        le(UInt16(entries.count), &archive)
        le(UInt16(entries.count), &archive)
        le(UInt32(directory.count), &archive)
        le(directoryOffset, &archive)
        le(UInt16(0), &archive)
        return archive
    }

    /// `data` as raw deflate, which is what a zip entry carries and what
    /// `COMPRESSION_ZLIB` makes; nil where that is no smaller.
    private static func deflate(_ data: Data) -> Data? {
        guard data.count > 64 else { return nil }
        var output = Data(count: data.count)
        let written = output.withUnsafeMutableBytes { destination -> Int in
            guard let base = destination.bindMemory(to: UInt8.self).baseAddress else { return 0 }
            return data.withUnsafeBytes { source -> Int in
                guard let from = source.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_encode_buffer(base, data.count, from, data.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard written > 0, written < data.count else { return nil }
        return output.prefix(written)
    }
}

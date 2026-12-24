// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation

/// The notation a document is written in: see ScriptSyntax.swift.
public enum Cadmium {
    /// What a file of it is called: `model.cadmium`.
    public static let fileExtension = "cadmium"
    /// The version of the notation, which every file of it says first:
    /// `@cadmium(version = 1)`. 1 is the first to have the name; what
    /// was written before it, as `model.txt`, is not read.
    ///
    /// It goes up with every release that adds to the notation — a
    /// statement, an argument, a value a word may take — since the reader
    /// is strict and an older one would refuse the addition anyway, only
    /// less plainly. A file in a newer version than this is not read at
    /// all, nor written over (`refuseNewer`); one that says none is in
    /// this one; and whatever is written is said to be in this one, which
    /// is the version of everything written.
    public static let version = 1
    /// The line that says so.
    static let header = "@cadmium(version = \(version))\n"

    /// The version a file says it is in, from its `@cadmium(version = …)`.
    static func versionSaid(_ value: ScriptValue) throws -> Int {
        guard case let .number(number, nil) = value.kind, number.rounded() == number, number >= 1, number < 1e9 else {
            throw ScriptError(
                line: value.line,
                "Expected the version of Cadmium the file is in, a whole number: @cadmium(version = \(Self.version))."
            )
        }
        return Int(number)
    }

    /// Refuses a file of Cadmium in a newer version than this Dimensional's,
    /// from what it says first, before any more of it is read: what
    /// the newer one added could be read in part, and a save would then
    /// write it back without what was skipped. `path` is where the file is
    /// in its package; none for a document of one file.
    static func refuseNewer(_ text: String, in path: String?) throws {
        guard let first = try ScriptParser.first(text), first.name == "cadmium" else { return }
        for argument in first.arguments where argument.label == "version" {
            let said = try versionSaid(argument.value)
            if said > Self.version { throw NewerCadmium(path: path, version: said) }
        }
    }

    /// Refuses a package any file of Cadmium in which is in a newer version
    /// than this Dimensional's: `files` by their paths in it.
    public static func refuseNewer(_ files: [String: Data]) throws {
        for path in files.keys.sorted(by: DocumentPackage.readsBefore) where isFile(path) && !isApart(path) {
            guard let text = files[path].flatMap({ String(data: $0, encoding: .utf8) }) else { continue }
            do {
                try refuseNewer(text, in: path)
            } catch let error as ScriptError {
                throw ScriptError(line: error.line, "In \(path): \(error.message)")
            }
        }
    }

    /// Refuses a document on disk, a package or one file, that has a file
    /// of Cadmium in a newer version than this Dimensional's: what is
    /// written there is not written over. Nothing there is nothing to
    /// refuse. Only its files of Cadmium are read.
    public static func refuseNewer(at url: URL) throws {
        let manager = FileManager.default
        var isDirectory: ObjCBool = false
        guard manager.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return }
        guard isDirectory.boolValue else {
            guard let text = String(data: try Data(contentsOf: url), encoding: .utf8) else { return }
            return try refuseNewer(text, in: url.lastPathComponent)
        }
        // Not into a `.git`, which may hold thousands of files.
        let root = url.standardizedFileURL.path
        var files = [String: Data]()
        let found = manager.enumerator(
            at: url, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]
        )
        while let file = found?.nextObject() as? URL {
            let full = file.standardizedFileURL.path
            guard full.hasPrefix(root + "/") else { continue }
            let path = String(full.dropFirst(root.count + 1))
            if file.pathExtension.lowercased() == "dimensional" { found?.skipDescendants() }
            guard isFile(path), !isApart(path),
                  try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { continue }
            files[path] = try Data(contentsOf: file)
        }
        try refuseNewer(files)
    }
}

/// A file of Cadmium in a newer version than this Dimensional's, which is
/// why a document is not opened, or not saved over: see `Cadmium.version`.
public struct NewerCadmium: LocalizedError, Equatable, Sendable {
    /// The file's path in its package; none for a document of one file.
    public var path: String?
    /// The version it is in.
    public var version: Int

    public init(path: String?, version: Int) {
        self.path = path
        self.version = version
    }

    public var errorDescription: String? {
        "\(path ?? "This document") was saved by a newer Dimensional, in version \(version) of Cadmium; "
            + "this Dimensional reads up to version \(Cadmium.version). Update Dimensional to open the document."
    }
}

extension Cadmium {
    /// Whether a path in a package is a file of Cadmium.
    public static func isFile(_ path: String) -> Bool {
        path.hasSuffix("." + fileExtension)
    }

    /// Whether a path in a package is some other document's, or nobody's:
    /// in a hidden folder or hidden itself, as a `.git` is, or inside a
    /// document kept in this one's package. Such a file is neither read
    /// as part of this document nor removed with it.
    public static func isApart(_ path: String) -> Bool {
        let parts = path.split(separator: "/")
        return parts.contains { $0.hasPrefix(".") }
            || parts.dropLast().contains { $0.lowercased().hasSuffix(".dimensional") }
    }
}

/// A document as it is on disk: a folder, which the Finder shows as one
/// file, holding the document as text and beside it the files the text
/// names.
///
///     Bracket.dimensional/
///         model.cadmium            the history: see ScriptSyntax.swift
///         values.calcium           its named values, in Calcium: see Values.swift
///         Values/Fixture.calcium   a part's own: part(values = "Values/Fixture.calcium")
///         Imports/Screw.step       what importStep("Imports/Screw.step") reads
///         Imports/Scan.stl         what importMesh("Imports/Scan.stl") reads
///         Parts/Fixture.cadmium    a part in no other, with all in its braces
///         Studies/Stress.cadmium   a study, with what it is solved with
///         Drawings/Sheet.cadmium   a drawing of it: see DrawingScript.swift
///         Decals/Logo.png          the picture decal(…, image = "Decals/Logo.png") shows
///         Materials/Invar.cadmium  a material of its own: see DocumentMaterial.swift
///         exports.cadmium          what it exports, and its renders: see Exports.swift
///         bom.cadmium              its bills of materials: see BillOfMaterials.swift
///
/// The folders are named with a capital, as a Mac's own are, and the files
/// beside the model are not.
///
/// A STEP file is megabytes of someone else's text. Kept as a file of its
/// own it stays byte for byte what its vendor shipped, a version control
/// system stores it once, and the history stays something to read.
///
/// **One notation, however many files.** Every file of Cadmium in the
/// package, wherever it is, is read as part of the one document:
/// `model.cadmium` first, which alone holds the history, and then the
/// rest by their paths, which hold what is said about the history — a
/// drawing, a bill of materials, a render, what is exported, values, a
/// material of the document's own. Where
/// a file is means nothing, and what it says everything: the layout above
/// is only where each thing is put when it is new. A thing read from
/// somewhere else is written back there (`DocumentLayout`), so a drawing
/// moved into `model.cadmium` by hand stays in it, and a document may be
/// one file of Cadmium or thirty.
///
/// **What is the document's.** A save removes what the document no longer
/// has from among its own files (`isOwn`): the files of Cadmium, and what
/// is in the folders it fills itself. Anything else in the package — a
/// README, a datasheet — is whoever's put it there, and stays.
public struct DocumentPackage: Sendable {
    /// The history, in Cadmium: the one file a document cannot be without.
    public static let modelFile = "model.cadmium"
    /// The document's named values: a Calcium document, kept as written.
    public static let valuesFile = "values.calcium"
    /// Where the parts' own values are, each a file named after its part.
    public static let valuesFolder = "Values"
    public static let importsFolder = "Imports"
    /// Where a part that is in no other is written, a file each, named
    /// after it.
    public static let partsFolder = "Parts"
    public static let decalsFolder = "Decals"
    /// Where a study is written, a file each, named after it, with what
    /// it is solved with in its braces.
    public static let studiesFolder = "Studies"
    /// Where a material of the document's own is written, a file each,
    /// named after it.
    public static let materialsFolder = "Materials"
    /// The folders the document fills itself, as their names are written.
    public static var folders: [String] {
        [valuesFolder, importsFolder, decalsFolder, partsFolder, studiesFolder, materialsFolder, Drawing.folder]
    }
    /// Where what is exported, and each render, is said unless it was read
    /// from somewhere else.
    public static let exportsFile = "exports.cadmium"
    /// Where the bills of materials and what is said of their items are.
    public static let bomFile = "bom.cadmium"

    /// Every file, by its path in the package, with `/` between folders.
    public var files: [String: Data]

    public init(files: [String: Data]) {
        self.files = files
    }

    /// Lays a document out as files.
    public init(_ contents: DocumentContents) {
        var files = [String: Data]()
        var paths = [UUID: String]()
        var taken = Set<String>()
        let homes = contents.layout.homes
        /// Keeps a feature's file where it was read from, while nothing
        /// else has been put there, and otherwise in the folder for its
        /// kind, named after the feature: unique, but for case. See
        /// path(in:named:extension:apartFrom:).
        func keep(_ data: Data, of feature: Feature, in folder: String, extension fileExtension: String) -> String {
            if let home = homes[.feature(feature.id)], !Cadmium.isFile(home), files[home] == nil || files[home] == data {
                files[home] = data
                taken.insert(Self.folded(home))
                return home
            }
            let path = Self.path(
                in: folder, named: Self.fileName(feature.name), extension: fileExtension, apartFrom: &taken
            )
            files[path] = data
            return path
        }
        // The same solid imported many times over is one file, and so are
        // the pieces of one file. They share one text, so finding it among
        // those written is a comparison of where it is kept, not of
        // megabytes, nor a hash of them for every piece.
        var written = [(text: String, path: String)]()
        for feature in contents.features {
            guard case let .step(step) = feature.kind else { continue }
            if let path = written.first(where: { $0.text == step.text })?.path {
                paths[feature.id] = path
                continue
            }
            let path = keep(Data(step.text.utf8), of: feature, in: Self.importsFolder, extension: "step")
            paths[feature.id] = path
            written.append((step.text, path))
        }
        // A file of triangles likewise, the same file imported again one.
        var meshes = [(data: Data, path: String)]()
        for feature in contents.features {
            guard case let .mesh(mesh) = feature.kind else { continue }
            if let path = meshes.first(where: { $0.data == mesh.data })?.path {
                paths[feature.id] = path
                continue
            }
            let path = keep(mesh.data, of: feature, in: Self.importsFolder, extension: mesh.format.fileExtension)
            paths[feature.id] = path
            meshes.append((mesh.data, path))
        }
        // A decal's picture is the file it was read from, byte for byte;
        // the same picture on several faces is one file.
        var pictures = [DecalImage: String]()
        for feature in contents.features {
            guard case let .decal(decal) = feature.kind else { continue }
            if let path = pictures[decal.image] {
                paths[feature.id] = path
                continue
            }
            let path = keep(decal.image.data, of: feature, in: Self.decalsFolder, extension: decal.image.fileExtension)
            paths[feature.id] = path
            pictures[decal.image] = path
        }
        // A part's values are a file named after the part, written from
        // the part each time: one renamed is a file renamed, and one that
        // is gone leaves none behind. Those read from a block of Cadmium
        // are written back as one, and have no file.
        for feature in contents.features {
            guard case let .part(part) = feature.kind, !part.values.isEmpty else { continue }
            if let home = homes[.feature(feature.id)], Cadmium.isFile(home) { continue }
            paths[feature.id] = keep(Data(part.values.utf8), of: feature, in: Self.valuesFolder, extension: "calcium")
        }
        for (path, text) in contents.fragments(files: paths) { files[path] = Data(text.utf8) }
        // And the document's own, likewise.
        if !contents.values.isEmpty, !(homes[.values].map(Cadmium.isFile) ?? false) {
            files[Self.valuesFile] = Data(contents.values.utf8)
        }
        self.files = files
    }

    /// A feature's name as part of a file's: plain, so that it is a name
    /// anywhere.
    static func fileName(_ name: String) -> String {
        // Letters, digits and spaces as they are; anything a volume or a
        // shell might make something of is an underscore. Not hidden, and
        // not ending in a space.
        let plain = String(name.map { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" || $0 == " " ? $0 : "_" })
            .trimmingCharacters(in: .whitespaces)
        return plain.isEmpty ? "_" : plain
    }

    /// Where a file named after `name` is kept unless it was read from
    /// somewhere else: what `DocumentLayout` need not remember.
    static func standardPath(in folder: String, named name: String, extension fileExtension: String) -> String {
        "\(folder)/\(fileName(name)).\(fileExtension)"
    }

    /// Whether a file at `path` in a package is the document's own, to be
    /// removed when the document no longer has it: any file of Cadmium, the
    /// document's values, and whatever is in a folder the document fills
    /// itself. Nothing hidden is, nor anything of a document kept inside
    /// this one's package, and nothing else: a file put anywhere else in
    /// the package by hand is left where it is, and one an import or a
    /// part names there is written when it changes and never removed.
    public static func isOwn(_ path: String) -> Bool {
        guard !Cadmium.isApart(path) else { return false }
        if Cadmium.isFile(path) || path == valuesFile { return true }
        let parts = path.split(separator: "/")
        return parts.count > 1 && folders.contains(String(parts[0]))
    }

    /// The file at `path` among `files`, or the one a volume that ignores
    /// case finds there, as a Mac's does.
    static func file(_ path: String, in files: [String: Data]) -> Data? {
        if let data = files[path] { return data }
        let wanted = folded(path)
        return files.first { folded($0.key) == wanted }?.value
    }

    /// What of a package's files is the document, which is what a change
    /// to it is told by and what its kept meshes are of: its own files
    /// (`isOwn`), and any other that one of its files of Cadmium names, as
    /// an import may name a STEP file kept anywhere in the package. A
    /// README beside the model is neither, and changing it changes nothing
    /// of the document.
    public static func document(_ files: [String: Data]) -> [String: Data] {
        let texts = files.filter { Cadmium.isFile($0.key) && !Cadmium.isApart($0.key) }
            .map { String(decoding: $0.value, as: UTF8.self) }
        return files.filter { path, _ in
            if isOwn(path) { return true }
            guard !Cadmium.isApart(path) else { return false }
            // Named as the text names a file: in quotes, as a string.
            let named = ScriptName.string(path)
            return texts.contains { $0.contains(named) }
        }
    }

    /// The order the package's files of Cadmium are read in: by their
    /// paths, each of the document's own folders sorted as it is in small
    /// letters: `Parts` among folders of someone's own in small letters
    /// where `parts` would be, and not before them all for its capital.
    public static func readsBefore(_ one: String, _ other: String) -> Bool {
        func spelled(_ path: String) -> String {
            guard let slash = path.firstIndex(of: "/"), folders.contains(String(path[..<slash])) else { return path }
            return path[..<slash].lowercased() + path[slash...]
        }
        let (a, b) = (spelled(one), spelled(other))
        return a == b ? one < other : a < b
    }

    /// The path in `folder` of a file named after `base` that is none of
    /// those `taken`, and now taken too: `base.ext`, or else `base-2.ext`,
    /// `base-3.ext`, and so on.
    ///
    /// Two features may be named `Leg` and `leg`, but the Mac's volumes, as
    /// most do, ignore case: `Leg.calcium` and `leg.calcium` would be one
    /// file there, and whichever was written last the only one. So paths
    /// are told apart as such a volume tells them. A document without two
    /// such names gets the paths it always has.
    static func path(
        in folder: String, named base: String, extension fileExtension: String, apartFrom taken: inout Set<String>
    ) -> String {
        var path = "\(folder)/\(base).\(fileExtension)"
        var number = 2
        while !taken.insert(folded(path)).inserted {
            path = "\(folder)/\(base)-\(number).\(fileExtension)"
            number += 1
        }
        return path
    }

    /// A path as a volume that ignores case compares it. Folded as APFS
    /// folds names, as far as could be tried: `ß` is `ss` and `ς` is `σ`
    /// there too, which lowercasing would miss.
    static func folded(_ path: String) -> String {
        path.folding(options: .caseInsensitive, locale: nil)
    }

    /// The document the files hold: `model.cadmium`, and with it every
    /// other file of Cadmium among them.
    public func contents() throws -> DocumentContents {
        guard let model = files[Self.modelFile] else {
            throw KernelError("The document has no \(Self.modelFile).")
        }
        guard let text = String(data: model, encoding: .utf8) else {
            throw KernelError("The document's \(Self.modelFile) is not text.")
        }
        return try DocumentContents(script: text, files: files)
    }

    /// Reads a package from a folder.
    ///
    /// A folder, or a folder in it, that cannot be listed is a failure,
    /// not a package with nothing there: the system's privacy settings
    /// refuse a process the iCloud Drive folder so, and an enumerator
    /// told nothing of what to do with that skips it without a word.
    public init(directory: URL) throws {
        var files = [String: Data]()
        let root = directory.standardizedFileURL.path
        // The folder itself, which the enumerator would only say nothing of.
        _ = try FileManager.default.contentsOfDirectory(atPath: root)
        var failure: Error?
        let found = FileManager.default.enumerator(
            at: directory, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]
        ) { _, error in
            if failure == nil { failure = error }
            return false
        }
        while let url = found?.nextObject() as? URL {
            guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { continue }
            let path = url.standardizedFileURL.path
            guard path.hasPrefix(root + "/") else { continue }
            files[String(path.dropFirst(root.count + 1))] = try Data(contentsOf: url)
        }
        if let failure { throw failure }
        self.files = files
    }

    /// Writes the package as a folder, in place of whatever is there.
    public func write(to directory: URL) throws {
        let manager = FileManager.default
        if manager.fileExists(atPath: directory.path) { try manager.removeItem(at: directory) }
        for (path, data) in files {
            let url = directory.appendingPathComponent(path)
            try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url)
        }
    }

    /// Makes a folder hold the package, touching only what differs: a file
    /// already there with the same bytes is left as it is, one that differs
    /// is replaced, and one of the document's own that the package no
    /// longer has is removed (`isOwn`). Whatever else is there — a `.git`,
    /// a `.DS_Store`, a README someone put beside the model — is not the
    /// document's and stays.
    ///
    /// An imported STEP file is megabytes that almost never change; saving
    /// a document after an edit writes `model.cadmium` and little else.
    ///
    /// A folder that holds a file of a newer version of Cadmium is not
    /// written into at all: that file is not this one's to replace.
    ///
    /// - Returns: The paths written and the paths removed.
    @discardableResult
    public func update(_ directory: URL) throws -> (written: [String], removed: [String]) {
        try Cadmium.refuseNewer(at: directory)
        let manager = FileManager.default
        var isDirectory: ObjCBool = false
        if manager.fileExists(atPath: directory.path, isDirectory: &isDirectory), !isDirectory.boolValue {
            try manager.removeItem(at: directory)
        }
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)

        var removed = [String]()
        // The folders something was taken out of: only those are looked
        // at again, for being empty.
        var folders = Set<String>()
        for path in try manager.subpathsOfDirectory(atPath: directory.path) {
            guard files[path] == nil, Self.isOwn(path) else { continue }
            let url = directory.appendingPathComponent(path)
            guard try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory != true else { continue }
            try manager.removeItem(at: url)
            removed.append(path)
            var folder = path
            while let slash = folder.lastIndex(of: "/") {
                folder = String(folder[..<slash])
                folders.insert(folder)
            }
        }
        var written = [String]()
        for (path, data) in files.sorted(by: { $0.key < $1.key }) {
            let url = directory.appendingPathComponent(path)
            var isFolder: ObjCBool = false
            if manager.fileExists(atPath: url.path, isDirectory: &isFolder) {
                if isFolder.boolValue {
                    // A folder where a file goes.
                    try manager.removeItem(at: url)
                } else if (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) == data.count,
                          (try? Data(contentsOf: url)) == data {
                    continue
                }
            }
            try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            written.append(path)
        }
        // A folder nothing is left in goes too, the deepest first.
        for path in folders.sorted(by: { $0.count > $1.count }) {
            let url = directory.appendingPathComponent(path)
            if (try? manager.contentsOfDirectory(atPath: url.path))?.isEmpty == true {
                try manager.removeItem(at: url)
            }
        }
        return (written.sorted(), removed.sorted())
    }
}

/// What a document knows its package to hold, which is what tells a change
/// made to the package from outside from the document's own saving.
///
/// A save is not in the package when it is written. It is written into a
/// copy of the package, and the copy is put in the package's place
/// afterwards; until then the package holds what it did. Something else
/// may stir the package in between, as a service that keeps it in step
/// with other machines does at any time. So what is written is kept beside
/// what the package was last seen to hold, and a package that holds either
/// is as the document left it.
public struct KnownPackage: Sendable {
    /// What the package held when it was last read, or last seen to hold
    /// what was written. None until the document is in a package.
    public private(set) var files: [String: Data]?
    /// What has been written since and not yet seen there, the oldest first.
    private var written = [[String: Data]]()

    public init(files: [String: Data]? = nil) {
        self.files = files
    }

    /// What the document last read or wrote, in the package yet or not.
    public var latest: [String: Data]? { written.last ?? files }

    /// `files` have been written, and are on their way into the package.
    public mutating func wrote(_ files: [String: Data]) {
        written.append(files)
        // Saves come one after another, so by the time a third is written
        // the first is in the package and written over, or never got there.
        if written.count > 2 { written.removeFirst() }
    }

    /// Whether `found`, which the package holds now, is what the document
    /// read or has written since, as far as it is the document
    /// (`DocumentPackage.document`). What was written and is found there
    /// is from then on what the package holds, and anything written
    /// before it is forgotten.
    public mutating func knows(_ found: [String: Data]) -> Bool {
        let found = DocumentPackage.document(found)
        if let index = written.lastIndex(where: { DocumentPackage.document($0) == found }) {
            files = written[index]
            written.removeFirst(index + 1)
            return true
        }
        return files.map { DocumentPackage.document($0) == found } ?? false
    }
}

/// Where in its package each thing a document has was read from, for those
/// that were not where one of their kind is put by default. It is what
/// lets a package be arranged by hand and stay arranged: a drawing moved
/// into `model.cadmium`, the bills of materials kept beside the drawings,
/// an import left in the folder its vendor's archive unpacked to. A thing
/// with no place here is new, or was where its kind goes, and is written
/// there: see `DocumentPackage`.
///
/// Only which file is remembered. Within a file the statements are
/// written in one order — the values, the history, then drawings, bills
/// of materials, renders and what is exported — whatever order they were
/// read in, as the history's own text is written from the document and
/// not from what was typed.
public struct DocumentLayout: Hashable, Sendable {
    public enum Item: Hashable, Sendable {
        /// What a feature keeps in a file: an import's text, a decal's
        /// picture, a part's values. A part's values in a block, in its
        /// braces, are in a file of Cadmium.
        case feature(UUID)
        /// A feature's own statement, where it was read from a file other
        /// than the one it is put in: a part in no other is put in a file
        /// named after it, and anything else in `model.cadmium`.
        case history(UUID)
        case drawing(UUID)
        case render(UUID)
        case bom(UUID)
        /// One of the document's own materials.
        case material(UUID)
        /// What is said of one item of the bills of materials, by its key.
        case item(String)
        /// The document's own values, in a block: `values { … }`.
        case values
        /// One thing said to be exported: `step`, `fcstd`, or what
        /// `Exported.key` gives a drawing, a bill of materials or a render,
        /// which is its id.
        case export(String)
        /// When the exports are brought up to date: `updateExports(…)`.
        case updating
    }

    /// The path in the package each was read from.
    public var homes: [Item: String] = [:]

    public init() {}
}

extension DocumentContents {
    /// Reads whatever is at `url` that Dimensional opens: a document's package,
    /// a document exported as one file, a FreeCAD document or a STEP file.
    public static func open(_ url: URL) throws -> OpenedDocument {
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue {
            return OpenedDocument(contents: try DocumentPackage(directory: url).contents())
        }
        return try open(
            Data(contentsOf: url), fileExtension: url.pathExtension,
            name: url.deletingPathExtension().lastPathComponent
        )
    }
}

// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation

// What the text calls things, and how one is found by what it is called.
//
// A name is one in the braces it is written in: a body's, a part's, a
// study's, or the document outside them all. What is written there names it as it is, and so
// does what is written in braces inside those. From anywhere else it is
// named through what holds it, `Lid.Extrude` for the `Extrude` of the body
// `Lid` and `Fixture.Lid.Extrude` from outside the part that body is in,
// each step found the same way: in the braces the name is said in, then
// those round them, outward to the document, and nowhere else.
//
// Where something nearer has the name, a path can start further out. Each
// `^` before it passes over one pair of braces, the ones it is said in
// first: `^Base.Pad.end` is looked for from the braces round those. It
// says nothing of what those braces are called, so a part's text means
// the same in a copy of it. One that starts with a full stop is said from
// the document itself, outside every part and body: `.Base.Pad.end` is a
// face in the document's own `Base`, wherever it is said.
//
// The reader finds what the text names by this, and the writer makes sure
// of each name it writes by finding it the same way (`NameWriting`).

/// The names a document's text gives, each in its braces.
struct NameTree {
    struct Scope {
        /// The braces these are in; nil for the document.
        var parent: Int?
        var names = [String: Int]()
    }

    struct Entry {
        /// As it is written.
        var name: String
        /// The braces it is written in.
        var scope: Int
        /// The braces it opens: a body's, a part's or a study's.
        var opens: Int?
        /// The name its faces carry in the kernel, for a feature; a body
        /// is none, and has none.
        var kernel: String?
        /// The feature, once it is read.
        var id: UUID?
        /// The body, among the reader's, where it is one.
        var body: Int?
        var line = 0
    }

    enum Found: Equatable {
        case entry(Int)
        /// More `^` than there are braces to pass over.
        case beyond
        /// Called so only in braces the name was not said in, nor in any
        /// round those: it is to be said through what holds it.
        case elsewhere
        case none
    }

    var scopes = [Scope()]
    var entries = [Entry]()
    /// Everything written under each name, wherever.
    var called = [String: [Int]]()

    /// Braces in `parent`.
    mutating func open(in parent: Int) -> Int {
        scopes.append(Scope(parent: parent))
        return scopes.count - 1
    }

    /// Writes `entry` in its braces; nil where something there has its name.
    mutating func declare(_ entry: Entry) -> Int? {
        guard scopes[entry.scope].names[entry.name] == nil else { return nil }
        entries.append(entry)
        let index = entries.count - 1
        scopes[entry.scope].names[entry.name] = index
        called[entry.name, default: []].append(index)
        return index
    }

    /// What `name` is, said in `scope`: what is called it there, or in
    /// the braces round those.
    func find(_ name: String, from scope: Int) -> Found {
        var at: Int? = scope
        while let here = at {
            if let found = scopes[here].names[name] { return .entry(found) }
            at = scopes[here].parent
        }
        return called[name] == nil ? .none : .elsewhere
    }

    /// Every name down to the thing at `entry`, from the document:
    /// `Fixture.Lid.Extrude`.
    func whole(_ entry: Int) -> [String] {
        var path = [entries[entry].name]
        var at = entries[entry].scope
        while at != 0, let held = entries.firstIndex(where: { $0.opens == at }) {
            path.insert(entries[held].name, at: 0)
            at = entries[held].scope
        }
        return path
    }

    /// What a path starts with in place of a name where it is said from the
    /// document, a full stop before it, and for each pair of braces it
    /// passes over. No name is empty, or has a backquote in it.
    static let fromDocument = ""
    static let outward = "`^"

    /// The names of a path, without what says where they are looked for.
    static func names(_ path: [String]) -> ArraySlice<String> {
        path.drop { $0 == fromDocument || $0 == outward }
    }

    /// A path as it was written: `Lid.Extrude`, `^Lid.Extrude` or
    /// `.Lid.Extrude`.
    static func shown(_ path: some Collection<String>) -> String {
        let ups = path.prefix { $0 == outward }.count
        return String(repeating: "^", count: ups) + path.dropFirst(ups).joined(separator: ".")
    }

    /// What a path names, said in `scope`: the thing its first names come
    /// to, each after the first looked for in the braces of the one before,
    /// and what of the path is left, which is something of that thing, as
    /// a feature's face. `.Lid.Extrude` is said from the document, and
    /// `^Lid.Extrude` from the braces round `scope`.
    func resolve(_ path: [String], from scope: Int) -> (found: Found, rest: ArraySlice<String>) {
        var scope = scope
        var rest = path[...]
        if rest.first == Self.fromDocument {
            scope = 0
            rest = rest.dropFirst()
        }
        while rest.first == Self.outward {
            guard let round = scopes[scope].parent else { return (.beyond, rest) }
            scope = round
            rest = rest.dropFirst()
        }
        guard let first = rest.popFirst() else { return (.none, []) }
        let start = find(first, from: scope)
        guard case var .entry(at) = start else { return (start, rest) }
        while let inner = entries[at].opens, let next = rest.first, let found = scopes[inner].names[next] {
            at = found
            rest = rest.dropFirst()
        }
        return (.entry(at), rest)
    }
}

/// What the writer calls everything in a document, and how it names each
/// from wherever it is said.
///
/// Everything is written under its name, which nothing beside it has
/// (`DocumentContents.nameApart`).
///
/// A name is then written as the fewest steps that find the thing from
/// where it is said, as the reader finds it (`NameTree.resolve`):
/// `Extrude` in its own braces, `Lid.Extrude` from beside its body.
///
/// Something nearer may be called the same as a step of it, and then no
/// such path finds it. Where the two are in one body, part or study, it is
/// said from as few braces further out as will do, `^Lid.Extrude`: nothing
/// written inside a part says the part's own name, so its text can be
/// copied and mean the copy. Where they have only the document round them
/// both, it is written whole and from there, `.Lid.Extrude`.
///
/// It is a class so that the one being written with can be had from
/// `ScriptName.face`, wherever in the writing a face is named
/// (`ScriptName.writing`), and told where the statement in hand is.
final class NameWriting: @unchecked Sendable {
    var tree = NameTree()
    /// Each feature's place among the names, and each braced body's, by
    /// its first feature.
    var features = [UUID: Int]()
    var bodies = [UUID: Int]()
    /// The body each feature that makes one is in, by the body's first:
    /// what is said of a body by any of them is said of all of it.
    var bodyOf = [UUID: UUID]()
    /// The feature each kernel name is.
    var kernels = [String: UUID]()
    /// The braces each feature's statement is written in.
    var homes = [UUID: Int]()
    /// The braces each of the document's scopes are, among the tree's.
    var scopes: [NameScope: Int] = [.document: 0]
    /// What opens each of the tree's braces.
    var owner = [Int: Int]()
    /// What is called something outside every part and is neither feature
    /// nor body: the drawings, the bills of materials and the renders, and
    /// the words that are no name.
    var outside = Set<String>()
    /// The braces the statement being written is in.
    var from = 0
    /// What each feature that is gone is written as, where something is
    /// still said of one.
    private var gone = [String: String]()

    /// Whether nothing is written as `name` in `scope`. A feature keeps
    /// its name whatever else outside every part is called it, which gives
    /// way to it (`feature`).
    func isFree(_ name: String, in scope: Int, feature: Bool = false) -> Bool {
        guard tree.scopes[scope].names[name] == nil else { return false }
        // The model's own planes, axes and origin.
        guard Feature.Datum.Origin(rawValue: name) == nil else { return false }
        if scope == 0, !feature, outside.contains(name) { return false }
        return true
    }

    /// What `shown` can be written as in `scope`: itself, or with the
    /// first number that makes it free there.
    func free(_ shown: String, else fallback: String, in scope: Int, feature: Bool = false) -> String {
        let base = Feature.cleanName(shown)
        return DocumentContents.numbered(base.isEmpty ? fallback : base) { !isFree($0, in: scope, feature: feature) }
    }

    /// The same for what is neither feature nor body, which is then taken.
    func freeOutside(_ shown: String, else fallback: String) -> String {
        let name = free(shown, else: fallback, in: 0)
        outside.insert(name)
        return name
    }

    /// The innermost braces round both `a` and `b`, or that are both.
    private func shared(_ a: Int, _ b: Int) -> Int {
        func outward(_ scope: Int) -> [Int] { Array(sequence(first: scope) { self.tree.scopes[$0].parent }) }
        let round = Set(outward(a))
        return outward(b).first(where: round.contains) ?? 0
    }

    /// The names from `from` to the thing at `entry`, the fewest that
    /// find it and none of anything `within` is in; nil where none does.
    private func path(to entry: Int, from: Int, within: Int) -> [String]? {
        var path = [tree.entries[entry].name]
        var at = tree.entries[entry].scope
        while true {
            let (found, rest) = tree.resolve(path, from: from)
            if found == .entry(entry), rest.isEmpty { return path }
            guard at != within, let held = owner[at] else { return nil }
            path.insert(tree.entries[held].name, at: 0)
            at = tree.entries[held].scope
        }
    }

    private func text(_ path: [String]) -> String { path.map(ScriptName.text).joined(separator: ".") }

    /// The thing at `entry` as it is named from `from`: the fewest names
    /// that find it, from there or from as few braces further out as will
    /// do, or all of them, from the document.
    private func named(_ entry: Int, from: Int) -> String {
        let within = shared(from, tree.entries[entry].scope)
        var (at, ups) = (from, "")
        while true {
            if let path = path(to: entry, from: at, within: within) { return ups + text(path) }
            guard within != 0, at != within, let round = tree.scopes[at].parent else { break }
            at = round
            ups += "^"
        }
        return "." + text(tree.whole(entry))
    }

    /// The feature `id`, as it is named from where the statement being
    /// written is, or from `scope`; nil for one that is not in the document.
    func feature(_ id: UUID, from scope: Int? = nil) -> String? {
        features[id].map { named($0, from: scope ?? from) }
    }

    /// The feature the kernel calls `name`, the same way; one that is
    /// gone as it stands.
    func feature(named name: String, from scope: Int? = nil) -> String {
        kernels[name].flatMap { feature($0, from: scope) } ?? ScriptName.text(lost(name))
    }

    /// The body that starts at `base`, by its own name.
    func body(_ base: UUID, from scope: Int? = nil) -> String? {
        bodies[base].map { named($0, from: scope ?? from) }
    }

    /// A part as a study, a fixture or a drawing names it: a body as it
    /// ends up by the body's name, whichever of its features it is known
    /// by, and anything else by its own.
    func part(_ id: UUID, from scope: Int? = nil) -> String? {
        bodyOf[id].flatMap { body($0, from: scope) } ?? feature(id, from: scope)
    }

    /// The braces of a part a fixture, a load or heat is on, where it has
    /// them: a body's, by any of its features, or a part's.
    func opened(by id: UUID) -> Int? {
        (bodyOf[id].flatMap { bodies[$0] } ?? features[id]).flatMap { tree.entries[$0].opens }
    }

    /// What a thing is written under, itself.
    func written(_ id: UUID) -> String? { features[id].map { tree.entries[$0].name } }
    func writtenBody(_ base: UUID) -> String? { bodies[base].map { tree.entries[$0].name } }

    /// What a feature that is gone is written as, where something still
    /// names it: its name, unless something in the document is called
    /// that, which a face of the one that is gone would then be read as a
    /// face of. It is then said with a number nothing has.
    private func lost(_ kernel: String) -> String {
        if let said = gone[kernel] { return said }
        let said = DocumentContents.numbered(Feature.shortName(kernel)) { name in
            tree.called[name] != nil || outside.contains(name) || gone.values.contains(name)
        }
        gone[kernel] = said
        return said
    }

    /// A face the kernel calls `name`, its feature as it is named from
    /// here and then what the feature calls the face: `Lid.Extrude.end`
    /// for the kernel's `Extrude~2.end`. Nil for a name that is no face's.
    func face(_ name: String) -> String? {
        guard let dot = name.firstIndex(of: ".") else { return nil }
        let rest = name[name.index(after: dot)...].split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard rest.allSatisfy({ !$0.isEmpty && !$0.contains("`") && !$0.contains(where: \.isNewline) }) else { return nil }
        return feature(named: String(name[..<dot])) + "." + text(rest)
    }
}

extension DocumentContents {
    /// What a body is called in the text, which is what it is called
    /// from then on. One with no name of its own goes by what it went
    /// by: an import's by the import's name, the product's, as a bill
    /// of materials has it, and any other as the sidebar numbers it.
    static func called(_ body: FeatureBody, _ first: Feature) -> String {
        if let name = first.bodyName { return name }
        if case .step = first.kind { return first.label }
        if case .mesh = first.kind { return first.label }
        return body.label
    }

    /// What everything is written under, each in its braces
    /// (`NameWriting`): its name, the features' first, then the parts',
    /// then the bodies'. A document whose names are apart (`nameApart`)
    /// has each as it is.
    func nameWriting() -> NameWriting {
        let naming = NameWriting()
        let layout = nameLayout
        let bodies = layout.bodies
        let byID = Dictionary(features.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        naming.outside = Set(drawings.map(\.name)).union(Exported.words)
        for feature in features { naming.kernels[feature.name] = feature.id }

        func index(_ scope: NameScope) -> Int {
            if let made = naming.scopes[scope] { return made }
            var parent = 0
            for step in layout.chain(scope).dropFirst().reversed() {
                if let made = naming.scopes[step] {
                    parent = made
                } else {
                    parent = naming.tree.open(in: parent)
                    naming.scopes[step] = parent
                }
            }
            let made = naming.tree.open(in: parent)
            naming.scopes[scope] = made
            return made
        }
        func declare(_ feature: Feature, opens: Int? = nil) {
            let scope = index(layout.home[feature.id] ?? .document)
            let name = naming.free(feature.shortName, else: feature.kindTitle, in: scope, feature: true)
            let entry = NameTree.Entry(name: name, scope: scope, opens: opens, kernel: feature.name, id: feature.id)
            naming.homes[feature.id] = scope
            guard let made = naming.tree.declare(entry) else { return }
            naming.features[feature.id] = made
            if let opens { naming.owner[opens] = made }
        }
        for feature in features where !feature.isPart && !feature.isEmptyBody {
            // A study's braces, which what it is solved with is named in.
            let isBraced = layout.parent[.study(feature.id)] != nil
            declare(feature, opens: isBraced ? index(.study(feature.id)) : nil)
        }
        for part in features where part.isPart { declare(part, opens: index(.part(part.id))) }
        // A body is written under what it is called, or that with a
        // number where something beside it has the name.
        var seen = Set<UUID>()
        for feature in features {
            guard let base = bodies.blockOf[feature.id] else { continue }
            for block in [bodies.within[base], base].compactMap({ $0 }) where seen.insert(block).inserted {
                guard let body = bodies.braced[block], let first = byID[block] else { continue }
                let scope = index(layout.parent[.body(block)] ?? .document)
                let name = naming.free(Self.called(body, first), else: "Body", in: scope)
                let opens = index(.body(block))
                guard let made = naming.tree.declare(NameTree.Entry(name: name, scope: scope, opens: opens)) else { continue }
                naming.bodies[block] = made
                naming.owner[opens] = made
                for member in body.features { naming.bodyOf[member] = block }
                // An empty body has nothing but its name.
                if first.isEmptyBody {
                    naming.features[first.id] = made
                    naming.homes[first.id] = scope
                }
            }
        }
        return naming
    }
}

/// What a document's text calls its features, for whatever says something
/// about the document in the text's own words: the names a reply gives are
/// the ones to write.
public struct TextNames: @unchecked Sendable {
    let naming: NameWriting
    /// The document's unit, which a length said with a name is written in.
    let unit: LengthUnit

    /// A feature as the text names it from outside every part and body:
    /// `Lid.Extrude`, with a name that is not plain in backquotes.
    public func name(of id: UUID) -> String? { naming.feature(id, from: 0) }

    /// Does `work` with every feature and face named as the text names it
    /// from where `feature`'s own statement is written: in its body's
    /// braces what is in them goes by its name alone, `Extrude.end`; and
    /// a length, a corner's `near`, in the document's unit.
    public func said<T>(beside feature: UUID?, _ work: () throws -> T) rethrows -> T {
        naming.from = feature.flatMap { naming.homes[$0] } ?? 0
        return try ScriptNumber.$unit.withValue(unit) {
            try ScriptName.$writing.withValue(naming, operation: work)
        }
    }

    /// A face the kernel calls `name`, as the text names it there.
    public func face(_ name: String) -> String { ScriptName.face(name) }
}

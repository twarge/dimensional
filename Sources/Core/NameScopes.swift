// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation

// Names, and where each is one.
//
// A thing in a document has one name: what it is called in the sidebar and
// on the canvas, and what the text calls it. It need only be its own among
// what is written beside it: in the same body's braces, the same part's, or
// the document's outside both. Two bodies each have a `Sketch` and an
// `Extrude`, and the second extrusion of a body is `Extrude 2`. Nothing is
// ever refused for being called what something beside it is: it is given the
// next number, whether it was made, moved there, brought in or renamed.
//
// The kernel needs a name for each feature that no other in the whole
// document has, for a feature's faces carry it (`name.face`). That is
// `Feature.name`: the name where no feature has it yet, and otherwise the
// name, a mark and a number, `Extrude~2`. It is the kernel's alone. It is
// never shown and never written: the text says which `Extrude` is meant by
// where it is written, `Extrude` in its own body and `Lid.Extrude` from
// outside it, and a face a fillet makes is named for what the features of
// the faces it lies between are called (`Feature.Blend.faceKeys`). So which
// number a feature has does not matter, and a document read again may give
// it another.
//
// A feature that is renamed is renamed in the kernel too, and whatever
// refers to a face of it follows (`follow(renamed:)`).

extension Feature {
    /// What stands between a short name and the number that tells its
    /// feature from another called the same: `Extrude~2`.
    static let nameMark: Character = "~"

    /// What stands for a full stop in the kernel's names, where one ends
    /// the feature's name and begins its face's: `Rev 1.2` is `Rev 1․2`.
    static let nameStop: Character = "\u{2024}"

    /// `said` as a name can be: one line, with nothing round it, no
    /// backquote, which is what a name is written between, and no mark of
    /// the kernel's. Empty where nothing is left of it.
    public static func cleanName(_ said: String) -> String {
        var name = said.oneLine.replacingOccurrences(of: "`", with: "_").trimmingCharacters(in: .whitespaces)
        while isMarked(name), let mark = name.lastIndex(of: nameMark) { name.replaceSubrange(mark...mark, with: " ") }
        return name
    }

    /// What a feature the kernel calls `name` is called: the name without
    /// the mark and the number after it, where it has them.
    public static func shortName(_ name: String) -> String {
        let bare = unmarked(name)
        return bare.contains(nameStop) ? String(bare.map { $0 == nameStop ? "." : $0 }) : bare
    }

    private static func unmarked(_ name: String) -> String {
        guard let mark = name.lastIndex(of: nameMark), mark != name.startIndex else { return name }
        let digits = name[name.index(after: mark)...]
        guard let first = digits.first, first != "0", digits.allSatisfy({ $0.isASCII && $0.isNumber }),
              let number = Int(digits), number >= 2
        else { return name }
        return String(name[..<mark])
    }

    /// Whether `name` has the kernel's mark and number: `Extrude~2`.
    static func isMarked(_ name: String) -> Bool { unmarked(name) != name }

    /// What it is called: `Extrude` for the kernel's `Extrude~2`.
    public var shortName: String { Self.shortName(name) }

    /// A face's name as it is shown, its feature by what that is called:
    /// `Extrude.end` for `Extrude~2.end`.
    public static func shortFace(_ name: String) -> String {
        guard let dot = name.firstIndex(of: ".") else { return shortName(name) }
        return shortName(String(name[..<dot])) + name[dot...]
    }
}

/// Where a name is one: the document outside every part and body, a part's
/// braces, a body's, by its first feature, or a study's, which hold what
/// it is solved with.
public enum NameScope: Hashable, Sendable {
    case document
    case part(UUID)
    case body(UUID)
    case study(UUID)
}

/// Where each feature of a document is written, which is where its name is
/// its own: as `DocumentContents.fragments` lays the text out.
struct NameLayout {
    /// The braces each feature's statement is written in.
    var home = [UUID: NameScope]()
    /// What each feature's name is one among: its body's features, though
    /// the body be written without braces, a statement beside others; or
    /// with what else is in no body, and what is a body only by being a
    /// solid, a box with nothing done to it. A body whose names are taken
    /// beside it is written in braces for it (`DocumentContents.bodyLayout`).
    var group = [UUID: NameScope]()
    /// The braces each part's and each body's own are written in.
    var parent = [NameScope: NameScope]()
    var bodies = BodyLayout()

    /// The braces the body that starts at `first` is written in.
    func scope(ofBody first: Feature) -> NameScope {
        if let known = parent[.body(first.id)] { return known }
        guard let part = first.container, part != first.id, parent[.part(part)] != nil else { return .document }
        return .part(part)
    }

    /// `scope` and what it is in, outward to the document.
    func chain(_ scope: NameScope) -> [NameScope] {
        var out = [scope]
        var seen: Set<NameScope> = [scope]
        var at = scope
        while at != .document {
            let next = parent[at] ?? .document
            // Parts each in the other are in the document, for all they say.
            guard seen.insert(next).inserted else {
                out.append(.document)
                break
            }
            out.append(next)
            at = next
        }
        return out
    }
}

/// The names the application gave features that it may still give them
/// again, each with what it was asked to call it: a feature is named where
/// it is made, and where it is written is only known once whatever made it
/// has put it in its part and its body (`DocumentContents.settleNames`).
///
/// It is no part of what a document is, and is neither compared nor kept.
public struct ProvisionalNames: Hashable, Codable, Sendable {
    var bases = [UUID: String]()
    /// Those that keep what they are called where nothing written beside
    /// them is called it: what came in from another document.
    var kept = Set<UUID>()

    public init() {}
    public init(from decoder: any Decoder) throws {}
    public func encode(to encoder: any Encoder) throws {}
    public static func == (_: ProvisionalNames, _: ProvisionalNames) -> Bool { true }
    public func hash(into hasher: inout Hasher) {}
}

extension DocumentContents {
    var nameLayout: NameLayout {
        let bodies = bodyLayout
        let byID = Dictionary(features.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let parts = Set(features.lazy.filter(\.isPart).map(\.id))
        func held(_ container: UUID?, _ id: UUID) -> NameScope {
            if let container, container != id, parts.contains(container) { return .part(container) }
            return .document
        }
        var out = NameLayout(bodies: bodies)
        for part in parts { out.parent[.part(part)] = held(byID[part]?.container, part) }
        for base in bodies.braced.keys {
            guard let first = byID[base] else { continue }
            out.parent[.body(base)] = bodies.within[base].map { .body($0) } ?? held(first.container, base)
        }
        let membership = bodyMembership
        for feature in features {
            if let top = bodies.top(feature.id), bodies.braced[top] != nil, let block = bodies.blockOf[feature.id],
               bodies.braced[block] != nil {
                out.home[feature.id] = .body(block)
                out.group[feature.id] = .body(block)
            } else {
                out.home[feature.id] = held(feature.container, feature.id)
                // Its body's, where the sidebar lists the body as one.
                let body = membership[feature.id].flatMap { bodies.listed.contains($0) ? $0 : nil }
                out.group[feature.id] = body.map { .body($0) } ?? out.home[feature.id]
            }
        }
        // What a study is solved with is written in the study's braces,
        // where its name is its own: each study has a `Fixture`.
        for feature in features where feature.isCondition {
            if let study = feature.inStudy, byID[study]?.isStudyHead == true, let at = out.home[study] {
                out.parent[.study(study)] = at
                out.home[feature.id] = .study(study)
                out.group[feature.id] = .study(study)
            }
        }
        return out
    }

    /// The names no new feature is given though no feature has them: those
    /// deleted while the document has been open, and those a face is still
    /// referred to by.
    private var keptOut: Set<String> { retired.union(referredNames) }

    /// `base`, or `base` with the first number from 2 that `taken` has not:
    /// `Extrude`, `Extrude 2`; and for one that has a number, the next,
    /// `Extrude 3` for an `Extrude 2` that is taken. The names of the
    /// model's own planes, axes and origin are taken everywhere.
    static func numbered(_ base: String, taken: (String) -> Bool) -> String {
        func isTaken(_ name: String) -> Bool { Feature.Datum.Origin(rawValue: name) != nil || taken(name) }
        if !isTaken(base) { return base }
        let stem = numberedBase(base)
        var number = 2
        while isTaken("\(stem) \(number)") { number += 1 }
        return "\(stem) \(number)"
    }

    /// What a name with a number was a number of: `Extrude` for `Extrude 2`.
    static func numberedBase(_ name: String) -> String {
        let digits = name.reversed().prefix { $0.isASCII && $0.isNumber }.count
        guard digits > 0, digits < name.count else { return name }
        let base = name.dropLast(digits + 1)
        guard name.dropLast(digits).last == " ", !base.isEmpty, base.last != " ",
              let number = Int(name.suffix(digits)), number >= 2
        else { return name }
        return String(base)
    }

    /// The kernel's name for a feature called `short`: `short`, or with
    /// the first number from 2 that makes it one `taken` has not.
    static func kernelName(_ short: String, taken: Set<String>) -> String {
        let short = short.contains(".") ? String(short.map { $0 == "." ? Feature.nameStop : $0 }) : short
        if !taken.contains(short) { return short }
        var number = 2
        while taken.contains("\(short)\(Feature.nameMark)\(number)") { number += 1 }
        return "\(short)\(Feature.nameMark)\(number)"
    }

    /// What is called something in `scope`, apart from the features `apart`
    /// and the bodies `apartBodies`, by their first features: the features
    /// whose names are one among the same, the bodies written there, and
    /// outside every part the drawings, the bills of materials and the
    /// renders.
    func names(
        in scope: NameScope, _ layout: NameLayout, apartFrom apart: Set<UUID> = [], bodies apartBodies: Set<UUID> = []
    ) -> Set<String> {
        var found = Set<String>()
        for feature in features {
            if !apart.contains(feature.id), !feature.isEmptyBody, layout.group[feature.id] == scope { found.insert(feature.shortName) }
            if let name = feature.bodyName, !apartBodies.contains(feature.id), layout.scope(ofBody: feature) == scope { found.insert(name) }
        }
        if scope == .document { found.formUnion(namesOutside) }
        return found
    }

    /// What is called something outside every part and is no part of the
    /// history: the drawings, the bills of materials and the renders.
    var namesOutside: Set<String> {
        Set(drawings.map(\.name)).union(boms.lists.map(\.name)).union(exports.renders.map(\.name))
    }

    /// The names a bill of materials or a render of this document cannot
    /// have, apart from its own: what else is outside every part and body,
    /// and the words `export(…)` has a meaning of its own for.
    func namesTakenOutside(apartFrom own: UUID? = nil) -> Set<String> {
        var other = self
        other.boms.lists.removeAll { $0.id == own }
        other.exports.renders.removeAll { $0.id == own }
        return other.names(in: .document, nameLayout).union(Exported.words)
    }

    /// A name for a bill of materials or a render: `base`, or that with
    /// the first number nothing outside every part and body has, whatever
    /// its case: each is exported as a file of its name.
    public func freeNameOutside(_ base: String, else fallback: String, apartFrom own: UUID? = nil) -> String {
        let taken = Set(namesTakenOutside(apartFrom: own).map { $0.lowercased() })
        let wanted = Feature.cleanName(base)
        return Self.numbered(wanted.isEmpty ? fallback : wanted) { taken.contains($0.lowercased()) }
    }

    /// Calls a render `name`, or that with a number where it is taken.
    public mutating func renameRender(_ id: UUID, to name: String) {
        guard !Feature.cleanName(name).isEmpty, let index = exports.renders.firstIndex(where: { $0.id == id }) else { return }
        exports.renders[index].name = freeNameOutside(name, else: "Render", apartFrom: id)
    }

    /// A name for a new feature written in `scope`, asked to be called
    /// `base`: `base`, or `base` with the first free number, among what is
    /// called something there; as the kernel has it, which is that with a
    /// mark and a number where a feature elsewhere is called the same.
    func freeName(_ base: String, in scope: NameScope, _ layout: NameLayout, apartFrom apart: Set<UUID> = []) -> String {
        let keptOut = keptOut
        // What a feature that is still here is called is taken only where
        // it is written, though a face of it is referred to: another body
        // has an `Extrude` of its own.
        let live = Set(features.map(\.name))
        let taken = names(in: scope, layout, apartFrom: apart)
            .union(keptOut.lazy.filter { !live.contains($0) }.map(Feature.shortName))
        let short = Self.numbered(base) { taken.contains($0) }
        let kernel = Set(features.lazy.filter { !apart.contains($0.id) }.map(\.name)).union(keptOut)
        return Self.kernelName(short, taken: kernel)
    }

    /// Names again the features the application named and has since put
    /// where they belong, each for where it is now written: `Extrude` in
    /// a body that has none, though the document has one elsewhere. `ids`
    /// are the ones to name, or every one still waiting; whatever refers
    /// to a face of one renamed follows it.
    public mutating func settleNames(of ids: Set<UUID>? = nil) {
        let waiting = provisional.bases.filter { ids?.contains($0.key) ?? true }
        let kept = provisional.kept
        if ids == nil { provisional = ProvisionalNames() }
        name(waiting, keeping: kept)
    }

    /// Calls each feature of `wanted` what it says, or that with the first
    /// number free where it is written; those of `kept` keep what they are
    /// called where nothing beside them is called it. Whatever refers to a
    /// face of one renamed follows it.
    mutating func name(_ wanted: [UUID: String], keeping kept: Set<UUID> = []) {
        guard !wanted.isEmpty else { return }
        let layout = nameLayout
        let naming = features.filter { wanted[$0.id] != nil }
        let apart = Set(naming.map(\.id))
        let live = Set(features.map(\.name))
        let keptOut = keptOut
        let gone = Set(keptOut.lazy.filter { !live.contains($0) }.map(Feature.shortName))
        // What each place has names of so far, and the kernel's: worked
        // out once, for a whole import is named at a time.
        var taken = [NameScope: Set<String>]()
        var kernel = Set(features.lazy.filter { !apart.contains($0.id) }.map(\.name)).union(keptOut.subtracting(naming.map(\.name)))
        var renamed = [String: String]()
        for index in features.indices {
            let id = features[index].id
            guard let said = wanted[id] else { continue }
            let scope = layout.group[id] ?? .document
            var here = taken[scope] ?? names(in: scope, layout, apartFrom: apart).union(gone)
            defer { taken[scope] = here }
            let old = features[index].name
            let short: String
            if kept.contains(id), !here.contains(features[index].shortName) {
                short = features[index].shortName
            } else {
                let base = Feature.cleanName(said)
                short = Self.numbered(base.isEmpty ? features[index].kindTitle : base) { here.contains($0) }
            }
            here.insert(short)
            // The kernel's name is kept where it is still that name's.
            let new = features[index].shortName == short && !kernel.contains(old) ? old : Self.kernelName(short, taken: kernel)
            kernel.insert(new)
            guard new != old else { continue }
            renamed[old] = new
            features[index].name = new
        }
        follow(renamed: renamed)
    }

    /// Calls a feature or a part `name`, or that with a number where
    /// something written beside it has the name. A name with nothing in it
    /// changes nothing, but for a fastener, which then goes by what it is.
    public mutating func rename(_ id: UUID, to name: String) {
        guard let feature = feature(id) else { return }
        var name = Feature.cleanName(name)
        if name.isEmpty || name == feature.automaticLabel {
            guard feature.automaticLabel != nil else { return }
            name = Feature.Fastener.featureName
        }
        guard name != feature.shortName else { return }
        self.name([id: name])
        nameFasteners()
    }

    /// Calls the body that starts at `base` `name`, the same way.
    public mutating func renameBody(_ base: UUID, to name: String) {
        let name = Feature.cleanName(name)
        guard !name.isEmpty, let index = features.firstIndex(where: { $0.id == base }), name != features[index].bodyName else { return }
        let layout = nameLayout
        let taken = names(in: layout.scope(ofBody: features[index]), layout, bodies: [base])
        features[index].bodyName = Self.numbered(name) { taken.contains($0) }
    }

    /// Sees to it that nothing is called what something written beside it
    /// is, whatever brought the two together: the later one is given the
    /// next number. The features come first, then the bodies, then the
    /// bills of materials and the renders; a drawing keeps its name.
    public mutating func nameApart() {
        let layout = nameLayout
        var taken = [NameScope: Set<String>]()
        taken[.document] = Set(drawings.map(\.name))
        var again = [UUID: String]()
        for feature in features where !feature.isEmptyBody {
            let name = feature.shortName
            if Feature.Datum.Origin(rawValue: name) != nil || Feature.cleanName(name) != name
                || !taken[layout.group[feature.id] ?? .document, default: []].insert(name).inserted {
                again[feature.id] = name
            }
        }
        if !again.isEmpty {
            // Numbered past what every other thing there is called.
            name(again)
            taken = [.document: Set(drawings.map(\.name))]
            for feature in features where !feature.isEmptyBody {
                taken[layout.group[feature.id] ?? .document, default: []].insert(feature.shortName)
            }
        }
        for index in features.indices {
            guard let said = features[index].bodyName else { continue }
            let scope = layout.scope(ofBody: features[index])
            let here = taken[scope, default: []]
            let clean = Feature.cleanName(said)
            let name = Self.numbered(clean.isEmpty ? "Body" : clean) { here.contains($0) }
            taken[scope, default: []].insert(name)
            if name != said { features[index].bodyName = name }
        }
        var outside = taken[.document, default: []].union(Exported.words)
        for index in boms.lists.indices {
            let was = boms.lists[index].name
            let clean = Feature.cleanName(was)
            let name = Self.numbered(clean.isEmpty ? "Bill of Materials" : clean) { outside.contains($0) }
            outside.insert(name)
            guard name != was else { continue }
            boms.lists[index].name = name
            if exports.boms.remove(was) != nil { exports.boms.insert(name) }
        }
        for index in exports.renders.indices {
            let was = exports.renders[index].name
            let clean = Feature.cleanName(was)
            let name = Self.numbered(clean.isEmpty ? "Render" : clean) { outside.contains($0) }
            outside.insert(name)
            if name != was { exports.renders[index].name = name }
        }
    }

    /// Whether anything is called something else than in `before`, or is
    /// new: a change of names alone.
    private func isNamedOtherwise(than before: DocumentContents) -> Bool {
        guard features.count == before.features.count, namesOutside == before.namesOutside,
              boms.lists.count == before.boms.lists.count, exports.renders.count == before.exports.renders.count else { return true }
        return zip(features, before.features).contains { $0.name != $1.name || $0.bodyName != $1.bodyName }
    }

    /// Names the features made since `before` for where they are written,
    /// as `settleNames` does, and lets go of every name still waiting: one
    /// made in an earlier step keeps what it was called then.
    ///
    /// And what has since come to be among other features, a sketch drawn
    /// on its own and then cut into a body, is called something else
    /// where one of them is called what it is: `Sketch 2`, in a body that
    /// has a `Sketch`. Whatever refers to it follows.
    public mutating func settleNames(since before: DocumentContents) {
        let old = Set(before.features.map(\.id))
        settleNames(of: Set(provisional.bases.keys).subtracting(old))
        provisional = ProvisionalNames()
        guard isArrangedOtherwise(than: before) else {
            if isNamedOtherwise(than: before) { nameApart() }
            return
        }
        defer { nameApart() }
        let was = before.nameLayout.group
        let now = nameLayout.group
        let moved = features.filter { feature in
            guard let from = was[feature.id], let to = now[feature.id] else { return false }
            return from != to
        }
        guard !moved.isEmpty else { return }
        for feature in moved {
            provisional.bases[feature.id] = Self.numberedBase(feature.shortName)
            provisional.kept.insert(feature.id)
        }
        settleNames(of: Set(moved.map(\.id)))
        provisional = ProvisionalNames()
    }

    /// Whether what is in which part and body may have changed since
    /// `before`: the features are not the same ones in the same order, or
    /// one is in another part or body, or is made from something else.
    private func isArrangedOtherwise(than before: DocumentContents) -> Bool {
        guard features.count == before.features.count else { return true }
        for (now, was) in zip(features, before.features) {
            if now.id != was.id || now.container != was.container || now.inBody != was.inBody || now.target != was.target
                || now.inStudy != was.inStudy || now.inputs != was.inputs || now.tools != was.tools {
                return true
            }
        }
        return false
    }

    /// Follows features that were renamed, `renamed` giving each new name
    /// by the old, in everything that refers to a face of one: the
    /// features, and the dimensions of the drawings.
    ///
    /// A fillet's faces are named for the faces its edges lie between, so
    /// a fillet of a renamed feature's edge calls its face something else
    /// from now on, and what refers to that face follows it too.
    mutating func follow(renamed: [String: String]) {
        guard !renamed.isEmpty else { return }
        let fix = Self.following(renamed: renamed, in: &features)
        for index in drawings.indices { drawings[index].follow(fix) }
        // And what the bills of materials keep by a feature's name.
        for index in boms.lists.indices {
            if let scope = boms.lists[index].scope, let new = renamed[scope] { boms.lists[index].scope = new }
        }
        guard !boms.items.isEmpty else { return }
        boms.items = Dictionary(boms.items.map { key, info in
            let first = BOMItem.featureName(inKey: key)
            guard !key.hasPrefix(BOMItem.fastenerPrefix), let new = renamed[first] else { return (key, info) }
            return (new + key.dropFirst(first.count), info)
        }, uniquingKeysWith: { first, _ in first })
    }

    /// Does what `follow(renamed:)` does to `features`, which are named as
    /// they are now, and gives what puts a face's name right: for the
    /// drawings, whose dimensions refer to faces too.
    static func following(renamed: [String: String], in features: inout [Feature]) -> (String) -> String {
        let was = Dictionary(renamed.map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        // A blend's faces as they were called, and what each is called now.
        var moved = [String: String]()
        func fix(_ name: String) -> String {
            if let now = moved[name] { return now }
            guard let dot = name.firstIndex(of: "."), let new = renamed[String(name[..<dot])] else { return name }
            return new + name[dot...]
        }
        // In the order they are built: one blend's edges may lie on
        // another's faces, whose names are put right first.
        for index in features.indices {
            let before: (blend: Feature.Blend, word: String)? = switch features[index].kind {
            case let .fillet(blend): (blend, ".round_")
            case let .chamfer(blend): (blend, ".bevel_")
            default: nil
            }
            features[index].mapFaces(fix)
            if case var .fastener(fastener) = features[index].kind, let hole = fastener.holes?.hole, let new = renamed[hole] {
                fastener.holes?.hole = new
                features[index].kind = .fastener(fastener)
            }
            guard let before else { continue }
            let after: Feature.Blend? = switch features[index].kind {
            case let .fillet(blend): blend
            case let .chamfer(blend): blend
            default: nil
            }
            guard let after else { continue }
            let name = features[index].name
            let old = was[name] ?? name
            for (then, now) in zip(before.blend.faceKeys, after.faceKeys) where then != now || old != name {
                moved[old + before.word + then] = name + before.word + now
            }
        }
        return fix
    }
}

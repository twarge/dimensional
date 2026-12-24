// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd

/// A FreeCAD document, translated into a Dimensional history.
///
/// Translated, not opened. FreeCAD's file is its own engine's state: a graph
/// of objects whose meaning is FreeCAD's code, with the shapes OpenCascade
/// last computed stored beside them. Dimensional has a different kernel, so it
/// takes the part of the file that is a design — sketches as they were solved,
/// what was padded, pocketed and revolved, the primitives and the booleans —
/// and rebuilds it. What has no counterpart yet is said so, object by object,
/// in the report. Where an object has no history to rebuild — a solid that was
/// itself imported — or one this build cannot follow, the shape FreeCAD last
/// computed for it is read instead and carried as it is, and the report says
/// which those are: they look right and no longer answer to what made them.
///
/// A spreadsheet's named cells come across as the document's values, and a
/// number that followed them in FreeCAD follows them here, its expression
/// said in Calcium; one that cannot be said, or does not come to the number
/// FreeCAD had, is left as that number and the report says so (see
/// `keepValues`).
///
/// What is lost on the way, by design: the sketch constraints that do not
/// hold here as they did there (the geometry is kept where the solver left
/// it), expressions on anything but a spreadsheet's values, and references
/// to faces and edges by number ("Face5"), which mean something only against
/// OpenCascade's own ordering — except the face a sketch is attached to,
/// the edges of a fillet or a chamfer, and the faces a pad goes up to, a
/// thickness opens and a draft tilts, which are found again by where they
/// are (see `attachSketches`, `blend` and `face`).
public struct FCStdImport: Sendable {
    public struct Entry: Identifiable, Sendable {
        public enum Outcome: Equatable, Sendable {
            case translated
            /// Translated, but not exactly: what differs.
            case approximated(String)
            /// Left out: why.
            case skipped(String)
        }

        public var id: String { object }
        public var object: String
        public var label: String
        public var type: String
        public var outcome: Outcome
    }

    public var contents: DocumentContents
    public var report: [Entry]
    public var programVersion: String

    public var skipped: [Entry] { report.filter { if case .skipped = $0.outcome { true } else { false } } }
    public var approximated: [Entry] { report.filter { if case .approximated = $0.outcome { true } else { false } } }

    /// One line for a status bar.
    public var summary: String {
        let made = contents.features.count
        var text = "Imported \(made) feature\(made == 1 ? "" : "s") from FreeCAD \(programVersion)"
        if !approximated.isEmpty { text += ", \(approximated.count) approximated" }
        if !skipped.isEmpty { text += ", \(skipped.count) not translated" }
        return text + "."
    }

    public init(data: Data) throws {
        let archive = try ZipArchive(data: data)
        guard let xml = try archive.contents(ofEntryNamed: "Document.xml") else {
            throw KernelError("The FreeCAD document has no Document.xml, so it is not a valid .FCStd file.")
        }
        let shown = FCStdAppearance.shown(in: archive)
        try self.init(documentXML: xml, colors: shown.colors, opacities: shown.opacities) { name in
            (try? archive.contents(ofEntryNamed: name)) ?? nil
        }
    }

    /// From the archive's Document.xml, the colors and opacities its
    /// GuiDocument.xml gave, if it had one, and `shapes`, which gives the
    /// archive's other files by name: the shapes FreeCAD stored.
    public init(
        documentXML xml: Data, colors: [String: SIMD3<Float>] = [:], opacities: [String: Double] = [:],
        shapes: (String) -> Data? = { _ in nil }
    ) throws {
        var translator = Translator(document: try FCStdObjects(xml: xml))
        translator.colors = colors
        translator.opacities = opacities
        // Read now, each file once, so that nothing holds on to the archive.
        for object in translator.document.objects {
            // A pipe, a loft, a primitive and an extrusion up to a face are
            // held to what each added or took away by itself (see `pipe`).
            let alone = Translator.isHeldAlone(object) ? object.shapeFile("AddSubShape") : nil
            for file in [object.shapeFile, alone].compactMap({ $0 }) where translator.shapeFiles[file] == nil {
                if let data = shapes(file) { translator.shapeFiles[file] = data }
            }
            // A pattern's uneven spacing, which FreeCAD writes to files of
            // their own.
            for property in Translator.listProperties {
                guard let file = object.listFile(property), translator.listFiles[file] == nil else { continue }
                if let data = shapes(file) { translator.listFiles[file] = data }
            }
        }
        // Each object is translated the first time it is asked for, and asks
        // in turn for what it is built from: a body for its tip, the tip for
        // the feature before it, and so on down to the first, one call
        // inside the next. That is some 30 KB of stack an object in a debug
        // build and 5 in a release one, and a window reads its document on
        // a thread with half a megabyte: FreeCAD's own example, a body of
        // 17, ran out of it in a debug build, and a body of a hundred pads
        // does in a release one. So the translation has a thread of its
        // own, with stack for thousands, whatever thread asked for it.
        (contents, report) = onDeepStack { [translator] in
            var translator = translator
            translator.run()
            let values = translator.keepValues()
            var contents = DocumentContents(features: translator.features)
            contents.attachSketches(translator.supports)
            // A body's color, opacity and material are said once, where
            // it starts, whichever of its features FreeCAD gave them to.
            contents.gatherBodySettings()
            contents.values = values
            // Everything is called what FreeCAD labels it, once all of it
            // is where it belongs, and what could not be carried over is
            // said beside what it was of.
            contents.name(translator.labels)
            contents.nameApart()
            contents.addCaveats(translator.caveats)
            contents.nameApart()
            return (contents, translator.report)
        }
        programVersion = translator.document.programVersion
    }
}

/// What FreeCAD says a sketch is attached to: the object, and where the
/// sketch is from where the attachment alone would put it.
struct SketchSupport: Sendable {
    var object: String
    var offset: Placement
    /// Whether it is on the face's other side: FreeCAD's MapReversed, Flip
    /// Sides in its Attachment editor (`Feature.Sketch.Attachment.isFlipped`).
    var reversed = false
}

extension DocumentContents {
    /// Attaches each sketch FreeCAD had on a face to that face here, so
    /// that it follows it as it did there.
    ///
    /// FreeCAD names the face by a number ("Face6") that counts
    /// OpenCascade's faces and means nothing against this kernel's. So the
    /// face is found by where it is: the flat face of the solid, as built
    /// here, that lies in the plane the sketch was on. The sketch keeps the
    /// origin and the turn it had on that plane. One whose face cannot be
    /// found, or could be either of two, stays where it was and follows
    /// nothing, which is what every sketch did before.
    mutating func attachSketches(_ supports: [UUID: SketchSupport]) {
        guard !supports.isEmpty else { return }
        let hosts = Evaluator.hosts(of: supports.mapValues(\.object), in: self)
        for index in features.indices {
            guard case var .sketch(sketch) = features[index].kind, let support = supports[features[index].id],
                  let solid = hosts[features[index].id], let faces = try? Kernel.flatFaces(solid)
            else { continue }
            // Where the face alone put the sketch, before its own offset,
            // and the way out of the face, which a sketch flipped faces from.
            let base = sketch.plane.then(support.offset.inverse)
            let out = support.reversed ? -base.zAxis : base.zAxis
            func lies(_ origin: SIMD3<Double>, _ normal: SIMD3<Double>) -> Bool {
                abs(simd_dot(normal, base.zAxis)) > 1 - 1e-6 && abs(simd_dot(origin - base.position, normal)) < 1e-5
            }
            var lying = faces.filter { lies($0.origin, $0.normal) }
            // Looked at from outside, unless only a face seen from within lies there.
            let facing = lying.filter { simd_dot($0.normal, out) > 0 }
            if !facing.isEmpty { lying = facing }
            guard let first = lying.first else { continue }
            // A name that means this plane and no other, and that every
            // piece lying there carries: one face, whole or in pieces.
            let name = first.names.first { name in
                guard lying.allSatisfy({ $0.names.contains(name) }),
                      let plane = try? Kernel.facePlane(solid, face: name) else { return false }
                return lies(plane.origin, plane.normal) && simd_dot(plane.normal, first.normal) > 0
            }
            guard let name else { continue }
            var frame = Placement.sketchPlane(through: first.origin, normal: first.normal)
            // Flipped, its placement is in the face's frame turned over.
            if support.reversed { frame = frame.then(.flipSides) }
            var attachment = Feature.Sketch.Attachment(face: FaceReference(name), placement: frame.inverse.then(sketch.plane))
            attachment.isFlipped = support.reversed
            sketch.attachment = attachment
            features[index].kind = .sketch(sketch)
        }
    }
}

private struct Translator {
    let document: FCStdObjects
    var colors: [String: SIMD3<Float>] = [:]
    /// What each object FreeCAD shows see-through hides of what is behind
    /// it; set wherever a color is.
    var opacities: [String: Double] = [:]
    var features: [Feature] = []
    var report: [FCStdImport.Entry] = []
    /// What FreeCAD labels each feature, which goes by its object's name
    /// while it is translated.
    var labels: [UUID: String] = [:]
    /// What could not be carried over of each.
    var caveats: [UUID: String] = [:]
    /// The shapes FreeCAD stored, by file name.
    var shapeFiles: [String: Data] = [:]
    /// The lists of numbers FreeCAD wrote to files of their own, by file
    /// name: those of `listProperties`.
    var listFiles: [String: Data] = [:]
    static let listProperties = ["Spacings", "Spacings2", "SpacingPattern", "SpacingPattern2"]
    /// Each stored shape already turned into STEP, or nil where it cannot
    /// be: the same screw stored forty times is read once. By the file's
    /// bytes and whether it was placed (see `storedStep`).
    private var storedSteps: [Data: [Bool: String?]] = [:]

    /// The sketches FreeCAD had attached to one face of an object, by the
    /// feature each became.
    var supports: [UUID: SketchSupport] = [:]

    /// What each object became: a feature, or nothing.
    private var made: [String: UUID?] = [:]
    /// The transformations of every MultiTransform, by name.
    private lazy var multiTransformed: Set<String> = Set(
        document.objects.filter { $0.type == "PartDesign::MultiTransform" }.flatMap { $0.links("Transformations") }
    )
    /// The history as far as it has come, built where a fillet or a chamfer
    /// needs the solid it works on to find its edges.
    private var bench = Evaluator.Bench()
    /// How much each stored shape holds, by file name, where it was asked.
    private var storedVolumes: [String: Double?] = [:]
    private var underway = Set<String>()
    /// The object whose visibility decides whether a feature shows, where
    /// that is not the object it was made from: a body, for its tip.
    private var shownAs: [UUID: String] = [:]
    /// The SheetMetal add-on's steps translated so far, each still to be
    /// finished against the sheet as built here (see `settleSheetMetal`).
    private var sheetSteps: [SheetStep] = []
    /// What each stored shape measures, read as a solid, or nil where it
    /// cannot be.
    private var storedMeasures: [Data: SolidInfo?] = [:]
    /// Instances of FreeCAD's parts, by the part each is to show.
    private var linkedParts: [UUID: String] = [:]
    /// Where each of a sketch's constraints went, by the sketch's name:
    /// FreeCAD's position to the position here, for those carried over.
    private var keptConstraints: [String: [Int: Int]] = [:]

    init(document: FCStdObjects) {
        self.document = document
    }

    /// Objects that organize or locate and have no shape of their own to
    /// translate: not worth a line in the report.
    private static let structural: Set<String> = [
        "App::Origin", "App::Plane", "App::Line", "App::Point", "App::Part",
        "App::DocumentObjectGroup", "App::LocalCoordinateSystem", "App::VarSet",
        "Spreadsheet::Sheet", "PartDesign::Plane", "PartDesign::Line", "PartDesign::Point",
        "PartDesign::CoordinateSystem", "App::TextDocument",
    ]

    mutating func run() {
        for object in document.objects {
            _ = feature(for: object.name)
        }
        settleSheetMetal()
        placeInContainers()
        nameStoredBodies()
        nameSheetBodies()
        // Whatever ends up drawn takes FreeCAD's word on whether it shows:
        // its own, and that of every container it is in that is not kept
        // as a part, which says so for itself.
        let consumed = usedUp
        for index in features.indices where !consumed.contains(features[index].id) {
            let name = source(of: features[index])
            let isShown = ([name] + containers(of: name).filter { !isKeptAsPart($0) })
                .allSatisfy { document.object($0)?.bool("Visibility") != false }
            if !isShown { features[index].isHidden = true }
        }
        keepParts()
        settleBinders()
        // A body's Placement was a move after its last feature while it was
        // built and checked; where nothing else comes out otherwise, it is
        // the body's own placement, as in FreeCAD (`foldBodyMoves`).
        var folded = DocumentContents(features: features)
        folded.foldBodyMoves(called: labels)
        features = folded.features
    }

    /// What some feature is made from and so is not on its own: all but
    /// what a binder refers to, which stays where it is in its own body.
    private var usedUp: Set<UUID> {
        Set(features.flatMap { $0.isBinder ? [] : $0.inputs })
    }

    /// Gives each binder's placement again now that parts are kept: it was
    /// worked out with everything where its own numbers put it, and what
    /// it refers to is brought across from its part to the binder's before
    /// the binder moves it.
    private mutating func settleBinders() {
        let frames = DocumentContents(features: features).frames
        guard !frames.isEmpty else { return }
        for index in features.indices {
            guard case var .binder(binder) = features[index].kind else { continue }
            let across = (frames[features[index].id] ?? .identity).inverse.then(frames[binder.source] ?? .identity)
            guard !across.isIdentity else { continue }
            binder.placement = binder.placement.then(across.inverse)
            features[index].kind = .binder(binder)
        }
    }

    /// A run of stored shapes, each in place of the one before, is one
    /// body with no name of FreeCAD's: a flex bent a step at a time, say.
    /// It goes by what it came to, the last of them, which is the one shown.
    private mutating func nameStoredBodies() {
        for body in DocumentContents(features: features).bodies where body.features.count > 1 {
            guard let base = features.firstIndex(where: { $0.id == body.base }), features[base].bodyName == nil,
                  let tip = features.first(where: { $0.id == body.tip }),
                  case let .step(step) = tip.kind, step.replacing != nil
            else { continue }
            features[base].bodyName = labels[tip.id] ?? tip.shortName
        }
    }

    /// The containers that come across as parts: FreeCAD's Part, its
    /// groups and its assemblies. A body is not one; it is a body here too.
    private static let partTypes: Set<String> = [
        "App::Part", "App::DocumentObjectGroup", "App::DocumentObjectGroupPython", "Assembly::AssemblyObject",
    ]

    private func isKeptAsPart(_ name: String) -> Bool {
        document.object(name).map { Self.partTypes.contains($0.type) } ?? false
    }

    /// Makes a part of each of FreeCAD's that has ended up with something
    /// in it, standing where FreeCAD's stands, and puts in it what FreeCAD
    /// had there: each thing is where its own Placement puts it in the
    /// part, and the part is what puts it in the document.
    private mutating func keepParts() {
        let contents = DocumentContents(features: features)
        let consumed = usedUp
        var homes = [UUID: String]()
        var wanted = [String]()
        for feature in features where !consumed.contains(feature.id) {
            let chain = containers(of: source(of: feature)).filter { isKeptAsPart($0) }
            guard let nearest = chain.first else { continue }
            homes[contents.body(containing: feature.id)?.base ?? feature.id] = nearest
            for name in chain where !wanted.contains(name) { wanted.append(name) }
        }
        guard !wanted.isEmpty else {
            dropEmptyLinks()
            return
        }
        defer { dropEmptyLinks() }
        var ids = [String: UUID]()
        var parts = [Feature]()
        var taken = Set(features.map(\.name))
        // In the document's own order, which has a part before what is in it
        // no more reliably than not; they all go first here.
        for object in document.objects where wanted.contains(object.name) {
            var name = object.name
            var count = 1
            while taken.contains(name) {
                count += 1
                name = "\(object.name)_\(count)"
            }
            taken.insert(name)
            // A group gathers and has no placement; a Part and an assembly
            // stand somewhere.
            var part = Feature(
                name: name, kind: .part(Feature.Part(placement: object.placement() ?? .identity))
            )
            part.isHidden = object.bool("Visibility") == false
            ids[object.name] = part.id
            labels[part.id] = object.label
            parts.append(part)
        }
        for index in parts.indices {
            guard let object = ids.first(where: { $0.value == parts[index].id })?.key else { continue }
            parts[index].container = containers(of: object).first { isKeptAsPart($0) }.flatMap { ids[$0] }
        }
        for index in features.indices {
            if let home = homes[features[index].id] { features[index].container = ids[home] }
        }
        // Links to parts show the parts just made.
        for index in features.indices {
            guard case var .instance(instance) = features[index].kind, let name = linkedParts[features[index].id],
                  let part = ids[name]
            else { continue }
            instance.of = part
            features[index].kind = .instance(instance)
            linkedParts[features[index].id] = nil
        }
        // Outer parts before the ones in them, so that a script can name
        // each where it is used.
        func depth(_ part: Feature) -> Int {
            var steps = 0
            var at = part.container
            while let next = at, steps < parts.count {
                steps += 1
                at = parts.first { $0.id == next }?.container
            }
            return steps
        }
        features.insert(contentsOf: parts.enumerated().sorted {
            (depth($0.element), $0.offset) < (depth($1.element), $1.offset)
        }.map(\.element), at: 0)
        // What a feature in a part was made from is in the part with it:
        // FreeCAD works a boolean's shapes and a pad's sketch as they are,
        // whatever holds them, and what holds the result is what places it.
        let partOf = DocumentContents(features: features).partOf
        var held = [UUID: UUID]()
        for feature in features.reversed() {
            guard let home = partOf[feature.id] ?? held[feature.id] else { continue }
            // Not what a binder refers to, which is where it is.
            for input in feature.inputs where !feature.isBinder && partOf[input] == nil && held[input] == nil {
                held[input] = home
            }
        }
        for index in features.indices where features[index].container == nil && features[index].target == nil {
            if let home = held[features[index].id] { features[index].container = home }
        }
    }

    /// Takes out the links to parts that came to nothing, and says so.
    private mutating func dropEmptyLinks() {
        guard !linkedParts.isEmpty else { return }
        for (id, name) in linkedParts {
            guard let feature = features.first(where: { $0.id == id }) else { continue }
            if let entry = report.firstIndex(where: { $0.object == feature.name }) {
                let label = document.object(name)?.label ?? name
                report[entry].outcome = .skipped("It links to \(label), of which nothing was translated.")
            }
        }
        features.removeAll { linkedParts[$0.id] != nil }
        linkedParts = [:]
    }

    /// The object a finished feature stands for.
    private func source(of feature: Feature) -> String {
        shownAs[feature.id] ?? feature.name.replacingOccurrences(of: "_placed", with: "")
    }

    /// What holds things: an `App::Part` puts what is in it somewhere, and
    /// so does a body, for a sketch left loose in it; a group only gathers.
    private static let containerTypes: Set<String> = [
        "App::Part", "PartDesign::Body", "App::DocumentObjectGroup", "App::DocumentObjectGroupPython", "Assembly::AssemblyObject",
    ]

    /// Each object's container, from the containers' own lists.
    private lazy var parents: [String: String] = {
        var parents = [String: String]()
        for object in document.objects where Self.containerTypes.contains(object.type) {
            for child in object.links("Group") where parents[child] == nil { parents[child] = object.name }
        }
        return parents
    }()

    /// The containers `name` is in, nearest first.
    private mutating func containers(of name: String) -> [String] {
        var chain = [String]()
        var at = name
        while let parent = parents[at], !chain.contains(parent) {
            chain.append(parent)
            at = parent
        }
        return chain
    }

    /// Where the containers of `name` that are not kept as parts put it:
    /// a body, for what is loose in it. A container that is kept as a part
    /// places what is in it by standing where it does (see `keepParts`).
    private mutating func containerPlacement(of name: String) -> Placement {
        var whole = Placement.identity
        for container in containers(of: name) where !isKeptAsPart(container) {
            guard let object = document.object(container), object.type != "App::DocumentObjectGroup",
                  let placement = object.placement(), !placement.isIdentity
            else { continue }
            whole = placement.then(whole)
        }
        return whole
    }

    /// Moves everything that stands in a container that is not kept as a
    /// part to where that container puts it. Each object was built where
    /// its own placement says, as though its containers were at the origin.
    private mutating func placeInContainers() {
        let consumed = usedUp
        /// A binder refers to what `id` was before it was moved by
        /// `placement`, and puts it where it put it before.
        func rebind(_ id: UUID, _ placement: Placement) {
            for other in features.indices {
                guard case var .binder(binder) = features[other].kind, binder.source == id else { continue }
                binder.placement = binder.placement.then(placement.inverse)
                features[other].kind = .binder(binder)
            }
        }
        // A binder is in its body's coordinates, as what uses it is, and is
        // not drawn.
        for index in features.indices where !consumed.contains(features[index].id) && !features[index].isBinder {
            let feature = features[index]
            let name = source(of: feature)
            let placement = containerPlacement(of: name)
            guard !placement.isIdentity else { continue }
            switch feature.kind {
            case var .move(move):
                move.placement = placement.then(move.placement)
                features[index].kind = .move(move)
                rebind(feature.id, placement)
            case var .sketch(sketch):
                sketch.plane = placement.then(sketch.plane)
                features[index].kind = .sketch(sketch)
                rebind(feature.id, placement)
            default:
                var moved = Feature(
                    name: feature.name + "_placed",
                    kind: .move(Feature.Move(target: feature.id, placement: placement))
                )
                moved.color = feature.color
                moved.opacity = feature.opacity
                labels[moved.id] = labels[feature.id]
                shownAs[moved.id] = name
                features.append(moved)
            }
        }
    }

    private mutating func note(_ object: FCStdObjects.Object, _ outcome: FCStdImport.Entry.Outcome) {
        report.append(FCStdImport.Entry(
            object: object.name, label: object.label, type: object.type, outcome: outcome
        ))
    }

    /// Adds the feature an object became, carrying its label, color and
    /// anything that could not be carried exactly.
    private mutating func add(
        _ object: FCStdObjects.Object, _ kind: Feature.Kind, caveats: [String] = [], id: UUID = UUID()
    ) -> UUID {
        var feature = Feature(id: id, name: object.name, kind: kind)
        labels[id] = object.label
        feature.color = colors[object.name]
        // A sketch's is the fill FreeCAD gives its faces, 75% clear unless
        // set otherwise, which a sketch here is drawn without.
        if !feature.isSketch { feature.opacity = opacities[object.name] }
        if !caveats.isEmpty {
            self.caveats[id] = caveats.joined(separator: " ")
            note(object, .approximated(caveats.joined(separator: " ")))
        } else {
            note(object, .translated)
        }
        features.append(feature)
        return feature.id
    }

    /// The feature that makes `name`'s shape, translating it — and whatever it
    /// is built from — the first time it is asked for.
    private mutating func feature(for name: String?) -> UUID? {
        guard let name, let object = document.object(name) else { return nil }
        if let known = made[name] { return known }
        // A document whose links run in a circle is broken; stop rather than
        // follow it round.
        guard underway.insert(name).inserted else { return nil }
        defer { underway.remove(name) }
        let before = report.count
        var result = translate(object)
        // What could not be rebuilt stands as FreeCAD last computed it.
        if let entry = report.indices.last(where: { $0 >= before && report[$0].object == name }),
           case let .skipped(why) = report[entry].outcome, let stood = stored(object, insteadOf: why) {
            report[entry].outcome = stood.outcome
            result = stood.feature
        }
        made[name] = .some(result)
        return result
    }

    /// The STEP of the shape FreeCAD stored for `object`, left where it was
    /// made, apart from the object's Placement, which moves it afterwards
    /// (see `moved`). A feature of a body is drawn where the body puts it,
    /// and is where its own Placement puts it in the body: the first
    /// feature takes its sketch's, and each after it the one before's.
    private mutating func storedStep(of object: FCStdObjects.Object) -> String? {
        guard let file = object.shapeFile, let data = shapeFiles[file] else { return nil }
        let placed = object.type.hasPrefix("PartDesign::")
        if let known = storedSteps[data]?[placed] { return known }
        let step = String(data: data, encoding: .utf8)
            .flatMap { try? Kernel.step(fromBrep: $0, name: object.name, placed: placed) }
        storedSteps[data, default: [:]][placed] = .some(step)
        return step
    }

    /// Types that are a shape and nothing else: there was never a history.
    private static let plainShapes: Set<String> = ["Part::Feature", "Part::FeaturePython", "PartDesign::Feature"]

    /// `object` as the solid FreeCAD stored for it, where it stored one this
    /// build reads, in place of a translation that was not made because of
    /// `why`.
    private mutating func stored(
        _ object: FCStdObjects.Object, insteadOf why: String
    ) -> (feature: UUID, outcome: FCStdImport.Entry.Outcome)? {
        guard let step = storedStep(of: object) else { return nil }
        // What it changed is used up by it, as the feature itself would
        // have used it: the two are one body, not two parts.
        let replacing = changed(by: object).flatMap { self.feature(for: $0) }
            .flatMap { id in features.first { $0.id == id } }
            .flatMap { $0.isSketch ? nil : $0.id }
        var feature = Feature(
            name: object.name,
            kind: .step(Feature.StepImport(text: step, replacing: replacing, madeFrom: sketches(of: object)))
        )
        labels[feature.id] = object.label
        feature.color = colors[object.name]
        feature.opacity = opacities[object.name]
        var outcome = FCStdImport.Entry.Outcome.translated
        if !Self.plainShapes.contains(object.type) {
            let said = "\(why) Its shape as FreeCAD last computed it stands in, and does not follow what it was made from."
            caveats[feature.id] = said
            outcome = .approximated(said)
        }
        features.append(feature)
        // A feature of a body is drawn where the body puts it; anything
        // else, where its own Placement does.
        return (object.type.hasPrefix("PartDesign::") ? feature.id : moved(object, feature.id), outcome)
    }

    /// The sketches a feature is drawn from, translated: its profile, the
    /// path a pipe follows and the sections it or a loft goes through,
    /// each once, in that order. What a stored shape standing in for it
    /// lists under it, so that the one at fault can be found and opened.
    private mutating func sketches(of object: FCStdObjects.Object) -> [UUID] {
        guard object.type.hasPrefix("PartDesign::") else { return [] }
        let names = ["Profile", "Sketch", "Spine", "AuxiliarySpine"].compactMap { object.link($0) }
            + object.links("Sections")
        var found = [UUID]()
        for name in names {
            guard let id = feature(for: name), !found.contains(id),
                  features.contains(where: { $0.id == id && $0.isSketch }) else { continue }
            found.append(id)
        }
        return found
    }

    /// The object whose solid `object` changed into its own, where it is a
    /// feature that changes one: the feature before it in a PartDesign
    /// body, or what a step of the SheetMetal add-on bent or cut. The
    /// add-on's unfolding is a solid of its own, beside the one it lays flat.
    private func changed(by object: FCStdObjects.Object) -> String? {
        if object.type.hasPrefix("PartDesign::") { return object.link("BaseFeature") }
        guard let tool = sheetMetalTool(of: object), tool.module != "SheetMetalUnfoldCmd" else { return nil }
        return object.link("baseObject")
    }

    /// A link as an instance of what it links to: the same solids shown
    /// again where the link puts them, following whatever is done to them.
    private mutating func link(_ object: FCStdObjects.Object) -> UUID? {
        guard let root = object.link("LinkedObject").flatMap({ document.object($0) }) else {
            if let file = object.externalFile("LinkedObject") {
                note(object, .skipped("What it links to is in another document, \(file), which is not read."))
                return nil
            }
            note(object, .skipped("What it links to is not in this document."))
            return nil
        }
        var caveats = [String]()
        if let count = object.integer("ElementCount"), count > 0 {
            caveats.append("It is an array of \(count); one is shown.")
        }
        var placement = object.placement("LinkPlacement") ?? object.placement() ?? .identity
        // FreeCAD shows the thing linked where the link is, in place of
        // where it stands itself, unless the link says to keep that too.
        let keepsOwn = object.bool("LinkTransform") == true
        // A link dragged from inside a part names the part and a path in
        // it (`Inner.Box.`), and shows what is at the end of the path: the
        // path's own placements put it where it is in the part, the part's
        // as for any link, by `LinkTransform`.
        let path = object.linkPath("LinkedObject")
        var target = root
        var through = [FCStdObjects.Object]()
        for step in path.objects {
            let found = step.hasPrefix("$")
                ? document.objects.first { $0.label == String(step.dropFirst()) }
                : document.object(step)
            guard let found else {
                note(object, .skipped("What it links to, \(step) in \(root.label), is not in this document."))
                return nil
            }
            through.append(target)
            target = found
        }
        if !path.element.isEmpty {
            caveats.append("It links to \(path.element) of \(target.label); all of \(target.label) is shown.")
        }
        // Where the path puts the thing at its end, before its own
        // placement, which is said with it below.
        let keepsTarget = keepsOwn || !through.isEmpty
        for (index, step) in through.enumerated() where index > 0 || keepsOwn {
            placement = placement.then(step.placement() ?? .identity)
        }
        let own = target.placement() ?? .identity
        if isKeptAsPart(target.name) {
            // The part is made once everything that might be in it is
            // (see `keepParts`), and is named then. An instance of a part
            // shows what is in it as the part has it, less the part's own
            // placement, as a link does.
            // One that keeps the part's own placement too is a relative one.
            let made = add(
                object, .instance(Feature.Instance(of: UUID(), placement: placement, isRelative: keepsTarget)),
                caveats: caveats
            )
            linkedParts[made] = target.name
            return made
        }
        guard let shown = feature(for: target.name) else {
            note(object, .skipped("What it links to, \(target.label), was not translated."))
            return nil
        }
        if target.type == "App::Link" {
            // An instance of an instance stands where it is put itself.
            if keepsTarget { placement = placement.then(own) }
        } else if !keepsTarget, !own.isIdentity {
            // The solid here is built where its own Placement puts it, so
            // that is taken back out.
            placement = placement.then(own.inverse)
        }
        return add(object, .instance(Feature.Instance(of: shown, placement: placement)), caveats: caveats)
    }

    /// Why features of a body with no counterpart here are not translated,
    /// where there is more to say than that.
    static let untranslated = [
        "PartDesign::PathPattern": "A path pattern is not translated yet: no pattern here spaces copies along a sketch's edges, or turns them to follow it as Align does. springrep needs nothing new for one.",
        "PartDesign::PointPattern": "A point pattern is not translated yet: no pattern here moves copies to a sketch's points. springrep needs nothing new for one.",
    ]

    private mutating func translate(_ object: FCStdObjects.Object) -> UUID? {
        // A MultiTransform's transformations are said by it (see
        // `multiTransform`), and are nothing on their own.
        if multiTransformed.contains(object.name) { return nil }
        switch object.type {
        case "Sketcher::SketchObject":
            return sketch(object)
        case "PartDesign::Body":
            return body(object)
        case "PartDesign::FeatureBase":
            return baseFeature(object)
        case "PartDesign::Pad":
            return extrusion(object, pocket: false)
        case "PartDesign::Pocket":
            return extrusion(object, pocket: true)
        case "PartDesign::Thickness":
            return thickness(object)
        case "PartDesign::Defeaturing":
            return defeaturing(object)
        case "PartDesign::Draft":
            return draftAngle(object)
        case "PartDesign::AdditiveLoft":
            return loft(object, subtractive: false)
        case "PartDesign::SubtractiveLoft":
            return loft(object, subtractive: true)
        case _ where Self.primitives.contains(object.type):
            return primitive(object)
        case "PartDesign::Boolean":
            return bodyBoolean(object)
        case "PartDesign::MultiTransform":
            return multiTransform(object)
        case "PartDesign::Mirrored", "PartDesign::LinearPattern", "PartDesign::PolarPattern", "PartDesign::Scaled":
            return pattern(object)
        case "PartDesign::Revolution":
            return revolution(object, groove: false)
        case "PartDesign::Groove":
            return revolution(object, groove: true)
        case "PartDesign::AdditivePipe":
            return pipe(object, subtractive: false)
        case "PartDesign::SubtractivePipe":
            return pipe(object, subtractive: true)
        case "PartDesign::Hole":
            return hole(object)
        case "PartDesign::ShapeBinder", "PartDesign::SubShapeBinder":
            return binder(object)
        case "PartDesign::AdditiveHelix":
            return helix(object, subtractive: false)
        case "PartDesign::SubtractiveHelix":
            return helix(object, subtractive: true)
        case "PartDesign::Fillet":
            return blend(object, round: true)
        case "PartDesign::Chamfer":
            return blend(object, round: false)
        case "App::Link":
            return link(object)
        case "Part::Box":
            var box = Feature.Box()
            box.length = object.double("Length") ?? 10
            box.width = object.double("Width") ?? 10
            box.height = object.double("Height") ?? 10
            // FreeCAD places it by its corner.
            box.corner = object.placement() ?? .identity
            return add(object, .box(box))
        case "Part::Cylinder":
            var cylinder = Feature.Cylinder()
            cylinder.radius = object.double("Radius") ?? 5
            cylinder.height = object.double("Height") ?? 10
            // FreeCAD places it by the middle of its base.
            cylinder.base = object.placement() ?? .identity
            return add(object, .cylinder(cylinder), caveats: partial(object, "Angle", full: 360))
        case "Part::Sphere":
            var sphere = Feature.Sphere()
            sphere.placement = object.placement() ?? .identity
            sphere.radius = object.double("Radius") ?? 5
            return add(
                object, .sphere(sphere),
                caveats: partial(object, "Angle1", full: -90) + partial(object, "Angle2", full: 90)
                    + partial(object, "Angle3", full: 360)
            )
        case "Part::Cone":
            var cone = Feature.Cone()
            cone.bottomRadius = object.double("Radius1") ?? 2
            cone.topRadius = object.double("Radius2") ?? 4
            cone.height = object.double("Height") ?? 10
            cone.base = object.placement() ?? .identity
            return add(object, .cone(cone), caveats: partial(object, "Angle", full: 360))
        case "Part::Torus":
            var torus = Feature.Torus()
            torus.placement = object.placement() ?? .identity
            torus.majorRadius = object.double("Radius1") ?? 10
            torus.minorRadius = object.double("Radius2") ?? 2
            return add(
                object, .torus(torus),
                caveats: partial(object, "Angle1", full: -180) + partial(object, "Angle2", full: 180)
                    + partial(object, "Angle3", full: 360)
            )
        case "Part::Wedge":
            return add(object, .wedge(Self.wedge(object, placement: object.placement() ?? .identity)))
        case "Part::Ellipsoid":
            return add(
                object, .ellipsoid(Self.ellipsoid(object, placement: object.placement() ?? .identity)),
                caveats: partial(object, "Angle1", full: -90) + partial(object, "Angle2", full: 90)
                    + partial(object, "Angle3", full: 360)
            )
        case "Part::Cut":
            return boolean(object, .cut, [object.link("Base"), object.link("Tool")])
        case "Part::Fuse":
            return boolean(object, .union, [object.link("Base"), object.link("Tool")])
        case "Part::Common":
            return boolean(object, .intersect, [object.link("Base"), object.link("Tool")])
        case "Part::MultiFuse":
            return boolean(object, .union, object.links("Shapes"))
        case "Part::MultiCommon":
            return boolean(object, .intersect, object.links("Shapes"))
        case "Part::Helix":
            // A curve, and no solid: what follows it is translated.
            note(object, .skipped("A Part helix is a curve, which is no solid here; a pipe along it in Frenet mode comes across as a helix."))
            return nil
        case "Part::Extrusion":
            return partExtrusion(object)
        case "Part::Part2DObjectPython":
            return draft(object)
        case "Part::Mirroring":
            return mirroring(object)
        case "Part::FeaturePython" where sheetMetalTool(of: object) != nil:
            return sheetMetal(object)
        case "Part::FeaturePython" where isFastener(object):
            return fastener(object)
        default:
            if Self.structural.contains(object.type) { return nil }
            if object.type.hasPrefix("PartDesign::") {
                // A feature of a body this build has no counterpart for. The
                // features after it go on from the solid it would have
                // changed, so one fillet does not cost the rest of the part.
                let base = feature(for: object.link("BaseFeature"))
                let kind = object.type.replacingOccurrences(of: "PartDesign::", with: "")
                let why = Self.untranslated[object.type] ?? "\(kind) is not translated yet."
                note(object, .skipped(base == nil ? why : why + " Later features build on the solid before it."))
                return base
            }
            if object.hasShape {
                note(object, .skipped("\(object.type) is not translated yet."))
            }
            return nil
        }
    }

    /// A note when a primitive is only part of a turn, which is not built.
    private func partial(_ object: FCStdObjects.Object, _ property: String, full: Double) -> [String] {
        guard let value = object.double(property), abs(value - full) > 1e-9 else { return [] }
        return ["\(property) is \(value)°; the whole primitive is built instead."]
    }

    // MARK: Fasteners

    /// Whether `object` is a screw, nut or washer of the Fasteners
    /// workbench: its Python is FastenersCmd's FSScrewObject (or the
    /// FSWasherObject older versions saved washers as).
    private func isFastener(_ object: FCStdObjects.Object) -> Bool {
        guard let python = object.properties["Proxy"]?.first("Python")?.attributes else { return false }
        return python["module"] == "FastenersCmd" && ["FSScrewObject", "FSWasherObject"].contains(python["class"] ?? "")
    }

    /// A fastener of the workbench as the fastener here, where there is a
    /// table for its standard and size; otherwise its stored shape stands
    /// in. Its Placement is where the workbench seated it, already on the
    /// edge it was put on, in the same frame as here (Fasteners.swift).
    /// Its thread is modeled if it was, and left-handed if it was.
    private mutating func fastener(_ object: FCStdObjects.Object) -> UUID? {
        let type = object.choice("Type") ?? object.string("Type") ?? ""
        let diameter = object.choice("Diameter") ?? object.string("Diameter") ?? ""
        guard let standard = FastenerCatalog.standard(type), let row = standard.size(diameter) else {
            let why = "There is no table here for \(type) \(diameter)."
            guard let stood = stored(object, insteadOf: why) else {
                note(object, .skipped(why))
                return nil
            }
            note(object, standing(stood, for: object, because: why))
            return stood.feature
        }
        var fastener = Feature.Fastener(standard: standard.id, size: row.name, placement: object.placement() ?? .identity)
        var caveats = [String]()
        if standard.shape.hasLength {
            let length = object.choice("Length") ?? object.string("Length")
            if let custom = object.double("LengthCustom"), length == nil || length == "Custom" {
                fastener.length = custom
            } else if let length, let value = Double(length) {
                fastener.length = value
            } else {
                fastener.length = standard.lengths(of: row).first ?? 10
                caveats.append("Its length did not come across; it is \(ScriptNumber.text(fastener.length)) mm.")
            }
        }
        fastener.isThreadModeled = object.bool("Thread") ?? false
        fastener.isLeftHanded = object.bool("LeftHanded") ?? false
        // FreeCAD seats a shoulder screw on its shoulder's end, and here
        // under its head.
        if standard.shape == .shoulder {
            fastener.placement.position = fastener.placement.place(SIMD3(0, 0, fastener.length))
        }
        if object.link("BaseObject") != nil {
            switch fastenerSeat(object, placed: fastener.placement) {
            case let .success(seat): fastener.seat = seat
            case let .failure(why):
                caveats.append("\(why.localizedDescription) It stands where FreeCAD put it, and does not follow the edge it was put on.")
            }
        }
        return add(object, .fastener(fastener), caveats: caveats)
    }

    /// The edge a fastener of the workbench was put on, as its seat here:
    /// FreeCAD's number for the edge (`Edge10`) found on the solid as it is
    /// built here by where it lies on the shape FreeCAD stored, and turned
    /// round and about its axis so that it stands where FreeCAD put it
    /// (`placed`, after the workbench's Invert, Offset and OffsetAngle).
    private mutating func fastenerSeat(
        _ object: FCStdObjects.Object, placed: Placement
    ) -> Result<Feature.Fastener.Seat, KernelError> {
        let property = object.properties["BaseObject"]
        guard let baseName = object.link("BaseObject"),
              let sub = property?.first("XLink")?.attributes["sub"] ?? object.linkSubs("BaseObject").first,
              sub.hasPrefix("Edge"), let number = Int(sub.dropFirst(4)), number > 0
        else { return .failure(KernelError("It was put on something other than an edge.")) }
        guard let base = feature(for: baseName), let baseObject = document.object(baseName),
              let name = features.first(where: { $0.id == base })?.name
        else { return .failure(KernelError("What it was put on, \(baseName), was not translated.")) }
        guard let file = baseObject.shapeFile, let brep = shapeFiles[file].flatMap({ String(data: $0, encoding: .utf8) }) else {
            return .failure(KernelError("FreeCAD stored no shape for \(baseObject.label), so its edge cannot be found."))
        }
        do {
            let solid = try bench.solid(of: base, in: features)
            let found = try Kernel.storedEdges([number], ofBrep: brep, on: solid)
            guard found.count == 1, found[0].count == 1, let edge = found[0].first else {
                return .failure(KernelError("\(sub) of \(baseObject.label) is not where FreeCAD had it on the solid as it is built here."))
            }
            let (mesh, topology) = try Kernel.mesh(solid)
            guard let reference = topology.edgeReference(edge), let circle = mesh.circle(ofEdge: edge) else {
                return .failure(KernelError("\(sub) of \(baseObject.label) is not a round edge between two named faces here."))
            }
            var seat = Feature.Fastener.Seat(solid: name, edge: reference)
            seat.offset = object.double("Offset") ?? 0
            // Facing the way FreeCAD has it, then turned about its axis to
            // where FreeCAD's turn leaves it.
            seat.isFlipped = simd_dot(placed.zAxis, circle.normal) < 0
            let turn = seat.placement(on: circle).rotation.inverse * placed.rotation
            seat.angle = 2 * atan2(turn.imag.z, turn.real) * 180 / .pi
            seat.angle = (seat.angle + 540).truncatingRemainder(dividingBy: 360) - 180
            if abs(seat.angle) < 1e-9 { seat.angle = 0 }
            let made = seat.placement(on: circle)
            guard simd_length(made.position - placed.position) < 1e-6,
                  simd_length(made.zAxis - placed.zAxis) < 1e-6, simd_length(made.xAxis - placed.xAxis) < 1e-6
            else {
                return .failure(KernelError("Where it stands on \(sub) of \(baseObject.label) is not where FreeCAD put it."))
            }
            return .success(seat)
        } catch {
            return .failure(KernelError("\(sub) of \(baseObject.label) could not be looked for here: \(error.localizedDescription)"))
        }
    }

    // MARK: Sheet metal

    /// A step of the SheetMetal add-on as translated, and what of it is
    /// still to be found: FreeCAD says which edge a flange is bent along
    /// by a number (`Edge4`), which means something only against
    /// OpenCascade's own counting of the sheet's edges.
    private struct SheetStep {
        /// The object it was.
        var object: String
        /// The feature it became, before its own Placement.
        var feature: UUID
        /// The object whose edge or face it names, and which.
        var base: String?
        var element: String?
    }

    /// The SheetMetal add-on's tools, by the module each is in: the class
    /// of its objects, and what the report calls it. The class alone does
    /// not say which tool made an object, since the forming tool's is named
    /// as the wall's is; and two of the modules are not named for the add-on.
    private static let sheetMetalTools: [String: (kind: String, title: String)] = [
        "SheetMetalBaseCmd": ("SMBaseBend", "base wall"),
        "SheetMetalBaseShapeCmd": ("SMBaseShape", "base shape"),
        "SheetMetalBend": ("SMSolidBend", "bend on a corner"),
        "SheetMetalCmd": ("SMBendWall", "wall"),
        "SheetMetalCornerReliefCmd": ("SMCornerRelief", "corner relief"),
        "SheetMetalExtendCmd": ("SMExtrudeWall", "extended face"),
        "SheetMetalFoldCmd": ("SMFoldWall", "fold on a line"),
        "SheetMetalFormingCmd": ("SMBendWall", "forming in a wall"),
        "SheetMetalFromSolid": ("SMFromSolid", "conversion of a solid"),
        "SheetMetalHem": ("SMHem", "hem"),
        "SheetMetalJunction": ("SMJunction", "junction"),
        "SheetMetalRelief": ("SMRelief", "relief"),
        "SheetMetalUnfoldCmd": ("SMUnfold", "unfolding"),
        "SketchOnSheetMetalCmd": ("SMSketchOnSheet", "wrapped cutout"),
        "ExtrudedCutout": ("ExtrudedCutout", "extruded cutout"),
    ]

    /// The tool of the SheetMetal add-on that made `object`, where one did:
    /// the module and the class of the Python behind it, since the add-on's
    /// objects are all `Part::FeaturePython`. A module named for the add-on
    /// that is not one of its tools here is taken as one of a later version.
    private func sheetMetalTool(of object: FCStdObjects.Object) -> (module: String, kind: String)? {
        guard let python = object.properties["Proxy"]?.first("Python")?.attributes,
              let module = python["module"], let kind = python["class"],
              Self.sheetMetalTools[module] != nil || module.hasPrefix("SheetMetal")
        else { return nil }
        return (module, kind)
    }

    /// The add-on's base, a wall on an edge, or an unfolding, as the
    /// feature that does the same here. What cannot be said is skipped
    /// with why, and its stored shape then stands in.
    private mutating func sheetMetal(_ object: FCStdObjects.Object) -> UUID? {
        func skip(_ why: String) -> UUID? {
            guard let stood = stored(object, insteadOf: why) else {
                note(object, .skipped(why))
                return nil
            }
            note(object, standing(stood, for: object, because: why))
            return stood.feature
        }
        /// The one edge or face of another object that `property` names.
        func picked(_ property: String, _ kind: String) -> (base: String, element: String)? {
            let subs = object.linkSubs(property)
            guard let base = object.link(property), subs.count == 1, subs[0].hasPrefix(kind) else { return nil }
            return (base, subs[0])
        }
        func isSet(_ property: String) -> Bool { object.link(property) != nil }

        let tool = sheetMetalTool(of: object)
        switch (tool?.module, tool?.kind) {
        case ("SheetMetalBaseCmd", "SMBaseBend"):
            guard let sketch = feature(for: object.link("BendSketch")),
                  features.first(where: { $0.id == sketch })?.isSketch == true
            else { return skip("The outline of the sheet is not a sketch that was translated.") }
            guard let thickness = object.double("Thickness"), thickness > 0 else {
                return skip("The sheet has no thickness.")
            }
            var sheet = Feature.Sheet(sketch: sketch, thickness: thickness)
            sheet.isReversed = object.bool("Reverse") == true
            sheet.isSymmetric = object.bool("MidPlane") == true
            let made = add(object, .sheet(sheet))
            sheetSteps.append(SheetStep(object: object.name, feature: made))
            return moved(object, made)

        case ("SheetMetalCmd", "SMBendWall"):
            // An edge of the sheet, or a face that is its thickness: the
            // wall is then on one of that face's long edges, which is found
            // once the sheet is built (see `settle`).
            guard let edge = picked("baseObject", "Edge") ?? picked("baseObject", "Face") else {
                return skip("Only a wall along one edge, or on one face, is translated; this one is on several.")
            }
            let positions: [String: Feature.Bend.Position] = [
                "Material Outside": .outside, "Material Inside": .inside,
                "Thickness Outside": .thicknessOutside, "Offset": .offset,
            ]
            let type = object.choice("BendType") ?? "Material Outside"
            guard let position = positions[type] else {
                return skip("A wall set against its edge as \(type) is not translated yet.")
            }
            let measures: [String: Feature.Bend.LengthTo] = [
                "Leg": .leg, "Outer Sharp": .outerSharp, "Inner Sharp": .innerSharp, "Tangential": .tangent,
            ]
            let spec = object.choice("LengthSpec") ?? "Leg"
            guard let lengthTo = measures[spec] else {
                return skip("A wall whose length is measured to its \(spec.lowercased()) is not translated yet.")
            }
            if isSet("Sketch") { return skip("A wall drawn by a sketch is not translated yet.") }
            if object.bool("Perforate") == true { return skip("A perforated bend is not translated yet.") }
            if object.bool("unfold") == true { return skip("A wall shown unfolded is not translated yet.") }
            if isSet("AngleFaceReference") || isSet("OffsetFaceReference") {
                return skip("A wall set by another face is not translated yet.")
            }
            let reliefType = object.choice("reliefType") ?? "Rectangle"
            guard let reliefShape = ["Rectangle": Feature.Bend.ReliefShape.rectangle, "Round": .round][reliefType] else {
                return skip("A wall whose reliefs are \(reliefType) is not translated yet.")
            }
            let gaps = [object.double("gap1") ?? 0, object.double("gap2") ?? 0]
            let extends = [object.double("extend1") ?? 0, object.double("extend2") ?? 0]
            let offset = object.double("offset") ?? 0
            guard let target = feature(for: edge.base),
                  features.first(where: { $0.id == target })?.isSketch == false
            else { return skip("The sheet it is bent from, \(edge.base), was not translated.") }
            // The edge is found once the sheet is built: see `settleSheetMetal`.
            var bend = Feature.Bend(target: target, edge: EdgeReference(a: edge.base, b: edge.element))
            bend.angle = (object.double("angle") ?? 90) * (object.bool("invert") == true ? -1 : 1)
            bend.radius = object.double("radius") ?? 1
            bend.length = object.double("length") ?? 10
            bend.lengthTo = lengthTo
            bend.position = position
            if position == .offset { bend.offset = offset }
            (bend.gapStart, bend.gapEnd) = (gaps[0], gaps[1])
            (bend.extendStart, bend.extendEnd) = (extends[0], extends[1])
            // Its reliefs, as its numbers are whether or not a gap is wide
            // enough for one: set back, the sheet is also cut back past the
            // bend by as much as one is wide.
            bend.reliefShape = reliefShape
            bend.reliefWidth = max(object.double("reliefw") ?? 0.8, 0)
            bend.reliefDepth = max(object.double("reliefd") ?? 1, 0)
            if object.bool("UseReliefFactor") == true { bend.reliefFactor = max(object.double("ReliefFactor") ?? 0.7, 0) }
            bend.reliefLeastGap = object.double("minReliefGap") ?? 1
            // Its miters are its own only where it does not miter itself
            // against the walls beside it; along one edge there are none, and
            // the add-on then leaves it square. It holds them to 80°.
            if object.bool("AutoMiter") == false {
                let miter = { (property: String) in min(max(object.double(property) ?? 0, -80), 80) }
                (bend.miterStart, bend.miterEnd) = (miter("miterangle1"), miter("miterangle2"))
            }
            let made = add(object, .bend(bend))
            sheetSteps.append(SheetStep(object: object.name, feature: made, base: edge.base, element: edge.element))
            return moved(object, made)

        case ("SheetMetalUnfoldCmd", "SMUnfold"):
            guard let face = picked("baseObject", "Face") else {
                return skip("Only an unfolding from one face is translated.")
            }
            if let sheet = object.string("MaterialSheet"), sheet != "_manual", sheet != "_none" {
                return skip("An unfolding whose K-factor is looked up in a material sheet is not translated yet.")
            }
            guard let factor = object.double("KFactor") else { return skip("The unfolding has no K-factor.") }
            guard feature(for: face.base) != nil else {
                return skip("The sheet it unfolds, \(face.base), was not translated.")
            }
            // DIN counts the K-factor over half the thickness.
            let din = object.choice("KFactorStandard") == "din"
            let unfold = Feature.Unfold(face: FaceReference("\(face.base).\(face.element)"), kFactor: din ? factor / 2 : factor)
            let made = add(object, .unfold(unfold))
            sheetSteps.append(SheetStep(object: object.name, feature: made, base: face.base, element: face.element))
            return moved(object, made)

        case let (module?, kind?):
            let known = Self.sheetMetalTools[module].flatMap { $0.kind == kind ? $0.title : nil }
            return skip("The SheetMetal add-on's \(known ?? kind) is not translated yet.")
        default:
            return skip("The SheetMetal add-on's object is not translated yet.")
        }
    }

    /// What the shape FreeCAD stored for `object` measures, read as a
    /// solid, where it stored one this build reads.
    private mutating func storedMeasure(of object: FCStdObjects.Object) -> SolidInfo? {
        guard let file = object.shapeFile, let data = shapeFiles[file] else { return nil }
        if let known = storedMeasures[data] { return known }
        let measure = storedStep(of: object)
            .flatMap { try? Kernel.run(["op": "step", "text": $0, "name": "stored"]) }
            .flatMap { try? Kernel.info($0) }
        storedMeasures[data] = .some(measure)
        return measure
    }

    /// Where the part of `base`'s stored shape that FreeCAD calls
    /// `element` is, where the object itself is put.
    private func place(of element: String, on base: String) throws -> [SIMD3<Double>] {
        guard let file = document.object(base)?.shapeFile, let data = shapeFiles[file],
              let text = String(data: data, encoding: .utf8)
        else { throw KernelError("FreeCAD stored no shape for \(base) to find \(element) on.") }
        return try Kernel.brepElement(text, element, placed: true)
    }

    /// Finishes each of the add-on's steps against the sheet as it is
    /// built here, in the order they were made, and checks it.
    ///
    /// A wall's edge and an unfolding's face are found by where they are:
    /// the ends of FreeCAD's edge, read from the shape it stored for the
    /// sheet, are looked for among the corners of the sheet built here, and
    /// the edge between them is said by the names of the faces that meet
    /// there. A wall on a face, the sheet's thickness, may be on either of
    /// that face's long edges, and is tried on each. Each step is then
    /// built and measured against the shape FreeCAD stored for it. One that
    /// cannot be found, does not build or does not measure the same is
    /// taken out again and its stored shape stands in, as for anything
    /// else that cannot be rebuilt; the steps after it go on from that.
    private mutating func settleSheetMetal() {
        guard !sheetSteps.isEmpty else { return }
        var workshop = Evaluator.Workshop()
        for step in sheetSteps {
            guard let object = document.object(step.object) else { continue }
            do {
                try settle(step, object, in: &workshop)
            } catch {
                var why = error.localizedDescription
                why = why.prefix(1).uppercased() + why.dropFirst() + (why.hasSuffix(".") ? "" : ".")
                standIn(object, for: step.feature, because: why)
            }
        }
        sheetSteps = []
    }

    private mutating func settle(
        _ step: SheetStep, _ object: FCStdObjects.Object, in workshop: inout Evaluator.Workshop
    ) throws {
        guard let index = features.firstIndex(where: { $0.id == step.feature }) else { return }
        // Each way it might be meant, the likeliest first.
        var candidates = [Feature.Kind]()
        switch features[index].kind {
        case let .sheet(sheet):
            // The add-on thickens the outline along the normal of the face
            // OpenCascade makes of it, which is the sketch's or its
            // opposite: the stored shape says which.
            var other = sheet
            other.isReversed.toggle()
            candidates = sheet.isSymmetric ? [.sheet(sheet)] : [.sheet(sheet), .sheet(other)]

        case let .bend(bend):
            guard let base = step.base, let element = step.element else { return }
            let corners = try place(of: element, on: base)
            let topology = try Kernel.topology(try workshop.solid(of: bend.target, in: features))
            var edges = [EdgeReference]()
            if element.hasPrefix("Face") {
                // A face is the sheet's thickness, and the add-on bends the
                // wall along one of its two long edges, each where it meets
                // a face of the sheet. Which goes by the order of the face's
                // edges, which is OpenCascade's; the stored shape says here.
                let sides = corners.indices.flatMap { i in corners.indices.filter { $0 > i }.map { (i, $0) } }
                    .compactMap { pair -> (number: Int, length: Double)? in
                        topology.edge(from: corners[pair.0], to: corners[pair.1])
                            .map { ($0, simd_distance(corners[pair.0], corners[pair.1])) }
                    }
                    .sorted { $0.length > $1.length }
                edges = sides.prefix(2).compactMap { topology.edgeReference($0.number) }
                guard edges.count == 2, sides.count > 2, sides[1].length > sides[2].length + 1e-9 else {
                    throw KernelError("\(element) of \(base), which it is bent from, is not the thickness of the sheet as built here.")
                }
            } else {
                guard corners.count == 2, let number = topology.edge(from: corners[0], to: corners[1]),
                      let edge = topology.edgeReference(number)
                else { throw KernelError("\(element) of \(base), which it is bent along, is not an edge of the sheet as built here.") }
                edges = [edge]
            }
            for edge in edges {
                var along = bend
                along.edge = edge
                // Which end of the edge is its first is OpenCascade's to say;
                // where the two ends differ the stored shape says.
                var other = along
                (other.gapStart, other.gapEnd) = (along.gapEnd, along.gapStart)
                (other.extendStart, other.extendEnd) = (along.extendEnd, along.extendStart)
                (other.miterStart, other.miterEnd) = (along.miterEnd, along.miterStart)
                candidates += other == along ? [.bend(along)] : [.bend(along), .bend(other)]
            }

        case var .unfold(unfold):
            guard let base = step.base, let element = step.element else { return }
            guard let sheet = made[base] ?? nil else { throw KernelError("The sheet it unfolds, \(base), was not translated.") }
            let corners = try place(of: element, on: base)
            let topology = try Kernel.topology(try workshop.solid(of: sheet, in: features))
            guard let number = topology.face(through: corners), let face = topology.reference(toFace: number) else {
                throw KernelError("\(element) of \(base), which it is unfolded from, is not a face of the sheet as built here.")
            }
            unfold.face = face
            candidates = [.unfold(unfold)]

        default:
            return
        }

        let wanted = storedMeasure(of: object)
        var why = "It did not build."
        for candidate in candidates {
            features[index].kind = candidate
            workshop.forget(step.feature)
            do {
                _ = try workshop.solid(of: step.feature, in: features)
            } catch {
                why = error.localizedDescription
                continue
            }
            // With nothing stored to measure against, it is taken as built.
            guard let wanted, let got = workshop.info(of: step.feature) else { return }
            let slack = 1e-3 + 1e-6 * wanted.diagonal
            let apart = max(simd_reduce_max(abs(got.min - wanted.min)), simd_reduce_max(abs(got.max - wanted.max)))
            // Its center too: a wall mitered at one end, built mitered at the
            // other, is as big and may reach as far.
            let off = simd_length(got.center - wanted.center)
            if abs(got.volume - wanted.volume) <= 1e-3 + 1e-6 * abs(wanted.volume), apart <= slack, off <= slack { return }
            why = "Built here it does not measure as FreeCAD's does: "
                + "\(got.volume.formatted(.number.precision(.fractionLength(4)))) mm³ where FreeCAD has "
                + "\(wanted.volume.formatted(.number.precision(.fractionLength(4)))) mm³, "
                + "its extent out by \(apart.formatted(.number.precision(.significantDigits(2)))) mm"
                + (off > slack ? " and its center by \(off.formatted(.number.precision(.significantDigits(2)))) mm." : ".")
        }
        throw KernelError(why)
    }

    /// Takes out what was made of `object`, the feature `made` and its
    /// Placement, and has the shape FreeCAD stored stand where it was,
    /// with whatever was built on it built on that.
    private mutating func standIn(_ object: FCStdObjects.Object, for made: UUID, because why: String) {
        let was = self.made[object.name] ?? nil
        guard let position = features.firstIndex(where: { $0.id == made }) else { return }
        features.removeAll { $0.id == made || ($0.id == was && $0.name == object.name + "_placed") }
        let entry = report.lastIndex { $0.object == object.name }
        let count = features.count
        guard let stood = stored(object, insteadOf: why) else {
            if let entry { report[entry].outcome = .skipped(why) }
            self.made[object.name] = .some(nil)
            return
        }
        // Where the feature was in the history, not at its end.
        let added = Array(features[count...])
        features.removeSubrange(count...)
        features.insert(contentsOf: added, at: min(position, features.count))
        if let was {
            for index in features.indices where !added.contains(where: { $0.id == features[index].id }) {
                features[index].replaceInputs { $0 == was ? stood.feature : $0 }
            }
        }
        self.made[object.name] = stood.feature
        let outcome = standing(stood, for: object, because: why)
        if let entry { report[entry].outcome = outcome }
    }

    /// What the report says of a stored shape standing in for a step of the
    /// add-on. The add-on's objects are of a type that is elsewhere a shape
    /// and nothing more, with no history to have lost, and a stored shape
    /// of that type is passed without a word; these had one, so it is said.
    private mutating func standing(
        _ stood: (feature: UUID, outcome: FCStdImport.Entry.Outcome), for object: FCStdObjects.Object, because why: String
    ) -> FCStdImport.Entry.Outcome {
        guard stood.outcome == .translated else { return stood.outcome }
        let said = "\(why) Its shape as FreeCAD last computed it stands in, and does not follow what it was made from."
        if let index = features.lastIndex(where: { $0.name == object.name }) { caveats[features[index].id] = said }
        return .approximated(said)
    }

    /// A sheet and the walls bent from it are one body with no name of
    /// FreeCAD's: it goes by what it came to, the last of them, which is
    /// the one FreeCAD shows.
    private mutating func nameSheetBodies() {
        for body in DocumentContents(features: features).bodies where body.features.count > 1 {
            guard let base = features.firstIndex(where: { $0.id == body.base }), features[base].bodyName == nil,
                  let tip = features.first(where: { $0.id == body.tip }),
                  body.features.contains(where: { id in
                      features.first { $0.id == id }.map { if case .bend = $0.kind { true } else { false } } ?? false
                  })
            else { continue }
            features[base].bodyName = labels[tip.id] ?? tip.shortName
        }
    }

    // MARK: Sketches

    private mutating func sketch(_ object: FCStdObjects.Object) -> UUID? {
        var sketch = Feature.Sketch()
        sketch.plane = object.placement() ?? .identity
        var unread = [String: Int]()
        // Every piece, construction and all, in FreeCAD's order: that is the
        // numbering its constraints use, and the tag each piece keeps.
        for piece in FCStdObjects.geometry(of: object) {
            var made: SketchGeometry
            switch piece.shape {
            case let .line(from, to):
                made = .line(from: from, to: to)
            case let .circle(center, radius):
                made = .circle(center: center, radius: radius)
            case let .arc(center, radius, start, end):
                made = .arc(center: center, radius: radius, from: start, to: start + SketchAngles.counterClockwise(from: start, to: end))
            case let .ellipse(center, major, minor, rotation):
                // Held where FreeCAD solved it: the solver here has no
                // ellipses, and what constrains it is not kept.
                made = .ellipse(center: center, majorRadius: major, minorRadius: minor, rotation: rotation)
            case let .point(at):
                made = .point(at)
            case let .bspline(curve) where curve.problem == nil:
                // Its pole circles and knot points are the construction
                // geometry after it, tied to it by the internal alignments
                // among its constraints (see `FCStdObjects.constraints`).
                made = .bspline(curve)
            case .bspline:
                if !piece.isConstruction { unread["BSplineCurve", default: 0] += 1 }
                made = SketchGeometry(kind: .other)
            case let .other(kind):
                if !piece.isConstruction { unread[kind, default: 0] += 1 }
                made = SketchGeometry(kind: .other)
            }
            made.isConstruction = piece.isConstruction
            sketch.add(made)
        }
        var caveats = [String]()
        if !unread.isEmpty {
            let kinds = unread.keys.sorted().joined(separator: ", ")
            caveats.append("Its \(kinds) geometry is not read, so its outline may be open.")
        }
        // What the sketch refers to on other objects, as FreeCAD projected
        // it: brought in as construction geometry, so the constraints that
        // name it still mean something, unless FreeCAD has it as part of
        // the outline (defining), when it closes the profile as an edge of
        // the sketch's own would. Where the edge or corner it came
        // from is found on the object as built here, and lies where FreeCAD
        // projected it from, it goes on following it (see
        // SketchProjection.swift); where not, it is held where it is.
        var external = [Int: Int]()
        var fixed = [Int]()
        let pieces = Array(FCStdObjects.geometry(of: object, property: "ExternalGeo").dropFirst(2))
        let links = object.linkTargets("ExternalGeometry")
        for piece in pieces {
            var made: SketchGeometry
            switch piece.shape {
            case let .line(from, to): made = .line(from: from, to: to)
            case let .circle(center, radius): made = .circle(center: center, radius: radius)
            case let .arc(center, radius, start, end):
                made = .arc(center: center, radius: radius, from: start, to: start + SketchAngles.counterClockwise(from: start, to: end))
            case let .point(at): made = .point(at)
            case let .bspline(curve) where curve.problem == nil: made = .bspline(curve)
            case .ellipse, .bspline, .other: continue
            }
            made.isConstruction = !piece.isDefining
            // The link it came from: by the name FreeCAD 1.0 gives it, which
            // is the object and the link's shadow (`Pad.;#7772:5e;…,E`), or
            // the object and the part where there is no shadow (`Binder.Edge3`);
            // or else by its place among them where every piece has one.
            let link = links.first { link in
                guard !piece.ref.isEmpty else { return false }
                if let dot = link.shadow.lastIndex(of: "."), piece.ref == link.object + "." + link.shadow[..<dot] { return true }
                return piece.ref == link.object + "." + link.sub
            } ?? (pieces.allSatisfy { $0.ref.isEmpty && !$0.isMissing } && pieces.count == links.count
                ? links[piece.index - 2] : nil)
            if let link, !piece.isMissing, let projection = projection(of: link, onto: sketch.plane, as: made) {
                made.projection = projection
            } else {
                fixed.append(sketch.geometry.count)
            }
            external[-(piece.index + 1)] = sketch.add(made)
        }
        var constraints = FCStdObjects.constraints(of: object)
        if !external.isEmpty {
            for index in constraints.indices {
                constraints[index].elements = constraints[index].elements.map { element in
                    external[element.geometry].map { SketchElement(geometry: $0, point: element.point) } ?? element
                }
            }
            // A projection that follows is held where the model puts it
            // without a constraint; one that does not is fixed.
            constraints += fixed.map { SketchConstraint(type: "Block", elements: [.curve($0)]) }
            let count = fixed.count
            if count > 0 {
                caveats.append(
                    "\(count) reference\(count == 1 ? "" : "s") to other objects' edges \(count == 1 ? "is" : "are") held where FreeCAD projected \(count == 1 ? "it" : "them"), and no longer follow\(count == 1 ? "s" : "") the object."
                )
            }
        }
        let (dropped, kept) = constrain(&sketch, with: constraints)
        caveats += dropped
        keptConstraints[object.name] = kept
        let id = add(object, .sketch(sketch), caveats: caveats)
        // Drawn on a face of something: FreeCAD says which by a number
        // that means nothing here, so the face is looked for once the
        // history is whole, by where the sketch is (see `attachSketches`).
        let property = object.links("AttachmentSupport").isEmpty ? "Support" : "AttachmentSupport"
        let faces = object.linkSubs(property).filter { $0.hasPrefix("Face") }
        if let support = object.links(property).first ?? object.link(property), faces.count == 1,
           object.linkSubs(property).count == 1 {
            supports[id] = SketchSupport(
                object: support, offset: object.placement("AttachmentOffset") ?? .identity,
                reversed: object.bool("MapReversed") == true
            )
        }
        return id
    }

    /// What a piece of a sketch's `ExternalGeo` is the projection of here:
    /// the edge or the corner that `link` names on its object (`Edge22`,
    /// which counts OpenCascade's edges of the shape FreeCAD stored), found
    /// on the solid as built here and named by its faces. Nil where it is
    /// not found there once and once only, or where it does not lie onto
    /// `plane` as `made`, where FreeCAD projected it.
    private mutating func projection(
        of link: (object: String, sub: String, shadow: String), onto plane: Placement, as made: SketchGeometry
    ) -> SketchProjection? {
        guard let base = feature(for: link.object), let file = document.object(link.object)?.shapeFile,
              let brep = shapeFiles[file].flatMap({ String(data: $0, encoding: .utf8) }),
              let solid = try? bench.solid(of: base, in: features), let topology = try? Kernel.topology(solid)
        else { return nil }
        let projection: SketchProjection
        let now: SketchGeometry
        if link.sub.hasPrefix("Edge"), let number = Int(link.sub.dropFirst(4)) {
            guard let places = (try? Kernel.storedEdges([number], ofBrep: brep, on: solid))?.first, places.count == 1,
                  let reference = topology.edgeReference(places[0]),
                  topology.resolve(reference) == .one(places[0]),
                  let curve = (try? Kernel.edgeCurves([places[0]], of: solid))?.first ?? nil,
                  let flat = SketchGeometry.projecting(curve, onto: plane)
            else { return nil }
            (projection, now) = (.edge(reference), flat)
        } else if link.sub.hasPrefix("Vertex") {
            guard let at = (try? place(of: link.sub, on: link.object))?.first, let corner = topology.corner(at: at) else {
                return nil
            }
            let faces = corner.faces.compactMap { topology.reference(toFace: $0) }
            let reference = VertexReference(faces: faces, near: corner.at)
            guard faces.count == corner.faces.count, faces.count >= 3, topology.resolve(reference).numbers.count == 1 else {
                return nil
            }
            (projection, now) = (.vertex(reference), .projecting(corner.at, onto: plane))
        } else {
            return nil
        }
        // Where FreeCAD put it, or the sketch drawn against it would move.
        var extent = 1.0
        for point in [made.start, made.end, made.center] { extent = max(extent, abs(point.x), abs(point.y)) }
        let slack = extent * 1e-5
        func near(_ a: SIMD2<Double>, _ b: SIMD2<Double>) -> Bool { simd_distance(a, b) < slack }
        guard now.kind == made.kind else { return nil }
        switch made.kind {
        case .line:
            // Either way along it.
            guard (near(now.start, made.start) && near(now.end, made.end))
                || (near(now.start, made.end) && near(now.end, made.start)) else { return nil }
        case .point:
            guard near(now.start, made.start) else { return nil }
        case .circle:
            guard near(now.center, made.center), abs(now.radius - made.radius) < slack else { return nil }
        case .arc:
            guard near(now.center, made.center), abs(now.radius - made.radius) < slack,
                  near(now.start, made.start), near(now.end, made.end) else { return nil }
        default:
            return nil
        }
        return projection
    }

    /// Carries over the constraints that mean here what they meant in
    /// FreeCAD, and says what became of the rest.
    ///
    /// The geometry in the file is where FreeCAD's solver left it, so it is
    /// the test: a constraint translated faithfully holds there already, and
    /// solving with it alone moves nothing. One that moves the sketch was
    /// read differently from how FreeCAD meant it, and is left out rather
    /// than allowed to bend the part.
    private func constrain(
        _ sketch: inout Feature.Sketch, with constraints: [SketchConstraint]
    ) -> (caveats: [String], kept: [Int: Int]) {
        guard !constraints.isEmpty else { return ([], [:]) }
        var kept = [Int: Int]()
        var extent = 1.0
        for piece in sketch.geometry {
            for point in [piece.start, piece.end, piece.center] {
                extent = max(extent, abs(point.x), abs(point.y))
            }
        }
        let tolerance = extent * 1e-5

        func holds(_ trial: Feature.Sketch) -> Bool {
            guard let (moved, state) = try? trial.solved(analyze: false),
                  !state.hasConflicts, state.unsupported.isEmpty
            else { return false }
            return zip(moved, trial.geometry).allSatisfy { a, b in
                simd_distance(a.start, b.start) < tolerance && simd_distance(a.end, b.end) < tolerance
                    && simd_distance(a.center, b.center) < tolerance && abs(a.radius - b.radius) < tolerance
                    && zip(a.handles, b.handles).allSatisfy { simd_distance($0, $1) < tolerance }
                    && zip(a.bspline?.weights ?? [], b.bspline?.weights ?? []).allSatisfy { abs($0 - $1) < tolerance }
            }
        }

        var dropped = [String: Int]()
        for (position, constraint) in constraints.enumerated() {
            // A reference dimension constrains nothing and is kept as it is.
            guard constraint.isDriving else {
                kept[position] = sketch.constraints.count
                sketch.add(constraint)
                continue
            }
            var alone = sketch
            alone.constraints = []
            alone.add(constraint)
            if holds(alone) {
                kept[position] = sketch.constraints.count
                sketch.add(constraint)
            } else {
                dropped[constraint.type, default: 0] += 1
            }
        }

        var caveats = [String]()
        if !dropped.isEmpty {
            let kinds = dropped.sorted { $0.key < $1.key }
                .map { $0.value == 1 ? $0.key : "\($0.key) ×\($0.value)" }
                .joined(separator: ", ")
            let count = dropped.values.reduce(0, +)
            caveats.append(
                "\(count) of its \(constraints.count) constraints \(count == 1 ? "was" : "were") not carried over (\(kinds)); its geometry is as FreeCAD solved it."
            )
        }
        if !holds(sketch) {
            // Each holds alone but not all together here: keep the shape.
            sketch.constraints = []
            kept = [:]
            caveats.append("Its constraints did not solve together here and were left out; its geometry is as FreeCAD solved it.")
        }
        return (caveats, kept)
    }

    // MARK: Values

    /// Brings the spreadsheets' named cells across as the document's
    /// values, and has each number that followed them in FreeCAD follow
    /// them here. Returns the values' text.
    ///
    /// The number in the file is the test, as the geometry is for a
    /// sketch's constraints: an expression is kept only when, said in
    /// Calcium over the values as they came across, it comes to the number
    /// FreeCAD last worked out. One that cannot be said, or comes to
    /// something else, is left as that number, and the object's line in
    /// the report says which and why.
    mutating func keepValues() -> String {
        let sheets = SheetValues(document)
        let text = sheets.settle()
        for sheet in sheets.sheets {
            let cells = sheets.named[sheet.name] ?? []
            guard !cells.isEmpty else { continue }
            let lost = cells.compactMap { cell in
                sheets.failed[cell.name].map { "\(cell.alias) (\(cell.address)): \($0)" }
            }
            if lost.isEmpty {
                note(sheet, .translated)
            } else {
                note(sheet, .approximated(
                    "\(lost.count) of its \(cells.count) named cells \(lost.count == 1 ? "is" : "are") not among the values: "
                        + lost.joined(separator: "; ") + "."
                ))
            }
        }

        struct Kept {
            var object: String
            var path: String
            var expression: String
            var place: ValueReport.Place
            var stored: Double
            var unit: String
            /// Where a primitive stands, made to follow its size: see `middleFormulas`.
            var isMiddle = false
        }
        var kept = [Kept]()
        var lost = [String: [String]]()
        func lose(_ object: String, _ path: String, _ expression: String, _ why: String) {
            lost[object, default: []].append(
                "\(path) followed \(expression) in FreeCAD, which is not kept: \(why). It is the number FreeCAD last worked out."
            )
        }
        for object in document.objects where object.type != "Spreadsheet::Sheet" {
            let expressions = FCStdObjects.expressions(of: object)
            guard !expressions.isEmpty, let index = features.firstIndex(where: { $0.name == object.name }) else { continue }
            for (path, expression) in expressions {
                guard let place = place(of: path, in: features[index], from: object) else {
                    lose(object.name, path, expression, "nothing here follows a calculation in its place")
                    continue
                }
                do {
                    let said = try sheets.expression(in: nil).calcium(expression)
                    switch place {
                    case let .number(_, key):
                        guard let number = features[index].number(key) else { continue }
                        features[index].formulas[key] = said
                        kept.append(Kept(
                            object: object.name, path: path, expression: expression, place: place,
                            stored: number.value, unit: number.unit
                        ))
                    case let .dimension(_, position):
                        guard case var .sketch(sketch) = features[index].kind else { continue }
                        sketch.constraints[position].formula = said
                        let constraint = sketch.constraints[position]
                        features[index].kind = .sketch(sketch)
                        kept.append(Kept(
                            object: object.name, path: path, expression: expression, place: place,
                            stored: constraint.displayValue, unit: constraint.unit
                        ))
                    }
                } catch let failure as FCStdExpression.Failure {
                    lose(object.name, path, expression, failure.why)
                } catch {
                    lose(object.name, path, expression, error.localizedDescription)
                }
            }
            // A size that follows a calculation moves the middle with it,
            // so that the corner or the base stays where FreeCAD has it.
            for (key, formula) in Self.middleFormulas(of: features[index]) {
                guard let number = features[index].number(key) else { continue }
                features[index].formulas[key] = formula
                kept.append(Kept(
                    object: object.name, path: "Placement", expression: formula,
                    place: .number(feature: features[index].id, key: key), stored: number.value, unit: number.unit,
                    isMiddle: true
                ))
            }
        }

        if !kept.isEmpty {
            var contents = DocumentContents(features: features)
            contents.values = text
            let report = contents.valueReport()
            for item in kept {
                let formula = report.formulas[item.place]
                var why: String?
                if let value = formula?.value, abs(value - item.stored) > 1e-6 * max(1, abs(item.stored)) {
                    let unit = item.unit.isEmpty ? "" : " \(item.unit)"
                    why = "it comes to \(DocumentContents.shown(value))\(unit) here, and FreeCAD had \(DocumentContents.shown(item.stored))\(unit)"
                } else if let error = formula?.error {
                    why = error.hasSuffix(".") ? String(error.dropLast()) : error
                } else if formula?.value == nil {
                    why = "it does not come to a number here"
                }
                guard let why, let index = features.firstIndex(where: { $0.id == item.place.feature }) else { continue }
                if item.isMiddle, case let .number(_, key) = item.place {
                    features[index].formulas[key] = nil
                    lost[item.object, default: []].append(
                        "Its size follows a calculation, and it grows about its middle here where FreeCAD grows it from its "
                            + "corner or its base: where it stands could not be made to follow (\(why))."
                    )
                    continue
                }
                switch item.place {
                case let .number(_, key):
                    features[index].formulas[key] = nil
                case let .dimension(_, position):
                    if case var .sketch(sketch) = features[index].kind {
                        sketch.constraints[position].formula = nil
                        features[index].kind = .sketch(sketch)
                    }
                }
                lose(item.object, item.path, item.expression, why)
            }
        }

        for (name, sentences) in lost {
            let said = sentences.joined(separator: " ")
            if let index = features.firstIndex(where: { $0.name == name }) {
                let id = features[index].id
                caveats[id] = [caveats[id], said].compactMap { $0 }.joined(separator: " ")
            }
            guard let entry = report.lastIndex(where: { $0.object == name }) else { continue }
            switch report[entry].outcome {
            case .translated: report[entry].outcome = .approximated(said)
            case let .approximated(before): report[entry].outcome = .approximated(before + " " + said)
            case .skipped: break
            }
        }
        return text
    }

    /// The calculations that keep a box's corner, or a cylinder's or a
    /// cone's base, where it is as its size changes, by the number of its
    /// placement each is for. FreeCAD places these by the corner and the
    /// base, and a size that follows a calculation grows them from there;
    /// here each is placed by its middle, which is therefore half the size
    /// further along: `3 mm + plate thickness / 2`. Nothing where no
    /// size of it follows a calculation, or where it stands already does.
    static func middleFormulas(of feature: Feature) -> [String: String] {
        /// Each size along the placement's X, Y and Z, by its number's key.
        let sizes: [(key: String?, value: Double)]
        let placement: Placement
        switch feature.kind {
        case let .box(box):
            sizes = [("length", box.length), ("width", box.width), ("height", box.height)]
            placement = box.placement
        case let .cylinder(cylinder):
            sizes = [(nil, 0), (nil, 0), ("height", cylinder.height)]
            placement = cylinder.placement
        case let .cone(cone):
            sizes = [(nil, 0), (nil, 0), ("height", cone.height)]
            placement = cone.placement
        default:
            return [:]
        }
        func figure(_ value: Double) -> String {
            var text = String(format: "%.9f", value)
            while text.hasSuffix("0") { text.removeLast() }
            if text.hasSuffix(".") { text.removeLast() }
            return text == "-0" ? "0" : text
        }
        let ways = [placement.xAxis, placement.yAxis, placement.zAxis]
        var found = [String: String]()
        for (axis, letter) in ["X", "Y", "Z"].enumerated() where feature.formulas["placementPosition\(letter)"] == nil {
            // The middle along this axis: what does not change, and half
            // of each size that does, as far as that size runs this way.
            var fixed = placement.position[axis]
            var text = ""
            for (side, size) in sizes.enumerated() {
                guard let key = size.key, let formula = feature.formulas[key] else { continue }
                let share = ways[side][axis] / 2
                guard abs(share) > 1e-9 else { continue }
                fixed -= share * size.value
                // A name or a number alone needs no brackets round it.
                let plain = formula.allSatisfy { $0.isLetter || $0.isNumber || $0 == " " || $0 == "_" || $0 == "." }
                let whole = plain ? formula : "(\(formula))"
                let half = abs(abs(share) - 0.5) < 1e-12 ? "\(whole) / 2" : "\(whole) * \(figure(abs(share)))"
                text += text.isEmpty ? (share < 0 ? "-" : "") + half : (share < 0 ? " - " : " + ") + half
            }
            guard !text.isEmpty else { continue }
            if abs(fixed) > 1e-9 {
                text = "\(figure(fixed)) mm" + (text.hasPrefix("-") ? " - " + text.dropFirst() : " + " + text)
            }
            found["placementPosition\(letter)"] = text
        }
        return found
    }

    /// The number of `feature` that FreeCAD's `path` on `object` is.
    private func place(of path: String, in feature: Feature, from object: FCStdObjects.Object) -> ValueReport.Place? {
        let path = path.hasPrefix(".") ? String(path.dropFirst()) : path
        if case let .sketch(sketch) = feature.kind {
            var position: Int?
            if path.hasPrefix("Constraints["), path.hasSuffix("]"), let number = Int(path.dropFirst(12).dropLast()) {
                position = keptConstraints[object.name]?[number]
            } else if path.hasPrefix("Constraints.") {
                let name = String(path.dropFirst(12))
                position = sketch.constraints.firstIndex { $0.name == name }
            }
            guard let position, sketch.constraints.indices.contains(position),
                  sketch.constraints[position].isDriving, sketch.constraints[position].isDimensional
            else { return nil }
            return .dimension(sketch: feature.id, constraint: position)
        }
        let keys: [String: String] = switch feature.kind {
        case .box: ["Length": "length", "Width": "width", "Height": "height"]
        case .cylinder: ["Radius": "radius", "Height": "height"]
        case .sphere: ["Radius": "radius"]
        case .cone: ["Radius1": "bottomRadius", "Radius2": "topRadius", "Height": "height"]
        case .torus: ["Radius1": "majorRadius", "Radius2": "minorRadius"]
        case .wedge: [
            "Xmin": "xMin", "Ymin": "yMin", "Zmin": "zMin", "Xmax": "xMax", "Ymax": "yMax", "Zmax": "zMax",
            "X2min": "x2Min", "Z2min": "z2Min", "X2max": "x2Max", "Z2max": "z2Max",
        ]
        case .ellipsoid: ["Radius1": "zRadius", "Radius2": "xRadius", "Radius3": "yRadius"]
        // A prism is a polygon extruded as high as it is.
        case .extrude where object.type.hasSuffix("Prism"): ["Height": "length"]
        case .extrude: [
            "Length": "length", "Length2": "lengthBehind", "TaperAngle": "taper", "TaperAngle2": "taperBehind",
            "Offset": "offset",
        ]
        case .revolve: ["Angle": "angle", "Angle2": "angleBehind"]
        case .helix: ["Pitch": "pitch", "Turns": "turns"]
        case .hole: ["Diameter": "diameter", "Depth": "depth"]
        case .fillet: ["Radius": "radius"]
        // A chamfer of two distances of a face may have come in with the
        // two changed over (see `blend`): FreeCAD's Size is then its second
        // distance here, and Size2 its first.
        case let .chamfer(chamfer):
            chamfer.secondSize != nil && object.double("Size") == chamfer.secondSize && object.double("Size2") == chamfer.size
                ? ["Size": "secondLength", "Size2": "length"]
                : ["Size": "length", "Size2": "secondLength", "Angle": "angle"]
        default: [:]
        }
        guard let key = keys[path], feature.number(key) != nil else { return nil }
        return .number(feature: feature.id, key: key)
    }

    private func sketchObject(_ name: String?) -> FCStdObjects.Object? {
        guard let object = document.object(name), object.type == "Sketcher::SketchObject" else { return nil }
        return object
    }

    /// The sketch a PartDesign feature sweeps: its Profile, called Sketch
    /// before FreeCAD 0.17. Nil when it is some faces of a solid instead.
    private func profile(of object: FCStdObjects.Object) -> FCStdObjects.Object? {
        if object.properties["Profile"] != nil {
            return object.linkSubs("Profile").isEmpty ? sketchObject(object.link("Profile")) : nil
        }
        return sketchObject(object.link("Sketch"))
    }

    /// A Draft circle, polygon or rectangle, as the sketch it amounts to.
    /// Draft keeps what kind it is in Python, so the properties say.
    private mutating func draft(_ object: FCStdObjects.Object) -> UUID? {
        var sketch = Feature.Sketch()
        sketch.plane = object.placement() ?? .identity
        if let sides = object.integer("FacesNumber"), let radius = object.double("Radius"), sides >= 3 {
            let step = 2 * Double.pi / Double(sides)
            // DrawMode: inscribed in the circle of that radius, or around it.
            let reach = (object.integer("DrawMode") ?? 0) == 0 ? radius : radius / cos(step / 2)
            let corners = (0..<sides).map { SIMD2(reach * cos(Double($0) * step), reach * sin(Double($0) * step)) }
            for index in 0..<sides {
                sketch.add(.line(from: corners[index], to: corners[(index + 1) % sides]))
            }
        } else if let radius = object.double("Radius"), object.properties["FirstAngle"] != nil,
                  abs((object.double("FirstAngle") ?? 0) - (object.double("LastAngle") ?? 0)) < 1e-9 {
            sketch.add(.circle(center: .zero, radius: radius))
        } else if let length = object.double("Length"), let height = object.double("Height"),
                  object.properties["Points"] == nil {
            let corners = [SIMD2(0, 0), SIMD2(length, 0), SIMD2(length, height), SIMD2(0, height)]
            for index in 0..<4 {
                sketch.add(.line(from: corners[index], to: corners[(index + 1) % 4]))
            }
        } else {
            note(object, .skipped("This Draft shape is not translated; circles, polygons and rectangles are."))
            return nil
        }
        return add(object, .sketch(sketch))
    }

    /// Part's mirror: of a sketch, the sketch on the other side; of a solid,
    /// the solid's mirror image.
    private mutating func mirroring(_ object: FCStdObjects.Object) -> UUID? {
        guard let source = feature(for: object.link("Source")),
              let made = features.first(where: { $0.id == source })
        else {
            note(object, .skipped("What it mirrors was not translated."))
            return nil
        }
        let origin = object.vector("Base") ?? .zero
        let normal = simd_normalize(object.vector("Normal") ?? SIMD3(0, 0, 1))
        func reflect(_ vector: SIMD3<Double>) -> SIMD3<Double> { vector - 2 * simd_dot(vector, normal) * normal }
        guard case var .sketch(sketch) = made.kind else {
            var mirror = Feature.Mirror(target: source)
            mirror.origin = origin
            mirror.normal = normal
            return moved(object, add(object, .mirror(mirror)))
        }
        // The same outline on the plane's mirror image. Its x and y are the
        // old ones reflected; the normal is whatever makes that right-handed.
        let x = reflect(sketch.plane.xAxis)
        let y = reflect(sketch.plane.yAxis)
        sketch.plane = Placement(
            position: origin + reflect(sketch.plane.position - origin),
            rotation: simd_quatd(simd_double3x3(columns: (x, y, simd_cross(x, y))))
        )
        return add(object, .sketch(sketch))
    }

    // MARK: PartDesign

    private mutating func body(_ object: FCStdObjects.Object) -> UUID? {
        // A body is its tip: the last feature that counts.
        guard let tip = feature(for: object.link("Tip")) else { return nil }
        shownAs[tip] = object.name
        // The body's name goes on the feature its solid starts from.
        var base = tip
        while let earlier = features.first(where: { $0.id == base })?.target { base = earlier }
        if let index = features.firstIndex(where: { $0.id == base }) {
            features[index].bodyName = object.label
        }
        guard let placement = object.placement(), !placement.isIdentity else { return tip }
        return add(object, .move(Feature.Move(target: tip, placement: placement)))
    }

    private static let padExtents = ["Length", "UpToLast", "UpToFirst", "UpToFace", "TwoLengths", "UpToShape"]
    private static let pocketExtents = ["Length", "ThroughAll", "UpToFirst", "UpToFace", "TwoLengths", "UpToShape"]

    /// What one of FreeCAD's extent types says, after "it goes".
    private static func going(_ extent: String) -> String {
        switch extent {
        case "UpToLast": "up to the last face"
        case "UpToFirst": "up to the first face"
        case "UpToFace": "up to a face"
        case "UpToShape": "up to a shape"
        case "ThroughAll": "through all"
        default: "a length"
        }
    }

    /// A pad or a pocket, as the extrusion here of the same sketch.
    ///
    /// Its length or lengths, either side, symmetric; through all; up to the
    /// first face, the last or a face, with the offset FreeCAD stops it at;
    /// its sides tapered, each side of the sketch at its own angle; along a
    /// direction of its own. FreeCAD keeps the way it ran in its Direction
    /// once it is worked out, the sketch's normal or what UseCustomVector or
    /// ReferenceAxis said, which Reversed turns round. Anything beyond a
    /// length square to the sketch with straight sides is measured, the
    /// whole solid, against the shape FreeCAD stored, and stands as that
    /// where it does not measure the same (see `stored`); so does one up to
    /// a shape of several faces, and one both tapered and slanted. Up to a
    /// shape that names nothing is up to the body itself, and one that names
    /// one face is up to that face. Its sides are FreeCAD's
    /// SideType: a second side with a length, through all or up to a face of
    /// its own (Type2, Length2, Offset2, UpToFace2), or symmetric, which up
    /// to a face is as far the other way. Where it starts is FreeCAD's
    /// StartType: off its sketch's plane by StartOffset the way it runs, or
    /// at a flat face or a datum plane (StartReference).
    private mutating func extrusion(_ object: FCStdObjects.Object, pocket: Bool) -> UUID? {
        // A binder of a sketch from elsewhere is swept as that sketch.
        let bound = profile(of: object) == nil ? boundProfile(of: object) : nil
        guard let sketch = bound ?? profile(of: object).flatMap({ feature(for: $0.name) }) else {
            note(object, .skipped("Its profile is not a whole sketch or a binder of one; only those are translated."))
            return feature(for: object.link("BaseFeature"))
        }
        let baseName = object.link("BaseFeature")
        let base = feature(for: baseName)
        if baseName != nil, base == nil {
            note(object, .skipped("The feature it builds on, \(baseName ?? ""), was not translated."))
            return nil
        }
        if pocket, base == nil {
            note(object, .skipped("A pocket needs a solid to cut."))
            return nil
        }
        func pass(_ why: String) -> UUID? {
            note(object, .skipped(why))
            return base
        }

        var extrude = Feature.Extrude(sketch: sketch)
        // A pocket may keep what it meets instead (Common): here that is
        // the extrusion as a solid of its own, in the body, and the body
        // intersected with it.
        let common = pocket && object.integer("Operation") == 1
        extrude.operation = pocket ? (common ? .new : .cut) : (base == nil ? .new : .add)
        extrude.target = common ? nil : base
        // A pad runs along the sketch's normal and a pocket against it, into
        // the material the sketch lies on; Reversed turns either round.
        extrude.isReversed = (object.bool("Reversed") ?? false) != pocket
        // Whether it says anything a plain extrusion of a length does not,
        // and so is held to FreeCAD's measure: of a binder, where the
        // binder put the sketch is.
        var measured = common || bound != nil

        let extents = pocket ? Self.pocketExtents : Self.padExtents
        func extent(_ property: String) -> String {
            let type = object.integer(property) ?? 0
            return extents.indices.contains(type) ? extents[type] : "Length"
        }
        let length = object.double("Length") ?? 10
        let first = extent("Type")
        if common, first != "Length", first != "TwoLengths" {
            return pass(
                "It keeps what it meets (Common) and goes \(Self.going(first)), which is not translated; "
                    + "what is kept here is what meets an extrusion of a length."
            )
        }
        extrude.extent = .length(length)
        // The property that names the one face it goes up to, where it does.
        var faceProperty: String? = first == "UpToFace" ? "UpToFace" : nil
        switch first {
        case "Length", "UpToFace":
            break
        case "ThroughAll":
            extrude.extent = .throughAll
        case "TwoLengths":
            extrude.lengthBehind = object.double("Length2") ?? 0
            extrude.taperBehind = object.double("TaperAngle2") ?? 0
        case "UpToFirst":
            extrude.extent = .toFirst
        case "UpToLast":
            extrude.extent = .toLast
        case "UpToShape":
            // The body itself where it names nothing, or the feature it
            // builds on whole; one face it names is a face to go up to.
            let named = object.linkList("UpToShape")
            if named.isEmpty || (named.count == 1 && named[0].sub.isEmpty && named[0].object == baseName) {
                extrude.extent = .toShape
            } else if named.count == 1, named[0].sub.hasPrefix("Face") {
                faceProperty = "UpToShape"
            } else {
                return pass(
                    "It goes up to a shape of \(named.count) faces, which is not translated; "
                        + "an extrusion here goes up to one face, or to the solid it builds on."
                )
            }
        default:
            return pass("It goes \(Self.going(first)), which is not translated; an extrusion here goes up to one face.")
        }
        // From FreeCAD 1.1 the sides are their own setting; before, Midplane.
        switch object.integer("SideType") {
        case 1:
            // The second side goes the other way, as far as its own Type2
            // says: a length, through, or up to a face.
            let second = extent("Type2")
            if common, second != "Length", second != "TwoLengths" {
                return pass(
                    "It keeps what it meets (Common) and its second side goes \(Self.going(second)), which is not translated; "
                        + "what is kept here is what meets an extrusion of a length."
                )
            }
            switch second {
            case "Length", "TwoLengths":
                extrude.lengthBehind = object.double("Length2") ?? 0
                extrude.taperBehind = object.double("TaperAngle2") ?? 0
            case "ThroughAll":
                extrude.extentBehind = .throughAll
                extrude.taperBehind = object.double("TaperAngle2") ?? 0
            case "UpToFirst":
                extrude.extentBehind = .toFirst
            case "UpToLast":
                extrude.extentBehind = .toLast
            case "UpToFace":
                // FreeCAD numbers the face; it is found by where it is.
                let subs = object.linkSubs("UpToFace2")
                // A datum plane is the plane itself.
                if subs.isEmpty, let plane = document.object(object.link("UpToFace2")),
                   ["App::Plane", "PartDesign::Plane"].contains(plane.type), let placement = plane.placement() {
                    extrude.extentBehind = .toPlane
                    extrude.behindPlane = Feature.Extrude.StartPlane(origin: placement.position, normal: placement.zAxis)
                    break
                }
                guard let owner = document.object(object.link("UpToFace2")), let element = subs.first, subs.count == 1,
                      element.hasPrefix("Face")
                else {
                    return pass("Its second side goes up to something other than one face of a solid, which is not translated.")
                }
                do {
                    if let binder = boundSolid(owner) {
                        extrude.extentBehind = .toFace(try boundFace(element, of: owner, binder: binder))
                    } else if let base {
                        extrude.extentBehind = .toFace(try face(element, of: owner, on: try bench.solid(of: base, in: features)))
                    } else {
                        return pass("Its second side goes up to a face with no solid before it in its body for the face to be on.")
                    }
                } catch {
                    return pass(Self.sentence(error))
                }
            default:
                return pass(
                    "Its second side goes \(Self.going(second)), which is not translated; a second side here goes up to one face."
                )
            }
            if extrude.extentBehind?.isUpTo == true, abs(object.double("Offset2") ?? 0) > 1e-9 {
                extrude.offsetBehind = object.double("Offset2") ?? 0
            }
            if extrude.extentBehind != nil { measured = true }
        case 2:
            // Up to a face, as far the other way: the extrusion here does
            // the same, and is measured.
            extrude.isSymmetric = true
            if first != "Length", first != "TwoLengths" { measured = true }
        default:
            // Before 1.1 Midplane was for a length and through all; up to
            // a face it was left set and not used.
            extrude.isSymmetric = (object.bool("Midplane") ?? false) && (first == "Length" || first == "ThroughAll")
        }
        // Where it starts: off its sketch's plane the way it runs, or at a
        // flat face or a datum plane, with the offset on from there.
        let startOffset = object.double("StartOffset") ?? 0
        switch object.integer("StartType") ?? 0 {
        case 0:
            break
        case 1:
            if abs(startOffset) > 1e-9 {
                extrude.startOffset = startOffset
                measured = true
            }
        case 2:
            guard let owner = document.object(object.link("StartReference")) else {
                return pass("It starts from a reference it does not name.")
            }
            let subs = object.linkSubs("StartReference")
            if ["App::Plane", "PartDesign::Plane"].contains(owner.type), let placement = owner.placement() {
                extrude.startPlane = Feature.Extrude.StartPlane(origin: placement.position, normal: placement.zAxis)
            } else if let element = subs.first, subs.count == 1, element.hasPrefix("Face") {
                do {
                    if let binder = boundSolid(owner) {
                        extrude.startFace = try boundFace(element, of: owner, binder: binder)
                    } else if let base, let solid = try? bench.solid(of: base, in: features),
                              let found = try? face(element, of: owner, on: solid) {
                        extrude.startFace = found
                    } else {
                        // Not a face of the solid it builds on: its plane,
                        // from where FreeCAD's face is.
                        let plane = try plane(of: element, on: owner)
                        extrude.startPlane = Feature.Extrude.StartPlane(origin: plane.origin, normal: plane.normal)
                    }
                } catch {
                    return pass(Self.sentence(error))
                }
            } else {
                return pass(
                    "It starts from \(owner.label), which is not a flat face or a plane; an extrusion here starts at one of those."
                )
            }
            if abs(startOffset) > 1e-9 { extrude.startOffset = startOffset }
            measured = true
        default:
            return pass("It starts in a way this build does not read.")
        }
        // Up to a face FreeCAD takes no taper, and its offset; with a length,
        // the other way round.
        if extrude.extent.isUpTo || faceProperty != nil {
            extrude.taperBehind = 0
            // FreeCAD offsets one face, not the body's shape.
            if abs(object.double("Offset") ?? 0) > 1e-9, extrude.extent != .toShape {
                extrude.offset = object.double("Offset") ?? 0
                measured = true
            }
        } else {
            extrude.taper = object.double("TaperAngle") ?? 0
            if abs(extrude.taper) < 1e-9 { extrude.taper = 0 }
            if abs(extrude.taperBehind) < 1e-9 { extrude.taperBehind = 0 }
            if extrude.taper != 0 || extrude.taperBehind != 0 { measured = true }
        }
        if extrude.extent.isUpTo { measured = true }

        // Its own direction, as FreeCAD worked it out.
        if object.bool("UseCustomVector") == true || object.link("ReferenceAxis") != nil {
            guard let stored = object.vector("Direction"), simd_length(stored) > 1e-12,
                  case let .sketch(drawn) = features.first(where: { $0.id == sketch })?.kind
            else { return pass("Its direction is not one this build reads.") }
            let way = simd_normalize(stored) * ((object.bool("Reversed") ?? false) ? -1 : 1)
            let normal = drawn.plane.zAxis
            if simd_length(simd_cross(way, normal)) < 1e-9 {
                extrude.isReversed = simd_dot(way, normal) < 0
            } else {
                extrude.direction = way
                extrude.isReversed = false
                extrude.isLengthAlongDirection = object.bool("AlongSketchNormal") == false
                measured = true
            }
        }
        if let faceProperty { return upToFace(object, extrude, from: faceProperty, caveats: []) }
        guard common, let base else {
            let made = add(object, .extrude(extrude))
            guard measured else { return made }
            if let why = held(made, .whole, as: object, "Made here") {
                undo([made], object)
                return pass(why)
            }
            return made
        }
        // The extrusion, in the body it meets, and what the two share
        // under the pocket's name.
        var tool = Feature(name: object.name + "Tool", kind: .extrude(extrude))
        var number = 2
        while document.object(tool.name) != nil || features.contains(where: { $0.name == tool.name }) {
            tool.name = "\(object.name)Tool\(number)"
            number += 1
        }
        var start = base
        while let earlier = features.first(where: { $0.id == start })?.target { start = earlier }
        tool.inBody = start
        features.append(tool)
        let made = add(object, .boolean(Feature.Boolean(operation: .intersect, target: base, tools: [tool.id])))
        if let why = held(made, .whole, as: object, "Made here") {
            undo([tool.id, made], object)
            return pass(why)
        }
        return made
    }

    /// A pad or a pocket up to a face, as the extrusion here up to the same
    /// face of the solid it builds on.
    ///
    /// FreeCAD names the face by a number ("Face5") that counts
    /// OpenCascade's faces, so it is found by where it is: the face of the
    /// solid as built here that has the corners FreeCAD's face of that
    /// number has in the shape it stored. The extrusion is then made and
    /// what it sweeps measured against what FreeCAD's added or took away by
    /// itself, offset as FreeCAD's is. One up to a datum plane goes up to
    /// that plane, given outright. One whose face is not found, or that
    /// does not measure the same, stands as its stored shape (see `stored`).
    private mutating func upToFace(
        _ object: FCStdObjects.Object, _ extrusion: Feature.Extrude, from property: String = "UpToFace", caveats: [String]
    ) -> UUID? {
        var extrude = extrusion
        let base = extrude.target
        func pass(_ why: String) -> UUID? {
            note(object, .skipped(why))
            return base
        }
        // UpToFace is one link; UpToShape is a list, here of one.
        guard let owner = document.object(object.link(property) ?? object.linkList(property).first?.object) else {
            return pass("It names no face to go up to.")
        }
        let subs = object.linkSubs(property)
        // Up to a datum plane: the plane itself, which is no face.
        if subs.isEmpty, ["App::Plane", "PartDesign::Plane"].contains(owner.type), let placement = owner.placement() {
            extrude.extent = .toPlane
            extrude.endPlane = Feature.Extrude.StartPlane(origin: placement.position, normal: placement.zAxis)
            let made = add(object, .extrude(extrude), caveats: caveats)
            if let why = held(made, .swept, as: object, "Made here") {
                undo([made], object)
                return pass(why)
            }
            return made
        }
        // A face of a binder of a solid is on the binder's solid.
        let binder = boundSolid(owner)
        guard binder != nil || base != nil else {
            return pass("It goes up to a face with no solid before it in its body for the face to be on.")
        }
        guard let element = subs.first, subs.count == 1, element.hasPrefix("Face") else {
            return pass(
                subs.isEmpty
                    ? "It goes up to \(owner.label), which is a plane and not a face of the solid; an extrusion here goes up to a face."
                    : "It goes up to \(subs.joined(separator: ", ")) of \(owner.label), and only one face is translated."
            )
        }
        do {
            if let binder {
                extrude.extent = .toFace(try boundFace(element, of: owner, binder: binder))
            } else if let base {
                extrude.extent = .toFace(try face(element, of: owner, on: try bench.solid(of: base, in: features)))
            }
        } catch {
            return pass(Self.sentence(error))
        }
        let made = add(object, .extrude(extrude), caveats: caveats)
        if let why = held(made, .swept, as: object, "Made here") {
            undo([made], object)
            return pass(why)
        }
        return made
    }

    // MARK: Fillets and chamfers

    /// How much the shape FreeCAD stored for `object` holds.
    private mutating func storedVolume(of object: FCStdObjects.Object) -> Double? {
        guard let file = object.shapeFile else { return nil }
        if let known = storedVolumes[file] { return known }
        let volume = storedStep(of: object).flatMap { step -> Double? in
            guard let solid = try? Kernel.run(json: Kernel.encode(["op": "step", "text": step, "name": object.name]))
            else { return nil }
            return (try? Kernel.info(solid))?.volume
        }
        storedVolumes[file] = .some(volume)
        return volume
    }

    /// A fillet or a chamfer of a body, as the fillet or chamfer here of
    /// the same edges, so that it follows the solid it works on.
    ///
    /// FreeCAD says the edges by number ("Edge17"), which counts
    /// OpenCascade's edges of the solid before and means nothing against
    /// this kernel's. So each is found by where it is: the edge of the
    /// solid as built here that lies along the edge of that number in the
    /// shape FreeCAD stored for the feature before. It is then said the way
    /// every edge is here, by the faces it lies between.
    ///
    /// A face named ("Face6") stands for each edge between it and another
    /// face, as in FreeCAD; a seam is not one. It comes in as the face
    /// itself (`Feature.Blend.faces`), whose edges are taken again each
    /// time the blend is built, as FreeCAD takes them at each recompute:
    /// the one face of the solid as built here with just those edges round
    /// it, each found as an edge named is. Where there is no such face, or
    /// its names do not say it, or the blend of it does not pass what
    /// follows, its edges are listed instead, as they were in the shape
    /// FreeCAD stored.
    ///
    /// A chamfer of two distances, or of a distance and an angle, has each
    /// edge said from the face FreeCAD measures the first distance on: the
    /// lower-numbered of its two in FreeCAD's shape, or with FlipDirection
    /// the other, found here by its corners. One of a face named measures
    /// it on that face here, so the face is taken as it is where it is
    /// FreeCAD's first face of every edge round it. Where it is the second
    /// of every one, a chamfer of two distances comes in of the face with
    /// the two changed over, FreeCAD's Size2 its first distance and Size
    /// its second, which is the same chamfer; one of a distance and an
    /// angle has nothing to change over, and its edges are listed.
    ///
    /// Only what comes out as FreeCAD's did is kept. Where an edge is not
    /// found, or cannot be told from another, or the blend is of a kind
    /// there is none of here, or the kernel will not make it, or it takes
    /// away other than what FreeCAD's took, or an uneven chamfer takes it
    /// from elsewhere, the object is passed over with the reason, and the
    /// shape FreeCAD stored stands in for it (see `stored`).
    private mutating func blend(_ object: FCStdObjects.Object, round: Bool) -> UUID? {
        let kind = round ? "fillet" : "chamfer"
        let baseName = object.link("BaseFeature") ?? object.link("Base")
        guard let base = feature(for: baseName), let baseObject = document.object(baseName) else {
            note(object, .skipped("The feature it works on, \(baseName ?? "none"), was not translated."))
            return nil
        }
        func pass(_ why: String) -> UUID? {
            note(object, .skipped(why))
            return base
        }
        if let named = object.link("Base"), named != baseObject.name {
            return pass("Its edges are on \(named), which is not the feature before it.")
        }
        if object.bool("UseAllEdges") == true {
            return pass("It takes every edge of the solid, which is not translated.")
        }
        let size = object.double(round ? "Radius" : "Size") ?? 1
        // A chamfer of two distances, or of a distance and an angle: FreeCAD
        // measures the first distance, and the angle, on the first face
        // OpenCascade finds the edge on, which is the lowest-numbered of its
        // two, or with FlipDirection on the other.
        var secondSize: Double?, angle: Double?
        if !round {
            switch object.integer("ChamferType") ?? 0 {
            case 0:
                break
            case 1:
                let second = object.double("Size2") ?? size
                guard second > 0 else { return pass("Its second size is \(second) mm, which makes no chamfer.") }
                if abs(second - size) > 1e-9 * max(1, abs(size)) { secondSize = second }
            case 2:
                let degrees = object.double("Angle") ?? 45
                guard degrees > 0, degrees < 180 else { return pass("Its angle is \(degrees)°, which makes no chamfer.") }
                angle = degrees
            default:
                return pass("It is a chamfer of a kind that is not translated.")
            }
        }
        let uneven = secondSize != nil || angle != nil
        let flipped = !round && object.bool("FlipDirection") == true
        guard size > 0 else { return pass("Its size is \(size) mm, which makes no \(kind).") }

        let named = object.linkSubs("Base")
        guard !named.isEmpty else { return pass("It names no edges.") }
        guard let file = baseObject.shapeFile, let brep = shapeFiles[file].flatMap({ String(data: $0, encoding: .utf8) })
        else {
            return pass("FreeCAD stored no shape for \(baseObject.label), so its edges cannot be found.")
        }
        // The faces each edge of FreeCAD's shape lies on, where they are
        // needed: a face named stands for every edge of it, as in FreeCAD,
        // and an uneven chamfer is measured from one of an edge's faces.
        var theirs = [[Int]]()
        if uneven || named.contains(where: { $0.hasPrefix("Face") }) {
            do { theirs = try Kernel.brepEdgeFaces(brep) } catch {
                return pass("The faces of its edges could not be read from \(baseObject.label): \(error.localizedDescription)")
            }
        }
        var subs = [String](), numbers = [Int]()
        // Each face named, with FreeCAD's numbers of the edges round it.
        var wholes = [(sub: String, around: [Int])]()
        for sub in named {
            if sub.hasPrefix("Edge"), let number = Int(sub.dropFirst(4)), number > 0 {
                guard !numbers.contains(number) else { continue }
                subs.append(sub)
                numbers.append(number)
            } else if sub.hasPrefix("Face"), let face = Int(sub.dropFirst(4)), face > 0 {
                // Each edge between the face and another; a seam, where it
                // meets itself, is no edge to blend.
                let around = theirs.indices.filter { theirs[$0].count == 2 && theirs[$0].contains(face) }
                guard !around.isEmpty else { return pass("\(sub) of \(baseObject.label) has no edge to \(kind).") }
                if !wholes.contains(where: { $0.sub == sub }) { wholes.append((sub, around.map { $0 + 1 })) }
                for index in around where !numbers.contains(index + 1) {
                    subs.append("Edge\(index + 1) of \(sub)")
                    numbers.append(index + 1)
                }
            } else {
                return pass("It takes \(sub), and only edges and faces are translated.")
            }
        }
        let found: [[Int]], topology: SolidTopology
        do {
            let solid = try bench.solid(of: base, in: features)
            found = try Kernel.storedEdges(numbers, ofBrep: brep, on: solid)
            topology = try Kernel.topology(solid)
        } catch {
            return pass("Its edges could not be looked for on \(baseObject.label) as it is built here: \(error.localizedDescription)")
        }
        let missing = zip(subs, found).filter(\.1.isEmpty).map(\.0)
        guard missing.isEmpty, found.count == subs.count else {
            return pass(
                "\(missing.joined(separator: ", ")) of \(baseObject.label) \(missing.count == 1 ? "is" : "are") "
                    + "not where FreeCAD had \(missing.count == 1 ? "it" : "them") on the solid as it is built here."
            )
        }
        // Where the chamfer is uneven, the number here of the face each
        // edge's first distance is on: of the two faces the edge joins here,
        // the one with a corner at every corner of FreeCAD's face; or where
        // both have (a face with one corner, on the edge), the one that is
        // not FreeCAD's other face.
        var first = [Int: Int]()
        if uneven {
            var corners = [Int: [SolidTopology.Vertex]?]()
            func holder(of face: Int, among joined: [Int]) -> Int? {
                if corners[face] == nil {
                    let points = (try? place(of: "Face\(face)", on: baseObject.name)) ?? []
                    let found = points.compactMap { topology.corner(at: $0) }
                    corners[face] = found.count == points.count && !found.isEmpty ? found : nil
                }
                guard let at = corners[face] ?? nil else { return nil }
                let holding = joined.filter { f in at.allSatisfy { $0.faces.contains(f) } }
                return holding.count == 1 ? holding[0] : nil
            }
            for ((sub, number), places) in zip(zip(subs, numbers), found) {
                guard theirs.indices.contains(number - 1), theirs[number - 1].count == 2 else {
                    return pass("\(sub) of \(baseObject.label) does not lie between two faces.")
                }
                let pair = theirs[number - 1]
                let (on, other) = flipped ? (pair[1], pair[0]) : (pair[0], pair[1])
                for place in places {
                    let joined = topology.edges.indices.contains(place - 1) ? topology.edges[place - 1].faces : []
                    if joined.count == 2, let face = holder(of: on, among: joined) {
                        first[place] = face
                    } else if joined.count == 2, let face = holder(of: other, among: joined) {
                        first[place] = joined[0] == face ? joined[1] : joined[0]
                    } else {
                        return pass(
                            "Which face of \(sub) of \(baseObject.label) its first distance is on, Face\(on), "
                                + "cannot be found on the solid as it is built here."
                        )
                    }
                }
            }
        }
        // A face named, as the face itself: the one face here that has just
        // the edges FreeCAD's had round it, so that the blend of it takes
        // what FreeCAD's took. Of two alike, which share all their edges,
        // the one its corners are on. An uneven chamfer of a face has its
        // first distance on the face, so the face is taken as it is only
        // where that is where FreeCAD measures it, along every edge round
        // it. Where FreeCAD measures it on the faces beside, along every
        // edge, a chamfer of two distances is the same with the two changed
        // over (`turned`); one of a distance and an angle has nothing to
        // change over, and its edges are listed.
        var whole = [FaceReference](), turned = [FaceReference]()
        var covered = Set<Int>(), coveredTurned = Set<Int>()
        if !wholes.isEmpty {
            let places = Dictionary(zip(numbers, found)) { known, _ in known }
            // The edges round each face here: between it and another.
            var bounding = [Int: Set<Int>]()
            for (index, edge) in topology.edges.enumerated() where edge.faces.count == 2 && edge.faces[0] != edge.faces[1] {
                for face in edge.faces { bounding[face, default: []].insert(index + 1) }
            }
            for (sub, around) in wholes {
                let wanted = Set(around.flatMap { places[$0] ?? [] })
                var alike = bounding.filter { $0.value == wanted }.map(\.key)
                if alike.count > 1, let corners = try? place(of: sub, on: baseObject.name),
                   let through = topology.face(through: corners), alike.contains(through) {
                    alike = [through]
                }
                guard alike.count == 1, let reference = topology.reference(toFace: alike[0]),
                      topology.resolve(reference).numbers == alike
                else { continue }
                if !uneven || wanted.allSatisfy({ first[$0] == alike[0] }) {
                    if !whole.contains(reference) { whole.append(reference) }
                    covered.formUnion(around)
                } else if secondSize != nil, wanted.allSatisfy({ first[$0] != alike[0] }) {
                    if !turned.contains(reference) { turned.append(reference) }
                    coveredTurned.formUnion(around)
                }
            }
        }
        let references = topology.references().edges
        var edges = [EdgeReference]()
        // Those that no face taken whole says; and with the two distances
        // changed over, each said from its other face.
        var loose = [EdgeReference](), looseTurned = [EdgeReference]()
        var meant = Set<Int>()
        for ((sub, number), places) in zip(zip(subs, numbers), found) {
            for place in places {
                guard references.indices.contains(place - 1), var reference = references[place - 1] else {
                    return pass("\(sub) of \(baseObject.label) lies between faces that have no name here.")
                }
                // An edge reference is said from its first face here: turned
                // round where that is not the one the chamfer is measured on.
                if let face = first[place], topology.edges[place - 1].faces.first != face {
                    reference = EdgeReference(a: reference.b, b: reference.a, exact: reference.exact)
                }
                if !edges.contains(reference) { edges.append(reference) }
                if !covered.contains(number), !loose.contains(reference) { loose.append(reference) }
                if !coveredTurned.contains(number) {
                    let other = EdgeReference(a: reference.b, b: reference.a, exact: reference.exact)
                    if !looseTurned.contains(other) { looseTurned.append(other) }
                }
                meant.insert(place)
            }
        }
        // Said by their faces, they must come back to the same edges and no others.
        guard Set(edges.flatMap { topology.resolve($0).numbers }) == meant else {
            return pass("Its edges cannot be told from others of \(baseObject.label) by the faces they lie between.")
        }

        // Of the faces named, where they were found and their edges as the
        // blend is built come to the same ones; and failing that, or where
        // that is not FreeCAD's blend, of the edges listed. With faces to
        // take either way, as they are or with the distances changed over,
        // the way that takes more of them is tried first.
        var listed = Feature.Blend(target: base, edges: edges, size: size)
        listed.secondSize = secondSize
        listed.angle = angle
        var forms = [Feature.Blend]()
        if !whole.isEmpty {
            var taken = listed
            (taken.edges, taken.faces) = (loose, whole)
            forms.append(taken)
        }
        if !turned.isEmpty, let second = secondSize {
            var taken = listed
            (taken.edges, taken.faces) = (looseTurned, turned)
            (taken.size, taken.secondSize) = (second, size)
            forms.insert(taken, at: turned.count > whole.count ? 0 : forms.count)
        }
        forms.removeAll { Set($0.resolved(on: topology).edges.flatMap { topology.resolve($0).numbers }) != meant }
        forms.append(listed)
        /// Why `made`, the blend as it is built here, is not FreeCAD's.
        func unlike(_ made: UUID) -> String? {
            let volume: Double, before: Double
            do {
                volume = try bench.volume(of: made, in: features)
                before = try bench.volume(of: base, in: features)
            } catch {
                return "The \(kind) could not be made here: \(error.localizedDescription)"
            }
            // Held to what FreeCAD's took away, so that a solid before it that is
            // not quite FreeCAD's does not count against the blend.
            if let theirs = storedVolume(of: object), let theirsBefore = storedVolume(of: baseObject) {
                let (taken, theirsTaken) = (before - volume, theirsBefore - theirs)
                guard abs(taken - theirsTaken) <= 0.02 * abs(theirsTaken) + 1e-6 * abs(theirs) else {
                    return "The \(kind) made here takes \(Self.said(taken)) mm³ where FreeCAD's takes \(Self.said(theirsTaken)) mm³."
                }
            }
            // An uneven chamfer takes as much whichever face its first distance
            // is on, but not from the same place: where what it takes is
            // centered is held to FreeCAD's too.
            if uneven, let theirs = storedMeasure(of: object), let theirsBefore = storedMeasure(of: baseObject),
               let ours = try? bench.info(of: made, in: features), let oursBefore = try? bench.info(of: base, in: features) {
                func center(of before: SolidInfo, less after: SolidInfo) -> SIMD3<Double>? {
                    let taken = before.volume - after.volume
                    return taken > 1e-9 ? (before.center * before.volume - after.center * after.volume) / taken : nil
                }
                if let here = center(of: oursBefore, less: ours), let there = center(of: theirsBefore, less: theirs) {
                    let apart = simd_length(here - there)
                    let near = 0.02 * cbrt(max(theirsBefore.volume - theirs.volume, 0)) + 1e-3 * theirs.diagonal
                    guard apart <= near else {
                        return "The chamfer made here takes away from \(Self.said(apart)) mm from where FreeCAD's does: "
                            + "its distances are not on the faces FreeCAD's are."
                    }
                }
            }
            return nil
        }
        var why = ""
        for blend in forms {
            let made = add(object, round ? .fillet(blend) : .chamfer(blend))
            guard let failed = unlike(made) else { return made }
            features.removeAll { $0.id == made }
            report.removeAll { $0.object == object.name }
            why = failed
        }
        return pass(why)
    }

    private static func said(_ value: Double) -> String {
        String(format: "%.4f", value)
    }

    /// A hole, as the hole here drilled at the same sketch's circles, arcs
    /// and points into the solid before it.
    ///
    /// Its diameter and depth, or through all; the drill's point, its tip
    /// where FreeCAD puts it, and its depth to the point's start, or with
    /// DrillForDepth to its tip; a counterbore, a countersink or a
    /// counterdrill at its mouth; its side tapered. Each is measured, the
    /// whole solid, against the shape FreeCAD stored, and stands as that
    /// where it does not measure the same (see `stored`); so does one that
    /// keeps what it meets (Common). A thread is kept by its size, depth
    /// and hand: cosmetic as FreeCAD's is, or cut where FreeCAD modeled
    /// it, ISO 68-1's groove standing for FreeCAD's within what `held`
    /// lets pass.
    private mutating func hole(_ object: FCStdObjects.Object) -> UUID? {
        let baseName = object.link("BaseFeature")
        guard let base = feature(for: baseName) else {
            note(object, .skipped("The solid it is drilled into was not translated."))
            return nil
        }
        func pass(_ why: String) -> UUID? {
            note(object, .skipped(why))
            return base
        }
        guard let profile = sketchObject(object.link("Profile")), let sketch = feature(for: profile.name) else {
            return pass("Its profile is not a sketch; only those are translated.")
        }
        guard let diameter = object.double("Diameter"), diameter > 0 else { return pass("It has no diameter.") }
        if object.integer("Operation") == 1 {
            return pass("It keeps what it meets (Common), which is not translated; a hole here is cut.")
        }
        var hole = Feature.Hole(sketch: sketch, target: base)
        hole.diameter = diameter
        // Against the sketch's normal, into the material it lies on.
        hole.isReversed = object.bool("Reversed") ?? false
        if object.bool("Tapered") == true {
            hole.taper = 90 - (object.double("TaperedAngle") ?? 90)
            if abs(hole.taper) < 1e-9 { hole.taper = 0 }
        }
        // DepthType: Dimension, ThroughAll.
        if object.integer("DepthType") == 1 {
            hole.depth = nil
        } else {
            var depth = object.double("Depth") ?? 10
            // DrillPoint: Flat, Angled. The tip is where a point of its angle
            // on the whole diameter ends; DrillForDepth measures to it.
            if object.integer("DrillPoint") == 1 {
                let angle = object.double("DrillPointAngle") ?? 118
                hole.point = angle
                if object.bool("DrillForDepth") == true, angle > 0, angle < 180 {
                    depth -= diameter / 2 / tan(angle / 2 * .pi / 180)
                    // And is said so here too.
                    hole.isDepthToTip = true
                }
            }
            hole.depth = depth
        }
        // HoleCutType: None, Counterbore, Countersink, Counterdrill.
        let wide = object.double("HoleCutDiameter") ?? 0
        let deep = object.double("HoleCutDepth") ?? 0
        let angle = object.double("HoleCutCountersinkAngle") ?? 90
        switch object.integer("HoleCutType") ?? 0 {
        case 1: hole.mouth = .counterbore(diameter: wide, depth: deep)
        case 2: hole.mouth = .countersink(diameter: wide, angle: angle)
        case 3: hole.mouth = .counterdrill(diameter: wide, depth: deep, angle: angle)
        default: break
        }
        // A thread: the hole cut at its tap drill, its Diameter, and the
        // thread known by its size; cosmetic, or modeled where FreeCAD
        // modeled it, its groove then cut out to the major diameter.
        var caveats = [String]()
        if object.bool("Threaded") == true {
            if let said = object.choice("ThreadSize"), let size = ThreadSize.named(said) ?? Self.unifiedThread(said) {
                // Its class as FreeCAD gives it (4G unless set), which a
                // modeled thread is cut to.
                let tolerance = Self.threadClass(of: object) ?? size.nutClass
                var thread = HoleThread(size: size.name, tolerance: tolerance)
                // ThreadDepthType: Hole Depth, Dimension, Tapped (DIN76),
                // the last as deep as a tap reaches in a blind hole, which
                // right through is as deep as the hole.
                switch object.integer("ThreadDepthType") {
                case 1:
                    if let depth = object.double("ThreadDepth"), depth > 0 { thread.depth = depth }
                case 2:
                    thread.isTapped = hole.depth != nil
                default:
                    break
                }
                // ThreadDirection: Right, Left.
                thread.isLeftHanded = object.integer("ThreadDirection") == 1
                thread.isModeled = object.bool("ModelThread") == true
                hole.thread = thread
            } else {
                caveats.append(
                    "Its thread is cosmetic, as FreeCAD's is, and of a size not known here ("
                        + (object.choice("ThreadSize") ?? "none given") + "), so no drawing names it; the hole is cut at its diameter."
                )
            }
        } else if let said = object.choice("ThreadSize"), let size = ThreadSize.named(said) ?? Self.unifiedThread(said),
                  let fit = ClearanceClass.allCases.first(where: {
                      HoleRecipe.clearance(for: size, class: $0).map { abs($0 - hole.diameter) < 1e-6 } ?? false
                  }) {
            // Not threaded, and as wide as a screw of its size goes through.
            hole.clearance = Feature.Hole.Clearance(size: size.name, fit: fit)
        }
        let made = add(object, .hole(hole), caveats: caveats)
        if let why = held(made, .whole, as: object, "Made here", slack: threadSlack(of: hole, as: object)) {
            undo([made], object)
            return pass(why)
        }
        return made
    }

    /// How far a hole whose thread is modeled may measure from FreeCAD's:
    /// half a percent of the ring each thread is cut in, between the bore
    /// and the major diameter, as long as the thread. FreeCAD sweeps the
    /// groove as B-spline faces, close to the helix and no closer, where
    /// this cuts it exact; and a hole cut to the wrong class is out by
    /// more than that.
    private mutating func threadSlack(of hole: Feature.Hole, as object: FCStdObjects.Object) -> Double {
        guard let thread = hole.thread, thread.isModeled, let size = thread.standard,
              case let .sketch(sketch)? = features.first(where: { $0.id == hole.sketch })?.kind
        else { return 0 }
        let major = (size.diameter + thread.allowance(pitch: size.pitch)) / 2
        let bore = hole.diameter / 2
        let length = thread.length(inHoleOf: hole.saidDepth) ?? hole.depth ?? storedMeasure(of: object)?.diagonal ?? 0
        return 0.005 * .pi * Swift.max(0, major * major - bore * bore) * length * Double(Feature.Hole.centers(in: sketch).count)
    }

    /// A hole's thread class. FreeCAD saves ThreadClass by its place in a
    /// list it does not save, which hangs on ThreadType: ISO metric's
    /// (ThreadType 1 and 2) and Unified's (3 to 5) lists are FreeCAD
    /// 26.3's own.
    static func threadClass(of object: FCStdObjects.Object) -> String? {
        if let said = object.choice("ThreadClass"), !said.isEmpty { return said }
        guard let index = object.integer("ThreadClass") else { return nil }
        let classes: [String] = switch object.integer("ThreadType") {
        case 1, 2: ["4G", "4H", "5G", "5H", "6G", "6H", "7G", "7H", "8G", "8H"]
        case 3, 4, 5: ["1B", "2B", "3B"]
        default: []
        }
        return classes.indices.contains(index) ? classes[index] : nil
    }

    /// A Unified thread as FreeCAD's ThreadSize names it ("1/4", "#10"),
    /// coarse where FreeCAD lists the coarse sizes.
    private static func unifiedThread(_ said: String) -> ThreadSize? {
        ThreadSize.all.first { $0.name.hasPrefix(said + "-") }
    }

    private static let revolutionTypes = ["Angle", "UpToLast", "UpToFirst", "UpToFace", "TwoAngles"]
    private static let grooveTypes = ["Angle", "ThroughAll", "UpToFirst", "UpToFace", "TwoAngles"]

    /// A revolution or a groove, as the revolution here of the same sketch
    /// about the same axis.
    ///
    /// Its angle, one way, symmetric or with a second angle the other way
    /// (FreeCAD 1.1's two sides, or the older TwoAngles); a groove through
    /// all, a whole turn; up to the first face it meets, the last, or a flat
    /// face whose plane holds the axis, found by its corners on the solid as
    /// built here. FreeCAD turns its profile until it meets the solid; the
    /// revolution here goes into the solid up to the first face, or comes out
    /// of it for a groove, and up to the last it comes out of the solid for
    /// the last time, which joined to the solid is the same as FreeCAD's.
    /// Each is measured, the whole solid, against the shape FreeCAD stored,
    /// and stands as that where it does not measure the same (see `stored`);
    /// so does one up to a shape, one whose second side turns up to a face,
    /// one up to a face both ways or with an angle the other way, and one
    /// that starts off its sketch's plane.
    private mutating func revolution(_ object: FCStdObjects.Object, groove: Bool) -> UUID? {
        guard let profile = profile(of: object), let sketch = feature(for: profile.name) else {
            note(object, .skipped("Its profile is not a whole sketch; only those are translated."))
            return feature(for: object.link("BaseFeature"))
        }
        let baseName = object.link("BaseFeature")
        let base = feature(for: baseName)
        if (baseName != nil || groove), base == nil {
            note(object, .skipped("The solid it works on was not translated."))
            return nil
        }
        func pass(_ why: String) -> UUID? {
            note(object, .skipped(why))
            return base
        }
        guard let axis = axis(object, sketch: profile) else { return pass("Its axis is not one this build reads.") }

        var revolve = Feature.Revolve(sketch: sketch)
        revolve.axis = axis
        revolve.angle = object.double("Angle") ?? 360
        // A groove turns the same way as a revolution, right-handed about
        // its axis, which Reversed turns round.
        revolve.isReversed = object.bool("Reversed") ?? false
        revolve.operation = groove ? .cut : (base == nil ? .new : .add)
        revolve.target = base

        let types = groove ? Self.grooveTypes : Self.revolutionTypes
        func type(_ property: String) -> String {
            let index = object.integer(property) ?? 0
            return types.indices.contains(index) ? types[index] : "Angle"
        }
        func turning(_ type: String) -> String {
            switch type {
            case "UpToLast": "up to the last face"
            case "UpToFirst": "up to the first face"
            case "UpToFace": "up to a face"
            case "ThroughAll": "through all"
            default: "by an angle"
            }
        }
        let first = type("Type")
        switch first {
        case "Angle":
            break
        case "ThroughAll":
            revolve.angle = 360
        case "TwoAngles":
            revolve.angleBehind = object.double("Angle2") ?? 0
        case "UpToFirst":
            revolve.upTo = .first
        case "UpToLast":
            revolve.upTo = .last
        case "UpToFace":
            break
        default:
            return pass("It turns \(turning(first)), which is not translated.")
        }
        var upTo = revolve.upTo != nil || first == "UpToFace"
        // From FreeCAD 1.1 the sides are their own setting; before, Midplane.
        switch object.integer("SideType") {
        case 1:
            let second = type("Type2")
            if first == "ThroughAll" || second == "ThroughAll" {
                // Through all either way is the whole turn, and FreeCAD
                // drops the other side.
                revolve.angle = 360
                revolve.upTo = nil
                upTo = false
            } else if second != "Angle" {
                return pass("Its second side turns \(turning(second)), which is not translated; a second side here has an angle.")
            } else if upTo {
                return pass("It turns \(turning(first)) one way and by an angle the other, which together are not translated; a revolution here up to a face turns one way.")
            } else {
                revolve.angleBehind = object.double("Angle2") ?? 0
            }
        case 2:
            revolve.isSymmetric = true
        default:
            revolve.isSymmetric = object.bool("Midplane") ?? false
        }
        if upTo, revolve.isSymmetric {
            return pass("It turns both ways from its sketch \(turning(first)), which is not translated; a revolution here up to a face turns one way.")
        }
        switch object.integer("StartType") ?? 0 {
        case 1 where abs(object.double("StartOffset") ?? 0) > 1e-9:
            return pass("It starts \((object.double("StartOffset") ?? 0).formatted())° round from its sketch's plane, which is not translated.")
        case 0, 1:
            break
        default:
            return pass("It starts from a reference rather than its sketch's plane, which is not translated.")
        }
        if abs(revolve.angleBehind) < 1e-9 { revolve.angleBehind = 0 }

        if upTo, first == "UpToFace" {
            guard let base else { return pass("It turns up to a face with no solid before it in its body for the face to be on.") }
            guard let owner = document.object(object.link("UpToFace")) else { return pass("It names no face to turn up to.") }
            let subs = object.linkSubs("UpToFace")
            guard let element = subs.first, subs.count == 1, element.hasPrefix("Face") else {
                return pass(
                    subs.isEmpty
                        ? "It turns up to \(owner.label), which is a plane and not a face of the solid; a revolution here turns up to a face."
                        : "It turns up to \(subs.joined(separator: ", ")) of \(owner.label), and only one face is translated."
                )
            }
            do {
                revolve.upTo = .face(try face(element, of: owner, on: try bench.solid(of: base, in: features)))
            } catch {
                return pass(Self.sentence(error))
            }
        }
        let made = add(object, .revolve(revolve))
        if let why = held(made, .whole, as: object, "Made here") {
            undo([made], object)
            return pass(why)
        }
        return made
    }

    // MARK: Helices

    /// PartDesign's helices, held to what each added or took away by itself.
    static let helices: Set<String> = ["PartDesign::AdditiveHelix", "PartDesign::SubtractiveHelix"]

    /// FreeCAD's helix modes, in the order of its Mode: which two of pitch,
    /// height and turns it is given, and whether a growth rather than a
    /// cone angle.
    static let helixModes = ["pitch-height-angle", "pitch-turns-angle", "height-turns-angle", "height-turns-growth"]

    /// A helix, PartDesign's profile screwed about an axis, as the helix
    /// here of the same sketch about the same axis, joined to or cut from
    /// the solid before it (`helix(Thread, axis = Y, pitch = 2, turns = 5,
    /// add = Rod)`), and held, as a pipe is, to what FreeCAD's added or took
    /// away by itself, and to where that is centered.
    ///
    /// FreeCAD keeps a helix's pitch, height and turns, any two of which say
    /// the third, and its Mode says which two it was given: those two are
    /// read. Reversed rises against the axis, turning the same way about the
    /// way it rises, as it does here. One about its sketch's normal is a
    /// twisted extrusion, here as there. A helix whose radius grows as it
    /// turns (a cone angle, or growth) is not made here, for springrep's
    /// helical sweep keeps its profile as far from the axis all the way, and
    /// stands as its stored shape (see `stored`), as does one that does not
    /// measure as FreeCAD's.
    private mutating func helix(_ object: FCStdObjects.Object, subtractive: Bool) -> UUID? {
        let baseName = object.link("BaseFeature")
        let base = feature(for: baseName)
        if baseName != nil, base == nil {
            note(object, .skipped("The feature it builds on, \(baseName ?? ""), was not translated."))
            return nil
        }
        if subtractive, base == nil {
            note(object, .skipped("A subtractive helix needs a solid to cut."))
            return nil
        }
        func pass(_ why: String) -> UUID? {
            note(object, .skipped(why))
            return base
        }
        guard let profileObject = profile(of: object),
              let sketch = feature(for: profileObject.name).flatMap({ id in features.first { $0.id == id && $0.isSketch }?.id })
        else {
            return pass("Its profile is not a whole sketch; only those are translated.")
        }
        let modeIndex = object.integer("Mode") ?? 0
        let mode = Self.helixModes.indices.contains(modeIndex) ? Self.helixModes[modeIndex] : "pitch-height-angle"
        let growth = object.double("Growth") ?? 0
        let angle = object.double("Angle") ?? 0
        if mode == "height-turns-growth" ? abs(growth) > 1e-9 : abs(angle) > 1e-9 {
            let said = mode == "height-turns-growth"
                ? "grows \(growth.formatted()) mm out from its axis each turn"
                : "widens at a cone angle of \(angle.formatted())°"
            return pass("It \(said), which is not made here: springrep's helical sweep keeps its profile as far from the axis all the way.")
        }
        let axis: Feature.Revolve.Axis
        if object.link("ReferenceAxis") == profileObject.name, object.linkSubs("ReferenceAxis").first == "N_Axis",
           let plane = profileObject.placement() {
            // About its sketch's normal: a twisted extrusion.
            axis = .line(origin: plane.position, direction: plane.zAxis)
        } else if let found = self.axis(object, sketch: profileObject) {
            axis = found
        } else {
            return pass("Its axis is not one this build reads.")
        }
        var pitch = object.double("Pitch") ?? 10
        var turns = object.double("Turns") ?? 3
        let height = object.double("Height") ?? 30
        switch mode {
        case "pitch-height-angle":
            guard pitch > 1e-9 else { return pass("Its pitch is nothing, so its height takes no number of turns.") }
            turns = height / pitch
        case "pitch-turns-angle":
            break
        default:
            guard turns > 1e-9 else { return pass("It makes no turns.") }
            pitch = height / turns
        }
        var helix = Feature.Helix(sketch: sketch)
        helix.axis = axis
        helix.pitch = pitch
        helix.turns = turns
        helix.isLeftHanded = object.bool("LeftHanded") ?? false
        helix.isReversed = object.bool("Reversed") ?? false
        helix.operation = subtractive ? .cut : (base == nil ? .new : .add)
        helix.target = base
        let made = add(object, .helix(helix))
        // What it cut is held to FreeCAD's; and where it is said to keep
        // what it meets (Outside), which FreeCAD 26.3 does not, the solid
        // it leaves too.
        let outside = subtractive && object.bool("Outside") == true
        if let why = held(made, .swept, as: object, "Made here", centered: true)
            ?? (outside ? held(made, .whole, as: object, "Made here") : nil) {
            undo([made], object)
            return pass(why)
        }
        return made
    }

    // MARK: Pipes

    /// PartDesign's pipes, which come across as sweeps.
    static let pipes: Set<String> = ["PartDesign::AdditivePipe", "PartDesign::SubtractivePipe"]

    /// A pipe, PartDesign's profile carried along a path, as the sweep here
    /// of the same two sketches, joined to or cut from the solid before it.
    ///
    /// A sweep here carries one profile, unchanged, along the whole of a
    /// sketch, kept square to it; it miters a corner between two lines and
    /// turns the profile on the spot at any other. So a pipe is translated
    /// where it says the same: its path a whole sketch, no sections along
    /// the way, its profile kept square the Standard way or the Frenet way
    /// (along a path in a plane, as a sketch is, the two are one), and at a
    /// sharp corner the transition that does what is done here. The sweep is
    /// then made, and what it sweeps measured against what FreeCAD's pipe
    /// added or took away by itself, volume and extent. One that does not
    /// say the same, does not build or does not measure the same is passed
    /// over with why, and the shape FreeCAD stored stands in (see `stored`).
    private mutating func pipe(_ object: FCStdObjects.Object, subtractive: Bool) -> UUID? {
        let baseName = object.link("BaseFeature")
        let base = feature(for: baseName)
        if baseName != nil, base == nil {
            note(object, .skipped("The feature it builds on, \(baseName ?? ""), was not translated."))
            return nil
        }
        if subtractive, base == nil {
            note(object, .skipped("A subtractive pipe needs a solid to cut."))
            return nil
        }
        func pass(_ why: String) -> UUID? {
            note(object, .skipped(why))
            return base
        }
        func sketch(_ name: String) -> UUID? {
            feature(for: name).flatMap { id in features.first { $0.id == id && $0.isSketch }?.id }
        }
        guard let profileObject = profile(of: object), let profile = sketch(profileObject.name) else {
            return pass("Its profile is not a whole sketch; only those are translated.")
        }
        // Along a Part helix, as the helix here.
        if let spine = helixSpine(of: object) {
            switch spine {
            case let .success(found):
                return helicalPipe(object, subtractive: subtractive, base: base, profile: profile, along: found)
            case let .failure(why):
                return pass(why.message)
            }
        }
        guard let spine = sketchObject(object.link("Spine")) else {
            return pass("Its path is not a sketch or a Part helix; only those are translated.")
        }
        // The edges FreeCAD makes of a sketch are its pieces, one each.
        let pieces = FCStdObjects.geometry(of: spine).filter { piece in
            if piece.isConstruction { return false }
            if case .point = piece.shape { return false }
            return true
        }
        let edges = object.linkSubs("Spine")
        if !edges.isEmpty, Set(edges) != Set(pieces.indices.map { "Edge\($0 + 1)" }) {
            return pass(
                "Its path is \(edges.joined(separator: ", ")) of \(spine.label), not the whole sketch; "
                    + "only a whole sketch is translated."
            )
        }
        guard let path = sketch(spine.name) else { return pass("Its path, \(spine.label), was not translated.") }

        switch object.integer("Mode") ?? 0 {
        case 0, 2:
            break
        case 1:
            return pass("Its profile keeps one orientation all along the path (Fixed); a sweep here turns it to stay square to the path.")
        case 3:
            return pass("Its profile is turned by a second path (Auxiliary), which is not translated.")
        case 4:
            return pass("Its profile is turned to keep a set binormal (Binormal), which is not translated.")
        default:
            return pass("Its profile is turned along the path in a way that is not translated.")
        }
        // FreeCAD carries its sections whatever its Transformation says, and
        // without any keeps the profile as it is.
        let sections = object.links("Sections").count
        if sections > 0 {
            return pass(
                "It goes through \(sections) more section\(sections == 1 ? "" : "s") along its path, which is not "
                    + "translated; a sweep here carries one profile unchanged."
            )
        }
        let corners = Self.corners(of: pieces)
        switch object.integer("Transition") ?? 0 {
        case _ where corners.isEmpty:
            break
        case 1 where !corners.contains(false):
            break
        case 1:
            return pass("Its path turns a sharp corner at an arc, which it sets to Right corner; a sweep here turns the profile on the spot there, as Round corner does.")
        case 2 where !corners.contains(true):
            break
        case 2:
            return pass("Its path turns a sharp corner between two lines, which it sets to Round corner; a sweep here miters it, as Right corner does.")
        default:
            return pass("Its path turns a sharp corner, which it sets to Transformed; a sweep here miters a corner between two lines, as Right corner does, and turns the profile on the spot at any other, as Round corner does.")
        }

        var sweep = Feature.Sweep(profile: profile, path: path)
        sweep.operation = subtractive ? .cut : (base == nil ? .new : .add)
        sweep.target = base
        let made = add(object, .sweep(sweep))
        func undo(_ why: String) -> UUID? {
            features.removeAll { $0.id == made }
            report.removeAll { $0.object == object.name }
            return pass(why)
        }
        // What it sweeps, on its own, and then the solid it makes of the one before.
        var alone = sweep
        alone.operation = .new
        alone.target = nil
        let swept = Feature(name: object.name, kind: .sweep(alone))
        let got: SolidInfo
        do {
            got = try Kernel.info(try bench.solid(of: swept.id, in: features + [swept]))
            _ = try bench.solid(of: made, in: features)
        } catch {
            let why = error.localizedDescription
            return undo("It could not be swept here: \(why)\(why.hasSuffix(".") ? "" : ".")")
        }
        // With nothing stored to measure against, it is taken as built.
        guard let wanted = aloneMeasure(of: object) else { return made }
        if let why = Self.unlike(got, wanted, "Swept here", "sweeps") { return undo(why) }
        return made
    }

    /// The Part helix a pipe follows, where its path is one, directly or
    /// through a binder of one: the helix, and each placement it might
    /// stand at in the pipe's body. A helix outside the body, linked out
    /// of its scope, is tried where it stands in the document and where
    /// that is in the body; one through a binder is where the binder puts
    /// it. Nil where the path is no helix; why not, where it is one that
    /// is not followed.
    private mutating func helixSpine(
        of object: FCStdObjects.Object
    ) -> Result<(helix: FCStdObjects.Object, ways: [Placement]), NotBound>? {
        guard let linked = document.object(object.link("Spine")) else { return nil }
        var helix = linked
        var ways = [Placement]()
        if linked.type == "Part::Helix" {
            let own = linked.placement() ?? .identity
            ways = [own]
            let into = intoBody(of: object)
            if !into.isIdentity { ways.append(into.then(own)) }
        } else if Self.binderTypes.contains(linked.type), case let .success(binding) = binding(of: linked),
                  let source = document.object(binding.source), source.type == "Part::Helix" {
            helix = source
            ways = [binding.placement.then(source.placement() ?? .identity)]
        } else {
            return nil
        }
        if !object.linkSubs("Spine").isEmpty {
            return .failure(NotBound(message: "Its path is \(object.linkSubs("Spine").joined(separator: ", ")) of \(helix.label), not the whole helix; only a whole helix is translated."))
        }
        return .success((helix, ways))
    }

    /// A pipe along a Part helix, in Frenet mode, as the helix here of the
    /// same sketch (`helixCut(Vee, axis = { origin, direction }, pitch = 3,
    /// turns = 3)`): the Frenet frame of a helix turns with it,
    /// so the profile, wherever it is, is carried by the helix's screw
    /// about its axis, which is what the helix here does. The axis is the
    /// helix's own Z, its pitch and turns are the helix's pitch and height
    /// over pitch, and it is left-handed where the helix is. It is measured
    /// against what FreeCAD's pipe added or took away by itself, volume,
    /// extent and where it is centered. A Part helix that widens (a cone
    /// angle), or a pipe in any other mode or with sections along the way,
    /// stands as its stored shape.
    private mutating func helicalPipe(
        _ object: FCStdObjects.Object, subtractive: Bool, base: UUID?, profile: UUID,
        along spine: (helix: FCStdObjects.Object, ways: [Placement])
    ) -> UUID? {
        func pass(_ why: String) -> UUID? {
            note(object, .skipped(why))
            return base
        }
        let helix = spine.helix
        switch object.integer("Mode") ?? 0 {
        case 2:
            break
        case 0:
            return pass("It follows \(helix.label), a Part helix, in Standard mode, which along a path that is not flat turns the profile otherwise than the helix's screw; only Frenet, which screws it, is translated (a helix here). springrep's sweep along a curve needs the profile square to the path where it starts.")
        default:
            return pass("It follows \(helix.label), a Part helix, with its profile turned in a way of its own (its Mode); only Frenet, which screws it, is translated.")
        }
        let sections = object.links("Sections").count
        if sections > 0 {
            return pass("It goes through \(sections) more section\(sections == 1 ? "" : "s") along \(helix.label), which is not translated; a helix here carries one profile unchanged.")
        }
        let angle = helix.double("Angle") ?? 0
        if abs(angle) > 1e-9 {
            return pass("Its path, \(helix.label), widens at a cone angle of \(angle.formatted())°, which is not made here: springrep's helical sweep keeps its profile as far from the axis all the way.")
        }
        let pitch = helix.double("Pitch") ?? 1
        let height = helix.double("Height") ?? 2
        guard pitch > 1e-9, height > 1e-9 else { return pass("Its path, \(helix.label), has no pitch or no height.") }
        let radius = helix.double("Radius") ?? 1
        let isLeft = helix.integer("LocalCoord") == 1
        guard let drawn = Feature.Binder.sketch(profile, lookup: { id in features.first { $0.id == id } }) else {
            return pass("Its profile is not a sketch.")
        }
        // About where the profile is: the middle of the points of its pieces.
        let points = drawn.geometry.filter { !$0.isConstruction }.flatMap { piece -> [SIMD2<Double>] in
            piece.kind == .line ? [piece.start, piece.end] : [piece.center]
        }
        let middle = points.isEmpty ? SIMD2<Double>.zero : points.reduce(.zero, +) / Double(points.count)
        let near = drawn.plane.place(SIMD3(middle.x, middle.y, 0))
        // Of the ways tried, why the one that came nearest did not do: one
        // that measured otherwise, then one whose plane met the helix
        // elsewhere, then one whose did not meet it.
        var why = (text: "It could not be made here.", rank: 0)
        func passed(_ text: String, rank: Int) {
            if rank >= why.rank { why = (text, rank) }
        }
        for way in spine.ways {
            // OpenCascade carries the profile from where its plane meets the
            // helix nearest it, the whole helix from start to end: from its
            // start only where that is where it meets it.
            let meets = Self.meeting(
                of: drawn.plane, near: near, helix: way, radius: radius, pitch: pitch, turns: height / pitch, left: isLeft
            )
            guard let meets, meets < 1e-6 else {
                if let meets {
                    passed("Its profile's plane meets \(helix.label) nearest it \((meets * 180 / .pi).formatted(.number.precision(.fractionLength(0...2))))° along it rather than where it starts, and FreeCAD carries the profile from there both ways along the helix; a helix here starts from its profile.", rank: 2)
                } else {
                    passed("Its profile's plane does not meet \(helix.label), which is not translated.", rank: 1)
                }
                continue
            }
            var screw = Feature.Helix(sketch: profile)
            screw.axis = .line(origin: way.position, direction: way.zAxis)
            screw.pitch = pitch
            screw.turns = height / pitch
            // LocalCoord: right-handed, left-handed.
            screw.isLeftHanded = isLeft
            screw.operation = subtractive ? .cut : (base == nil ? .new : .add)
            screw.target = base
            let made = add(object, .helix(screw))
            guard let unlike = held(made, .swept, as: object, "Screwed here", centered: true) else { return made }
            undo([made], object)
            passed(unlike, rank: 3)
        }
        return pass(why.text)
    }

    /// How far round a Part helix standing at `helix`, as the angle it has
    /// turned from its start, the plane `plane` meets it nearest `near`;
    /// nil where it does not meet it. The helix starts at `radius` along
    /// its own X and rises `pitch` a turn up its Z, turning the other way
    /// about Z where `left`.
    static func meeting(
        of plane: Placement, near: SIMD3<Double>, helix: Placement, radius: Double, pitch: Double, turns: Double,
        left: Bool
    ) -> Double? {
        let sign = left ? -1.0 : 1.0
        func point(_ angle: Double) -> SIMD3<Double> {
            helix.place(SIMD3(radius * cos(sign * angle), radius * sin(sign * angle), pitch * angle / (2 * .pi)))
        }
        func side(_ angle: Double) -> Double { simd_dot(plane.zAxis, point(angle) - plane.position) }
        let end = 2 * Double.pi * turns
        let steps = max(64, Int((turns * 720).rounded(.up)))
        var found = [Double]()
        var (before, was) = (0.0, side(0))
        if abs(was) < 1e-9 { found.append(0) }
        for step in 1...steps {
            let angle = end * Double(step) / Double(steps)
            let now = side(angle)
            if abs(now) < 1e-9 {
                found.append(angle)
            } else if abs(was) >= 1e-9, (was < 0) != (now < 0) {
                var (low, high) = (before, angle)
                for _ in 0..<80 {
                    let mid = (low + high) / 2
                    if (side(mid) < 0) == (was < 0) { low = mid } else { high = mid }
                }
                found.append((low + high) / 2)
            }
            (before, was) = (angle, now)
        }
        return found.min { simd_length(point($0) - near) < simd_length(point($1) - near) }
    }

    /// Whether `got` measures as `wanted`, what FreeCAD stored, does:
    /// volume and extent to 1e-3. Nil when it does; otherwise why not, for
    /// a feature `done` here, of which FreeCAD's `has` so much.
    private static func unlike(
        _ got: SolidInfo, _ wanted: SolidInfo, _ done: String, _ has: String = "has", slack: Double = 0
    ) -> String? {
        let apart = max(simd_reduce_max(abs(got.min - wanted.min)), simd_reduce_max(abs(got.max - wanted.max)))
        if abs(got.volume - wanted.volume) <= 1e-3 + 1e-6 * abs(wanted.volume) + slack, apart <= 1e-3 + 1e-6 * wanted.diagonal {
            return nil
        }
        return "\(done) it does not measure as FreeCAD's does: \(said(got.volume)) mm³ where FreeCAD's \(has) "
            + "\(said(wanted.volume)) mm³, its extent out by \(apart.formatted(.number.precision(.significantDigits(2)))) mm."
    }

    /// The features whose stored shape of what they added or took away by
    /// themselves (`AddSubShape`) is what they are held to.
    static let heldAlone: Set<String> = pipes.union(primitives).union(helices)
        .union(["PartDesign::AdditiveLoft", "PartDesign::SubtractiveLoft"])

    /// Whether `object` is held to what it added or took away by itself:
    /// one of `heldAlone`, or a pad or pocket up to a face.
    static func isHeldAlone(_ object: FCStdObjects.Object) -> Bool {
        if heldAlone.contains(object.type) { return true }
        // Type 3 is UpToFace for both.
        return ["PartDesign::Pad", "PartDesign::Pocket"].contains(object.type) && object.integer("Type") == 3
    }

    /// What FreeCAD stored of what `object`, a pipe, a loft, a primitive or
    /// an extrusion up to a face, added or took away by itself, measured
    /// where it is in the body. FreeCAD keeps it as it was made, before the
    /// feature's own Placement, which for the first feature of a body is
    /// its profile's and for a primitive where the primitive stands.
    private func aloneMeasure(of object: FCStdObjects.Object) -> SolidInfo? {
        guard let file = object.shapeFile("AddSubShape"), let data = shapeFiles[file],
              let brep = String(data: data, encoding: .utf8),
              let step = try? Kernel.step(fromBrep: brep, name: object.name, placed: false),
              var solid = try? Kernel.run(["op": "step", "text": step, "name": "stored"])
        else { return nil }
        if let placement = object.placement(), !placement.isIdentity {
            let rotation = simd_double3x3(placement.rotation)
            // The kernel takes rows; simd holds columns.
            let rows = (0..<3).map { row in (0..<3).map { rotation[$0][row] } }
            guard let moved = try? Kernel.run(["op": "transform", "rows": rows, "t": placement.position.array], inputs: [solid])
            else { return nil }
            solid = moved
        }
        return try? Kernel.info(solid)
    }

    /// The sharp corners where a path's pieces meet, each said by whether it
    /// is between two lines.
    private static func corners(of pieces: [FCStdObjects.Geometry]) -> [Bool] {
        // Each end of each line and arc, and the way the piece leaves it.
        var ends = [(piece: Int, at: SIMD2<Double>, leaving: SIMD2<Double>, straight: Bool)]()
        for (index, piece) in pieces.enumerated() {
            switch piece.shape {
            case let .line(a, b) where simd_distance(a, b) > 1e-9:
                let along = simd_normalize(b - a)
                ends += [(index, a, along, true), (index, b, -along, true)]
            case let .arc(c, r, start, end):
                ends += [
                    (index, c + r * SIMD2(cos(start), sin(start)), SIMD2(-sin(start), cos(start)), false),
                    (index, c + r * SIMD2(cos(end), sin(end)), SIMD2(sin(end), -cos(end)), false),
                ]
            default:
                continue
            }
        }
        var corners = [Bool]()
        for i in ends.indices {
            for j in ends.indices where j > i && ends[j].piece != ends[i].piece {
                guard simd_distance(ends[i].at, ends[j].at) <= 1e-4 else { continue }
                // Smooth where one leaves the corner the way the other came into it.
                let (a, b) = (ends[i].leaving, -ends[j].leaving)
                if atan2(abs(a.x * b.y - a.y * b.x), simd_dot(a, b)) > 1e-5 {
                    corners.append(ends[i].straight && ends[j].straight)
                }
            }
        }
        return corners
    }

    // MARK: Measured against FreeCAD

    /// What a translation is held to: that it is made at all; its whole
    /// solid, to the shape FreeCAD stored for the object; or what it swept
    /// on its own, or the solid of another feature, to what FreeCAD stored
    /// of what the object added or took away by itself (see `aloneMeasure`).
    private enum Measure {
        case made
        case whole
        case swept
        case solid(UUID)
    }

    /// Nil when `made`, what `object` became, builds here and measures as
    /// FreeCAD's does (see `Measure`); otherwise why not, for a feature
    /// `done` here. With nothing stored to measure against, it is taken as
    /// built. `centered` holds it to where FreeCAD's is centered as well, for
    /// what measures the same either way round, as a helix turned one way
    /// or the other does.
    private mutating func held(
        _ made: UUID, _ measure: Measure, as object: FCStdObjects.Object, _ done: String, centered: Bool = false,
        slack: Double = 0
    ) -> String? {
        let got: SolidInfo
        do {
            let whole = try bench.info(of: made, in: features)
            switch measure {
            case .made: return nil
            case .whole: got = whole
            case .swept: got = try Kernel.info(try bench.tool(of: made, in: features))
            case let .solid(id): got = try bench.info(of: id, in: features)
            }
        } catch {
            let why = error.localizedDescription
            return "It could not be made here: \(why)\(why.hasSuffix(".") ? "" : ".")"
        }
        let wanted: SolidInfo?
        if case .whole = measure {
            wanted = storedMeasure(of: object)
        } else {
            wanted = aloneMeasure(of: object)
        }
        guard let wanted else { return nil }
        if let why = Self.unlike(got, wanted, done, slack: slack) { return why }
        let apart = simd_length(got.center - wanted.center)
        guard centered, apart > 1e-3 + 1e-6 * wanted.diagonal else { return nil }
        return "\(done) it is centered \(Self.said(apart)) mm from where FreeCAD's is."
    }

    /// Takes out `made`, what was made of `object`, and what the report
    /// said of it, to say something else.
    private mutating func undo(_ made: [UUID], _ object: FCStdObjects.Object) {
        features.removeAll { made.contains($0.id) }
        report.removeAll { $0.object == object.name }
    }

    /// An error's message as a sentence of its own.
    private static func sentence(_ error: Error) -> String {
        let message = error.localizedDescription
        guard let first = message.first else { return message }
        return first.uppercased() + message.dropFirst() + (message.hasSuffix(".") ? "" : ".")
    }

    /// The face of `solid` that lies where FreeCAD's `element` ("Face5") of
    /// `owner` does in the shape FreeCAD stored for it: the one face with
    /// its corners, said so that it can be found again. FreeCAD's number
    /// counts OpenCascade's faces and means nothing here, so this is how a
    /// face it names is found. One with fewer than three corners, as the
    /// side of a cylinder, is not found by them.
    private func face(_ element: String, of owner: FCStdObjects.Object, on solid: KernelSolid) throws -> FaceReference {
        let corners = try place(of: element, on: owner.name)
        let topology = try Kernel.topology(solid)
        guard let number = topology.face(through: corners) else {
            throw KernelError(
                corners.count < 3
                    ? "\(element) of \(owner.label) has \(corners.count) corner\(corners.count == 1 ? "" : "s"), too few to find it by"
                    : "\(element) of \(owner.label) is not where FreeCAD had it on the solid as it is built here"
            )
        }
        // Said by its names, it must come back to the same face and no other.
        guard let reference = topology.reference(toFace: number), topology.resolve(reference).numbers == [number] else {
            throw KernelError("\(element) of \(owner.label) cannot be told from other faces by its names here")
        }
        return reference
    }

    /// The plane of FreeCAD's `element` ("Face5") of `owner`, a flat face,
    /// from its corners in the shape FreeCAD stored: one of them, and the
    /// plane's normal, which they do not say the way of.
    private func plane(of element: String, on owner: FCStdObjects.Object) throws -> (origin: SIMD3<Double>, normal: SIMD3<Double>) {
        let corners = try place(of: element, on: owner.name)
        var widest = SIMD3<Double>.zero
        for i in corners.indices {
            for j in corners.indices where j > i {
                let across = simd_cross(corners[i] - corners[0], corners[j] - corners[0])
                if simd_length(across) > simd_length(widest) { widest = across }
            }
        }
        guard simd_length(widest) > 1e-9 else {
            throw KernelError("\(element) of \(owner.label) has no three corners out of line to find its plane by")
        }
        let normal = simd_normalize(widest)
        guard corners.allSatisfy({ abs(simd_dot($0 - corners[0], normal)) < 1e-6 }) else {
            throw KernelError("\(element) of \(owner.label) is not flat")
        }
        return (corners[0], normal)
    }

    // MARK: Thickness and draft

    /// The feature before `object`, a thickness or a draft, in its body, and
    /// what it became here: or, having said that it `works` on nothing
    /// translated, nil.
    private mutating func dressed(_ object: FCStdObjects.Object, _ works: String) -> (base: UUID, object: FCStdObjects.Object)? {
        let name = object.link("BaseFeature") ?? object.link("Base")
        guard let base = feature(for: name), let baseObject = document.object(name) else {
            note(object, .skipped("The solid it \(works), \(name ?? "none"), was not translated."))
            return nil
        }
        return (base, baseObject)
    }

    /// The faces `object`'s Base names on `baseObject`, the feature before
    /// it, each found on `base`, what that became here (see `face`).
    private mutating func dressedFaces(
        _ object: FCStdObjects.Object, on base: UUID, of baseObject: FCStdObjects.Object
    ) throws -> [FaceReference] {
        if let named = object.link("Base"), named != baseObject.name {
            throw KernelError("Its faces are on \(named), which is not the feature before it.")
        }
        let subs = object.linkSubs("Base")
        let others = subs.filter { !$0.hasPrefix("Face") }
        guard others.isEmpty else {
            throw KernelError("It takes \(others.joined(separator: ", ")), and only faces are translated.")
        }
        let solid = try bench.solid(of: base, in: features)
        var faces = [FaceReference]()
        for sub in subs {
            let found = try face(sub, of: baseObject, on: solid)
            if !faces.contains(found) { faces.append(found) }
        }
        return faces
    }

    /// PartDesign's Thickness, as the shell here of the same solid, open at
    /// the same faces (found by where they are: see `face`), its wall as
    /// thick and inside the solid or outside it as FreeCAD's is.
    ///
    /// The Skin mode only, and a wall that comes out as one here does. The
    /// shell here is sharp where its wall turns a corner, as FreeCAD's
    /// Intersection join is. Its Arc join rounds the wall about each edge
    /// the wall grows out past, so an outward wall joined so stands as its
    /// stored shape; an inward one is rounded only where the solid has an
    /// edge going in, and is translated where it measures the same. It is
    /// measured, the whole solid, against the shape FreeCAD stored, and
    /// stands as that where it does not measure the same (see `stored`).
    private mutating func thickness(_ object: FCStdObjects.Object) -> UUID? {
        guard let found = dressed(object, "hollows") else { return nil }
        let (base, baseObject) = (found.base, found.object)
        func pass(_ why: String) -> UUID? {
            note(object, .skipped(why))
            return base
        }
        switch object.integer("Mode") ?? 0 {
        case 0:
            break
        case 1:
            return pass("It is made the Pipe way, which is not translated; a shell here is made the Skin way.")
        default:
            return pass("It is made the RectoVerso way, which is not translated; a shell here is made the Skin way.")
        }
        // Reversed puts the wall inside the solid.
        let inward = object.bool("Reversed") ?? true
        if !inward, (object.integer("Join") ?? 0) == 0 {
            return pass(
                "Its wall is outside the solid and joined Arc, rounded about every edge; a shell here is sharp there, as Intersection is."
            )
        }
        let thickness = object.double("Value") ?? 1
        guard thickness > 0 else { return pass("Its wall is \(thickness) mm thick, which makes no shell.") }
        let faces: [FaceReference]
        do {
            faces = try dressedFaces(object, on: base, of: baseObject)
        } catch {
            return pass(Self.sentence(error))
        }
        var shell = Feature.Shell(target: base, faces: faces, thickness: thickness)
        shell.isOutward = !inward
        let made = add(object, .shell(shell))
        if let why = held(made, .whole, as: object, "Hollowed here") {
            undo([made], object)
            return pass(why)
        }
        return made
    }

    /// PartDesign's Defeaturing, as the same faces (found by where they
    /// are: see `face`) taken off the solid before it, the faces round them
    /// run on to close the gap. It is measured, the whole solid, against the
    /// shape FreeCAD stored, and stands as that where it does not measure
    /// the same or the gap is not one closed here (see `stored`).
    private mutating func defeaturing(_ object: FCStdObjects.Object) -> UUID? {
        guard let found = dressed(object, "takes faces off") else { return nil }
        let (base, baseObject) = (found.base, found.object)
        func pass(_ why: String) -> UUID? {
            note(object, .skipped(why))
            return base
        }
        let faces: [FaceReference]
        do {
            faces = try dressedFaces(object, on: base, of: baseObject)
        } catch {
            return pass(Self.sentence(error))
        }
        guard !faces.isEmpty else { return pass("It names no faces to take off.") }
        let made = add(object, .defeature(Feature.Defeature(target: base, faces: faces)))
        if let why = held(made, .whole, as: object, "Made here") {
            undo([made], object)
            return pass(why)
        }
        return made
    }

    /// PartDesign's Draft, as the draft here of the same faces (found by
    /// where they are: see `face`), tilted as far about the same neutral
    /// plane and pulled the same way.
    ///
    /// FreeCAD pulls along its pull direction, or without one along the
    /// normal of the neutral plane, and Reversed turns it round. A face or
    /// an edge does not say by its corners which way its normal or its line
    /// runs, so there both ways are tried and the shape FreeCAD stored
    /// decides; a datum or an origin plane or axis says. It is measured,
    /// the whole solid, against that shape, and stands as it where neither
    /// way measures the same (see `stored`).
    private mutating func draftAngle(_ object: FCStdObjects.Object) -> UUID? {
        guard let found = dressed(object, "drafts") else { return nil }
        let (base, baseObject) = (found.base, found.object)
        func pass(_ why: String) -> UUID? {
            note(object, .skipped(why))
            return base
        }
        let angle = object.double("Angle") ?? 1.5
        guard abs(angle) > 1e-9, abs(angle) < 90 else { return pass("Its angle is \(angle.formatted())°, which makes no draft.") }
        let faces: [FaceReference]
        let neutral: (origin: SIMD3<Double>, normal: SIMD3<Double>, isSure: Bool)
        var pull: (direction: SIMD3<Double>, isSure: Bool)
        do {
            faces = try dressedFaces(object, on: base, of: baseObject)
            neutral = try neutralPlane(of: object)
            pull = try pullDirection(of: object) ?? (direction: neutral.normal, isSure: neutral.isSure)
        } catch {
            return pass(Self.sentence(error))
        }
        guard !faces.isEmpty else { return pass("It names no faces to draft.") }
        if object.bool("Reversed") == true { pull.direction = -pull.direction }
        var why = "It could not be made here."
        for direction in pull.isSure ? [pull.direction] : [pull.direction, -pull.direction] {
            var draft = Feature.Draft(target: base, faces: faces, angle: angle)
            draft.origin = neutral.origin
            draft.pull = direction
            let made = add(object, .draft(draft))
            guard let unlike = held(made, .whole, as: object, "Drafted here") else { return made }
            undo([made], object)
            why = unlike
        }
        return pass(why)
    }

    /// A draft's neutral plane: a point of it, its normal, and whether that
    /// is the way FreeCAD has it, which a face's corners do not say.
    private func neutralPlane(
        of object: FCStdObjects.Object
    ) throws -> (origin: SIMD3<Double>, normal: SIMD3<Double>, isSure: Bool) {
        guard let target = document.object(object.link("NeutralPlane")) else {
            throw KernelError("It has no neutral plane, and the one FreeCAD guesses is not.")
        }
        let sub = object.linkSubs("NeutralPlane").first ?? ""
        if sub.hasPrefix("Face") {
            let plane = try plane(of: sub, on: target)
            return (plane.origin, plane.normal, false)
        }
        if ["App::Plane", "PartDesign::Plane"].contains(target.type), let placement = target.placement() {
            return (placement.position, placement.zAxis, true)
        }
        throw KernelError("Its neutral plane, \(sub.isEmpty ? "" : sub + " of ")\(target.label), is not one this build reads.")
    }

    /// The way a draft is pulled, from its PullDirection, and whether that
    /// is the way FreeCAD has it, which an edge's ends or a face's corners
    /// do not say; nil where it names none.
    private func pullDirection(of object: FCStdObjects.Object) throws -> (direction: SIMD3<Double>, isSure: Bool)? {
        guard let target = document.object(object.link("PullDirection")) else { return nil }
        let sub = object.linkSubs("PullDirection").first ?? ""
        if sub.hasPrefix("Edge") {
            let ends = try place(of: sub, on: target.name)
            guard ends.count == 2, simd_distance(ends[0], ends[1]) > 1e-9 else {
                throw KernelError("Its pull direction, \(sub) of \(target.label), is not an edge with two ends.")
            }
            return (simd_normalize(ends[1] - ends[0]), false)
        }
        if sub.hasPrefix("Face") { return (try plane(of: sub, on: target).normal, false) }
        if let line = line(object, "PullDirection"), simd_length(line.direction) > 1e-12 {
            return (simd_normalize(line.direction), true)
        }
        throw KernelError("Its pull direction, \(target.label), is not one this build reads.")
    }

    // MARK: Lofts

    /// A loft, PartDesign's solid through its profile and its sections, as
    /// the loft here through the same sketches in the same order, joined to
    /// or cut from the solid before it (`loft([Bottom, Top])`), and held,
    /// as a pipe is, to what FreeCAD's added or took away by itself.
    ///
    /// A loft here runs from a closed outline to a closed outline, so one
    /// closed back on itself, or through a point, stands as its stored
    /// shape, as does one through parts of sketches (see `stored`).
    private mutating func loft(_ object: FCStdObjects.Object, subtractive: Bool) -> UUID? {
        let baseName = object.link("BaseFeature")
        let base = feature(for: baseName)
        if baseName != nil, base == nil {
            note(object, .skipped("The feature it builds on, \(baseName ?? ""), was not translated."))
            return nil
        }
        if subtractive, base == nil {
            note(object, .skipped("A subtractive loft needs a solid to cut."))
            return nil
        }
        func pass(_ why: String) -> UUID? {
            note(object, .skipped(why))
            return base
        }
        if object.bool("Closed") == true {
            return pass("It closes back on itself, from its last section to its first, which is not translated; a loft here runs from its first section to its last.")
        }
        guard let profileObject = profile(of: object) else {
            return pass("Its profile is not a whole sketch; only those are translated.")
        }
        if !object.linkSubs("Sections").isEmpty {
            return pass("Some of its sections are parts of a sketch or a solid; only whole sketches are translated.")
        }
        var sections = [UUID]()
        for name in [profileObject.name] + object.links("Sections") {
            guard let section = sketchObject(name),
                  let made = feature(for: name).flatMap({ id in features.first { $0.id == id && $0.isSketch }?.id })
            else {
                return pass("\(document.object(name)?.label ?? name), which it goes through, is not a sketch; only sketches are translated.")
            }
            let outline = FCStdObjects.geometry(of: section).filter { piece in
                if piece.isConstruction { return false }
                if case .point = piece.shape { return false }
                return true
            }
            guard !outline.isEmpty else {
                return pass("\(section.label), which it goes through, is a point; a loft here goes through closed outlines.")
            }
            sections.append(made)
        }
        guard sections.count >= 2 else { return pass("It goes through nothing but its profile.") }
        var loft = Feature.Loft(sections: sections)
        loft.isRuled = object.bool("Ruled") ?? false
        loft.operation = subtractive ? .cut : (base == nil ? .new : .add)
        loft.target = base
        let made = add(object, .loft(loft))
        if let why = held(made, .swept, as: object, "Lofted here") {
            undo([made], object)
            return pass(why)
        }
        return made
    }

    // MARK: Primitives

    /// PartDesign's primitives that have a counterpart here.
    static let primitives: Set<String> = Set(["Box", "Cylinder", "Sphere", "Cone", "Torus", "Prism", "Wedge", "Ellipsoid"].flatMap {
        ["PartDesign::Additive\($0)", "PartDesign::Subtractive\($0)"]
    })

    /// A primitive of a body, as the primitive here, standing where
    /// FreeCAD's stands in the body, joined to or cut from the solid before
    /// it with a boolean (`union(Pad, Post)`), so that its size follows its
    /// numbers; a prism, as a regular polygon on a sketch there, extruded.
    /// A wedge and an ellipsoid are the wedge and the ellipsoid here (an
    /// ellipsoid's stored face is a B-spline, which the kernel here
    /// measures as it is, where FreeCAD's own measure of it is a little
    /// short). Only a whole one is made here: one that is part of a turn, or a
    /// cylinder or a prism that leans, stands as its stored shape (see
    /// `stored`), as does one whose primitive does not measure as what
    /// FreeCAD's added or took away by itself.
    private mutating func primitive(_ object: FCStdObjects.Object) -> UUID? {
        let subtractive = object.type.hasPrefix("PartDesign::Subtractive")
        let shape = object.type.replacingOccurrences(of: subtractive ? "PartDesign::Subtractive" : "PartDesign::Additive", with: "")
        let baseName = object.link("BaseFeature")
        let base = feature(for: baseName)
        if baseName != nil, base == nil {
            note(object, .skipped("The feature it builds on, \(baseName ?? ""), was not translated."))
            return nil
        }
        if subtractive, base == nil {
            note(object, .skipped("A subtractive \(shape.lowercased()) needs a solid to cut."))
            return nil
        }
        func pass(_ why: String) -> UUID? {
            note(object, .skipped(why))
            return base
        }
        // What FreeCAD's has that one here has not.
        var unlike = [String]()
        func whole(_ property: String, _ full: Double) {
            if let value = object.double(property), abs(value - full) > 1e-9 { unlike.append("its \(property) is \(value.formatted())°") }
        }
        func upright(_ properties: String...) {
            for property in properties where abs(object.double(property) ?? 0) > 1e-9 {
                unlike.append("it leans by its \(property) of \((object.double(property) ?? 0).formatted())°")
            }
        }
        if shape == "Prism" {
            upright("FirstAngle", "SecondAngle")
            guard unlike.isEmpty else { return pass("Only an upright prism is made here, and \(unlike.joined(separator: " and ")).") }
            return prism(object, base: base, subtractive: subtractive)
        }
        let placement = object.placement() ?? .identity
        let kind: Feature.Kind
        switch shape {
        case "Box":
            var box = Feature.Box()
            box.length = object.double("Length") ?? 10
            box.width = object.double("Width") ?? 10
            box.height = object.double("Height") ?? 10
            // FreeCAD places it by its corner.
            box.corner = placement
            kind = .box(box)
        case "Cylinder":
            whole("Angle", 360)
            upright("FirstAngle", "SecondAngle")
            var cylinder = Feature.Cylinder()
            cylinder.radius = object.double("Radius") ?? 10
            cylinder.height = object.double("Height") ?? 10
            // FreeCAD places it by the middle of its base.
            cylinder.base = placement
            kind = .cylinder(cylinder)
        case "Sphere":
            whole("Angle1", -90)
            whole("Angle2", 90)
            whole("Angle3", 360)
            var sphere = Feature.Sphere()
            sphere.placement = placement
            sphere.radius = object.double("Radius") ?? 5
            kind = .sphere(sphere)
        case "Cone":
            whole("Angle", 360)
            var cone = Feature.Cone()
            cone.bottomRadius = object.double("Radius1") ?? 2
            cone.topRadius = object.double("Radius2") ?? 4
            cone.height = object.double("Height") ?? 10
            cone.base = placement
            kind = .cone(cone)
        case "Torus":
            whole("Angle1", -180)
            whole("Angle2", 180)
            whole("Angle3", 360)
            var torus = Feature.Torus()
            torus.placement = placement
            torus.majorRadius = object.double("Radius1") ?? 10
            torus.minorRadius = object.double("Radius2") ?? 2
            kind = .torus(torus)
        case "Wedge":
            kind = .wedge(Self.wedge(object, placement: placement))
        case "Ellipsoid":
            whole("Angle1", -90)
            whole("Angle2", 90)
            whole("Angle3", 360)
            kind = .ellipsoid(Self.ellipsoid(object, placement: placement))
        default:
            return pass("\(shape) is not translated yet.")
        }
        guard unlike.isEmpty else {
            return pass("Only a whole upright \(shape.lowercased()) is made here, and \(unlike.joined(separator: " and ")).")
        }
        // The primitive carries the object's name, so that a calculation
        // FreeCAD had on its size follows it here too (see `keepValues`).
        let made = add(object, kind)
        guard let base else {
            if let why = held(made, .solid(made), as: object, "Made here") {
                undo([made], object)
                return pass(why)
            }
            return made
        }
        var joined = Feature(
            name: object.name + (subtractive ? "_cut" : "_joined"),
            kind: .boolean(Feature.Boolean(operation: subtractive ? .cut : .union, target: base, tools: [made]))
        )
        labels[joined.id] = object.label
        joined.color = colors[object.name]
        joined.opacity = opacities[object.name]
        features.append(joined)
        if let why = held(joined.id, .solid(made), as: object, "Made here") {
            undo([made, joined.id], object)
            return pass(why)
        }
        return joined.id
    }

    /// FreeCAD's wedge, Part's or PartDesign's, from its ten bounds.
    private static func wedge(_ object: FCStdObjects.Object, placement: Placement) -> Feature.Wedge {
        var wedge = Feature.Wedge()
        wedge.placement = placement
        // FreeCAD's own, where the file leaves one out: from its corner.
        (wedge.xMin, wedge.yMin, wedge.zMin, wedge.xMax, wedge.yMax, wedge.zMax) = (0, 0, 0, 10, 10, 10)
        (wedge.x2Min, wedge.z2Min, wedge.x2Max, wedge.z2Max) = (2, 2, 8, 8)
        let bounds: [(String, WritableKeyPath<Feature.Wedge, Double>)] = [
            ("Xmin", \.xMin), ("Ymin", \.yMin), ("Zmin", \.zMin), ("Xmax", \.xMax), ("Ymax", \.yMax),
            ("Zmax", \.zMax), ("X2min", \.x2Min), ("Z2min", \.z2Min), ("X2max", \.x2Max), ("Z2max", \.z2Max),
        ]
        for (property, path) in bounds {
            if let value = object.double(property) { wedge[keyPath: path] = value }
        }
        return wedge
    }

    /// FreeCAD's ellipsoid, Part's or PartDesign's: Radius1 along its Z,
    /// Radius2 along its X, and Radius3 along its Y, or where that is
    /// nothing, Radius2 again.
    private static func ellipsoid(_ object: FCStdObjects.Object, placement: Placement) -> Feature.Ellipsoid {
        var ellipsoid = Feature.Ellipsoid()
        ellipsoid.placement = placement
        ellipsoid.zRadius = object.double("Radius1") ?? 2
        ellipsoid.xRadius = object.double("Radius2") ?? 4
        let third = object.double("Radius3") ?? 0
        ellipsoid.yRadius = third > 0 ? third : ellipsoid.xRadius
        return ellipsoid
    }

    /// A prism, as a regular polygon on a sketch where FreeCAD's stands in
    /// the body, its first corner on the sketch's x axis, extruded as high,
    /// joined to or cut from `base` (see `primitive`).
    private mutating func prism(_ object: FCStdObjects.Object, base: UUID?, subtractive: Bool) -> UUID? {
        func pass(_ why: String) -> UUID? {
            note(object, .skipped(why))
            return base
        }
        let sides = object.integer("Polygon") ?? 6
        let radius = object.double("Circumradius") ?? 2
        let height = object.double("Height") ?? 10
        guard sides >= 3, radius > 0, height > 0 else {
            return pass("Its \(sides) sides round \(radius) mm, \(height) mm high, make no prism.")
        }
        var outline = Feature.Sketch()
        outline.plane = object.placement() ?? .identity
        let step = 2 * Double.pi / Double(sides)
        let corners = (0..<sides).map { radius * SIMD2(cos(Double($0) * step), sin(Double($0) * step)) }
        for index in 0..<sides {
            outline.add(.line(from: corners[index], to: corners[(index + 1) % sides]))
        }
        let drawn = Feature(name: object.name + "_outline", kind: .sketch(outline))
        labels[drawn.id] = object.label + " outline"
        features.append(drawn)
        var extrude = Feature.Extrude(sketch: drawn.id)
        extrude.extent = .length(height)
        extrude.operation = subtractive ? .cut : (base == nil ? .new : .add)
        extrude.target = base
        let made = add(object, .extrude(extrude))
        if let why = held(made, .swept, as: object, "Made here") {
            undo([drawn.id, made], object)
            return pass(why)
        }
        return made
    }

    // MARK: Booleans of bodies and base features

    /// Where the body `object` is in stands in the document, taken back
    /// out: what puts something that stands in the document into the
    /// body's coordinates.
    private mutating func intoBody(of object: FCStdObjects.Object) -> Placement {
        let body = containers(of: object.name).first { document.object($0)?.type == "PartDesign::Body" }
        return body.flatMap { document.object($0)?.placement() }?.inverse ?? .identity
    }

    /// PartDesign's Boolean: other bodies joined to this one, cut from it
    /// or met with it, as the boolean here of the solids they come to
    /// (`union(Pad, Spoke_in_Hub)`). From FreeCAD 1.1 each is taken where it
    /// stands in the document into this body's coordinates, and so is each
    /// here; before (UseLegacyBodyPlacement), where the file does not say,
    /// as it stands in its own body is tried too, and the stored shape
    /// decides. It is measured, the whole solid, against the shape FreeCAD
    /// stored, and stands as that where it does not measure the same.
    private mutating func bodyBoolean(_ object: FCStdObjects.Object) -> UUID? {
        guard let base = feature(for: object.link("BaseFeature")) else {
            note(object, .skipped("It has no solid before it in its body to work on, or that was not translated."))
            return nil
        }
        func pass(_ why: String) -> UUID? {
            note(object, .skipped(why))
            return base
        }
        let operation: BooleanOperation
        switch object.integer("Type") ?? 0 {
        case 0: operation = .union
        case 1: operation = .cut
        case 2: operation = .intersect
        default: return pass("Its boolean is of a kind that is not translated.")
        }
        // The bodies were in Bodies before FreeCAD 0.19.
        var names = object.links("Group")
        if names.isEmpty { names = object.links("Bodies") }
        guard !names.isEmpty else { return pass("It names no bodies to work with.") }
        var tools = [UUID]()
        for name in names {
            guard let tool = feature(for: name) else {
                return pass("\(document.object(name)?.label ?? name), a body it works with, was not translated.")
            }
            tools.append(tool)
        }
        let into = intoBody(of: object)
        var ways = [into]
        if object.bool("UseLegacyBodyPlacement") != false, !into.isIdentity { ways.append(.identity) }
        var why = "It could not be made here."
        for way in ways {
            var made = [UUID]()
            let placed = tools.enumerated().map { index, tool -> UUID in
                guard !way.isIdentity else { return tool }
                let label = document.object(names[index])?.label ?? names[index]
                let move = Feature(
                    name: "\(names[index])_in_\(object.name)",
                    kind: .move(Feature.Move(target: tool, placement: way))
                )
                labels[move.id] = label
                features.append(move)
                made.append(move.id)
                return move.id
            }
            let boolean = add(object, .boolean(Feature.Boolean(operation: operation, target: base, tools: placed)))
            made.append(boolean)
            guard let unlike = held(boolean, .whole, as: object, "Made here") else { return boolean }
            undo(made, object)
            why = unlike
        }
        return pass(why)
    }

    /// A body's base feature, PartDesign's FeatureBase: the solid of
    /// something outside the body that the body starts from, as what that
    /// became here. From FreeCAD 1.1 it stands in the body where it stands
    /// in the document, whatever the body's own placement, which is taken
    /// back out of it; before (UseLegacyBaseFeaturePlacement) it was not,
    /// and where the file does not say, the stored shape decides which. It
    /// is measured against the shape FreeCAD stored, and stands as that
    /// where it does not measure the same.
    private mutating func baseFeature(_ object: FCStdObjects.Object) -> UUID? {
        let name = object.link("BaseFeature")
        guard let linked = feature(for: name) else {
            note(object, .skipped(
                "What it brings into its body, \(document.object(name)?.label ?? name ?? "nothing"), was not translated."
            ))
            return nil
        }
        let into = intoBody(of: object)
        var ways = [Placement]()
        switch object.bool("UseLegacyBaseFeaturePlacement") {
        case false?: ways = [into]
        case true?: ways = [.identity]
        case nil: ways = into.isIdentity ? [.identity] : [into, .identity]
        }
        var why = "It could not be made here."
        for way in ways {
            let made: UUID
            if way.isIdentity {
                note(object, .translated)
                made = linked
            } else {
                made = add(object, .move(Feature.Move(target: linked, placement: way)))
            }
            guard let unlike = held(made, .whole, as: object, "Placed here") else { return made }
            undo(way.isIdentity ? [] : [made], object)
            why = unlike
        }
        note(object, .skipped(why))
        return linked
    }

    // MARK: MultiTransform

    /// PartDesign's MultiTransform: features of the body done again by each
    /// of its transformations in turn, each repeating every copy the ones
    /// before it made as well as the originals, as the Mirrored and the
    /// patterns here, each repeating the last (`linearPattern([Across],
    /// …)`). The last carries the MultiTransform's name, and those before it
    /// their own. A Scaled makes larger the copies of the ones before it,
    /// in runs, one size to a run, as FreeCAD does (see `ScaledPattern`).
    /// One that does not measure, the whole solid, as the shape FreeCAD
    /// stored, stands as that (see `stored`). With TransformMode "Whole
    /// shape" each repeats the whole solid as the one before left it.
    private mutating func multiTransform(_ object: FCStdObjects.Object) -> UUID? {
        let (base, sources) = transformed(object)
        guard let base, let sources else { return base }
        func pass(_ why: String) -> UUID? {
            note(object, .skipped(why))
            return base
        }
        let steps = object.links("Transformations").compactMap { document.object($0) }
        // One that makes no copies leaves the others as they are.
        let working = steps.filter { step in
            switch step.type {
            case "PartDesign::LinearPattern": max(step.integer("Occurrences") ?? 1, step.integer("Occurrences2") ?? 1) > 1
            case "PartDesign::PolarPattern", "PartDesign::Scaled": (step.integer("Occurrences") ?? 1) > 1
            default: true
            }
        }
        guard !working.isEmpty else { return pass("Its transformations make no copies.") }
        // How many each original is by now, counting itself.
        var copies = 1
        for (index, step) in working.enumerated() {
            let occurrences = step.integer("Occurrences") ?? 1
            switch step.type {
            case "PartDesign::Mirrored": copies *= 2
            case "PartDesign::LinearPattern": copies *= occurrences * max(step.integer("Occurrences2") ?? 1, 1)
            case "PartDesign::Scaled" where index > 0:
                // FreeCAD keeps none of the copies a Scaled leaves at the
                // original size but the original.
                guard occurrences > 0, copies / occurrences > 1 else { continue }
                return pass("\(step.label) leaves the first \(copies / occurrences) of the \(copies), counting the original, at the original size, and FreeCAD keeps none of them but the original; a scaled pattern here keeps them all.")
            default: copies *= occurrences
            }
        }
        var made = [UUID]()
        var caveats = [String]()
        var (target, repeated) = (base, sources)
        for (index, step) in working.enumerated() {
            let kind: Feature.Kind
            do {
                // A Scaled after another makes the copies before it larger,
                // in runs, rather than repeating them: on what the first
                // was built on, as FreeCAD scales each of its copies.
                let scales = step.type == "PartDesign::Scaled" && index > 0
                let said = try transformation(step, target: scales ? base : target, sources: repeated)
                kind = said.kind
                caveats += said.caveats
            } catch {
                undo(made, object)
                return pass("\(step.label), one of its transformations: \(error.localizedDescription)")
            }
            let id: UUID
            if index == working.count - 1 {
                id = add(object, kind, caveats: caveats)
            } else {
                var feature = Feature(name: step.name, kind: kind)
                labels[feature.id] = step.label
                feature.color = colors[object.name]
                feature.opacity = opacities[object.name]
                features.append(feature)
                id = feature.id
            }
            made.append(id)
            // Each repeats what the one before made: its copies, or with
            // the whole shape, the whole solid as it now is.
            (target, repeated) = (id, sources.isEmpty ? [] : [id])
        }
        if let why = held(target, .whole, as: object, "Made here") {
            undo(made, object)
            return pass(why)
        }
        return target
    }

    /// What a Mirrored or a pattern works on and repeats, or — having said
    /// why not in the report — only the solid the body goes on from. No
    /// features, with TransformMode "Whole shape", is the whole solid.
    private mutating func transformed(
        _ object: FCStdObjects.Object
    ) -> (base: UUID?, sources: [UUID]?) {
        let base = feature(for: object.link("BaseFeature"))
        func skip(_ why: String) -> (UUID?, [UUID]?) {
            skipTransformed(object, base: base, why)
            return (base, nil)
        }
        guard base != nil else { return skip("The solid it works on was not translated.") }
        if (object.integer("TransformMode") ?? 0) == 1 { return (base, []) }
        var sources = [UUID]()
        for name in object.links("Originals") {
            guard let source = feature(for: name), let made = features.first(where: { $0.id == source }),
                  made.name == name
            else { return skip("\(name), which it repeats, was not translated.") }
            switch made.kind {
            case .extrude, .revolve, .helix, .sweep, .loft: sources.append(source)
            default: return skip("\(name), which it repeats, is not a pad, pocket, revolution, groove, helix, pipe or loft.")
            }
        }
        guard !sources.isEmpty else { return skip("It names no features to repeat.") }
        return (base, sources)
    }

    private mutating func skipTransformed(_ object: FCStdObjects.Object, base: UUID?, _ why: String) {
        note(object, .skipped(why + (base == nil ? "" : " Later features build on the solid before it.")))
    }

    /// PartDesign's Mirrored, LinearPattern, PolarPattern and Scaled:
    /// features of the body done again on the other side of a plane, along
    /// one or two lines, about an axis, or larger in turn.
    ///
    /// One that repeats the whole solid, spaces its copies unevenly, or
    /// scales them, is
    /// measured, the whole solid, against the shape FreeCAD stored, and
    /// stands as that where it does not measure the same (see `stored`).
    private mutating func pattern(_ object: FCStdObjects.Object) -> UUID? {
        let (base, sources) = transformed(object)
        guard let base, let sources else { return base }
        let made: (kind: Feature.Kind, caveats: [String])
        do {
            made = try transformation(object, target: base, sources: sources)
        } catch {
            skipTransformed(object, base: base, error.localizedDescription)
            return base
        }
        var id = add(object, made.kind, caveats: made.caveats)
        let unsure = switch made.kind {
        case let .linearPattern(pattern): pattern.first.spacings != nil || pattern.second?.spacings != nil
        // About a face or an edge, which way along it is not known.
        case let .polarPattern(pattern): pattern.angles != nil || pattern.axisReference != nil
        case .scaledPattern: true
        default: false
        }
        if sources.isEmpty || unsure, let why = held(id, .whole, as: object, "Made here") ?? offCenter(id, as: object) {
            undo([id], object)
            // About a face or an edge, the other way along it may be FreeCAD's.
            guard case var .polarPattern(pattern) = made.kind, pattern.axisReference != nil else {
                note(object, .skipped(why))
                return base
            }
            pattern.isReversed.toggle()
            pattern.axis = -pattern.axis
            id = add(object, .polarPattern(pattern), caveats: made.caveats)
            if held(id, .whole, as: object, "Made here") ?? offCenter(id, as: object) != nil {
                undo([id], object)
                note(object, .skipped(why))
                return base
            }
        }
        return id
    }

    /// Where `made` is centered, held to where the shape FreeCAD stored for
    /// `object` is: what tells copies spaced one way from the same copies
    /// spaced another, which measure the same.
    private mutating func offCenter(_ made: UUID, as object: FCStdObjects.Object) -> String? {
        guard let wanted = storedMeasure(of: object), let got = try? bench.info(of: made, in: features) else { return nil }
        let apart = simd_length(got.center - wanted.center)
        guard apart > 1e-3 + 1e-6 * wanted.diagonal else { return nil }
        return "Made here it is centered \(Self.said(apart)) mm from where FreeCAD's is: its copies are not where FreeCAD's are."
    }

    /// What a Mirrored, a LinearPattern or a PolarPattern, `step`, says,
    /// made of `sources` on `target`, and what of it is not carried over:
    /// a pattern's own, or one transformation of a MultiTransform's.
    private mutating func transformation(
        _ step: FCStdObjects.Object, target: UUID, sources: [UUID]
    ) throws -> (kind: Feature.Kind, caveats: [String]) {
        switch step.type {
        case "PartDesign::Mirrored":
            guard let plane = mirrorPlane(step) else { throw KernelError("Its mirror plane is not one this build reads.") }
            var mirrored = Feature.Mirrored(target: target, sources: sources)
            mirrored.isWholeSolid = sources.isEmpty
            mirrored.origin = plane.origin
            mirrored.normal = plane.normal
            return (.mirrored(mirrored), [])
        case "PartDesign::LinearPattern":
            return try linearPattern(step, target: target, sources: sources)
        case "PartDesign::PolarPattern":
            return try polarPattern(step, target: target, sources: sources)
        case "PartDesign::Scaled":
            guard !sources.isEmpty else {
                throw KernelError("It scales the whole solid, which FreeCAD does about the origin of the feature before it rather than about the solid's center of mass; only features scaled are translated.")
            }
            let count = step.integer("Occurrences") ?? 2
            guard count > 1 else { throw KernelError("It makes no copies.") }
            var pattern = Feature.ScaledPattern(target: target, sources: sources)
            pattern.factor = step.double("Factor") ?? 2
            pattern.count = count
            return (.scaledPattern(pattern), [])
        default:
            throw KernelError("\(step.type.replacingOccurrences(of: "PartDesign::", with: "")) is not translated.")
        }
    }

    /// A line a pattern's property names: an axis of a sketch or its normal,
    /// one of its construction lines, an axis or plane of the origin, or a
    /// datum. A plane stands for its normal.
    private func line(
        _ object: FCStdObjects.Object, _ property: String
    ) -> (origin: SIMD3<Double>, direction: SIMD3<Double>)? {
        guard let target = document.object(object.link(property)), let placement = target.placement() else {
            return nil
        }
        let sub = object.linkSubs(property).first ?? ""
        switch target.type {
        case "Sketcher::SketchObject":
            switch sub {
            case "H_Axis": return (placement.position, placement.xAxis)
            case "V_Axis": return (placement.position, placement.yAxis)
            case "N_Axis": return (placement.position, placement.zAxis)
            default:
                guard sub.hasPrefix("Axis"), let number = Int(sub.dropFirst(4)) else { return nil }
                let lines = FCStdObjects.geometry(of: target).filter(\.isConstruction).compactMap { piece -> (SIMD2<Double>, SIMD2<Double>)? in
                    if case let .line(from, to) = piece.shape { (from, to) } else { nil }
                }
                guard lines.indices.contains(number) else { return nil }
                let (from, to) = lines[number]
                guard simd_length(to - from) > 1e-12 else { return nil }
                return (
                    placement.place(SIMD3(from.x, from.y, 0)),
                    placement.rotation.act(SIMD3(to.x - from.x, to.y - from.y, 0))
                )
            }
        case "App::Line":
            // An origin axis lies along its own x.
            return (placement.position, placement.xAxis)
        case "App::Plane", "PartDesign::Plane", "PartDesign::Line":
            return (placement.position, placement.zAxis)
        default:
            return nil
        }
    }

    /// The gap before each of `count` copies after the first, where a
    /// pattern spacing its copies by Offset (Mode "Spacing") says they are
    /// not all `offset`: each its own in Spacings, or where that is -1, the
    /// next of SpacingPattern in turn where that has more than one, or
    /// Offset. Nil where they are all Offset. Spread over a length (Mode
    /// "Extent"), FreeCAD spaces them evenly whatever these say.
    private func spacings(_ object: FCStdObjects.Object, _ suffix: String, count: Int, offset: Double) -> [Double]? {
        guard (object.integer("Mode" + suffix) ?? 0) == 1, count > 1 else { return nil }
        func numbers(_ property: String) -> [Double] {
            object.listFile(property).flatMap { listFiles[$0] }.flatMap(FCStdObjects.numbers(in:)) ?? object.doubles(property)
        }
        let own = numbers("Spacings" + suffix), cycle = numbers("SpacingPattern" + suffix)
        let gaps = (0..<(count - 1)).map { index -> Double in
            if own.indices.contains(index), own[index] != -1 { return own[index] }
            return cycle.count > 1 ? cycle[index % cycle.count] : offset
        }
        return gaps.allSatisfy { abs($0 - offset) <= 1e-9 } ? nil : gaps
    }

    private func linearPattern(
        _ object: FCStdObjects.Object, target: UUID, sources: [UUID]
    ) throws -> (kind: Feature.Kind, caveats: [String]) {
        var caveats = [String]()
        /// One direction's row of copies, from the properties named with `suffix`.
        func run(_ suffix: String) -> Feature.LinearPattern.Run? {
            let count = object.integer("Occurrences" + suffix) ?? 1
            guard count > 1, let direction = line(object, "Direction" + suffix)?.direction else { return nil }
            let reversed = object.bool("Reversed" + suffix) ?? false
            // Mode 0 spreads the copies over Length; mode 1 puts Offset between them.
            let spacing = (object.integer("Mode" + suffix) ?? 0) == 1
                ? object.double("Offset" + suffix) ?? 10
                : (object.double("Length" + suffix) ?? 100) / Double(count - 1)
            var run = Feature.LinearPattern.Run(direction: reversed ? -direction : direction, spacing: spacing, count: count)
            run.spacings = spacings(object, suffix, count: count, offset: spacing)
            return run
        }
        var pattern = Feature.LinearPattern(target: target, sources: sources)
        pattern.isWholeSolid = sources.isEmpty
        let first = run(""), second = run("2")
        guard let leading = first ?? second else {
            throw KernelError("Its direction is not one this build reads, or it makes no copies.")
        }
        pattern.first = leading
        pattern.second = first == nil ? nil : second
        if (object.integer("Occurrences2") ?? 1) > 1, second == nil {
            caveats.append("Its second direction is not one this build reads; only the first is built.")
        }
        return (.linearPattern(pattern), caveats)
    }

    private mutating func polarPattern(
        _ object: FCStdObjects.Object, target: UUID, sources: [UUID]
    ) throws -> (kind: Feature.Kind, caveats: [String]) {
        let count = object.integer("Occurrences") ?? 1
        guard count > 1 else { throw KernelError("It makes no copies.") }
        var pattern = Feature.PolarPattern(target: target, sources: sources)
        pattern.isWholeSolid = sources.isEmpty
        let reversed = object.bool("Reversed") ?? false
        var modelLine: AxisLine?
        if let axis = line(object, "Axis") {
            pattern.origin = axis.origin
            pattern.axis = reversed ? -axis.direction : axis.direction
        } else if let found = try modelAxis(object, "Axis", on: target) {
            // A round face or an edge of the solid, which it then follows.
            pattern.axisReference = found.reference
            modelLine = found.line
        } else {
            throw KernelError("Its axis is not one this build reads.")
        }
        pattern.count = count
        // By the angle between its copies, FreeCAD's Spacing, or by the
        // whole of it: a full turn is shared among all the copies, and
        // anything less has a copy at each end.
        let step: Double
        if (object.integer("Mode") ?? 0) == 1 {
            step = object.double("Offset") ?? 90
        } else {
            let angle = object.double("Angle") ?? 360
            step = abs(angle - 360) < 1e-7 ? angle / Double(count) : angle / Double(count - 1)
        }
        pattern.angle = Feature.PolarPattern.angle(ofStep: step, count: count)
        pattern.angles = spacings(object, "", count: count, offset: step)
        if let modelLine {
            // Which way FreeCAD's runs along an edge is its curve's, which
            // its corners do not say: it is the way that turns the corners
            // of what is repeated onto corners of the shape FreeCAD stored.
            // Where both do, as round a whole turn, it is FreeCAD's Reversed.
            let turned = turnsForward(object, about: modelLine, by: pattern.angles?.first ?? step)
            pattern.isReversed = turned.map { !$0 } ?? reversed
            pattern.take(modelLine)
        }
        return (.polarPattern(pattern), [])
    }

    /// Whether `object`, a polar pattern, turns what it repeats `angle`
    /// degrees about `line` the way `line` points, by the right hand, rather
    /// than the other way: which of the two puts more of the corners of what
    /// it repeats, in the shapes FreeCAD stored, onto corners of the shape
    /// it stored for itself. Nil where neither does more.
    private func turnsForward(_ object: FCStdObjects.Object, about line: AxisLine, by angle: Double) -> Bool? {
        let made = corners(of: object.name)
        let repeated = object.links("Originals").flatMap { corners(of: $0) }
        guard !made.isEmpty, !repeated.isEmpty else { return nil }
        let slack = 1e-5 * max(1, made.map(simd_length).max() ?? 1)
        func landed(_ turn: Double) -> Int {
            let rotation = simd_quatd(angle: turn * .pi / 180, axis: line.direction)
            return repeated.count { corner in
                let moved = line.origin + rotation.act(corner - line.origin)
                return made.contains { simd_distance($0, moved) <= slack }
            }
        }
        let (forward, back) = (landed(angle), landed(-angle))
        return forward == back ? nil : forward > back
    }

    /// Every corner of the shape FreeCAD stored for the object `name`,
    /// where it is put; none where it stored none this build reads.
    private func corners(of name: String) -> [SIMD3<Double>] {
        guard let file = document.object(name)?.shapeFile, let data = shapeFiles[file],
              let text = String(data: data, encoding: .utf8) else { return [] }
        var found = [SIMD3<Double>]()
        while let corner = try? Kernel.brepElement(text, "Vertex\(found.count + 1)", placed: true).first {
            found.append(corner)
        }
        return found
    }

    /// What a pattern's `property` names where that is a round face or an
    /// edge of a solid ("Face3", "Edge7" of a feature) rather than a line:
    /// the face or edge of `target`'s solid, as built here, that lies where
    /// FreeCAD's does in the shape it stored, said by its names, and the
    /// line it gives. A straight edge is found by its ends, a round one by
    /// its ends lying on it, and a round face by its corners lying on its
    /// cylinder. Nil where it names no face or edge; throws where it names
    /// one not found, or not told from the rest by its names.
    private mutating func modelAxis(
        _ object: FCStdObjects.Object, _ property: String, on target: UUID
    ) throws -> (reference: Feature.PolarPattern.AxisReference, line: AxisLine)? {
        guard let owner = document.object(object.link(property)), let element = object.linkSubs(property).first,
              element.hasPrefix("Face") || element.hasPrefix("Edge") else { return nil }
        let points = try place(of: element, on: owner.name)
        guard !points.isEmpty else { throw KernelError("\(element) of \(owner.label) has no corners to find it by.") }
        let solid = try bench.solid(of: target, in: features)
        let topology = try Kernel.topology(solid)
        let landmarks = try Kernel.landmarks(solid)
        let slack = 1e-5 * max(1, points.map(simd_length).max() ?? 1)
        func near(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Bool { simd_distance(a, b) <= slack }
        var found = [(number: Int, line: AxisLine)]()
        if element.hasPrefix("Edge") {
            for (index, edge) in landmarks.edges.enumerated() {
                guard let line = edge.axisLine else { continue }
                switch edge {
                case let .line(from, to):
                    guard points.count == 2, (near(from, points[0]) && near(to, points[1])) || (near(from, points[1]) && near(to, points[0]))
                    else { continue }
                case let .circle(at, axis, radius, _):
                    let up = simd_normalize(axis)
                    guard points.allSatisfy({ abs(simd_distance($0, at) - radius) <= slack && abs(simd_dot($0 - at, up)) <= slack })
                    else { continue }
                case .other:
                    continue
                }
                found.append((index + 1, line))
            }
        } else {
            for (index, face) in landmarks.faces.enumerated() {
                guard case let .cylinder(at, axis, radius, _) = face, let line = face.axisLine else { continue }
                let up = simd_normalize(axis)
                guard points.allSatisfy({ point in
                    let apart = point - at
                    return abs(simd_length(apart - simd_dot(apart, up) * up) - radius) <= slack
                }) else { continue }
                found.append((index + 1, line))
            }
        }
        guard let first = found.first else {
            throw KernelError("\(element) of \(owner.label) is not where FreeCAD had it on the solid as it is built here, or it is not round")
        }
        guard found.allSatisfy({ $0.line.isSame(as: first.line) }) else {
            throw KernelError("\(element) of \(owner.label) could be any of \(found.count) here, about different axes")
        }
        let reference: Feature.PolarPattern.AxisReference
        if element.hasPrefix("Edge") {
            guard let edge = topology.edgeReference(first.number) else {
                throw KernelError("\(element) of \(owner.label) has no name here to be referred to by")
            }
            reference = .edge(edge)
        } else {
            guard let face = topology.reference(toFace: first.number) else {
                throw KernelError("\(element) of \(owner.label) has no name here to be referred to by")
            }
            reference = .face(face)
        }
        // Said by its names, it must come back to the same line, which is
        // then taken the way it comes back, as each build will take it.
        guard let back = try? reference.line(topology: topology, landmarks: landmarks, called: element),
              back.line.isSame(as: first.line) else {
            throw KernelError("\(element) of \(owner.label) cannot be told from other faces by its names here")
        }
        return (reference, back.line)
    }

    /// The plane a Mirrored reflects in, from its MirrorPlane: an axis of a
    /// sketch, which stands for the plane through it square to the sketch,
    /// or a plane of the origin or a datum plane.
    private func mirrorPlane(_ object: FCStdObjects.Object) -> (origin: SIMD3<Double>, normal: SIMD3<Double>)? {
        guard let target = document.object(object.link("MirrorPlane")), let placement = target.placement() else {
            return nil
        }
        let sub = object.linkSubs("MirrorPlane").first ?? ""
        switch target.type {
        case "Sketcher::SketchObject":
            switch sub {
            case "V_Axis": return (placement.position, placement.xAxis)
            case "H_Axis": return (placement.position, placement.yAxis)
            default:
                guard sub.hasPrefix("Axis"), let number = Int(sub.dropFirst(4)) else { return nil }
                let lines = FCStdObjects.geometry(of: target).filter(\.isConstruction).compactMap { piece -> (SIMD2<Double>, SIMD2<Double>)? in
                    if case let .line(from, to) = piece.shape { (from, to) } else { nil }
                }
                guard lines.indices.contains(number) else { return nil }
                let (from, to) = lines[number]
                let along = to - from
                guard simd_length(along) > 1e-12 else { return nil }
                return (
                    placement.place(SIMD3(from.x, from.y, 0)),
                    placement.rotation.act(SIMD3(-along.y, along.x, 0))
                )
            }
        case "App::Plane", "PartDesign::Plane":
            return (placement.position, placement.zAxis)
        default:
            return nil
        }
    }

    /// The line a revolution turns about, from its ReferenceAxis.
    private func axis(_ object: FCStdObjects.Object, sketch: FCStdObjects.Object) -> Feature.Revolve.Axis? {
        guard let target = document.object(object.link("ReferenceAxis")) else { return nil }
        let sub = object.linkSubs("ReferenceAxis").first ?? ""
        if target.name == sketch.name {
            switch sub {
            case "V_Axis": return .sketchY
            case "H_Axis": return .sketchX
            default:
                // "Axis2": the sketch's third construction line.
                guard sub.hasPrefix("Axis"), let number = Int(sub.dropFirst(4)) else { return nil }
                let lines = FCStdObjects.geometry(of: sketch).filter(\.isConstruction).compactMap { piece -> (SIMD2<Double>, SIMD2<Double>)? in
                    if case let .line(from, to) = piece.shape { (from, to) } else { nil }
                }
                guard lines.indices.contains(number), let plane = sketch.placement() else { return nil }
                let (from, to) = lines[number]
                return .line(
                    origin: plane.place(SIMD3(from.x, from.y, 0)),
                    direction: plane.rotation.act(SIMD3(to.x - from.x, to.y - from.y, 0))
                )
            }
        }
        guard let placement = target.placement() else { return nil }
        switch target.type {
        case "App::Line":
            // An origin axis lies along its own x.
            return .line(origin: placement.position, direction: placement.xAxis)
        case "PartDesign::Line":
            return .line(origin: placement.position, direction: placement.zAxis)
        default:
            return nil
        }
    }

    // MARK: Binders

    private static let binderTypes: Set<String> = ["PartDesign::ShapeBinder", "PartDesign::SubShapeBinder"]

    /// The placement of everything `name` is in, nearest last: where its
    /// containers put it in the document, bodies and parts alike.
    private mutating func wholePlacement(around name: String) -> Placement {
        var whole = Placement.identity
        for container in containers(of: name) {
            guard let placement = document.object(container)?.placement(), !placement.isIdentity else { continue }
            whole = placement.then(whole)
        }
        return whole
    }

    /// What a binder binds and where it puts it in its own body.
    private struct Binding {
        /// The object it binds.
        var source: String
        /// The elements of it named, if not the whole of it.
        var elements: [String]
        /// From the object's own container's coordinates to the binder's.
        var placement: Placement
    }

    private struct NotBound: Error {
        var message: String
    }

    /// What `object`, a ShapeBinder or a SubShapeBinder, binds, and where
    /// it puts it (see `binder`), or why that is not translated.
    private mutating func binding(of object: FCStdObjects.Object) -> Result<Binding, NotBound> {
        func fail(_ why: String) -> Result<Binding, NotBound> { .failure(NotBound(message: why)) }
        let isSub = object.type == "PartDesign::SubShapeBinder"
        // Each thing it binds: the object, the objects the way to it goes
        // through (outermost first, not counting it), and its elements.
        var bound = [(source: String, through: [String], elements: [String])]()
        if isSub {
            for link in object.xlinkSubs("Support") {
                if link.file != nil { return fail("It binds a shape in another file, which is not translated.") }
                for sub in link.subs {
                    // `Pad.Face6`, `Body.Sketch.`: the objects, then an
                    // element or nothing. A mapped element name (`;g3;…`)
                    // is said before the plain one, and is no object.
                    let parts = sub.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
                    let objects = [link.object] + parts.dropLast().filter { !$0.isEmpty && !$0.hasPrefix(";") }
                    let element = parts.count > 1 ? parts[parts.count - 1] : ""
                    bound.append((objects[objects.count - 1], Array(objects.dropLast()), element.isEmpty ? [] : [element]))
                }
            }
        } else {
            let elements = object.linkSubs("Support")
            for name in object.links("Support") { bound.append((name, [], elements)) }
        }
        let sources = Set(bound.map(\.source))
        guard let name = sources.first else { return fail("It binds nothing.") }
        guard sources.count == 1, Set(bound.map(\.through)).count == 1 else {
            return fail("It binds \(sources.count) shapes; a binder here refers to one.")
        }
        let placement: Placement
        if isSub {
            if object.bool("Relative") == false {
                return fail("It is not Relative, so it does not bring what it binds to where it is; only a Relative binder is translated.")
            }
            if abs(object.double("Offset") ?? 0) > 1e-9 {
                return fail("It offsets what it binds by \((object.double("Offset") ?? 0).formatted()) mm, which is not translated.")
            }
            var through = Placement.identity
            for outer in bound[0].through {
                through = through.then(document.object(outer)?.placement() ?? .identity)
            }
            placement = (object.placement() ?? .identity).then(wholePlacement(around: object.name).inverse).then(through)
        } else if object.bool("TraceSupport") == true {
            placement = wholePlacement(around: object.name).inverse.then(wholePlacement(around: name))
        } else {
            placement = .identity
        }
        return .success(Binding(source: name, elements: bound.flatMap(\.elements), placement: placement))
    }

    /// PartDesign's ShapeBinder and SubShapeBinder: geometry of another
    /// object brought into a body, as the binder here of what that object
    /// became (`bind(Sketch, by = [0, -40, 0])`), which follows it.
    ///
    /// What is brought in is said in the coordinates it is drawn in where
    /// it is, and stands in the binder's: a ShapeBinder takes those numbers
    /// as they are, unless it traces its support (TraceSupport), when it
    /// takes the shape from where it stands in the document to the same
    /// place in its own body; a SubShapeBinder, Relative as it is unless
    /// told otherwise, takes it from where the objects on the way to it put
    /// it to the same place in its body, and then moves it by its own
    /// Placement. Each object here is in its container's coordinates as
    /// FreeCAD's is, so that is the binder's placement.
    ///
    /// A binder of a solid is measured, the whole solid, against the shape
    /// FreeCAD stored; one of a sketch, or of faces of a solid, which
    /// holds the whole solid here, is held to what is made from it. One of
    /// some of a sketch's edges, of more than one object, offset, not
    /// Relative, or of a shape in another file stands as its stored shape.
    private mutating func binder(_ object: FCStdObjects.Object) -> UUID? {
        func pass(_ why: String) -> UUID? {
            note(object, .skipped(why))
            return nil
        }
        let binding: Binding
        switch self.binding(of: object) {
        case let .success(found): binding = found
        case let .failure(why): return pass(why.message)
        }
        let (name, elements, placement) = (binding.source, binding.elements, binding.placement)
        let label = document.object(name)?.label ?? name
        if document.object(name)?.type == "Part::Helix" {
            return pass("It binds \(label), a Part helix: a curve, which is no solid here; a pipe along it in Frenet mode comes across as a helix.")
        }
        guard let source = feature(for: name) else { return pass("What it binds, \(label), was not translated.") }
        let isSketch = Feature.Binder.sketch(source, lookup: { id in features.first { $0.id == id } }) != nil
        if isSketch {
            guard elements.isEmpty else {
                return pass("It binds \(elements.joined(separator: ", ")) of \(label) and not the whole sketch; a binder here binds a whole sketch.")
            }
            return add(object, .binder(Feature.Binder(source: source, placement: placement)))
        }
        guard (try? bench.solid(of: source, in: features)) != nil else {
            return pass("What it binds, \(label), is neither a sketch nor a solid here.")
        }
        let made = add(object, .binder(Feature.Binder(source: source, placement: placement)))
        // Faces of a solid are held to the features that go up to them.
        guard elements.isEmpty else { return made }
        if let why = held(made, .whole, as: object, "Bound here") {
            undo([made], object)
            return pass(why)
        }
        return made
    }

    /// The binder of a sketch that `object` sweeps as its Profile, where it
    /// sweeps one: what that became here.
    private mutating func boundProfile(of object: FCStdObjects.Object) -> UUID? {
        guard let name = object.link("Profile"), object.linkSubs("Profile").isEmpty,
              let binder = document.object(name), Self.binderTypes.contains(binder.type),
              let id = feature(for: name), features.first(where: { $0.id == id })?.isBinder == true,
              Feature.Binder.sketch(id, lookup: { id in features.first { $0.id == id } }) != nil
        else { return nil }
        return id
    }

    /// The binder `owner` became here, where it is one of a solid: what a
    /// face of it is looked for on.
    private mutating func boundSolid(_ owner: FCStdObjects.Object) -> Feature? {
        guard Self.binderTypes.contains(owner.type), let id = feature(for: owner.name),
              let made = features.first(where: { $0.id == id }), made.isBinder,
              Feature.Binder.sketch(id, lookup: { id in features.first { $0.id == id } }) == nil
        else { return nil }
        return made
    }

    /// FreeCAD's `element` of `owner`, a binder, on the binder's solid as
    /// built here: said first by the name every face of that solid carries
    /// after the binder, which is what tells it is looked for there.
    private mutating func boundFace(_ element: String, of owner: FCStdObjects.Object, binder: Feature) throws -> FaceReference {
        let solid = try bench.solid(of: binder.id, in: features)
        let found = try face(element, of: owner, on: solid)
        let tag = "\(binder.name).\(Feature.Binder.face)"
        guard found.names.contains(tag) else {
            throw KernelError("\(element) of \(owner.label) does not carry its binder's name here")
        }
        let reference = FaceReference(names: [tag] + found.names.filter { $0 != tag }, disambiguator: found.disambiguator)
        let topology = try Kernel.topology(solid)
        guard topology.resolve(reference).numbers == topology.resolve(found).numbers else {
            throw KernelError("\(element) of \(owner.label) cannot be told from other faces by its names here")
        }
        return reference
    }

    // MARK: Part

    private mutating func boolean(
        _ object: FCStdObjects.Object, _ operation: BooleanOperation, _ names: [String?]
    ) -> UUID? {
        var solids = [UUID]()
        for name in names {
            guard let solid = feature(for: name) else {
                note(object, .skipped("One of its shapes, \(name ?? "a missing link"), was not translated."))
                return nil
            }
            solids.append(solid)
        }
        guard solids.count >= 2 else {
            note(object, .skipped("It has fewer than two shapes."))
            return nil
        }
        let made = add(object, .boolean(Feature.Boolean(
            operation: operation, target: solids[0], tools: Array(solids.dropFirst())
        )))
        return moved(object, made)
    }

    /// A Part feature's own Placement moves its result.
    private mutating func moved(_ object: FCStdObjects.Object, _ feature: UUID) -> UUID {
        guard let placement = object.placement(), !placement.isIdentity else { return feature }
        var move = Feature(
            name: object.name + "_placed",
            kind: .move(Feature.Move(target: feature, placement: placement))
        )
        labels[move.id] = object.label
        move.color = colors[object.name]
        move.opacity = opacities[object.name]
        features.append(move)
        return move.id
    }

    private mutating func partExtrusion(_ object: FCStdObjects.Object) -> UUID? {
        guard let sketch = feature(for: object.link("Base")),
              let profile = features.first(where: { $0.id == sketch }),
              case let .sketch(drawn) = profile.kind
        else {
            note(object, .skipped("It extrudes something other than a sketch or a Draft shape; only those are translated."))
            return nil
        }
        let normal = drawn.plane.zAxis
        var direction = normal
        // DirMode: Custom, Edge, Normal.
        if (object.integer("DirMode") ?? 0) == 0, let custom = object.vector("Dir"), simd_length(custom) > 1e-12 {
            direction = custom
        }
        let along = simd_dot(simd_normalize(direction), normal)
        guard abs(abs(along) - 1) < 1e-6 else {
            note(object, .skipped("It extrudes at an angle to its sketch, which is not translated."))
            return nil
        }
        var extrude = Feature.Extrude(sketch: sketch)
        let forward = object.double("LengthFwd") ?? 0
        extrude.extent = .length(forward > 1e-12 ? forward : simd_length(direction))
        extrude.lengthBehind = object.double("LengthRev") ?? 0
        extrude.isSymmetric = object.bool("Symmetric") ?? false
        extrude.isReversed = ((object.bool("Reversed") ?? false) != (along < 0))
        var caveats = [String]()
        if object.bool("Solid") == false, document.object(object.link("Base"))?.type == "Sketcher::SketchObject" {
            caveats.append("FreeCAD made a shell of it (Solid is off); a solid is built here.")
        }
        if abs(object.double("TaperAngle") ?? 0) > 1e-9 {
            caveats.append("Its taper is not translated; the sides are straight.")
        }
        return moved(object, add(object, .extrude(extrude), caveats: caveats))
    }
}

/// The spreadsheets of a FreeCAD document as Calcium: each named cell a
/// definition, under the name its alias gives it.
private final class SheetValues {
    struct Named {
        var alias: String
        var address: String
        var content: String
        /// What it is called among the values.
        var name: String
    }

    let sheets: [FCStdObjects.Object]
    /// Each sheet's named cells, by the sheet's name, in the file's order.
    private(set) var named: [String: [Named]] = [:]
    /// Each cell's definition, by its name, once it is said.
    private(set) var said: [String: String] = [:]
    /// Why a cell is not among the values, by its name.
    private(set) var failed: [String: String] = [:]
    private var underway = Set<String>()

    init(_ document: FCStdObjects) {
        sheets = document.objects.filter { $0.type == "Spreadsheet::Sheet" }
        let cells = sheets.map { sheet in FCStdObjects.cells(of: sheet).filter { $0.alias != nil } }
        // An alias that Calcium has a meaning for already (h is an hour, m a
        // meter) is given its sheet's name before it; so is one a sheet
        // before this has.
        let aliases = Array(Set(cells.flatMap { $0.compactMap(\.alias) })).sorted()
        var probe = DocumentContents(features: [])
        probe.values = aliases.map { "\($0) = 1" }.joined(separator: "\n")
        let free = Set((probe.valueReport().scopes[.document]?.names ?? [])
            .filter { $0.shadows == nil && $0.error == nil }.map(\.name))
        var taken = Set<String>()
        for (sheet, cells) in zip(sheets, cells) {
            let title = sheet.label.filter { $0.isLetter || $0.isNumber || $0 == " " }
                .trimmingCharacters(in: .whitespaces)
            let before = (title.first?.isLetter ?? false) ? title : "sheet " + title
            for cell in cells {
                guard let alias = cell.alias else { continue }
                var name = alias
                if !free.contains(alias) || taken.contains(name) { name = "\(before) \(alias)" }
                var count = 1
                while taken.contains(name) {
                    count += 1
                    name = "\(before) \(alias) \(count)"
                }
                taken.insert(name)
                named[sheet.name, default: []].append(
                    Named(alias: alias, address: cell.address, content: cell.content, name: name)
                )
            }
        }
    }

    /// The translator for an expression written in `sheet`, or on some
    /// other object when nil.
    func expression(in sheet: FCStdObjects.Object?) -> FCStdExpression {
        FCStdExpression(
            reference: { [unowned self] words, isLabel in try self.name(of: words, isLabel: isLabel, in: sheet) },
            isBare: { [unowned self] text in
                var contents = DocumentContents(features: [])
                contents.values = self.text
                guard (try? contents.entry(text, unit: "deg")) != nil else { return nil }
                return (try? contents.entry(text, unit: "mm")) != nil
            }
        )
    }

    private static func isAddress(_ word: String) -> Bool {
        let letters = word.prefix { $0.isLetter && $0.isUppercase && $0.isASCII }
        let digits = word.dropFirst(letters.count)
        return (1...2).contains(letters.count) && !digits.isEmpty && digits.allSatisfy { $0.isNumber && $0.isASCII }
    }

    /// What a reference names among the values, with its cell said first.
    private func name(of words: [String], isLabel: Bool, in sheet: FCStdObjects.Object?) throws -> String {
        let written = (isLabel ? "<<\(words[0])>>" : words[0]) + words.dropFirst().map { "." + $0 }.joined()
        var home = sheet
        var word = words[0]
        if words.count == 2 {
            home = (isLabel ? nil : sheets.first { $0.name == words[0] }) ?? sheets.first { $0.label == words[0] }
            word = words[1]
            guard home != nil else {
                throw FCStdExpression.Failure(why: "\(written) is not a spreadsheet's value")
            }
        } else if words.count != 1 || isLabel || sheet == nil {
            throw FCStdExpression.Failure(why: "\(written) is not a spreadsheet's value")
        }
        guard let home, let cell = named[home.name]?.first(where: { $0.alias == word || $0.address == word }) else {
            throw FCStdExpression.Failure(why: Self.isAddress(word)
                ? "\(written) is a cell with no name"
                : "\(written) is not a spreadsheet's value")
        }
        say(cell, in: home)
        if let why = failed[cell.name] {
            throw FCStdExpression.Failure(why: "it follows \(cell.alias), which is not among the values (\(why))")
        }
        return cell.name
    }

    /// Says one cell in Calcium, or why it cannot be.
    private func say(_ cell: Named, in sheet: FCStdObjects.Object) {
        guard said[cell.name] == nil, failed[cell.name] == nil else { return }
        guard underway.insert(cell.name).inserted else {
            failed[cell.name] = "it follows itself"
            return
        }
        defer { underway.remove(cell.name) }
        var content = cell.content.trimmingCharacters(in: .whitespaces)
        if content.hasPrefix("'") {
            failed[cell.name] = "it is text"
            return
        }
        let isExpression = content.hasPrefix("=")
        if isExpression { content = String(content.dropFirst()) }
        do {
            let text = try expression(in: sheet).calcium(content)
            if failed[cell.name] == nil { said[cell.name] = text }
        } catch let failure as FCStdExpression.Failure {
            failed[cell.name] = isExpression ? failure.why : "it is text"
        } catch {
            failed[cell.name] = error.localizedDescription
        }
    }

    /// The values as they stand: a heading for each sheet, and its cells
    /// under it.
    var text: String {
        var text = ""
        for sheet in sheets {
            let cells = (named[sheet.name] ?? []).filter { said[$0.name] != nil }
            guard !cells.isEmpty else { continue }
            let width = cells.map(\.name.count).max() ?? 0
            text += (text.isEmpty ? "" : "\n") + "# \(sheet.label)\n\n"
            for cell in cells {
                text += "    " + cell.name.padding(toLength: width, withPad: " ", startingAt: 0)
                    + " = " + (said[cell.name] ?? "") + "\n"
            }
        }
        return text
    }

    /// Says every cell, takes out those that come to nothing here, and
    /// returns the values' text.
    func settle() -> String {
        for sheet in sheets {
            for cell in named[sheet.name] ?? [] { say(cell, in: sheet) }
        }
        // A cell whose calculation Calcium does not work out is of no use
        // to what follows it, and neither is what follows that.
        for _ in 0..<8 {
            var contents = DocumentContents(features: [])
            contents.values = text
            guard !contents.values.isEmpty else { break }
            let names = contents.valueReport().scopes[.document]?.names ?? []
            var gone = false
            for name in said.keys.sorted() {
                let found = names.first { $0.name == name }
                var why: String?
                if let error = found?.error {
                    why = error.hasSuffix(".") ? String(error.dropLast()) : error
                } else if found == nil || !["mm", "deg", "mm^2", "mm^3", "kg", "s"].contains(where: {
                    (try? contents.entry(name, unit: $0)) != nil
                }) {
                    why = "it does not come to a number here"
                }
                guard let why else { continue }
                said[name] = nil
                failed[name] = why
                gone = true
            }
            if !gone { break }
        }
        return text
    }
}

extension SolidTopology {
    /// The corner at `point`, where there is one.
    fileprivate func corner(at point: SIMD3<Double>, within slack: Double = 1e-5) -> Vertex? {
        vertices.min { simd_distance($0.at, point) < simd_distance($1.at, point) }
            .flatMap { simd_distance($0.at, point) <= slack ? $0 : nil }
    }

    /// The number of the edge that runs from the corner at `a` to the one
    /// at `b`: the one edge between two faces that both meet at both.
    fileprivate func edge(from a: SIMD3<Double>, to b: SIMD3<Double>) -> Int? {
        guard let first = corner(at: a), let second = corner(at: b) else { return nil }
        let both = Set(first.faces).intersection(second.faces)
        let between = edges.indices.filter { index in
            let faces = edges[index].faces
            return faces.count == 2 && faces[0] != faces[1] && both.isSuperset(of: faces)
        }
        return between.count == 1 ? between[0] + 1 : nil
    }

    /// The number of the one face that has a corner at each of `points`
    /// that is a corner here at all, of which there must be three.
    fileprivate func face(through points: [SIMD3<Double>]) -> Int? {
        let found = points.compactMap { corner(at: $0) }
        guard found.count >= 3, var faces = found.first.map({ Set($0.faces) }) else { return nil }
        for corner in found.dropFirst() { faces.formIntersection(corner.faces) }
        return faces.count == 1 ? faces.first : nil
    }
}

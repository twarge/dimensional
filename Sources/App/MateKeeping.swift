// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import simd
import SwiftUI

// Keeping what a thing was lined up with when it was let go. The snaps of
// the moment (Snapping.swift) are offered in a small card where the thing
// was dropped; Return keeps the ticked ones as mates (Mate.swift), in one
// step, and anything else lets the card go and leaves the thing where it
// is, held by nothing. See docs/design/assembly.md, "Keeping".

/// What a thing was lined up with when it was let go, offered to be kept.
struct MateOffer {
    struct Item: Identifiable {
        var id = UUID()
        /// "Touching Base", "In line with Base".
        var words: String
        /// The mate that would keep it; nil where it cannot be kept.
        var mate: Feature.Mate?
        /// Why it cannot.
        var why: String?
        var isTicked: Bool
    }

    /// What was dropped, and what it is called.
    var thing: Thing
    var label: String
    /// What it was lined up with first, by name.
    var onto: String
    /// The part its mates would be in.
    var scope: UUID?
    var items: [Item]
    /// Where it was dropped, in the document: where the card is shown.
    var at: SIMD3<Double>
    /// The history it is of, once the window has said what the drop made
    /// it: the offer goes when the history is changed by anything else.
    var contents: DocumentContents?

    /// What keeping it is called, as a step.
    var action: String { "Mate \(label) to \(onto)" }

    /// The mates ticked, added to `contents` in the part they are of.
    /// Returns what was added.
    @discardableResult
    func add(to contents: inout DocumentContents) -> [UUID] {
        var made = [UUID]()
        // The first mate of a part: its first thing is anchored, so that
        // what is mated has something that stays put to go to.
        if items.contains(where: { $0.isTicked && $0.mate != nil }) { contents.anchorFirst(in: scope) }
        for item in items where item.isTicked {
            guard let mate = item.mate else { continue }
            let feature = contents.add(.mate(mate), named: mate.kind.title)
            contents.features[contents.features.count - 1].container = scope
            made.append(feature.id)
        }
        return made
    }
}

extension DocumentSession {
    /// What a landmark is, said by name so that it can be found again: a
    /// face, an edge or a corner of the solid drawn at the press, or an
    /// origin plane or axis. Nil for what has no name to be found by.
    private func mateReference(_ landmark: Landmark, of hold: ThingHold) -> Feature.Mate.Reference? {
        if landmark.isDatum {
            return landmark.origin.map { Feature.Mate.Reference(.origin($0), of: landmark.owner) }
        }
        guard let source = hold.sources[landmark.part], let topology = source.topology else { return nil }
        // Shown by an instance, it is that showing of it.
        var through = [UUID]()
        if let shown = hold.shownBy[landmark.part], shown != source.feature, hold.base.feature(shown)?.isInstance == true {
            through = [shown]
        }
        switch (landmark.element, landmark.shape) {
        case let (.face(number)?, _):
            return topology.reference(toFace: number).map { Feature.Mate.Reference(.face($0), through: through) }
        case let (.edge(number)?, _):
            return topology.edgeReference(number).map { Feature.Mate.Reference(.edge($0), through: through) }
        case let (nil, .point(at)):
            // A corner, found where the solid was built.
            let built = (source.placement ?? .identity).inverse.place(at)
            guard let number = topology.vertex(at: built, within: 1e-6),
                  let corner = topology.reference(toVertex: number) else { return nil }
            return Feature.Mate.Reference(.vertex(corner), through: through)
        default:
            return nil
        }
    }

    /// The offer to keep what `hold` is lined up with: each snap in words,
    /// with the mate that would keep it, or why it cannot be kept.
    func mateOffer(for hold: ThingHold) -> MateOffer? {
        guard !hold.snaps.isEmpty else { return nil }
        let scopeLabel = hold.scope.flatMap { hold.base.feature($0)?.label }
        var items = [MateOffer.Item]()
        var onto: String?
        for snap in hold.snaps {
            // What it is lined up with, by name.
            let target = hold.owners[snap.fixed.part].map { Thing.body($0) }
            var name: String
            if snap.fixed.isDatum {
                name = snap.fixed.owner.flatMap { hold.base.feature($0) }.map { "\($0.bodyName ?? $0.label)\u{2019}s origin" }
                    ?? "the origin"
            } else {
                name = hold.shownBy[snap.fixed.part].flatMap { hold.known.thing(holding: $0, in: hold.scope) }
                    .map { hold.known.label(of: $0) }
                    ?? hold.shownBy[snap.fixed.part].flatMap { hold.base.feature($0)?.label } ?? "it"
            }
            if name.isEmpty { name = "it" }
            let words = switch snap.kind {
            case .touching: "Touching \(name)"
            case .flush: snap.isFlipped ? "Against \(name)" : "Level with \(name)"
            case .coaxial: "In line with \(name)"
            case .point: "Corner on \(name)"
            case .square: "Square to \(name)"
            }
            var item = MateOffer.Item(words: words, isTicked: false)
            if !snap.fixed.isDatum, target == nil {
                // What is outside the part being worked in is no thing of it.
                item.why = "\(name) is outside \(scopeLabel ?? "this part"): lined up once."
            } else if let held = mateReference(snap.moving, of: hold), let to = mateReference(snap.fixed, of: hold) {
                item.mate = snap.mate(held: held, target: to)
                item.isTicked = true
                if onto == nil { onto = snap.fixed.isDatum && snap.fixed.owner == nil ? (scopeLabel ?? "the Origin") : name }
            } else {
                item.why = "It has no name to be kept by: lined up once."
            }
            // Each said once.
            if !items.contains(where: { $0.words == item.words && ($0.mate == nil) == (item.mate == nil) }) {
                items.append(item)
            } else if let mate = item.mate, let same = items.firstIndex(where: { $0.words == item.words && $0.mate != nil }) {
                // Two of a kind to the same thing, a side and another side:
                // both are kept, the second said by number.
                var again = item
                again.words = "\(item.words) (\(items.count(where: { $0.words.hasPrefix(item.words) }) + 1))"
                again.mate = mate
                _ = same
                items.append(again)
            }
        }
        return MateOffer(
            thing: hold.thing, label: hold.label, onto: onto ?? "it", scope: hold.scope, items: items,
            at: hold.delta.place(hold.grip)
        )
    }

    /// Return with an offer up: what is ticked is kept, as one step. True
    /// when there was an offer.
    func keepOffer() -> Bool {
        guard let offer = mateOffer else { return false }
        mateOffer = nil
        guard offer.items.contains(where: { $0.isTicked && $0.mate != nil }) else { return true }
        var made = [UUID]()
        adoptsNewFeatures = false
        commit?(offer.action) { contents in made = offer.add(to: &contents) }
        adoptsNewFeatures = true
        if !made.isEmpty {
            let names = made.count == 1 ? "1 mate" : "\(made.count) mates"
            status = "\(offer.label) is held to \(offer.onto) by \(names)."
        }
        return true
    }

    /// The document was changed: an offer of some other history goes.
    func followOffer(to contents: DocumentContents) {
        guard let offer = mateOffer else { return }
        if offer.contents == nil {
            mateOffer?.contents = contents
        } else if offer.contents != contents {
            mateOffer = nil
        }
    }
}

/// The card that offers to keep what a thing was lined up with.
struct MateOfferCard: View {
    var offer: MateOffer
    var session: DocumentSession
    var viewpoint: Viewpoint
    var model: DimensionalModel

    var body: some View {
        GeometryReader { geometry in
            let projection = viewpoint.screenProjection(in: geometry.size, model: model)
            if let seen = projection.project(SIMD3<Float>(offer.at)) {
                card
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .offset(
                        x: min(max(CGFloat(seen.x) + 16, 8), max(geometry.size.width - 250, 8)),
                        y: min(max(CGFloat(seen.y) + 16, 8), max(geometry.size.height - 150, 8))
                    )
            }
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("\(offer.label) on \(offer.onto)")
                .font(.system(size: 12, weight: .semibold, design: .rounded))
            ForEach(Array(offer.items.enumerated()), id: \.element.id) { index, item in
                if item.mate != nil {
                    Toggle(item.words, isOn: Binding(
                        get: { session.mateOffer?.items[safe: index]?.isTicked ?? false },
                        set: { ticked in
                            guard session.mateOffer?.items.indices.contains(index) == true else { return }
                            session.mateOffer?.items[index].isTicked = ticked
                        }
                    ))
                    #if os(macOS)
                    .toggleStyle(.checkbox)
                    #endif
                    .font(.system(size: 12))
                } else {
                    Text(item.why ?? item.words)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack {
                Spacer()
                Button("Keep \u{23CE}") { _ = session.keepOffer() }
                    .controlSize(.small)
                    .disabled(!offer.items.contains { $0.isTicked && $0.mate != nil })
                    .help("Keep what is ticked as mates (Return). Escape leaves it where it is, held by nothing.")
            }
        }
        .padding(10)
        .frame(width: 230, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.regularMaterial))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(HandleColor.swiftUI(HandleColor.lit), lineWidth: 1.5)
        )
        .shadow(color: .black.opacity(0.18), radius: 8, y: 2)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Keep what \(offer.label) is lined up with")
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

// MARK: A mate picked

// A mate picked, in the sidebar's Constraints row or anywhere else, lights
// what it holds by on both of the things it holds together: a face or an
// edge as one picked is lit, a corner as a dot, a datum as a datum picked
// is, and an origin plane, axis or point as one picked in the list is.

/// What the mates picked hold by, as the canvas lights it.
struct MateLighting {
    /// Faces and edges, on the solids drawn.
    var elements = Set<DimensionalSubElement>()
    /// Datums, by their part numbers.
    var parts = Set<Int>()
    /// Corners, where they stand in the document.
    var corners = [SIMD3<Double>]()
    /// Origin planes, axes and points, each lit.
    var origins = [OriginMark]()
}

extension DocumentSession {
    /// What the mates picked hold by, on the model as it is drawn now:
    /// nothing while no mate is picked.
    func mateLighting(in contents: DocumentContents) -> MateLighting {
        var lit = MateLighting()
        let mates = selection.sorted { $0.uuidString < $1.uuidString }.compactMap { id in
            contents.feature(id).flatMap { feature in feature.mate.map { (id: id, mate: $0) } }
        }
        guard !mates.isEmpty else { return lit }
        // A face of a solid is looked for on the solids drawn as
        // themselves, and one of what an instance shows on what it shows.
        let shown = Set(evaluation.shownParts.values.joined())
        let own = evaluation.partSources.keys.filter { !shown.contains($0) }
        let partOf = contents.partOf
        for (id, mate) in mates {
            for reference in mate.references {
                switch reference.what {
                case .face, .edge, .vertex:
                    let parts = reference.through.first.map { evaluation.shownParts[$0] ?? [] } ?? own
                    for part in parts {
                        guard let source = evaluation.partSources[part], let topology = source.topology else { continue }
                        switch reference.what {
                        case let .face(face):
                            for number in topology.resolve(face).numbers {
                                lit.elements.insert(DimensionalSubElement(objectID: part, element: .face(number)))
                            }
                        case let .edge(edge):
                            for number in topology.resolve(edge).numbers {
                                lit.elements.insert(DimensionalSubElement(objectID: part, element: .edge(number)))
                            }
                        case let .vertex(vertex):
                            for number in topology.resolve(vertex).numbers {
                                guard let at = topology.place(ofVertex: number) else { continue }
                                lit.corners.append(source.placement?.place(at) ?? at)
                            }
                        case .datum, .origin:
                            break
                        }
                    }
                case let .datum(datum):
                    lit.parts.formUnion(evaluation.partIDs(of: datum))
                case let .origin(origin):
                    // The named thing's, or that of the part the mate is in.
                    let frame = (reference.of ?? partOf[id]).map(contents.originFrame(of:)) ?? .identity
                    lit.origins.append(OriginMark(frame: frame, origin: origin, isLit: true))
                }
            }
        }
        return lit
    }

    /// Whether a mate is among what is picked.
    func picksMate(in contents: DocumentContents) -> Bool {
        selection.contains { contents.feature($0)?.isMate == true }
    }
}

/// The corners and the origin planes, axes and points the mates picked
/// hold by, lit over the canvas; their faces, edges and datums are lit on
/// the canvas itself.
struct MateMarks: View {
    var lighting: MateLighting
    var viewpoint: Viewpoint
    var model: DimensionalModel

    var body: some View {
        ZStack {
            if !lighting.origins.isEmpty {
                OriginMarks(marks: lighting.origins, viewpoint: viewpoint, model: model)
            }
            if !lighting.corners.isEmpty {
                GeometryReader { geometry in
                    let projection = viewpoint.screenProjection(in: geometry.size, model: model)
                    let accent = HandleColor.swiftUI(HandleColor.lit)
                    Canvas { context, _ in
                        for corner in lighting.corners {
                            guard let seen = projection.project(SIMD3<Float>(corner)) else { continue }
                            let dot = Path(ellipseIn: CGRect(x: CGFloat(seen.x) - 5, y: CGFloat(seen.y) - 5, width: 10, height: 10))
                            context.fill(dot, with: .color(accent))
                            context.stroke(dot, with: .color(.white), lineWidth: 1.5)
                        }
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

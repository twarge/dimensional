// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import SwiftUI

/// A body or a part drawn alone on the canvas, or several of them and
/// nothing else, everything else left out of it, until the mode is left,
/// when the view goes back to where it was. Nothing else changes: what is
/// isolated is picked, moved, edited and built on as ever, and the sidebar
/// lists the whole document. Isolating hides nothing in the document, so
/// nothing of it is saved or undone.
struct Isolation {
    /// One of the things drawn: a part, or a body by its first feature.
    struct Target: Hashable {
        var id: UUID
        var isPart: Bool

        /// The features whose solids are drawn: for a part, everything in
        /// it and in the parts in it; for a body, its features and what is
        /// in it (`DocumentContents.bodyMembership`). Empty when the part
        /// or body is gone, as when it was deleted while isolated.
        func features(in contents: DocumentContents) -> Set<UUID> {
            if isPart {
                guard contents.feature(id) != nil else { return [] }
                let partOf = contents.partOf
                var found: Set<UUID> = [id]
                for feature in contents.features {
                    // Out through the parts it is in; a ring of parts is in none.
                    var container = partOf[feature.id]
                    var steps = 0
                    while let outer = container, steps < 64 {
                        if outer == id {
                            found.insert(feature.id)
                            break
                        }
                        container = partOf[outer]
                        steps += 1
                    }
                }
                return found
            }
            let membership = contents.bodyMembership
            return Set(contents.features.lazy.filter { membership[$0.id] == self.id }.map(\.id))
        }

        /// What it is called.
        func label(in contents: DocumentContents) -> String? {
            if !isPart, let body = contents.bodies.first(where: { $0.base == id }), body.isShown {
                return body.label
            }
            return contents.feature(id)?.label
        }
    }

    /// What is drawn, in the document's order: one thing, or several
    /// picked together.
    var targets: [Target]
    /// The view as it was when the mode began, to go back to.
    var returnTo: Viewpoint

    /// The features whose solids are drawn: those of each thing isolated.
    func features(in contents: DocumentContents) -> Set<UUID> {
        targets.reduce(into: Set<UUID>()) { $0.formUnion($1.features(in: contents)) }
    }

    /// What it is called, for the bar that says the view is isolated: the
    /// one thing by name, two by both names, and more by the first and how
    /// many go with it.
    func label(in contents: DocumentContents) -> String {
        let names = targets.compactMap { $0.label(in: contents) }
        switch names.count {
        case 0: return "Isolated"
        case 1: return names[0]
        case 2: return "\(names[0]) and \(names[1])"
        default: return "\(names[0]) and \(names.count - 1) Others"
        }
    }
}

extension DocumentSession {
    /// The body or part a feature would isolate: a part as itself, and
    /// anything else as the body it is in. Nil for what is drawn in no
    /// body, such as a study.
    func isolatable(_ id: UUID, in contents: DocumentContents) -> (id: UUID, isPart: Bool)? {
        guard let feature = contents.feature(id) else { return nil }
        if feature.isPart { return (id, true) }
        guard let base = contents.bodyMembership[id] else { return nil }
        return (base, false)
    }

    /// The bodies and parts a selection would isolate: each thing picked as
    /// above, once each and in the document's order. Nil when nothing is
    /// picked, or anything picked is drawn in no body.
    func isolatable(_ ids: Set<UUID>, in contents: DocumentContents) -> [Isolation.Target]? {
        guard !ids.isEmpty else { return nil }
        var found = Set<Isolation.Target>()
        for id in ids {
            guard let (target, isPart) = isolatable(id, in: contents) else { return nil }
            found.insert(Isolation.Target(id: target, isPart: isPart))
        }
        let order = Dictionary(contents.features.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        return found.sorted { (order[$0.id] ?? .max) < (order[$1.id] ?? .max) }
    }

    /// Draws the body or part `id` is in alone, and frames it. Isolating
    /// another while one is keeps the view to go back to that the first
    /// left.
    func isolate(_ id: UUID, in contents: DocumentContents) {
        isolate([id], in: contents)
    }

    /// The same for several things picked together: their bodies and parts
    /// are drawn, nothing else, and framed together.
    func isolate(_ ids: Set<UUID>, in contents: DocumentContents) {
        guard let targets = isolatable(ids, in: contents) else { return }
        let returnTo = isolation?.returnTo ?? viewGoal ?? viewpoint
        isolation = Isolation(targets: targets, returnTo: returnTo)
        let bounds = canvasModel.bounds
        guard !bounds.isEmpty else { return }
        var goal = viewGoal ?? viewpoint
        goal.fit(bounds)
        glide(to: goal)
    }

    /// Draws everything again, and goes back to the view there was before.
    func endIsolation() {
        guard let isolation else { return }
        self.isolation = nil
        glide(to: isolation.returnTo)
    }

    /// `model` with only what is isolated in it, while something is.
    func isolating(_ model: DimensionalModel) -> DimensionalModel {
        guard let isolation else {
            isolatedModel = nil
            return model
        }
        if let kept = isolatedModel, kept.of == model.id, kept.targets == isolation.targets { return kept.model }
        let features = isolation.features(in: built)
        // Gone, as when deleted: everything is drawn, and the bar is still
        // there to leave by.
        guard !features.isEmpty else { return model }
        let shown = Set(features.flatMap { evaluation.partIDs(of: $0) })
        var made = model.hiding(Set(model.parts.lazy.map(\.id).filter { !shown.contains($0) }))
        // Not a warning: it is what isolating is.
        made.warnings = model.warnings
        isolatedModel = (model.id, isolation.targets, made)
        return made
    }
}

/// The bar over the canvas while a body or part is isolated: what it is,
/// and the way out, back to the view there was.
struct IsolationBar: View {
    var label: String
    var exit: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "scope")
                .foregroundStyle(.secondary)
            Text("Isolated: \(label)")
                .lineLimit(1)
            Button("Exit", action: exit)
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .help("Show everything again, from where the view was")
                .accessibilityIdentifier("isolation.exit")
        }
        .font(.callout)
        .padding(.leading, 12)
        .padding(.trailing, 6)
        .padding(.vertical, 5)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(.separator))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Isolated: \(label)")
    }
}

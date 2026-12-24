// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import SwiftUI

// The part being worked in, seen and changed. What a drag on a solid moves
// depends on it (BodyDrag.swift), so while it is not the whole document a
// crumb at the top of the canvas names it and the parts it is in, then the
// body made active in it and the sketch open: where the work is. A click on
// any of them but the last goes out to there, and so does Escape with
// nothing else in hand, a piece at a time; a click on the last, once it is
// the last — click, pause, click — types over its name, as a row's in the
// sidebar is. A secondary click on a solid lists the parts it is in, to
// work in one. See docs/design/assembly.md.

/// The parts a solid on the canvas is in, asked for by a secondary click.
struct ScopeMenuRequest: Equatable {
    /// From the outermost in.
    var parts: [UUID]
    /// Where on the canvas it was asked for.
    var at: CGPoint
}

/// One name of the crumb after the document's: a part, the body made
/// active in the part worked in, or the sketch open.
struct ScopeStep: Identifiable, Equatable {
    enum Kind: Equatable {
        case part, body, sketch
    }

    /// The part's or the sketch's own, or the first feature of the body,
    /// which has none of its own.
    var id: UUID
    var kind: Kind
    var label: String
    /// What its row in the list is drawn with.
    var symbol: Symbol

    /// What its name is when it has none, as its row has it.
    var placeholder: String {
        switch kind {
        case .part: "Part"
        case .body: "Body"
        case .sketch: "Sketch"
        }
    }
}

extension DocumentSession {
    /// Where the work is, from the outermost in, for the crumb: each part
    /// down to the one worked in, the body made active in it, and the
    /// sketch open. Empty when there is nothing but the whole document.
    func scopeSteps(in contents: DocumentContents) -> [ScopeStep] {
        var steps = scopePath(in: contents).map { ScopeStep(id: $0.id, kind: .part, label: $0.label, symbol: $0.symbolName) }
        // By the name it now has: one renamed while it is open is the
        // document's to say.
        let sketch = editing.map { open in
            let feature = contents.feature(open.featureID)
            return ScopeStep(
                id: open.featureID, kind: .sketch, label: feature?.label ?? open.label, symbol: feature?.symbolName ?? .sketch
            )
        }
        // Not before a sketch that is in another body.
        if let body = crumbBody(in: contents),
           sketch.flatMap({ contents.bodyMembership[$0.id] }).map({ $0 == body.base }) ?? true {
            steps.append(ScopeStep(id: body.base, kind: .body, label: body.label, symbol: .body))
        }
        if let sketch { steps.append(sketch) }
        return steps
    }

    /// The body the crumb names: the one made active — by a double-click
    /// on its row, its Make Active, or editing what is in it — while it is
    /// still the active one, has a row of its own in the list, and is in
    /// the part worked in. The body that is active only by being the last
    /// is not named: nothing went into it.
    func crumbBody(in contents: DocumentContents) -> FeatureBody? {
        guard let chosenBody, activeBody(in: contents) == chosenBody,
              let body = contents.body(containing: chosenBody), body.isShown,
              contents.partOf[chosenBody] == scope(in: contents) else { return nil }
        return body
    }

    /// Out to a piece of the crumb, or to the whole document for nil: the
    /// sketch open is left as Exit Sketching leaves it, and then the body
    /// is the active one, or the part is worked in with no body active;
    /// and what the piece names is picked (`pick`).
    func goOut(to step: ScopeStep?, in contents: DocumentContents) {
        if step?.kind != .sketch, editing != nil { exitSketch() }
        switch step?.kind {
        case .part: makeActive(part: step?.id)
        case .body: if let id = step?.id { makeActive(body: id) }
        case .sketch: break
        case nil: makeActive(part: nil)
        }
        pick(step, in: contents)
    }

    /// Picks what a piece of the crumb names, as a click on its row in the
    /// list picks it: a part or a sketch itself, and a body as its row
    /// does, its last feature picked as the body. For the document, what
    /// was picked is let go of, as Deselect All does.
    func pick(_ step: ScopeStep?, in contents: DocumentContents) {
        guard let step else {
            selection = []
            subSelection = []
            letGoOfOrigins()
            return
        }
        let id = step.kind == .body ? contents.body(containing: step.id)?.tip ?? step.id : step.id
        selection = [id]
        bodySelection = step.kind == .body ? [id] : []
    }

    /// Whether what a piece of the crumb names is what is picked, alone,
    /// as `pick` picks it.
    func isPicked(_ step: ScopeStep, in contents: DocumentContents) -> Bool {
        guard step.kind == .body else { return selection == [step.id] && bodySelection.isEmpty }
        guard let tip = contents.body(containing: step.id)?.tip else { return false }
        return selection == [tip] && bodySelection == [tip]
    }

    /// The part being worked in and the parts it is in, from the outermost
    /// in. Empty when the whole document is.
    func scopePath(in contents: DocumentContents) -> [Feature] {
        guard let scope = scope(in: contents) else { return [] }
        let partOf = contents.partOf
        var path = [Feature]()
        var at: UUID? = scope
        while let id = at, let part = contents.feature(id), !path.contains(where: { $0.id == id }) {
            path.insert(part, at: 0)
            at = partOf[id]
        }
        return path
    }

    /// Out of the body the crumb names, to the part it is in; or out of
    /// the part being worked in, to the one it is in or to the document. A
    /// piece of the crumb at a time. False when the whole document already
    /// is, with no body named.
    @discardableResult
    func leaveScope(in contents: DocumentContents) -> Bool {
        let scope = scope(in: contents)
        if crumbBody(in: contents) != nil {
            makeActive(part: scope)
            return true
        }
        guard let scope else { return false }
        makeActive(part: contents.partOf[scope])
        return true
    }

    /// The parts the solid drawn as `part` is in, from the outermost in:
    /// what it could be worked in.
    func parts(holdingPart part: Int, in contents: DocumentContents) -> [UUID] {
        guard let owner = evaluation.featureIDs[part] else { return [] }
        let partOf = contents.partOf
        var found = [UUID]()
        var at = partOf[owner]
        while let id = at, !found.contains(id) {
            found.insert(id, at: 0)
            at = partOf[id]
        }
        return found
    }

    /// A secondary click on the canvas: over a solid that is in a part, or
    /// with a part being worked in, the menu of where to work. True when it
    /// put one up.
    func scopeSecondaryClick(at point: CGPoint, in size: CGSize, contents: DocumentContents) -> Bool {
        scopeMenu = nil
        guard editing == nil, !hasTool, planePick == nil else { return false }
        let ray = viewpoint.ray(through: point, in: size, model: model)
        let parts = model.firstFace(hitBy: ray).map { parts(holdingPart: $0.partID, in: contents) } ?? []
        guard !parts.isEmpty || scope(in: contents) != nil else { return false }
        scopeMenu = ScopeMenuRequest(parts: parts, at: point)
        return true
    }
}

/// Where the work is, named at the top of the canvas: the document, then
/// each part down to the one worked in, the body made active in it and the
/// sketch open. A click on any but the last goes out to it and picks what
/// it names; on the last, it picks what that names, and on the last once
/// that has been picked for longer than a double click takes — click,
/// pause, click — it types over its name, as a row's in the sidebar is.
/// Return keeps what is typed; Escape, or nothing typed, leaves the name as
/// it was. The document's own name is the file's, which is renamed in the
/// window's title, as any document's is; a click on it goes out to all of
/// the document, with nothing picked. Each piece has before its name the
/// symbol its row in the list has, the document a page, as faint or as
/// plain as the name, and kept whole when names are cut short. Under a
/// finger no name is: a crumb too wide for its place scrolls
/// (`ScrollsAcross`).
struct ScopeCrumb: View {
    var document: String
    var steps: [ScopeStep]
    /// The piece whose name is being typed over, by its id: the session's
    /// (`renamingCrumb`), so that it can be asked for from outside.
    @Binding var renaming: UUID?
    /// The piece whose thing is what is picked, alone, if one is.
    var picked: UUID?
    /// Out to a piece, or to the whole document for nil, picking it.
    var goOut: (ScopeStep?) -> Void
    /// Picks what a piece names.
    var pick: (ScopeStep) -> Void = { _ in }
    /// Gives a piece the name typed; nil where no name can be changed.
    var rename: ((ScopeStep, String) -> Void)?
    @Environment(\.colorScheme) private var scheme
    /// Since when the last piece has been the last and picked.
    @State private var readySince = Date.distantPast

    /// As wide as the crumb goes: past it, the names between the document's
    /// and the last two give way first, then the document's, or where it
    /// scrolls, it does.
    static let widest: CGFloat = 560
    /// The document's piece's: a page, the system's, as the app has none of
    /// its own for a document.
    static let documentSymbol: Symbol = "doc"
    /// Whether it scrolls, its names whole, where there is no room for it.
    #if os(macOS)
    private static let scrolls = false
    #else
    private static let scrolls = true
    #endif

    var body: some View {
        let palette = CanvasPalette(scheme)
        HStack(spacing: 4) {
            Button { goOut(nil) } label: {
                HStack(spacing: 3) {
                    icon(Self.documentSymbol)
                    Text(document)
                        .lineLimit(1)
                        .fixedSize(horizontal: Self.scrolls, vertical: false)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .layoutPriority(1)
            .help("Work in the whole document")
            .accessibilityHint("Works in the whole document.")
            ForEach(Array(steps.enumerated()), id: \.element.id) { index, step in
                Image(systemName: "chevron.compact.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
                piece(step, isLast: index == steps.count - 1, palette: palette)
                    // The last two stay whole longest, the one typed over
                    // longer still.
                    .layoutPriority(renaming == step.id ? 4 : index == steps.count - 1 ? 3 : index == steps.count - 2 ? 2 : 0)
            }
        }
        .font(.system(size: 12))
        .textFieldStyle(.plain)
        .foregroundStyle(palette.ink)
        #if os(macOS)
        .modifier(AtMost(width: Self.widest))
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        #else
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .modifier(ScrollsAcross(widest: Self.widest, at: steps.map(\.id)))
        #endif
        .background(
            Capsule(style: .continuous).fill(palette.card)
                .shadow(color: palette.tileShadow, radius: 3, y: 1)
        )
        .overlay(Capsule(style: .continuous).stroke(palette.cardEdge))
        .help("What a drag on a solid moves is what is in \(steps.last { $0.kind == .part }?.label ?? document). Esc goes out a step.")
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Working in \(steps.last?.label ?? document)")
        .onChange(of: steps.last.flatMap { $0.id == picked ? $0.id : nil }, initial: true) { was, now in
            // Counted from when it became the last and picked: so all
            // along, it is ready.
            if now != was { readySince = .now }
        }
        .onChange(of: steps.map(\.id)) { _, now in
            // A piece gone is no longer typed over.
            if let renaming, !now.contains(renaming) { self.renaming = nil }
        }
    }

    /// One piece after the document's, its symbol and its name: the last
    /// said plainly, those before it fainter, to go out to. A click on the
    /// symbol is one on the name, but for the second of click, pause, click,
    /// as on an icon in the Finder.
    private func piece(_ step: ScopeStep, isLast: Bool, palette: CanvasPalette) -> some View {
        HStack(spacing: 3) {
            icon(step.symbol)
                .contentShape(Rectangle())
                .onTapGesture { clicked(step, isLast: isLast, onName: false) }
                .help(!isLast ? outHelp(step) : picked != step.id ? "Select \(step.label)" : step.label)
            name(step, isLast: isLast, palette: palette)
        }
        .foregroundStyle(isLast || renaming == step.id ? HierarchicalShapeStyle.primary : .secondary)
        // Reached by Tab with keyboard navigation on, as the document's
        // piece is, and pressed by Space or Return; not while its name is
        // typed over, which has the keys then.
        .focusable(renaming != step.id, interactions: .activate)
        .onKeyPress(keys: [.space, .return]) { _ in
            // The name's field has them while it is typed over: Return
            // keeps the name, and a space is a space in it.
            guard renaming != step.id else { return .ignored }
            press(step, isLast: isLast)
            return .handled
        }
    }

    /// Pressed, by the keys or by VoiceOver: what a click does, with no
    /// double click to wait out.
    private func press(_ step: ScopeStep, isLast: Bool) {
        if !isLast {
            goOut(step)
        } else if picked != step.id {
            pick(step)
        } else if rename != nil {
            renaming = step.id
        }
    }

    /// A piece's symbol, small, before its name. Not cut short: an image's
    /// size is its own, so in a crumb too wide the names give way around it.
    private func icon(_ symbol: Symbol) -> some View {
        Image(symbol: symbol)
            .font(.system(size: 12, weight: .medium))
            .symbolRenderingMode(.hierarchical)
            .accessibilityHidden(true)
    }

    private func name(_ step: ScopeStep, isLast: Bool, palette: CanvasPalette) -> some View {
        let isTyped = renaming == step.id
        return RowName(
            label: step.label, placeholder: step.placeholder, isActive: isLast,
            requested: isTyped, ended: { if renaming == step.id { renaming = nil } },
            rename: rename.map { rename in { rename(step, $0) } },
            clicked: { clicked(step, isLast: isLast) }
        )
        // Typed over, as wide as what is typed, and marked as a field.
        .fixedSize(horizontal: isTyped || Self.scrolls, vertical: false)
        .frame(minWidth: isTyped ? 60 : nil, alignment: .leading)
        .padding(.horizontal, isTyped ? 3 : 0)
        .background {
            if isTyped {
                RoundedRectangle(cornerRadius: 4, style: .continuous).fill(palette.well)
                    .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).stroke(Color.accentColor, lineWidth: 1.5))
                    .padding(.vertical, -2)
            }
        }
        .help(!isLast ? outHelp(step) : picked != step.id ? "Select \(step.label)" : rename == nil ? step.label : "Click to rename \(step.label)")
        // Pressed, what a click does, with no double click to wait out.
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { press(step, isLast: isLast) }
        .accessibilityAction(named: "Rename") { if rename != nil { renaming = step.id } }
    }

    private func outHelp(_ step: ScopeStep) -> String {
        switch step.kind {
        case .part: "Work in \(step.label)"
        case .body: "Leave the sketch for \(step.label)"
        case .sketch: step.label
        }
    }

    private func clicked(_ step: ScopeStep, isLast: Bool, onName: Bool = true) {
        switch Self.click(isLast: isLast, isPicked: picked == step.id, canRename: onName && rename != nil, readySince: readySince) {
        case .goOut: goOut(step)
        case .pick: pick(step)
        case .rename: renaming = step.id
        case .nothing: break
        }
    }

    enum Click: Equatable {
        case goOut, pick, rename, nothing
    }

    /// What a click on a piece does: on one before the last it goes out to
    /// it, picking it; on the last, not picked, it picks it; and on the last
    /// and picked it is the second click of click, pause, click, and types
    /// over its name — unless it came so soon after the piece became the
    /// last and picked that the two were one double click.
    @MainActor
    static func click(isLast: Bool, isPicked: Bool, canRename: Bool, readySince: Date, at now: Date = .now) -> Click {
        guard isLast else { return .goOut }
        guard isPicked else { return .pick }
        return canRename && now.timeIntervalSince(readySince) > doubleClickInterval ? .rename : .nothing
    }
}

#if !os(macOS)
/// The crumb where a finger is to reach it: as wide as it is while there is
/// room, and past that scrolled sideways, fading at an end that goes on. It
/// stands at its last piece, where the work is, and goes there again as
/// that changes; a drag brings back the pieces before it.
private struct ScrollsAcross: ViewModifier {
    var widest: CGFloat
    /// The pieces it has.
    var at: [UUID]
    @State private var width: CGFloat = 0
    @State private var position = ScrollPosition(edge: .trailing)
    @State private var goesOn = Ends()

    /// The ends past which there is more of it.
    private struct Ends: Equatable {
        var leading = false
        var trailing = false
    }

    /// How far above and below what is drawn a finger still has it.
    private static let reach: CGFloat = 8
    private static let fade: CGFloat = 28

    func body(content: Content) -> some View {
        ScrollView(.horizontal) {
            content
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
                .padding(.vertical, Self.reach)
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .defaultScrollAnchor(.trailing)
        .scrollPosition($position)
        .onScrollGeometryChange(for: Ends.self) { place in
            Ends(
                leading: place.visibleRect.minX > 1,
                trailing: place.visibleRect.maxX < place.contentSize.width - 1
            )
        } action: { _, now in
            withAnimation(.easeOut(duration: 0.15)) { goesOn = now }
        }
        .onChange(of: at) { withAnimation { position.scrollTo(edge: .trailing) } }
        .mask {
            HStack(spacing: 0) {
                LinearGradient(colors: [.black.opacity(goesOn.leading ? 0 : 1), .black], startPoint: .leading, endPoint: .trailing)
                    .frame(width: Self.fade)
                Color.black
                LinearGradient(colors: [.black, .black.opacity(goesOn.trailing ? 0 : 1)], startPoint: .leading, endPoint: .trailing)
                    .frame(width: Self.fade)
            }
        }
        .frame(maxWidth: min(width, widest))
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, -Self.reach)
    }
}
#endif

#if os(macOS)
/// No wider than `width`, and no wider than what it holds: a frame with a
/// greatest width would stretch to it.
private struct AtMost: ViewModifier {
    var width: CGFloat

    func body(content: Content) -> some View {
        Narrowed(width: width) { content }
    }

    private struct Narrowed: Layout {
        var width: CGFloat

        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            guard let held = subviews.first else { return .zero }
            return held.sizeThatFits(ProposedViewSize(width: min(proposal.width ?? width, width), height: proposal.height))
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: bounds.height))
        }
    }
}
#endif

/// What a secondary click on a solid offers: each part it is in, to work
/// in, and the whole document when a part is being worked in.
struct ScopeMenu: View {
    var parts: [Feature]
    var active: UUID?
    var work: (UUID?) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(parts) { part in
                row("Work in \(part.label)", symbol: .part, isOn: part.id == active) { work(part.id) }
            }
            if active != nil {
                if !parts.isEmpty { Divider().padding(.vertical, 2) }
                row("Work in the Whole Document", symbol: "square.dashed", isOn: false) { work(nil) }
            }
        }
        .font(.system(size: 12))
        .padding(6)
        .frame(minWidth: 200, alignment: .leading)
    }

    private func row(_ title: String, symbol: Symbol, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Label(title, symbol: symbol)
                Spacer(minLength: 12)
                if isOn {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .semibold))
                        .accessibilityLabel("Being worked in")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

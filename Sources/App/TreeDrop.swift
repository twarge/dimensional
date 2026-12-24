// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import SwiftUI
import UniformTypeIdentifiers

// Rows of the sidebar's tree dragged about in it.
//
// The list is one drop target, not a target a row. Where the pointer is
// says where what is dragged would go: just before a row, just after it,
// or into it, and a line or a ring is drawn there (`TreeDropMark`). A drop
// between two rows lands on neither of them, and the list being asked for
// all of it is what lets it be taken for the place between them.
//
// Not every place can be had (TreeMoving.swift), so each place the pointer
// could mean is tried, the likeliest first, and the first the document
// allows is the one shown and taken: the bottom edge of the last row of a
// part means after that row, in the part, or else after the part.

extension UTType {
    /// Rows of a document's tree being dragged, which only the window they
    /// were dragged from can take: what they are is kept there (`TreeDrag`).
    nonisolated static let treeRows = UTType(exportedAs: "com.twarge.app.dimensional.rows")
}

/// The rows being dragged, kept from when the drag begins: a drop is asked
/// at every move of the pointer whether it would be taken, and what a drag
/// carries can only be read once it is let go of.
@MainActor
enum TreeDrag {
    /// The rows, and the document they are of.
    static var current: (session: ObjectIdentifier, rows: [String])?

    /// The rows `info` is dragging, if they are of `session`'s document.
    static func rows(of info: DropInfo, in session: DocumentSession) -> [String]? {
        guard info.hasItemsConforming(to: [.treeRows]), let current, current.session == ObjectIdentifier(session) else { return nil }
        return current.rows
    }

    /// What a drag of `rows` carries.
    static func provider(_ rows: [String], of session: DocumentSession) -> NSItemProvider {
        current = (ObjectIdentifier(session), rows)
        let provider = NSItemProvider()
        let data = Data(rows.joined(separator: "\n").utf8)
        provider.registerDataRepresentation(forTypeIdentifier: UTType.treeRows.identifier, visibility: .ownProcess) { done in
            done(data, nil)
            return nil
        }
        return provider
    }

    /// What the list takes: rows, and what the window takes anywhere, a
    /// file or text (`Dropped`).
    static let dropTypes: [UTType] = {
        var types = [UTType.treeRows, .fileURL, .utf8PlainText, .plainText]
        for type in Dropped.importedContentTypes() where !types.contains(type) { types.append(type) }
        return types
    }()
}

extension NSItemProvider {
    /// What it carries, as the window takes it; nil where it is neither a
    /// file nor text.
    @MainActor
    func dropped() async -> Dropped? {
        await withCheckedContinuation { continuation in
            _ = loadTransferable(type: Dropped.self) { result in
                continuation.resume(returning: try? result.get())
            }
        }
    }
}

/// A row of the tree as a drop sees it.
struct TreeDropRow {
    var id: String
    var depth: Int
    /// Where it is in the window; nil for one scrolled out of sight.
    var frame: CGRect?
    /// Whether something can be let go of beside it: a feature's row or a
    /// body's, and not an origin's, a row of values or a mate's.
    var isTarget: Bool
    /// A part or a body, which things go into.
    var takesInto: Bool
}

/// The line or the ring that shows where what is dragged would go.
@MainActor @Observable
final class TreeDropMark {
    enum Shape: Equatable {
        /// Between two rows, from where the row's name would start.
        case line(y: CGFloat, from: CGFloat, to: CGFloat)
        /// Round a row: into it.
        case ring(CGRect)
    }

    /// In the window, from its top left, as the rows' places are; and
    /// where the list is in it, which the mark is drawn over.
    var shape: Shape?
    var origin = CGPoint.zero

    #if DEBUG
    /// The last one shown, for the window probes: a drop takes it away.
    @ObservationIgnored var last: Shape?
    #endif

    func show(_ shape: Shape?, over origin: CGPoint = .zero) {
        if self.shape != shape { self.shape = shape }
        if shape != nil, self.origin != origin { self.origin = origin }
        #if DEBUG
        if let shape { last = shape }
        #endif
    }
}

struct TreeDropMarkView: View {
    var mark: TreeDropMark

    var body: some View {
        if let shape = mark.shape {
            let origin = mark.origin
            ZStack(alignment: .topLeading) {
                Color.clear
                switch shape {
                case let .line(y, from, to):
                    // A ring at its start, as the Finder's has.
                    Path { path in
                        path.addEllipse(in: CGRect(x: from - origin.x, y: y - origin.y - 3, width: 6, height: 6))
                        path.move(to: CGPoint(x: from - origin.x + 6, y: y - origin.y))
                        path.addLine(to: CGPoint(x: to - origin.x, y: y - origin.y))
                    }
                    .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                case let .ring(frame):
                    RoundedRectangle(cornerRadius: 5)
                        .strokeBorder(Color.accentColor, lineWidth: 2)
                        .frame(width: frame.width + 8, height: frame.height + 6)
                        .offset(x: frame.minX - origin.x - 4, y: frame.minY - origin.y - 3)
                }
            }
            .clipped()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

/// Where the pointer could mean, over the rows of a tree.
enum TreeDropPlan {
    struct Candidate: Equatable {
        var spot: TreeSpot
        var mark: TreeDropMark.Shape?
    }

    /// The places a drop at `point` could mean, the likeliest first.
    /// `rows` are all the rows shown, in order; `indent` is how far in
    /// each level is set, and `lead` how far in a row's name starts.
    static func candidates(at point: CGPoint, among rows: [TreeDropRow], indent: CGFloat, lead: CGFloat) -> [Candidate] {
        let targets = rows.indices.filter { rows[$0].isTarget }
        let laid = targets.filter { rows[$0].frame != nil }
        guard let first = laid.first, let last = laid.last, let top = rows[first].frame, let bottom = rows[last].frame else {
            return [Candidate(spot: .into(nil), mark: nil)]
        }
        /// The row a row is under.
        func parent(_ index: Int) -> Int? {
            rows[..<index].lastIndex { $0.depth < rows[index].depth }
        }
        /// A line between two rows, as far in as a row `depth` deep:
        /// midway between two that are next to each other, and otherwise
        /// (rows that take nothing lie between them, or one is out of
        /// sight) just clear of the one the pointer is by.
        func line(below upper: Int?, above lower: Int?, depth: Int, byUpper: Bool) -> TreeDropMark.Shape? {
            let over = upper.flatMap { rows[$0].frame }, under = lower.flatMap { rows[$0].frame }
            guard let frame = (byUpper ? over ?? under : under ?? over) else { return nil }
            let y: CGFloat = if let over, let under, under.minY >= over.maxY, under.minY - over.maxY < over.height {
                (over.maxY + under.minY) / 2
            } else if frame == over {
                frame.maxY + 3
            } else {
                frame.minY - 3
            }
            return .line(y: y, from: frame.minX + CGFloat(depth) * indent + lead, to: frame.maxX)
        }
        /// What the gap between two rows could mean: after the upper one,
        /// or after whatever it is the last row of; before the lower one.
        func gap(_ upper: Int?, _ lower: Int?, prefersUpper: Bool) -> [Candidate] {
            let floor = lower.map { rows[$0].depth } ?? 0
            var above = [Candidate](), below = [Candidate]()
            if let upper {
                let isFirstUnder = lower.map { rows[$0].depth > rows[upper].depth } ?? false
                if !isFirstUnder {
                    var at: Int? = upper
                    while let row = at, rows[row].depth >= floor {
                        if rows[row].isTarget {
                            above.append(Candidate(
                                spot: .after(rows[row].id), mark: line(below: upper, above: lower, depth: rows[row].depth, byUpper: prefersUpper)
                            ))
                        }
                        at = parent(row)
                    }
                }
            }
            if let lower {
                below.append(Candidate(
                    spot: .before(rows[lower].id), mark: line(below: upper, above: lower, depth: rows[lower].depth, byUpper: prefersUpper)
                ))
            }
            var found = prefersUpper ? above + below : below + above
            // Under an open row, where it cannot go first into it, it can
            // go after all of it: the line is as far in as the row is.
            if let upper, let lower, rows[lower].depth > rows[upper].depth, rows[upper].isTarget {
                found.append(Candidate(
                    spot: .after(rows[upper].id), mark: line(below: upper, above: lower, depth: rows[upper].depth, byUpper: prefersUpper)
                ))
            }
            // Where it can be put beside none of them, it can still go
            // into what they are in, or what that is in; and at the top of
            // the tree or under the last row, out of every part.
            let beside = lower ?? upper
            var holder = beside.flatMap(parent)
            let isAtTop = holder == nil
            while let row = holder {
                found.append(Candidate(spot: .into(rows[row].id), mark: rows[row].frame.map { .ring($0) }))
                holder = parent(row)
            }
            if isAtTop || lower == nil {
                found.append(Candidate(spot: .into(nil), mark: line(below: upper, above: lower, depth: 0, byUpper: prefersUpper)))
            }
            return found
        }
        /// The row before or after another that things are let go of beside.
        /// One out of sight, scrolled away, is still the row before or after.
        func target(before index: Int) -> Int? { targets.last { $0 < index } }
        func target(after index: Int) -> Int? { targets.first { $0 > index } }

        if point.y < top.minY { return gap(target(before: first), first, prefersUpper: false) }
        if point.y > bottom.maxY { return gap(last, target(after: last), prefersUpper: true) }
        // The row the pointer is over, or the two it is between.
        var over = last
        for index in laid {
            guard let frame = rows[index].frame else { continue }
            if point.y <= frame.maxY {
                over = index
                break
            }
        }
        guard let frame = rows[over].frame else { return [] }
        if point.y < frame.minY {
            let upper = target(before: over)
            let middle = upper.flatMap { rows[$0].frame }.map { ($0.maxY + frame.minY) / 2 }
            return gap(upper, over, prefersUpper: middle.map { point.y < $0 } ?? false)
        }
        let part = (point.y - frame.minY) / max(frame.height, 1)
        let edge: CGFloat = rows[over].takesInto ? 0.3 : 0.5
        let isUpperHalf = part < 0.5
        let beside = isUpperHalf
            ? gap(target(before: over), over, prefersUpper: false) : gap(over, target(after: over), prefersUpper: true)
        if rows[over].takesInto, part >= edge, part <= 1 - edge {
            return [Candidate(spot: .into(rows[over].id), mark: .ring(frame))] + beside
        }
        return beside
    }

    /// The row at `point`, if it is right on one.
    static func row(at point: CGPoint, among rows: [TreeDropRow]) -> TreeDropRow? {
        rows.first { row in
            guard let frame = row.frame else { return false }
            return point.y >= frame.minY - 2 && point.y <= frame.maxY + 2
        }
    }
}

#if os(macOS)
typealias TreePlaceBase = NSView
#else
typealias TreePlaceBase = UIView
#endif

/// A view behind a row of the tree, or behind the list, that is asked
/// where it is when something is dragged over the list. SwiftUI tells a
/// row where it is in the window only when its own layout changes, and
/// not when the table it is in scrolls it or moves it, so the row's view
/// is asked, at the time.
final class TreePlaceView: TreePlaceBase {
    /// The row it is behind; nil behind the list.
    var row: String?

    #if os(macOS)
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    #endif

    /// Where it is in its window, from the window's top left.
    var place: CGRect? {
        guard let window else { return nil }
        #if os(macOS)
        let frame = convert(bounds, to: nil)
        return CGRect(x: frame.minX, y: window.frame.height - frame.maxY, width: frame.width, height: frame.height)
        #else
        return convert(bounds, to: nil)
        #endif
    }
}

/// Puts a `TreePlaceView` behind a row (`row`) or the list (nil).
struct TreePlace {
    var row: String?
    var state: TreeDropState

    @MainActor
    fileprivate func make() -> TreePlaceView {
        let view = TreePlaceView()
        view.row = row
        #if !os(macOS)
        view.isUserInteractionEnabled = false
        #endif
        state.note(view)
        return view
    }
}

#if os(macOS)
extension TreePlace: NSViewRepresentable {
    func makeNSView(context: Context) -> TreePlaceView { make() }
    func updateNSView(_ view: TreePlaceView, context: Context) { view.row = row }
}
#else
extension TreePlace: UIViewRepresentable {
    func makeUIView(context: Context) -> TreePlaceView { make() }
    func updateUIView(_ view: TreePlaceView, context: Context) { view.row = row }
}
#endif

/// What the list knows of a drag while it is over it: where its rows are,
/// and which places have been asked about already. A place is asked of the
/// document by putting the rows there (`placing`), which is work, and the
/// pointer asks again at every move.
@MainActor
final class TreeDropState {
    let mark = TreeDropMark()
    private let places = NSHashTable<TreePlaceView>.weakObjects()

    func note(_ view: TreePlaceView) { places.add(view) }

    /// Scrolls the list while what is dragged is held by its top or its
    /// bottom edge, the faster the nearer the edge, so that a row can be
    /// taken to one that is out of sight. A drag tells the list where it
    /// is again and again while it is held still, which keeps this going.
    func scroll(under point: CGPoint, in room: CGRect) {
        #if os(macOS)
        let reach: CGFloat = 26
        let push = point.y < room.minY + reach ? point.y - (room.minY + reach)
            : point.y > room.maxY - reach ? point.y - (room.maxY - reach) : 0
        guard push != 0,
              let scroller = places.allObjects.lazy.compactMap({ $0.row == nil ? nil : $0.enclosingScrollView }).first,
              let document = scroller.documentView
        else { return }
        let clip = scroller.contentView
        let insets = scroller.contentInsets
        let low = -insets.top, high = max(document.frame.height - clip.bounds.height + insets.bottom, low)
        var origin = clip.bounds.origin
        let step = max(min(push / 2, 14), -14)
        origin.y = min(max(origin.y + (document.isFlipped ? step : -step), low), high)
        guard origin != clip.bounds.origin else { return }
        clip.scroll(to: origin)
        scroller.reflectScrolledClipView(clip)
        #endif
    }

    /// Where the list is and where each row in sight is, now, in the
    /// window from its top left. Nil with no list in a window.
    func laid() -> (room: CGRect, frames: [String: CGRect])? {
        var room: CGRect?
        var frames = [String: CGRect]()
        for view in places.allObjects {
            guard let place = view.place else { continue }
            if let row = view.row { frames[row] = place } else { room = place }
        }
        guard let room else { return nil }
        return (room, frames.filter { $0.value.intersects(room) })
    }
    #if DEBUG
    /// The list's, for the window probes, which let rows go by where they are.
    static weak var shown: TreeDropState?
    #endif
    /// Whether rows can go to a place, for the drag that is over the list.
    private var asked = [TreeSpot: Bool]()
    private var askedOf: [String] = []

    /// Whether `rows` of `contents` can go to `spot`.
    func allows(_ rows: [String], at spot: TreeSpot, in contents: DocumentContents) -> Bool {
        if askedOf != rows {
            askedOf = rows
            asked = [:]
        }
        if let known = asked[spot] { return known }
        let can = contents.placing(rows, at: spot) != nil
        asked[spot] = can
        return can
    }

    /// The drag is over, or the document is another.
    func forget() {
        asked = [:]
        askedOf = []
        mark.show(nil)
    }
}

/// The list's answer to what is dragged over it and let go of on it: its
/// own rows, which go where they are let go of; a material from the
/// Materials sidebar, which goes to the solid whose row it is let go of
/// on; and files, which come into the document wherever they land.
struct TreeDropDelegate: DropDelegate {
    var session: DocumentSession
    var state: TreeDropState
    /// The document as it stands, and the rows of its tree as they are shown.
    var contents: () -> DocumentContents
    var rows: () -> [TreeDropRow]
    /// The solid a row is of, which a material can be given to.
    var solid: (String) -> UUID?
    var rearrange: ([String], TreeSpot) -> Void
    var setMaterial: (PartMaterial, UUID) -> Void
    var dropFiles: ([URL]) -> Bool
    /// How far in each level of the tree is set, and a row's name starts.
    var indent: CGFloat = 14
    var lead: CGFloat = 16

    /// The rows with where each is, and where the pointer is among them.
    @MainActor
    private func laid(_ info: DropInfo) -> (rows: [TreeDropRow], point: CGPoint, origin: CGPoint)? {
        guard var (room, frames) = state.laid() else { return nil }
        // Held by the list's edge, the list is scrolled, and the rows
        // are then where that leaves them.
        let held = CGPoint(x: info.location.x + room.minX, y: info.location.y + room.minY)
        if info.hasItemsConforming(to: [.treeRows]) {
            state.scroll(under: held, in: room)
            if let scrolled = state.laid() { (room, frames) = scrolled }
        }
        var rows = rows()
        for index in rows.indices { rows[index].frame = frames[rows[index].id] }
        return (rows, CGPoint(x: info.location.x + room.minX, y: info.location.y + room.minY), room.origin)
    }

    /// Where the rows dragged would go, let go of here: the first place
    /// the pointer could mean that the document allows.
    @MainActor
    private func place(_ dragged: [String], _ info: DropInfo) -> (found: TreeDropPlan.Candidate, origin: CGPoint)? {
        guard let (rows, point, origin) = laid(info) else { return nil }
        let contents = contents()
        let found = TreeDropPlan.candidates(at: point, among: rows, indent: indent, lead: lead).first { candidate in
            state.allows(dragged, at: candidate.spot, in: contents)
        }
        return found.map { ($0, origin) }
    }

    /// The solid whose row the pointer is on, and the row.
    @MainActor
    private func solidRow(_ info: DropInfo) -> (solid: UUID, frame: CGRect, origin: CGPoint)? {
        guard let (rows, point, origin) = laid(info), let row = TreeDropPlan.row(at: point, among: rows),
              let solid = solid(row.id), let frame = row.frame
        else { return nil }
        return (solid, frame, origin)
    }

    func validateDrop(info: DropInfo) -> Bool {
        MainActor.assumeIsolated {
            if info.hasItemsConforming(to: [.treeRows]) { return TreeDrag.rows(of: info, in: session) != nil }
            return true
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        MainActor.assumeIsolated {
            if info.hasItemsConforming(to: [.treeRows]) {
                guard let dragged = TreeDrag.rows(of: info, in: session), let place = place(dragged, info) else {
                    state.mark.show(nil)
                    return DropProposal(operation: .forbidden)
                }
                state.mark.show(place.found.mark, over: place.origin)
                return DropProposal(operation: .move)
            }
            // A file comes in wherever it lands; text may be a material,
            // which is for a solid's row.
            if !info.hasItemsConforming(to: [.fileURL]), let row = solidRow(info) {
                state.mark.show(.ring(row.frame), over: row.origin)
            } else {
                state.mark.show(nil)
            }
            return DropProposal(operation: .copy)
        }
    }

    func dropExited(info: DropInfo) {
        MainActor.assumeIsolated { state.forget() }
    }

    func performDrop(info: DropInfo) -> Bool {
        MainActor.assumeIsolated {
            defer { state.forget() }
            if info.hasItemsConforming(to: [.treeRows]) {
                guard let dragged = TreeDrag.rows(of: info, in: session), let place = place(dragged, info) else { return false }
                TreeDrag.current = nil
                rearrange(dragged, place.found.spot)
                return true
            }
            let providers = info.itemProviders(for: TreeDrag.dropTypes.filter { $0 != .treeRows })
            guard !providers.isEmpty else { return false }
            let solid = solidRow(info)?.solid
            let contents = contents, setMaterial = setMaterial, dropFiles = dropFiles
            Task { @MainActor in
                var dropped = [Dropped]()
                for provider in providers {
                    if let one = await provider.dropped() { dropped.append(one) }
                }
                let files = dropped.files
                if !files.isEmpty {
                    _ = dropFiles(files)
                } else if let solid, let material = MaterialDrag.material(in: dropped.texts, of: contents()) {
                    setMaterial(material, solid)
                }
            }
            return true
        }
    }
}

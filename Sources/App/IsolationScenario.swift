// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

#if DEBUG && os(macOS)
import AppKit
import DimensionalCore
import SwiftUI

extension SnapshotLauncher {
    /// Isolating a body and a part, through the same session calls the
    /// window makes: that the canvas draws only the body isolated and the
    /// view goes to frame it; that it is edited and built while isolated,
    /// and still drawn alone, grown; that a part is isolated as everything
    /// in it, and isolating it from the body keeps the view the body was
    /// isolated from; that leaving draws everything again and goes back to
    /// that view; and that a body deleted while isolated leaves everything
    /// drawn and the bar there to leave by. Picture: out-bar.png, the bar.
    ///
    ///     DIMENSIONAL_SCENARIO=isolation DIMENSIONAL_SNAPSHOT=out Dimensional
    @MainActor
    static func isolationScenario(output: String) async {
        let document = DimensionalDocument()
        let session = DocumentSession()
        session.commit = { _, change in change(&document.contents) }
        var failures = 0
        func check(_ isTrue: Bool, _ what: String) {
            print("Dimensional: \(isTrue ? "ok" : "FAILED"): \(what)")
            if !isTrue { failures += 1 }
        }
        func fail(_ why: String) -> Never {
            print("Dimensional: scenario failed: \(why)")
            exit(1)
        }
        func settle() async {
            session.rebuild(document.contents, fileName: "Scenario")
            try? await Task.sleep(for: .milliseconds(20))
            while session.isBuilding { try? await Task.sleep(for: .milliseconds(5)) }
        }

        do {
            document.contents = try DocumentContents(script: """
            Post = body() {
              post = cylinder(radius = 5, height = 20, position = [0, 0, 10])
              drill = cylinder(radius = 2, height = 20, position = [0, 0, 10], union = false)
              bored = cut([drill])
            }
            block = box(length = 30, width = 20, height = 10, position = [55, 10, 5])
            lid = box(length = 10, width = 10, height = 2, position = [5, 45, 1])
            """)
        } catch {
            fail("the script: \(error)")
        }
        let contents = { document.contents }
        guard let post = contents().features.first(where: { $0.name == "post" }),
              let block = contents().features.first(where: { $0.name == "block" }),
              let lid = contents().features.first(where: { $0.name == "lid" }) else { fail("the features") }
        let part = document.contents.group([lid.id], named: "Lid Part")
        await settle()
        let everything = session.canvasModel.parts.count
        check(everything == 3, "three solids are drawn: \(everything)")
        check(session.isolatable(block.id, in: contents()) != nil, "a solid of its own can be isolated")

        var before = session.viewpoint
        before.fit(session.model.bounds)
        session.viewpoint = before

        // The body, picked by any feature in it.
        session.isolate(post.id, in: contents())
        let alone = session.canvasModel
        check(alone.parts.count == 1, "isolated, the post alone is drawn: \(alone.parts.count) part(s)")
        check(abs(alone.bounds.max.x - alone.bounds.min.x - 10) < 0.1, "what is drawn is the post, 10 across")
        check(session.isolation?.targets.map(\.isPart) == [false], "it is the body that is isolated")
        check(session.isolation?.label(in: contents()) == "Post", "the bar names the body")
        check(session.viewGoal.map { $0 != before } ?? false, "the view goes to frame it")
        check(session.canvasModel.id == alone.id, "asked again, the model is the same, for the canvas not to look again")

        // Edited while isolated: built, and still drawn alone.
        if let index = document.contents.features.firstIndex(where: { $0.id == post.id }),
           case var .cylinder(cylinder) = document.contents.features[index].kind {
            cylinder.radius = 8
            document.contents.features[index].kind = .cylinder(cylinder)
        } else {
            fail("the post's cylinder")
        }
        await settle()
        let grown = session.canvasModel
        check(grown.parts.count == 1, "edited, the post is still drawn alone: \(grown.parts.count) part(s)")
        check(abs(grown.bounds.max.x - grown.bounds.min.x - 16) < 0.1, "and grown, 16 across")

        // A part, as everything in it, from the body: the view to go back
        // to is still the one the body was isolated from.
        session.isolate(part.id, in: contents())
        check(session.isolation?.targets.map(\.isPart) == [true], "the part is isolated")
        check(session.canvasModel.parts.count == 1, "the lid alone is drawn: \(session.canvasModel.parts.count) part(s)")
        check(session.isolation?.returnTo == before, "the view to go back to is the first")

        // The bar.
        if let isolation = session.isolation {
            let bar = IsolationBar(label: isolation.label(in: contents())) {}
                .padding(10)
                .environment(\.colorScheme, .light)
            let host = NSHostingView(rootView: bar)
            host.frame = CGRect(origin: .zero, size: host.fittingSize)
            host.layoutSubtreeIfNeeded()
            if let picture = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                host.cacheDisplayLessGlass(in: host.bounds, to: picture)
                try? picture.representation(using: .png, properties: [:])?
                    .write(to: URL(fileURLWithPath: "\(output)-bar.png"))
                check(host.fittingSize.width > 100, "the bar has room for its name and Exit: \(host.fittingSize)")
            }
        }

        session.endIsolation()
        check(session.isolation == nil, "left, nothing is isolated")
        check(session.canvasModel.parts.count == 3, "everything is drawn again: \(session.canvasModel.parts.count)")
        check(session.viewGoal == before, "the view goes back to where it was")

        // The rail's Isolate, where Export STEP was: there for a solid
        // picked, and for several picked together, which are drawn with
        // nothing else and named on the bar.
        var window: DocumentView { DocumentView(document: document, session: session) }
        func tile() -> RailItem? { window.railItems.first { $0.id == "isolate" } }
        session.selection = [block.id]
        check(window.workbench == .selection && tile()?.isOn == false, "a solid picked, the rail offers Isolate")
        check(!window.railItems.contains { $0.id == "export" }, "and not Export STEP")
        check(window.allCommands.contains { $0.id == "export" }, "which is still found by name")
        session.selection = [part.id, post.id]
        check(tile() != nil && window.viewCommands.isolate != nil, "a body and a part picked, Isolate is there, in the rail and in the menu")
        tile()?.action()
        check(session.isolation?.targets.map(\.isPart) == [false, true], "both are isolated, in the document's order")
        check(session.canvasModel.parts.count == 2, "and drawn, with nothing else: \(session.canvasModel.parts.count) part(s)")
        check(session.isolation?.label(in: contents()) == "Post and Lid Part",
              "the bar names both: \(session.isolation?.label(in: contents()) ?? "none")")
        check(session.isolation?.returnTo == before, "the view to go back to is where it was")
        check(tile()?.isOn == true, "the tile says they are isolated")
        session.selection = [block.id]
        check(tile()?.isOn == false, "and not of something else picked")
        session.selection = [part.id, post.id]
        tile()?.action()
        check(session.isolation == nil && session.canvasModel.parts.count == 3, "pressed again it draws everything")
        check(session.viewGoal == before, "and the view goes back")
        session.selection = []
        check(tile() == nil && window.viewCommands.isolate == nil, "with nothing picked there is nothing to isolate")

        // Deleted while isolated: everything drawn, the bar to leave by.
        session.isolate(block.id, in: contents())
        document.contents.features.removeAll { $0.id == block.id }
        await settle()
        check(session.isolation != nil, "the bar stays")
        check(session.canvasModel.parts.count == 2, "with it gone, all that is left is drawn: \(session.canvasModel.parts.count)")
        session.endIsolation()

        print("Dimensional: \(failures == 0 ? "all checks passed" : "\(failures) check(s) failed")")
        exit(failures == 0 ? 0 : 1)
    }
}
#endif

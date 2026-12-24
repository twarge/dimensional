// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

#if DEBUG && os(macOS)
import AppKit
import DimensionalCore
import simd
import SwiftUI

extension SnapshotLauncher {
    /// A study of some of the parts, and what its fixtures, loads and heat
    /// are on: a stress study begun with a body and a part selected is of
    /// those two, which its inspector lists first; it is solved without the
    /// rest, which are drawn faint and are not in its picture; a fixture
    /// and a load each have one list of what they are on, faces and whole
    /// parts together, before their own settings, each part called what
    /// the sidebar calls it; a condition on a part the study leaves out
    /// says so; taken back to every part, the study is stopped by the
    /// block nothing holds. Then the same of a heat study, and the
    /// inspector of a chamfer, whose edges come before its size.
    ///
    ///     DIMENSIONAL_SCENARIO=studyparts DIMENSIONAL_SNAPSHOT=out Dimensional
    ///         → out-study.png, out-fixture.png, out-load.png, out-preview.png, out-every.png,
    ///           out-heat-study.png, out-heat.png, out-chamfer.png
    @MainActor
    static func studyPartsScenario(output: String) async {
        var failures = 0
        func check(_ isTrue: Bool, _ what: String) {
            print("Dimensional: \(isTrue ? "ok" : "FAILED"): \(what)")
            if !isTrue { failures += 1 }
        }
        func fail(_ why: String) -> Never {
            print("Dimensional: scenario failed: \(why)")
            exit(1)
        }
        let document = DimensionalDocument()
        do {
            document.contents = try DocumentContents(script: """
            Bracket = body(material = "aluminum") {
              Plate = box(length = 80, width = 40, height = 6, position = [40, 20, 3])
              Chamfer = chamfer(length = 2, edges = [edge(Plate.end, Plate.u_max)])
            }
            Post = box(length = 10, width = 10, height = 40, position = [10, 20, 26], material = "steel")
            Loose = box(length = 20, width = 20, height = 20, position = [120, 20, 10], material = "steel")
            Chip = box(length = 12, width = 12, height = 3, position = [56, 20, 7.5], material = "copper")
            """)
        } catch {
            fail("the model was not read: \(error.localizedDescription)")
        }
        let session = DocumentSession()
        session.commit = { _, change in change(&document.contents) }
        session.amend = { from, to in
            guard document.contents == from, from != to else { return false }
            document.contents = to
            return true
        }
        let size = CGSize(width: 760, height: 620)
        session.viewpoint.aspect = Float(size.width / size.height)
        func settle() async {
            session.documentChanged(to: document.contents)
            session.rebuild(document.contents, fileName: "Study Parts")
            let began = Date()
            try? await Task.sleep(for: .milliseconds(50))
            while session.isBuilding, Date().timeIntervalSince(began) < 600 { try? await Task.sleep(for: .milliseconds(50)) }
        }
        func feature(_ name: String) -> Feature {
            guard let found = document.contents.features.first(where: { $0.name == name }) else { fail("there is no \(name)") }
            return found
        }
        func inspector(_ name: String) -> FeatureInspector {
            let shown = feature(name)
            session.selection = [shown.id]
            return FeatureInspector(
                feature: shown, contents: document.contents, state: session.evaluation.states[shown.id],
                session: session, editSketch: { _ in },
                update: { changed, _ in
                    guard let index = document.contents.features.firstIndex(where: { $0.id == changed.id }) else { return }
                    document.contents.features[index] = changed
                }
            )
        }
        /// The window as it stands: the canvas, and the inspector of
        /// `shown` beside it.
        func picture(_ name: String, inspector shown: String) async {
            var appearance = CanvasScene.Appearance(drawStyle: session.viewpoint.drawStyle, selectedObjects: session.selectedParts)
            appearance.isLight = Self.isLight
            appearance.lines = session.viewpoint.lines
            guard let canvas = try? await CanvasSnapshot.render(
                session.model, viewpoint: session.viewpoint, appearance: appearance, size: size
            ) else { fail("the canvas drew nothing") }
            let view = HStack(spacing: 0) {
                Image(decorative: canvas, scale: 1).resizable().frame(width: size.width, height: size.height)
                Divider()
                Form { inspector(shown) }
                    .formStyle(.grouped)
                    .frame(width: 360)
            }
            .environment(\.colorScheme, Self.isLight ? .light : .dark)
            let whole = CGSize(width: size.width + 361, height: size.height)
            let host = NSHostingView(rootView: view.frame(width: whole.width, height: whole.height)
                .background(Color(nsColor: .windowBackgroundColor)))
            host.frame = CGRect(origin: .zero, size: whole)
            let frame = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            frame.contentView = host
            host.layoutSubtreeIfNeeded()
            try? await Task.sleep(for: .milliseconds(500))
            guard let drawn = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { fail("nothing was drawn") }
            host.cacheDisplayLessGlass(in: host.bounds, to: drawn)
            guard let image = drawn.cgImage else { fail("nothing was drawn") }
            let path = "\(output)-\(name).png"
            CanvasSnapshot.writePNG(image, to: URL(fileURLWithPath: path))
            print("Dimensional: wrote \(path)")
        }
        func faint() -> [String] {
            session.model.parts.filter { ($0.object.opacity ?? 1) <= 0.12 && !$0.isSketch }
                .compactMap { session.feature(ofPart: $0.id) }.map { document.contents.partName(of: $0) }.sorted()
        }

        await settle()
        session.viewpoint.fit(session.model.bounds)
        let bracket = feature("Chamfer").id
        let post = feature("Post").id

        // MARK: A stress study of what is selected

        check(document.contents.partName(of: bracket) == "Bracket" && document.contents.partName(of: feature("Plate").id) == "Bracket",
              "the body is called what the sidebar calls it, and not by its last feature: \(document.contents.partName(of: bracket))")
        check(session.partsSelected(in: document.contents).isEmpty, "with nothing selected a study begun is of every part")
        // The body's row selects what is in it; the post is selected too.
        session.selection = [feature("Plate").id, bracket, post]
        let chosen = session.partsSelected(in: document.contents)
        check(chosen.count == 2 && chosen.map { document.contents.partName(of: $0) } == ["Bracket", "Post"],
              "with a body and a part selected it is of those two: \(chosen.map { document.contents.partName(of: $0) })")
        var study = Feature.StructuralStudy()
        study.resolution = 40
        study.parts = chosen
        _ = document.contents.add(.structural(.study(study)), named: "Stress")
        _ = document.contents.add(.structural(.fixture(Feature.Fixture(
            on: [Feature.Loaded(part: bracket, faces: [FaceReference("Plate.start")])]
        ))), named: "Fixture")
        // A whole part and a face of another, in the one list.
        _ = document.contents.add(.structural(.load(Feature.Load(
            on: [Feature.Loaded(part: post), Feature.Loaded(part: bracket, faces: [FaceReference("Plate.u_max")])],
            kind: .force(SIMD3(40, 0, 0))
        ))), named: "Load")
        let text = document.contents.script
        let line = text.split(separator: "\n").first { $0.contains("stress(") }.map(String.init) ?? ""
        check(line.hasPrefix("Stress = stress(of = [Bracket, Post], resolution = 40"), "the study is written with what it is of: \(line)")
        // A face of the plate is the bracket's own, and is said as in its
        // braces.
        let loads = text.split(separator: "\n").filter { $0.contains("fixture(") || $0.contains("load(") }
        check(text.contains("Fixture = fixture(Bracket, faces = [Plate.start])")
              && text.contains("Load = load(Post, Bracket, faces = [Plate.u_max], force = [40, 0, 0])"),
              "and its fixture and load with what they are on, the body by its own name: \(loads)")
        await settle()
        guard let analysis = session.evaluation.structural else { fail("the study found nothing") }
        check(analysis.problem == nil && analysis.isSolved, "it is solved: \(analysis.problem ?? "")")
        check(analysis.bodies.map(\.label).sorted() == ["Bracket", "Post"],
              "of the bracket and the post alone: \(analysis.bodies.map(\.label))")
        check(analysis.leftOut.count == 2 && faint() == ["Chip", "Loose"], "the block and the chip are left out and drawn faint: \(faint())")
        check(session.evaluation.states[feature("Load").id]?.error == nil && session.evaluation.states[feature("Fixture").id]?.error == nil,
              "the fixture and the load found what they are on")
        await picture("study", inspector: "Stress")
        await picture("fixture", inspector: "Fixture")
        await picture("load", inspector: "Load")

        // Its picture in the sidebar is of what it is of.
        await session.studyPictures.refresh(session.evaluation, isLight: Self.isLight)
        if let preview = session.studyPictures.pictures[feature("Stress").id] {
            CanvasSnapshot.writePNG(preview, to: URL(fileURLWithPath: "\(output)-preview.png"))
            print("Dimensional: wrote \(output)-preview.png")
            // The loose block is away at the right of the model: without
            // it, the picture is fitted to the bracket and the post.
            let before = preview
            var all = session.evaluation
            all.structural?.leftOut = []
            await session.studyPictures.refresh(all, isLight: Self.isLight)
            if let whole = session.studyPictures.pictures[feature("Stress").id] {
                let (_, differing) = pictureDifference(before, whole)
                check(differing > 0.002, String(format: "the study's picture is without what it leaves out, %.1f %% of it otherwise", differing * 100))
            }
            await session.studyPictures.refresh(session.evaluation, isLight: Self.isLight)
        } else {
            check(false, "the study has its picture")
        }

        // A fixture on a part the study leaves out says so.
        let stray = document.contents.add(.structural(.fixture(Feature.Fixture(on: [Feature.Loaded(part: feature("Loose").id)]))), named: "Stray")
        await settle()
        let said = session.evaluation.states[stray.id]?.error ?? ""
        check(said.contains("Loose is not one of the parts the study is of"), "a fixture on a part it leaves out says so: \(said)")
        document.contents.remove([stray.id])

        // Of every part again: the block nothing holds stops it.
        if let index = document.contents.features.firstIndex(where: { $0.name == "Stress" }) {
            document.contents.features[index].studiedParts = []
        }
        check(!document.contents.script.contains("of = ["), "a study of every part says nothing of what it is of")
        await settle()
        let every = session.evaluation.structural
        check(every?.problem?.contains("Loose is not held") == true && every?.leftOut.isEmpty == true && faint().isEmpty,
              "of every part, the loose block stops it and nothing is faint: \(every?.problem ?? "")")
        await picture("every", inspector: "Stress")

        // MARK: A heat study of some of them

        if let index = document.contents.features.firstIndex(where: { $0.name == "Stress" }) {
            document.contents.features[index].isHidden = true
        }
        session.selection = [bracket, feature("Chip").id]
        var warm = Feature.ThermalStudy.inAir
        warm.resolution = 48
        warm.parts = session.partsSelected(in: document.contents)
        _ = document.contents.add(.thermal(warm), named: "Thermal")
        _ = document.contents.add(.heat(Feature.Heat(
            on: [Feature.Loaded(part: feature("Chip").id), Feature.Loaded(part: bracket, faces: [FaceReference("Plate.end")])],
            load: .power(1.5)
        )), named: "Heat")
        check(document.contents.script.contains("Thermal = thermal(of = [Bracket, Chip]"), "a heat study is written with what it is of too")
        let heat = document.contents.script.split(separator: "\n").first { $0.contains("heat(") } ?? ""
        check(heat == "  Heat = heat(Chip, Bracket, faces = [Plate.end], power = 1.5)", "and heat with what it is on, in the study's braces: \(heat)")
        await settle()
        if let heat = session.evaluation.thermal {
            check(heat.bodies.map(\.label).sorted() == ["Bracket", "Chip"], "it takes in the bracket and the chip alone: \(heat.bodies.map(\.label))")
            check(heat.leftOut.count == 2, "and leaves the post and the block out")
            check(session.evaluation.states[feature("Heat").id]?.error == nil, "the heat found what it is on")
        } else {
            check(false, "the heat study found something")
        }
        await picture("heat-study", inspector: "Thermal")
        await picture("heat", inspector: "Heat")

        // MARK: What a feature is picked from comes first

        await picture("chamfer", inspector: "Chamfer")

        print("Dimensional: scenario \(failures == 0 ? "passed" : "failed with \(failures) wrong")")
        exit(failures == 0 ? 0 : 1)
    }
}
#endif

// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

#if DEBUG && os(macOS)
import AppKit
import DimensionalCore
import simd
import SwiftUI

extension SnapshotLauncher {
    /// A structural study as the window shows it: the sidebar with the
    /// study under Stress, the parts drawn moved and colored by von Mises
    /// stress with the legend, the fixtures and loads, the largest and least
    /// marked and a few values read off as the pointer would, and the
    /// study's settings and results in the Inspector; then again colored by
    /// displacement. Of the document given, or of the bracket in
    /// `docs/design/stress.md` — and then once more with ten times
    /// the load on it and a section through its arm: past yield, striped
    /// where it is, on the cut face as on the rest.
    ///
    ///     DIMENSIONAL_SCENARIO=structural DIMENSIONAL_SNAPSHOT=out Dimensional [model]   → out-stress.png, out-displacement.png, out-yield.png
    @MainActor
    static func structuralScenario(output: String, input: String?) async {
        func fail(_ why: String) -> Never {
            print("Dimensional: scenario failed: \(why)")
            exit(1)
        }
        var contents: DocumentContents
        do {
            contents = try input.map { try DocumentContents.open(URL(fileURLWithPath: $0)).contents }
                ?? DocumentContents(script: structuralExample)
        } catch {
            fail(error.localizedDescription)
        }
        guard let index = contents.features.firstIndex(where: { if case .structural(.study) = $0.kind { true } else { false } }),
              case let .structural(.study(study)) = contents.features[index].kind
        else { fail("the document has no structural study") }
        let studyID = contents.features[index].id

        var failures = 0
        func check(_ isTrue: Bool, _ what: String) {
            print("Dimensional: \(isTrue ? "ok" : "FAILED"): \(what)")
            if !isTrue { failures += 1 }
        }
        var passes = [("stress", Feature.StructuralStudy.Quantity.vonMises), ("displacement", .displacement)]
        if input == nil { passes += [("yield", .vonMises), ("safety", .vonMises)] }
        // What is picked out at the worst end of the colors: the most
        // stressed tenth solid inside the parts, and a third of them; a
        // third ringed; and the least safe tenth solid.
        passes += [("isosurface", .vonMises), ("isosurface third", .vonMises), ("highlight third", .vonMises), ("isosurface safety", .safety)]
        // How much of the parts' surface is ringed, and how much of them is
        // solid inside them, by pass.
        var ringed = [String: Double](), solid = [String: Double]()
        /// What a closed mesh holds, mm³, its triangles facing out.
        func enclosed(_ mesh: DimensionalMesh) -> Double {
            stride(from: 0, to: mesh.indices.count - 2, by: 3).reduce(0) { sum, start in
                let p = (0..<3).map { SIMD3<Double>(mesh.vertices[Int(mesh.indices[start + $0])].position) }
                return sum + simd_dot(p[0], simd_cross(p[1], p[2])) / 6
            }
        }
        let asGiven = contents
        for (name, quantity) in passes {
            // Ten times the load, which yields; and twice the load with a
            // factor of safety of five to keep, which does not yield and
            // has not that much to spare.
            let overloaded = name == "yield"
            let keeping = name == "safety"
            contents = asGiven
            var shown = study
            shown.quantity = quantity
            if keeping { shown.safetyFactor = 5 }
            if name.hasPrefix("isosurface") { shown.isosurface = true }
            if name.hasSuffix("third") { shown.highest = 1.0 / 3 }
            contents.features[index].kind = .structural(.study(shown))
            if overloaded || keeping {
                for at in contents.features.indices {
                    if case var .structural(.load(load)) = contents.features[at].kind, case let .force(force) = load.kind {
                        load.kind = .force(force * (overloaded ? 10 : 2))
                        contents.features[at].kind = .structural(.load(load))
                    }
                }
            }
            let session = DocumentSession()
            session.documentChanged(to: contents)
            session.rebuild(contents, fileName: input.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "Bracket.dimensional")
            // The study is open in the document, which is what makes
            // Stress the section worked in.
            session.selection = [studyID]
            // The session builds and solves the model once; the snapshot and
            // the numbers below come from that one solve.
            let began = Date()
            try? await Task.sleep(for: .milliseconds(50))
            while session.isBuilding {
                guard Date().timeIntervalSince(began) < 1800 else { fail("the study was not solved") }
                try? await Task.sleep(for: .milliseconds(100))
            }
            let solveTime = Date().timeIntervalSince(began)
            let inside = session.model.parts.filter { $0.object.name.hasSuffix(".volume") }
            let ghosts = session.model.parts.filter { $0.object.name.contains(".ghost.") }
            let colored = session.model.parts.filter { !$0.isStudyGlyph && !$0.isSketch && !$0.warmth.isEmpty }
            if shown.isosurface {
                let from = session.evaluation.structural?.highestShade ?? 2
                check(inside.count == 1 && inside.allSatisfy {
                    $0.isUnpicked && $0.mesh.triangleCount > 0 && $0.warmth.count == $0.mesh.vertices.count && $0.object.shownOpacity > 0.5
                }, "\(name): what is picked out is solid inside the parts, in its colors, in \(inside.map { "\($0.mesh.triangleCount)" }.joined(separator: ", ")) triangles")
                check(inside.allSatisfy { $0.warmth.allSatisfy { $0 >= from - 1e-3 } },
                      String(format: "and all of it is at or beyond where that begins, at %.3f of the colors", from))
                check(ghosts.isEmpty && !session.model.parts.contains { !$0.isStudyGlyph && !$0.isSketch && $0.object.shownOpacity > 0.5 }
                      && session.model.parts.allSatisfy(\.highest.isEmpty),
                      "and the parts are see-through for it, with no ghost and nothing ringed")
                let whole = session.model.parts.filter { !$0.isStudyGlyph && !$0.isSketch && !$0.isSectionCap }.reduce(0) { $0 + enclosed($1.mesh) }
                solid[name] = inside.reduce(0) { $0 + enclosed($1.mesh) } / max(whole, 1e-9)
                print(String(format: "Dimensional: %@: solid inside, %.3f of the parts", name, solid[name] ?? 0))
            } else if !colored.isEmpty {
                let vertices = colored.reduce(0) { $0 + $1.mesh.vertices.count }
                ringed[name] = Double(colored.reduce(0) { $0 + $1.highest.count { $0 >= 1 } }) / Double(max(vertices, 1))
                print(String(format: "Dimensional: %@: %.3f of the parts' vertices ringed", name, ringed[name] ?? 0))
            }
            if !shown.isosurface, session.evaluation.structural?.exaggeration != nil {
                check(!ghosts.isEmpty && inside.isEmpty && ghosts.allSatisfy { $0.isUnpicked && $0.object.shownOpacity < 0.5 },
                      "\(name): the parts as they were are drawn faint behind the parts moved, and are not picked")
            }
            if overloaded {
                // Whole, the parts are in triangles as fine as the study's
                // cells; then cut through the middle of the arm.
                let whole = session.model.parts.filter { !$0.warmth.isEmpty }
                let coarse = session.evaluation.structural.map { Float($0.grid.spacing * 2) } ?? 0
                check(!whole.isEmpty && whole.allSatisfy { part in
                    stride(from: 0, to: part.mesh.indices.count - 2, by: 3).allSatisfy { start in
                        let corners = (0..<3).map { part.mesh.vertices[Int(part.mesh.indices[start + $0])].position }
                        return (0..<3).allSatisfy { simd_distance(corners[$0], corners[($0 + 1) % 3]) <= coarse * 1.5 }
                    }
                }, "the colored parts are drawn in triangles no bigger than two of the study's cells: \(whole.map { "\($0.mesh.triangleCount)" }.joined(separator: ", "))")
                session.section = SectionPlane(axis: .y, position: 25, isFlipped: true)
                try? await Task.sleep(for: .milliseconds(50))
                while session.isBuilding { try? await Task.sleep(for: .milliseconds(100)) }
                let caps = session.model.parts.filter(\.isSectionCap)
                check(!caps.isEmpty && caps.allSatisfy { !$0.warmth.isEmpty && $0.warmth.count == $0.mesh.vertices.count },
                      "the face the section cuts is in the study's colors: \(caps.map { "\($0.mesh.vertices.count) vertices" }.joined(separator: ", "))")
                check(caps.contains { cap in cap.mesh.vertices.contains { abs($0.position.y - 25) > 1e-3 || abs($0.position.x - 30) > 6.5 } },
                      "and is moved with the part it is cut through")
                let past = session.model.parts.filter { $0.yielding.contains { $0 > 1 } }
                let most = session.model.parts.flatMap(\.yielding).max() ?? 0
                check(!past.isEmpty && past.contains(where: \.isSectionCap) && past.contains { !$0.isSectionCap },
                      String(format: "where the stress is past yield is marked, on the surface and on the cut: up to %.2f of yield", most))
                check((session.evaluation.structural?.minSafety ?? 2) < 1, "which the least factor of safety says too: \(session.evaluation.structural?.minSafety ?? -1)")
            }
            let evaluation = session.evaluation
            guard let analysis = evaluation.structural else { fail("no study") }
            if let problem = analysis.problem { fail(problem) }
            for body in analysis.bodies {
                print(String(
                    format: "Dimensional: %@: largest von Mises %.3f MPa, moves up to %.5f mm, least factor of safety %.2f",
                    body.label, body.maxStress ?? .nan, body.maxDisplacement ?? .nan, body.minSafety ?? .nan
                ))
            }
            print(String(
                format: "Dimensional: load (%.2f, %.2f, %.2f) N, fixtures (%.2f, %.2f, %.2f) N; %d × %d × %d cells of %.3f mm, %d steps, %d levels, %.2f s",
                analysis.applied.x, analysis.applied.y, analysis.applied.z,
                analysis.reaction.x, analysis.reaction.y, analysis.reaction.z,
                analysis.grid.cells.x, analysis.grid.cells.y, analysis.grid.cells.z, analysis.grid.spacing,
                analysis.iterations, analysis.levels, solveTime
            ))
            if let at = analysis.maxStressAt {
                print(String(format: "Dimensional: most stressed at (%.1f, %.1f, %.1f)", at.x, at.y, at.z))
            }
            for note in analysis.notes { print("Dimensional: note: \(note)") }
            if keeping {
                let marked = session.model.parts.filter { $0.yielding.contains { $0 > 1 } }
                check(analysis.safetyFactor == 5 && (analysis.minSafety ?? 0) >= 1 && analysis.isOverstressed,
                      String(format: "nothing yields, with a factor of safety of %.2f, and five were asked", analysis.minSafety ?? -1))
                check(!marked.isEmpty && analysis.isMarked,
                      "what has less than five is marked: \(marked.map { "\($0.yielding.filter { $0 > 1 }.count) vertices" }.joined(separator: ", "))")
                check(analysis.yieldWords == "Over 55.2 MPa, yield ÷ 5", "and the legend says past what: \(analysis.yieldWords)")
            }
            if input == nil, quantity == .vonMises, !overloaded, !keeping {
                // Down the arm's face in tension, against the beam: σ = M c / I, M = 200 N × (86 − z).
                for z in [16.0, 26.0, 46.0, 66.0] {
                    if let point = analysis.point(at: SIMD3(36, 25, z)) {
                        print(String(format: "Dimensional: σzz at z = %.0f: %.2f MPa, beam %.2f MPa", z, point.stress[2], 200 * (86 - z) * 6 / 2880))
                    }
                }
                if let tip = analysis.point(at: SIMD3(30, 25, 86)) {
                    print(String(format: "Dimensional: the arm's top moves %.4f mm in x", tip.displacement.x))
                }
            }

            let canvasSize = CGSize(width: 900, height: 700)
            var viewpoint = Viewpoint()
            viewpoint.fit(evaluation.model.bounds)
            viewpoint.look(azimuth: -0.75, elevation: 0.35)
            var appearance = CanvasScene.Appearance()
            appearance.isLight = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua
            let image: CGImage
            do {
                image = try await CanvasSnapshot.render(evaluation.model, viewpoint: viewpoint, appearance: appearance, size: canvasSize)
            } catch {
                fail("the canvas drew nothing: \(error)")
            }
            // Values read where the pointer might rest: a few spread over the picture.
            var probes = [StructuralProbe]()
            for y in stride(from: 0.15, through: 0.85, by: 0.14) {
                for x in stride(from: 0.2, through: 0.8, by: 0.2) {
                    let point = CGPoint(x: canvasSize.width * x, y: canvasSize.height * y)
                    guard probes.count < 4, let probe = StructuralProbe.read(
                        at: point, in: canvasSize, viewpoint: viewpoint, model: evaluation.model, evaluation: evaluation
                    ) else { continue }
                    if probes.contains(where: { hypot($0.location.x - point.x, $0.location.y - point.y) < 200 }) { continue }
                    probes.append(probe)
                }
            }
            let canvas = ZStack(alignment: .topLeading) {
                Image(decorative: image, scale: 1).resizable().frame(width: canvasSize.width, height: canvasSize.height)
                ForEach(Array(probes.enumerated()), id: \.offset) { _, probe in
                    Circle().fill(.white).stroke(.black, lineWidth: 1).frame(width: 7, height: 7)
                        .offset(x: probe.location.x - 3.5, y: probe.location.y - 3.5)
                    StructuralProbeTag(probe: probe)
                }
                if let range = analysis.range {
                    StructuralLegend(analysis: analysis, range: range).padding(16)
                        .frame(width: canvasSize.width, height: canvasSize.height, alignment: .bottomTrailing)
                }
            }
            .frame(width: canvasSize.width, height: canvasSize.height)
            .environment(\.colorScheme, appearance.isLight ? .light : .dark)
            let window = HStack(spacing: 0) {
                FeatureList(contents: contents, session: session, toggleHidden: { _ in }, toggleSuppressed: { _ in }, delete: { _ in })
                    .frame(width: 250)
                Divider()
                canvas
                Divider()
                Form {
                    FeatureInspector(
                        feature: contents.features[index], contents: contents, state: session.evaluation.states[studyID],
                        session: session, editSketch: { _ in }, update: { _, _ in }
                    )
                }
                .formStyle(.grouped)
                .frame(width: 360)
            }
            let path = "\(output)-\(name).png"
            CanvasSnapshot.writePNG(
                await structuralPicture(window, size: CGSize(width: 250 + 900 + 360 + 2, height: 940)), to: URL(fileURLWithPath: path)
            )
            print("Dimensional: wrote \(path): " + probes.map {
                "\($0.part ?? "?") \(StructuralReport.value($0.value, of: $0.quantity))"
            }.joined(separator: ", "))
            if overloaded {
                // With the marking off, the same colors and no stripes.
                var plain = shown
                plain.marksYield = false
                contents.features[index].kind = .structural(.study(plain))
                session.documentChanged(to: contents)
                session.rebuild(contents, fileName: "Bracket.dimensional")
                try? await Task.sleep(for: .milliseconds(50))
                while session.isBuilding { try? await Task.sleep(for: .milliseconds(100)) }
                check(session.model.parts.contains { !$0.warmth.isEmpty } && session.model.parts.allSatisfy(\.yielding.isEmpty),
                      "Mark Where It Yields off leaves the colors and takes the marks away")
                let written = contents.script
                check(written.contains("markYield = false"), "and the document says so: markYield = false")
            }
            if keeping {
                check(contents.script.contains("safetyFactor = 5"), "the document says what is to be kept: safetyFactor = 5")
                // Asked only not to yield, nothing is marked, and nothing
                // is solved again to say so.
                var bare = shown
                bare.safetyFactor = 1
                contents.features[index].kind = .structural(.study(bare))
                session.documentChanged(to: contents)
                session.rebuild(contents, fileName: "Bracket.dimensional")
                var solvedAgain = false
                try? await Task.sleep(for: .milliseconds(50))
                while session.isBuilding {
                    if session.studyProgress != nil { solvedAgain = true }
                    try? await Task.sleep(for: .milliseconds(20))
                }
                let after = session.evaluation.structural
                check(after?.safetyFactor == 1 && after?.isOverstressed == false && after?.isMarked == false
                    && session.model.parts.allSatisfy { !$0.yielding.contains { $0 > 1 } },
                      "asked only not to yield, nothing is marked")
                check(!solvedAgain && after?.maxStress == analysis.maxStress, "and nothing was solved again for it")
                check(!contents.script.contains("safetyFactor"), "nor does the document say what is only the usual")
            }
        }
        // More picked out is more ringed, and more solid: a tenth of the
        // parts, by their nodes, is about a tenth of what they hold.
        if let tenth = ringed["stress"], let third = ringed["highlight third"] {
            check(third > tenth * 1.5, String(format: "a third ringed is more of the parts than a tenth: %.3f against %.3f of the vertices", third, tenth))
        }
        if let tenth = solid["isosurface"], let third = solid["isosurface third"] {
            check(third > tenth * 1.5 && tenth > 0.02 && tenth < 0.3,
                  String(format: "a third solid is more of the parts than a tenth: %.3f against %.3f of what they hold", third, tenth))
        }
        await studyModeChecks(asGiven, study: studyID, check: check)
        if failures > 0 { print("Dimensional: scenario failed with \(failures) wrong") }
        exit(failures == 0 ? 0 : 1)
    }

    /// A stress study is opened to be worked in, one at a time, and
    /// apart from whatever else is worked in (StudyMode.swift): what the
    /// document and the session say of that, the sidebar's rows, and
    /// which study is solved. The window's own part in it, the keeper
    /// that shuts one as another comes up, is the `stress` window probe's.
    @MainActor
    private static func studyModeChecks(_ given: DocumentContents, study first: UUID, check: (Bool, String) -> Void) async {
        func conditions(_ contents: DocumentContents) -> [UUID] {
            contents.features.filter { $0.isStructural && !$0.isStressStudy }.map(\.id)
        }
        /// The study's rows as the sidebar lists them: each study, with
        /// what is under it.
        func rows(_ contents: DocumentContents) -> [(study: UUID, under: [UUID])] {
            FeatureList.split(contents.tree).studied.compactMap { node in
                guard case let .feature(feature) = node.content, feature.isStressStudy else { return nil }
                return (feature.id, node.children.map(\.featureID))
            }
        }
        check(given.openStressStudy?.id == first, "the study is open as the document is given")
        check(rows(given).count == 1 && rows(given).first?.under == conditions(given) && !conditions(given).isEmpty,
              "its fixtures and loads are under its row: \(rows(given).first?.under.count ?? 0) of \(conditions(given).count)")
        check(FeatureList.split(given.tree).model.allSatisfy { !$0.features.contains { id in conditions(given).contains(id) || id == first } },
              "and none of them is among the model's rows")

        // A second study added is the one open, and the first is shut.
        var two = given
        let second = two.add(.structural(.study(Feature.StructuralStudy())), named: "Stress").id
        two.keepOneStudyOpen(since: given)
        two.keepConditionsInStudies()
        check(two.openStressStudy?.id == second && two.feature(first)?.isHidden == true,
              "a second study added is the one open, and the first is shut")
        check(rows(two).map(\.study) == [first, second] && rows(two).first?.under == conditions(two)
            && rows(two).last?.under.isEmpty == true, "the fixtures and loads stay the first's, under its row")
        let session = DocumentSession()
        session.documentChanged(to: two)
        session.rebuild(two, fileName: "Bracket.dimensional")
        try? await Task.sleep(for: .milliseconds(50))
        while session.isBuilding { try? await Task.sleep(for: .milliseconds(100)) }
        check(session.evaluation.structural?.study == second && !session.model.parts.contains(where: \.isStudyGlyph),
              "the second is the one solved, with none of the first's fixtures and loads")

        // The first opened again shuts the second, and is solved with
        // what is its own.
        two.openStressStudy(first)
        check(two.openStressStudy?.id == first && two.feature(second)?.isHidden == true, "the first opened again shuts the second")
        session.documentChanged(to: two)
        session.rebuild(two, fileName: "Bracket.dimensional")
        try? await Task.sleep(for: .milliseconds(50))
        while session.isBuilding { try? await Task.sleep(for: .milliseconds(100)) }
        check(session.evaluation.structural?.study == first && session.evaluation.structural?.isShown == true
            && session.model.parts.contains(where: \.isStudyGlyph), "it is the one shown, held and loaded as it was")

        // Left, none is open: the first is still the one solved, off the parts.
        two.openStressStudy(nil)
        check(two.openStressStudy == nil && two.stressStudy?.id == first && two.features.filter(\.isStressStudy).allSatisfy(\.isHidden),
              "left, no study is open, and the first is the one that would be")
        session.documentChanged(to: two)
        session.rebuild(two, fileName: "Bracket.dimensional")
        try? await Task.sleep(for: .milliseconds(50))
        while session.isBuilding { try? await Task.sleep(for: .milliseconds(100)) }
        check(session.evaluation.structural?.isShown == false && !session.model.parts.contains { !$0.warmth.isEmpty }
            && !session.model.parts.contains(where: \.isStudyGlyph),
              "its results, its fixtures and its loads are off the parts")

        // What else is worked in, which a study opened puts away.
        check(!session.worksOutsideStudy, "with nothing else up, nothing is in a study's way")
        session.activeSection = .light
        check(session.worksOutsideStudy && !session.worksOutsideLight, "Light is something else worked in")
        session.openBOM = UUID()
        session.startSketch()
        check(session.worksOutsideStudy && session.planePick != nil, "so are a bill of materials and a sketch begun")
        session.leaveForStudy()
        check(!session.worksOutsideStudy && session.openBOM == nil && session.planePick == nil && session.activeSection == nil,
              "and a study opened puts them all away")
    }

    /// A view drawn in a borderless window of its own, as it would be on
    /// screen: forms and lists draw nothing through ImageRenderer.
    @MainActor
    private static func structuralPicture(_ view: some View, size: CGSize) async -> CGImage {
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height)
            .background(Color(nsColor: .windowBackgroundColor)))
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        try? await Task.sleep(for: .milliseconds(600))
        guard let drawn = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
            print("Dimensional: scenario failed: nothing was drawn")
            exit(1)
        }
        host.cacheDisplayLessGlass(in: host.bounds, to: drawn)
        guard let image = drawn.cgImage else {
            print("Dimensional: scenario failed: nothing was drawn")
            exit(1)
        }
        return image
    }

    /// The bracket of `docs/design/stress.md`, as in
    /// `Tests/Fixtures/Bracket-Stress.dimensional`.
    /// Each kind of study of how the parts move, of the bracket in
    /// `docs/design/stress.md`, begun from its stress study as the
    /// Inspector's New Study of These Parts begins one: solved, checked,
    /// and drawn as the window shows it, the sidebar under Mechanical, the
    /// parts colored and moved by what it found, and the Inspector.
    ///
    ///     DIMENSIONAL_SCENARIO=mechanical DIMENSIONAL_SNAPSHOT=out Dimensional   → out-modes.png, out-shock.png, out-vibration.png, out-drop.png
    @MainActor
    static func mechanicalScenario(output: String) async {
        var failures = 0
        func check(_ isTrue: Bool, _ what: String) {
            print("Dimensional: \(isTrue ? "ok" : "FAILED"): \(what)")
            if !isTrue { failures += 1 }
        }
        guard let given = try? DocumentContents(script: structuralExample), let stress = given.stressStudy?.id else {
            print("Dimensional: scenario failed: the bracket was not read")
            exit(1)
        }
        // And the bracket made of Delrin, which is stiffer strained faster.
        guard let plastic = try? DocumentContents(script: structuralExample.replacingOccurrences(of: "\"aluminum\"", with: "\"delrin\"")),
              let plasticStress = plastic.stressStudy?.id else {
            print("Dimensional: scenario failed: the Delrin bracket was not read")
            exit(1)
        }
        let kinds: [Feature.StructuralStudy.Analysis] = [.modes, .shock, .vibration, .drop]
        for (kind, isDelrin) in kinds.map({ ($0, false) }) + [(.modes, true)] {
            var contents = isDelrin ? plastic : given
            let made = contents.addMechanicalStudy(kind, from: isDelrin ? plasticStress : stress)
            guard let index = contents.features.firstIndex(where: { $0.id == made.id }),
                  case var .structural(.study(study)) = contents.features[index].kind else { continue }
            check(contents.openStudy?.id == made.id && contents.conditions(of: made.id).count == (kind == .drop ? 0 : 1),
                  "\(kind.title): begun open, with \(contents.conditions(of: made.id).count) of the stress study's fixtures and none of its loads")
            let session = DocumentSession()
            func solve() async -> TimeInterval {
                session.documentChanged(to: contents)
                session.rebuild(contents, fileName: "Bracket.dimensional")
                session.selection = [made.id]
                let began = Date()
                try? await Task.sleep(for: .milliseconds(50))
                while session.isBuilding {
                    guard Date().timeIntervalSince(began) < 1800 else { break }
                    try? await Task.sleep(for: .milliseconds(100))
                }
                return Date().timeIntervalSince(began)
            }
            let took = await solve()
            guard let analysis = session.evaluation.structural, let found = analysis.dynamics, analysis.problem == nil else {
                check(false, "\(kind.title): \(session.evaluation.structural?.problem ?? "nothing was found")")
                continue
            }
            check(analysis.kind == kind && analysis.isShown, String(format: "\(kind.title): solved in %.1f s, %d × %d × %d cells", took,
                  analysis.grid.cells.x, analysis.grid.cells.y, analysis.grid.cells.z))
            for note in analysis.notes { print("Dimensional: note: \(note)") }
            if let at = analysis.maxStressAt {
                print(String(format: "Dimensional: most stressed at (%.1f, %.1f, %.1f)", at.x, at.y, at.z))
            }
            switch kind {
            case .modes where isDelrin:
                // Each rings where Delrin's stiffness at its frequency puts
                // it, with Delrin's loss there.
                let delrin = PartMaterial.delrin
                print("Dimensional: Delrin modes " + found.modes.map { String(format: "%.0f Hz (solved %.0f)", $0.frequency, $0.solved ?? 0) }.joined(separator: ", "))
                check(found.modes.allSatisfy { mode in
                    let (storage, loss) = delrin.response(hz: mode.frequency, celsius: study.temperature)
                    // As near as the kernel's table, ten points a decade.
                    return abs(mode.frequency - (mode.solved ?? 0) * storage.squareRoot()) < 1e-5 * mode.frequency
                        && abs((mode.loss ?? 0) - loss) < 1e-3 * loss
                }, "each Delrin mode rings as stiff as Delrin is at its frequency, losing what it loses there")
                let first = found.modes[0]
                let (storage, loss) = delrin.response(hz: first.frequency, celsius: study.temperature)
                print(String(format: "Dimensional: at %.0f Hz Delrin is %.2f GPa and loses %.4f; Q %.1f", first.frequency,
                             storage * delrin.properties.youngsModulus, loss, first.quality ?? 0))
            case .modes:
                print("Dimensional: modes " + found.modes.map { String(format: "%.0f Hz (x %.0f%%, y %.0f%%, z %.0f%%)", $0.frequency, $0.share.x * 100, $0.share.y * 100, $0.share.z * 100) }.joined(separator: ", "))
                check(found.modes.count == study.modeCount && zip(found.modes, found.modes.dropFirst()).allSatisfy { $0.frequency <= $1.frequency * 1.0001 },
                      "\(found.modes.count) modes, lowest first")
                // Each rings with aluminum's loss and the 2 % added; what
                // the base feels peaks at the first sway as its effective
                // mass times that Q.
                let q = 1 / (PartMaterial.aluminum.lossFactor + 2 * study.damping)
                print("Dimensional: heat flowing loses " + found.modes.map { String(format: "%.2g", $0.thermoelastic ?? 0) }.joined(separator: ", "))
                check(study.damping == 0.02 && found.modes.allSatisfy {
                    let heat = $0.thermoelastic ?? 0
                    return heat > 0 && heat < PartMaterial.aluminum.lossFactor && abs(($0.quality ?? 0) - 1 / (1 / q + heat)) < 1e-6 * q
                }, String(format: "each mode's Q is aluminum's with 2 %% added, %.1f, and a little heat flowing", q))
                let first = found.modes[0]
                let peak = found.apparentMass(at: first.frequency, along: 0)
                print(String(format: "Dimensional: shaken along x: %.1f g slow, %.0f g at %.0f Hz, its effective mass %.1f g × Q %.0f",
                             found.apparentMass(at: first.frequency / 100, along: 0) * 1000, peak * 1000, first.frequency,
                             first.effectiveMass.x * 1000, first.quality ?? 0))
                check(abs(found.apparentMass(at: 1, along: 0) - found.mass) < 1e-3 * found.mass && abs(peak / (first.effectiveMass.x * q) - 1) < 0.02,
                      "the apparent mass is the parts' mass slow and the first sway's times its Q at it")
                check(found.spectrum.count > 300, "drawn at \(found.spectrum.count) frequencies")
                let table = DynamicReport.apparentMassTable(found.spectrum).split(separator: "\n")
                check(table.count == found.spectrum.count + 1 && table[0] == "Frequency (Hz),Along X (kg),Along Y (kg),Along Z (kg)"
                      && table.dropFirst().allSatisfy { $0.split(separator: ",").compactMap { Double($0) }.count == 4 },
                      "its figures copy as \(table.count - 1) rows of comma-separated values")
            case .shock:
                print(String(format: "Dimensional: a %.0f g %.0f ms half-sine along z: stress up to %.1f MPa at %.2f ms, shaken up to %.0f g, moves up to %.4f mm",
                             study.peak, study.duration, analysis.maxStress ?? .nan, (found.peak?.time ?? .nan) * 1000, found.maxAcceleration ?? .nan, analysis.maxDisplacement ?? .nan))
                check((analysis.maxStress ?? 0) > 0 && found.frames.count > 100, "the shock is followed in \(found.frames.count) moments")
            case .vibration:
                print(String(format: "Dimensional: input %.2f g RMS: stress up to %.1f MPa 3σ, shaken up to %.1f g RMS; Miles %.1f g RMS",
                             found.inputRMS, analysis.maxStress ?? .nan, found.maxAcceleration ?? .nan, found.miles ?? .nan))
                check(abs(found.inputRMS - 6.06) < 0.1 && (found.maxAcceleration ?? 0) > found.inputRMS, "the parts are shaken more than the base is")
            case .drop:
                let contact = found.contact.map { ($0.upperBound - $0.lowerBound) * 1e6 } ?? .nan
                print(String(format: "Dimensional: from %.0f mm at %.2f m/s: on the floor %.1f µs, slowed by %.0f g on average, pushed up to %.0f N, stress up to %.1f MPa, leaves at %.2f m/s, %d steps",
                             study.height, found.speed, contact, found.deceleration, found.peakForce, analysis.maxStress ?? .nan, found.rebound, found.steps))
                check(found.contact != nil && found.rebound > 0, "it lands and leaves the floor")
            case .stress:
                break
            }
            // Playing, the parts are drawn as they were with how they move;
            // still, as they are at the moment shown.
            let plays = kind != .vibration
            check(session.model.parts.contains { $0.motion != nil } == plays,
                  plays ? "the parts play: \(session.model.parts.compactMap { $0.motion.map { "\($0.shapes.count) shapes, \($0.weights.count) moments" } }.joined(separator: "; "))" : "a vibration does not play")
            study.animates = false
            contents.features[index].kind = .structural(.study(study))
            _ = await solve()
            guard let shown = session.evaluation.structural else { continue }
            check(!session.model.parts.contains { $0.motion != nil }, "and still, they do not")

            let evaluation = session.evaluation
            let canvasSize = CGSize(width: 900, height: 700)
            var viewpoint = Viewpoint()
            viewpoint.fit(evaluation.model.bounds)
            viewpoint.look(azimuth: -0.75, elevation: 0.35)
            var appearance = CanvasScene.Appearance()
            appearance.isLight = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua
            guard let image = try? await CanvasSnapshot.render(evaluation.model, viewpoint: viewpoint, appearance: appearance, size: canvasSize)
            else { check(false, "the canvas drew nothing"); continue }
            let canvas = ZStack(alignment: .topLeading) {
                Image(decorative: image, scale: 1).resizable().frame(width: canvasSize.width, height: canvasSize.height)
                if let range = shown.range {
                    StructuralLegend(analysis: shown, range: range).padding(16)
                        .frame(width: canvasSize.width, height: canvasSize.height, alignment: .bottomTrailing)
                }
            }
            .frame(width: canvasSize.width, height: canvasSize.height)
            .environment(\.colorScheme, appearance.isLight ? .light : .dark)
            let window = HStack(spacing: 0) {
                FeatureList(contents: contents, session: session, toggleHidden: { _ in }, toggleSuppressed: { _ in }, delete: { _ in })
                    .frame(width: 250)
                Divider()
                canvas
                Divider()
                Form {
                    FeatureInspector(
                        feature: contents.features[index], contents: contents, state: session.evaluation.states[made.id],
                        session: session, editSketch: { _ in }, update: { _, _ in }
                    )
                }
                .formStyle(.grouped)
                .frame(width: 360)
            }
            let path = "\(output)-\(kind.rawValue)\(isDelrin ? "-delrin" : "").png"
            CanvasSnapshot.writePNG(
                await structuralPicture(window, size: CGSize(width: 250 + 900 + 360 + 2, height: kind == .modes ? 1680 : 1100)), to: URL(fileURLWithPath: path)
            )
            print("Dimensional: wrote \(path)")
        }
        if failures > 0 { print("Dimensional: scenario failed with \(failures) wrong") }
        exit(failures == 0 ? 0 : 1)
    }

    static let structuralExample = """
    Bracket = body(material = "aluminum") {
      Base = box(length = 60, width = 50, height = 6, position = [30, 25, 3])
      Arm = box(length = 12, width = 20, height = 80, position = [30, 25, 46], union = false)
      Joined = union(Arm)
      Bolt1 = cylinder(radius = 3.3, height = 10, position = [12, 25, 3], union = false)
      Bolt2 = cylinder(radius = 3.3, height = 10, position = [48, 25, 3], union = false)
      Holes = cut([Bolt1, Bolt2])
    }
    Study = stress(resolution = 96) {
      Anchored = fixture(Bracket, faces = [Bolt1.side, Bolt2.side])
      Force = load(Bracket, faces = [Arm.end], force = [-200, 0, 0])
    }
    """
}
#endif

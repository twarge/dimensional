// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

#if DEBUG && os(macOS)
import AppKit
import DimensionalCore
import SwiftUI

extension SnapshotLauncher {
    /// A value changed while the model is being built, through the calls
    /// the window makes: that the build under way is stopped for it and
    /// does not have to finish first, that what ends up built is of the new
    /// value with nothing failed by the stopping, that a run of changes
    /// builds the last of them, that the main thread is free meanwhile,
    /// that the word at the foot of the canvas shows while the model is
    /// waited for and goes when it is in, and that a model quick to build
    /// is never stopped and never says it is building. Of The Widget, or
    /// of the document named.
    ///
    /// Pictures: out-capsule-light.png and out-capsule-dark.png, the word
    /// with its ring part filled and turning, over the canvas's gray.
    ///
    ///     DIMENSIONAL_SCENARIO=rebuild DIMENSIONAL_SNAPSHOT=out Dimensional [document]
    @MainActor
    static func rebuildScenario(output: String, input: String?) async {
        var failures = 0
        func check(_ isTrue: Bool, _ what: String) {
            print("Dimensional: \(isTrue ? "ok" : "FAILED"): \(what)")
            if !isTrue { failures += 1 }
        }
        func fail(_ why: String) -> Never {
            print("Dimensional: scenario failed: \(why)")
            exit(1)
        }
        func seconds(_ duration: Duration) -> String {
            String(format: "%.2f s", Double(duration.components.seconds) + Double(duration.components.attoseconds) * 1e-18)
        }
        let clock = ContinuousClock()

        guard let url = input.map({ URL(fileURLWithPath: $0) }) ?? DemoDocument.bundled else { fail("no document") }
        let document = DimensionalDocument()
        do {
            document.contents = try DocumentContents.open(url).contents
        } catch {
            fail("the document: \(error.localizedDescription)")
        }
        let name = url.deletingPathExtension().lastPathComponent
        let session = DocumentSession()
        // As a window builds: the model is not kept waiting on a study.
        session.solvesStudiesInBuild = false
        session.commit = { _, change in change(&document.contents) }
        session.amend = { before, after in
            guard document.contents == before else { return false }
            document.contents = after
            return true
        }

        // The value a change is made to: the one DIMENSIONAL_REBUILD_VALUE
        // names, or else the first that is how far something is extruded,
        // in the values of whatever the extrusion is in: the document, a
        // part or a body.
        let asked = ProcessInfo.processInfo.environment["DIMENSIONAL_REBUILD_VALUE"]
        func names(in scope: ValueScope) -> [String] {
            document.contents.values(in: scope).split(separator: "\n")
                .compactMap { $0.split(separator: "=").first.map { $0.trimmingCharacters(in: .whitespaces) } }
        }
        let chosen = document.contents.features.lazy.compactMap { feature -> (String, ValueScope)? in
            guard case .extrude = feature.kind else { return nil }
            let scope = document.contents.valueScope(of: feature.id)
            let used = Set(feature.formulas.values)
            return names(in: scope).first { used.contains($0) && (asked == nil || $0 == asked) }.map { ($0, scope) }
        }.first
        let value = chosen?.0 ?? asked ?? ""
        let scope = chosen?.1 ?? .document
        /// The document with the value named set to `millimeters`, and what
        /// it drives made to follow.
        func changing(_ value: String, to millimeters: Double) -> DocumentContents {
            var changed = document.contents
            let lines = changed.values(in: scope).split(separator: "\n", omittingEmptySubsequences: false).map { line in
                line.hasPrefix(value + " =") ? "\(value) = \(millimeters) mm" : String(line)
            }
            changed.setValues(lines.joined(separator: "\n"), in: scope)
            changed.resolveValues(since: document.contents)
            return changed
        }
        /// What the window's `edit` does, less Undo: the value named set to
        /// `millimeters`, and what it drives made to follow.
        func set(_ value: String, to millimeters: Double) {
            let changed = changing(value, to: millimeters)
            document.contents = changed
            session.documentChanged(to: changed)
            session.rebuild(changed, fileName: name)
        }
        /// How thick the solid the value drives was built: the height of
        /// the box round the first extrusion whose length is the value.
        func builtThickness(of value: String, in contents: DocumentContents) -> Double? {
            let driven = contents.features.first { feature in
                if case .extrude = feature.kind { feature.formulas.values.contains(value) } else { false }
            }
            guard let driven, let info = session.evaluation.states[driven.id]?.info else { return nil }
            return info.max.z - info.min.z
        }
        /// Waits while `going`, watching what the window would show and
        /// how long the main thread was kept from it at a time.
        struct Watched {
            var sawWord = false
            var sawShare = false
            var longestKept = Duration.zero
            /// How thick the value's solid was in each model shown.
            var thicknesses = [Double]()
            /// When each of those models came, from when the watch began.
            var came = [Duration]()
        }
        func watch(while going: () -> Bool) async -> Watched {
            var watched = Watched()
            var model = session.evaluation.model.id
            var last = clock.now
            let from = last
            while going() {
                try? await Task.sleep(for: .milliseconds(4))
                let now = clock.now
                watched.longestKept = max(watched.longestKept, now - last - .milliseconds(4))
                last = now
                if session.isSlow { watched.sawWord = true }
                if session.isSlow, session.progress != nil { watched.sawShare = true }
                if session.evaluation.model.id != model {
                    model = session.evaluation.model.id
                    watched.thicknesses.append(builtThickness(of: value, in: session.built) ?? .nan)
                    watched.came.append(now - from)
                }
            }
            return watched
        }

        guard !value.isEmpty, document.contents.values(in: scope).contains(value + " =") else {
            fail("the document has no value \(value.isEmpty ? "that is how far something is extruded" : "named \(value)")")
        }

        // Built whole by a session of its own: how long the model takes,
        // for what follows to be measured against.
        let reference = DocumentSession()
        reference.solvesStudiesInBuild = false
        var began = clock.now
        reference.rebuild(document.contents, fileName: name)
        var last = clock.now, kept = Duration.zero
        while reference.isBuilding {
            try? await Task.sleep(for: .milliseconds(4))
            kept = max(kept, clock.now - last - .milliseconds(4))
            last = clock.now
        }
        let whole = clock.now - began
        let features = document.contents.features.count
        print("Dimensional: \(name), \(features) features, built whole in \(seconds(whole)); "
            + "the main thread was kept \(seconds(kept)) at most")
        check(reference.hasBuilt && !reference.model.parts.isEmpty, "the model is built: \(reference.model.parts.count) parts")
        check(!reference.isSlow, "and the word is gone once it is")
        let failed = reference.evaluation.failures
        let parts = reference.model.parts.count

        // Built again from nothing, and the value changed when the build
        // is half way through its time (how far it has got by features
        // says little of that: a model's slow features may all come last).
        // The build under way is stopped, and the model that comes is of
        // the new value.
        session.documentChanged(to: document.contents)
        session.rebuild(document.contents, fileName: name)
        let untilUnderWay = clock.now
        while session.isBuilding, clock.now - untilUnderWay < whole / 2 {
            try? await Task.sleep(for: .milliseconds(2))
        }
        let midway = session.isBuilding
        let share = session.progress
        let stoppedBefore = session.buildsStopped
        began = clock.now
        set(value, to: 9)
        // The window goes on meanwhile: something is picked.
        let picked = document.contents.features.first { !$0.isSketch }
        session.selection = picked.map { [$0.id] } ?? []
        let untilStopped = clock.now
        while session.buildsStopped == stoppedBefore, session.isBuilding, clock.now - untilStopped < .seconds(30) {
            try? await Task.sleep(for: .milliseconds(2))
        }
        let stopAsked = clock.now - began
        check(midway, "the change comes while the model is being built, \(share.map { "\(Int($0 * 100))%" } ?? "some way") in")
        check(session.buildsStopped == stoppedBefore + 1, "and the build under way is told to stop, \(seconds(stopAsked)) after")
        check(!session.hasBuilt, "nothing of it is shown")
        var watched = await watch { session.isBuilding }
        let restarted = clock.now - began
        if let took = session.lastStopTook {
            print("Dimensional: the build stopped \(seconds(took)) after it was told to")
            check(took < .seconds(1), "which is within a moment")
        } else {
            check(false, "the build came back stopped")
        }
        print("Dimensional: the change came \(seconds(began - untilUnderWay)) into the build; models came \(watched.came.map(seconds)) after it stopped, \(session.evaluation.rebuilt) features rebuilt in the last")
        print("Dimensional: the model of the new value came \(seconds(restarted)) after the change; "
            + "the main thread was kept \(seconds(watched.longestKept)) at most")
        // How much sooner than a whole build depends on how much of what the
        // change leaves alone the stopped build had done; that it is not
        // waited for does not. A quarter over a whole build is the noise.
        check(restarted < whole + whole / 4 + DocumentSession.quickBuild,
              "no later than a whole build would be, the build under way not being waited for")
        check(session.built.buildsAlike(document.contents), "what is built is the document as it now is")
        check(builtThickness(of: value, in: document.contents).map { abs($0 - 9) < 1e-6 } ?? false,
              "and \(value) is built 9 thick: \(builtThickness(of: value, in: document.contents) ?? .nan)")
        check(session.model.parts.count == parts, "of as many parts as it was whole: \(session.model.parts.count)")
        check(session.evaluation.failures == failed, "nothing fails that did not: \(session.evaluation.failures) of \(failed)")
        check(!session.evaluation.states.values.contains { $0.error?.contains("stopped") == true || $0.error == "canceled" },
              "and no feature says its build was stopped")
        check(!watched.thicknesses.isEmpty && watched.thicknesses.allSatisfy { abs($0 - 9) < 1e-6 },
              "no model of the value as it was is ever shown: \(watched.thicknesses)")
        check(session.selection == Set(picked.map { [$0.id] } ?? []), "what was picked meanwhile is still picked")
        check(session.buildsGivenUp == 0, "no build was given up on")
        check(watched.sawWord, "the word was up while the model was waited for")
        check(watched.sawShare, "with how far the build had got")
        check(!session.isSlow && session.progress == nil, "and went when the model was in")

        // A run of changes, each made while the one before is building:
        // what is built in the end is the last.
        let stoppedBeforeRun = session.buildsStopped
        began = clock.now
        for thickness in [5.0, 5.5, 6.0, 6.5, 7.0] {
            set(value, to: thickness)
            try? await Task.sleep(for: .milliseconds(60))
        }
        watched = await watch { session.isBuilding }
        print("Dimensional: five changes 0.06 s apart were built in \(seconds(clock.now - began)), "
            + "\(watched.thicknesses.count) of them shown, with \(session.buildsStopped - stoppedBeforeRun) builds stopped")
        check(builtThickness(of: value, in: document.contents).map { abs($0 - 7) < 1e-6 } ?? false,
              "after a run of changes the last is what is built: \(builtThickness(of: value, in: document.contents) ?? .nan)")
        check(session.built.buildsAlike(document.contents) && session.evaluation.failures == failed,
              "and it is the document, with nothing failed that did not")
        check(session.buildsGivenUp == 0, "no build was given up on")

        // A window asks for its model more often than it changes it: asked
        // again and again for what is being built, a build is left to
        // finish, and builds once.
        let again = DocumentSession()
        again.solvesStudiesInBuild = false
        again.rebuild(document.contents, fileName: name)
        began = clock.now
        while again.isBuilding, clock.now - began < .seconds(120) {
            try? await Task.sleep(for: .milliseconds(100))
            again.rebuild(document.contents, fileName: name)
        }
        print("Dimensional: asked for again every 0.1 s, the model was built in \(seconds(clock.now - began))")
        check(again.hasBuilt && again.model.parts.count == parts && again.buildsStopped == 0,
              "a build asked for again as it is built is left to finish: \(again.buildsStopped) stopped, "
                  + "\(again.model.parts.count) parts")

        // Stopped by the user, as a click on the word or Escape does: the
        // build stops within a moment and nothing is built in its place,
        // however often the window asks for it, until it is asked for or
        // something else is to be built.
        func stoppable(_ stopping: DocumentSession) async -> Bool {
            let from = clock.now
            while !stopping.canStopBuild, stopping.isBuilding, clock.now - from < .seconds(60) {
                try? await Task.sleep(for: .milliseconds(4))
            }
            return stopping.canStopBuild
        }
        let stopping = DocumentSession()
        stopping.solvesStudiesInBuild = false
        began = clock.now
        stopping.rebuild(document.contents, fileName: name)
        check(await stoppable(stopping), "a build that has gone on long enough to be said to can be stopped")
        let stoppedAt = clock.now
        check(stopping.stopBuild(), "and is stopped when the user asks")
        while stopping.isBuilding, clock.now - stoppedAt < .seconds(30) {
            try? await Task.sleep(for: .milliseconds(4))
        }
        let stopTook = clock.now - stoppedAt
        print("Dimensional: stopped by the user \(seconds(stoppedAt - began)) in, it was over \(seconds(stopTook)) after")
        check(!stopping.isBuilding && stopTook < .seconds(1), "within a moment")
        check(stopping.isBuildHeld && !stopping.isSlow, "and is said to be stopped, no longer to be building")
        began = clock.now
        var builtSince = false
        while clock.now - began < .milliseconds(600) {
            stopping.rebuild(document.contents, fileName: name)
            builtSince = builtSince || stopping.isBuilding
            try? await Task.sleep(for: .milliseconds(100))
        }
        check(!builtSince && !stopping.hasBuilt, "asked for again and again by the window, it is not begun again")
        check(stopping.buildsStoppedByHand == 1 && stopping.buildsStopped == 0 && stopping.buildsGivenUp == 0,
              "one build stopped by the user, none for a change, none given up on")
        check(!stopping.stopBuild(), "with nothing under way there is nothing to stop")
        began = clock.now
        stopping.buildHeld()
        check(stopping.isBuilding && !stopping.isBuildHeld, "asked for, it is built")
        while stopping.isBuilding, clock.now - began < .seconds(120) {
            try? await Task.sleep(for: .milliseconds(4))
        }
        print("Dimensional: built when asked for in \(seconds(clock.now - began))")
        check(stopping.hasBuilt && stopping.model.parts.count == parts && stopping.built.buildsAlike(document.contents)
                  && stopping.evaluation.failures == failed,
              "whole, as the document is: \(stopping.model.parts.count) parts, \(stopping.evaluation.failures) failed")

        // Stopped, and then changed: the change is built, as ever.
        let changedAfter = DocumentSession()
        changedAfter.solvesStudiesInBuild = false
        changedAfter.rebuild(document.contents, fileName: name)
        check(await stoppable(changedAfter), "another build taking a while can be stopped")
        changedAfter.stopBuild()
        let thicker = changing(value, to: 9.5)
        changedAfter.rebuild(thicker, fileName: name)
        check(!changedAfter.isBuildHeld, "and a change made then is no longer stopped")
        began = clock.now
        while changedAfter.isBuilding, clock.now - began < .seconds(120) {
            try? await Task.sleep(for: .milliseconds(4))
        }
        check(changedAfter.hasBuilt && changedAfter.built == thicker && changedAfter.model.parts.count == parts,
              "but built: \(changedAfter.model.parts.count) parts")

        // A model quick to build, changed as fast as it can be: every
        // build is left to finish, as before builds could be stopped, and
        // nothing says it is building.
        let quick = DimensionalDocument()
        let small = DocumentSession()
        small.solvesStudiesInBuild = false
        do {
            quick.contents = try DocumentContents(script: """
            Block = body() {
              block = box(length = 30, width = 20, height = 10, position = [15, 10, 5])
              drill = cylinder(radius = 4, height = 30, position = [15, 10, 5], union = false)
              bored = cut([drill])
            }
            """)
        } catch {
            fail("the script: \(error)")
        }
        small.rebuild(quick.contents, fileName: "Quick")
        _ = await watch { small.isBuilding }
        var sawWord = false, models = 0, model = small.evaluation.model.id
        for step in 1...40 {
            if let index = quick.contents.features.firstIndex(where: { $0.name == "drill" }),
               case var .cylinder(cylinder) = quick.contents.features[index].kind {
                cylinder.radius = 4 + Double(step) * 0.05
                quick.contents.features[index].kind = .cylinder(cylinder)
            }
            small.rebuild(quick.contents, fileName: "Quick")
            try? await Task.sleep(for: .milliseconds(8))
            sawWord = sawWord || small.isSlow
            if small.evaluation.model.id != model {
                model = small.evaluation.model.id
                models += 1
            }
        }
        _ = await watch { small.isBuilding }
        check(small.buildsStopped == 0, "a quick model dragged through forty values has no build stopped: \(small.buildsStopped)")
        check(models >= 10, "and is shown at many of them as it goes: \(models)")
        check(!sawWord, "with nothing saying it is building")
        check(small.built == quick.contents, "and ends as the last of them")

        // The word itself, on the canvas's gray, light and dark.
        for (scheme, called) in [(ColorScheme.light, "light"), (.dark, "dark")] {
            let palette = CanvasPalette(scheme)
            let row = HStack(spacing: 24) {
                ForEach([Double?.some(0.4), nil], id: \.self) { share in
                    Shown(session: session, share: share)
                }
                BuildCapsule(session: session, stoppedForPicture: true)
            }
            .padding(24)
            .background(Color(white: palette.canvas))
            .environment(\.colorScheme, scheme)
            let host = NSHostingView(rootView: row)
            host.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            host.frame = CGRect(origin: .zero, size: host.fittingSize)
            let holder = NSWindow(
                contentRect: CGRect(origin: CGPoint(x: -4000, y: -4000), size: host.fittingSize),
                styleMask: [.borderless], backing: .buffered, defer: false
            )
            holder.contentView = host
            holder.orderFrontRegardless()
            host.layoutSubtreeIfNeeded()
            try? await Task.sleep(for: .milliseconds(400))
            if let picture = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                host.cacheDisplayLessGlass(in: host.bounds, to: picture)
                let path = "\(output)-capsule-\(called).png"
                try? picture.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
                print("Dimensional: wrote \(path)")
                check(host.fittingSize.height < 80 && host.fittingSize.width < 560,
                      "the word and its ring are small: \(host.fittingSize)")
            }
            holder.orderOut(nil)
        }

        print("Dimensional: \(failures == 0 ? "every check passed" : "\(failures) checks failed")")
        exit(failures == 0 ? 0 : 1)
    }

    /// The word as it is at a share of the build, or with none.
    private struct Shown: View {
        var session: DocumentSession
        var share: Double?

        var body: some View {
            BuildCapsule(session: session, shownForPicture: .some(share))
        }
    }
}
#endif

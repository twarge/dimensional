// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

#if DEBUG && os(macOS)
import AppKit
import DimensionalCore
import SwiftUI

extension SnapshotLauncher {
    /// The small pictures of what the studies found, which the sidebar
    /// shows under Mechanical and under Heat: of the bracket's stress and
    /// of a heated box, each made once with its study shut, when the
    /// picture draws the study on a copy of the parts, and once with it
    /// open, when the build has drawn it on them. The two are to come out
    /// alike. And the sidebar with the picture under the study, and with
    /// the study folded away and the picture with it, and of a study with
    /// nothing under it but the picture, which has its arrow too; a
    /// detector's spot folded away by its arrow, and a render's picture by
    /// its row's; the space
    /// held for a picture is as tall as the picture. Then the bracket open
    /// and drawn large, as loaded and with ten times the load: the highest
    /// tenth of the stress ringed, past yield striped, and no marker at
    /// the most stressed point, which a displacement still has.
    ///
    ///     DIMENSIONAL_SCENARIO=studypictures DIMENSIONAL_SNAPSHOT=out Dimensional
    ///         → out-light-sidebar.png, out-light-sidebar-folded.png, out-render-row.png, out-render-row-folded.png,
    ///           out-stress-shut.png, out-stress-open.png, out-stress-sidebar.png, out-stress-sidebar-folded.png,
    ///           out-stress-sidebar-bare.png, and the same of heat;
    ///           out-ringed-1.png, out-ringed-10.png
    @MainActor
    static func studyPicturesScenario(output: String) async {
        var failures = 0
        func check(_ isTrue: Bool, _ what: String) {
            print("Dimensional: \(isTrue ? "ok" : "FAILED"): \(what)")
            if !isTrue { failures += 1 }
        }
        /// A view drawn as the window would, in a window of its own.
        func drawn(_ view: some View, _ size: CGSize) async -> CGImage? {
            let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height)
                .background(Color(nsColor: .windowBackgroundColor)))
            host.frame = CGRect(origin: .zero, size: size)
            let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            try? await Task.sleep(for: .milliseconds(400))
            guard let drawn = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return nil }
            host.cacheDisplayLessGlass(in: host.bounds, to: drawn)
            return drawn.cgImage
        }
        var anyPicture: CGImage?
        for (name, script) in [("stress", structuralExample), ("heat", thermalExample)] {
            var made = [CGImage]()
            for isOpen in [false, true] {
                guard var contents = try? DocumentContents(script: script),
                      let index = contents.features.firstIndex(where: \.isStudyHead) else {
                    check(false, "\(name): the example has a study")
                    continue
                }
                // A study is open while it is not hidden.
                contents.features[index].isHidden = !isOpen
                if case var .structural(.study(study)) = contents.features[index].kind {
                    // Without the faint parts as they were, which only the
                    // open study draws.
                    study.ghost = false
                    contents.features[index].kind = .structural(.study(study))
                }
                let study = contents.features[index].id
                let session = DocumentSession()
                session.documentChanged(to: contents)
                session.rebuild(contents, fileName: "Pictures.dimensional")
                let began = Date()
                try? await Task.sleep(for: .milliseconds(50))
                while session.isBuilding, Date().timeIntervalSince(began) < 600 {
                    try? await Task.sleep(for: .milliseconds(100))
                }
                let state = isOpen ? "open" : "shut"
                let isPainted = session.model.parts.contains { !$0.warmth.isEmpty }
                check(isPainted == isOpen, "\(name), \(state): the parts are \(isPainted ? "" : "not ")in the study's colors")
                // Light or dark as the window would be.
                let isLight = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua
                await session.studyPictures.refresh(session.evaluation, isLight: isLight)
                guard let picture = session.studyPictures.pictures[study] else {
                    check(false, "\(name), \(state): the study has its picture")
                    continue
                }
                anyPicture = picture
                check(picture.width == 360 && picture.height == 240,
                      "\(name), \(state): a picture of \(picture.width) × \(picture.height), as its space is held")
                CanvasSnapshot.writePNG(picture, to: URL(fileURLWithPath: "\(output)-\(name)-\(state).png"))
                made.append(picture)
                // Changed, the study is solved again; until it has been, what
                // it found last stands in the sidebar, faded.
                var stale = session.evaluation
                if name == "stress" {
                    var unsolved = StructuralAnalysis(study: study)
                    unsolved.isSolved = false
                    stale.structural = unsolved
                    check(
                        NSHostingView(rootView: StressPreview(analysis: unsolved, picture: picture).frame(width: 214)).fittingSize.height > 100,
                        "\(name), \(state): being solved again, the sidebar shows what it found last"
                    )
                } else if var unsolved = stale.thermal {
                    unsolved.isSolved = false
                    unsolved.bodies = []
                    stale.thermal = unsolved
                }
                await session.studyPictures.refresh(stale, isLight: isLight)
                check(session.studyPictures.pictures[study] === picture, "\(name), \(state): being solved again, it keeps its picture")
                await session.studyPictures.refresh(session.evaluation, isLight: isLight)
                guard !isOpen else { continue }
                // The sidebar as the window has it, the picture under the study.
                let list = FeatureList(
                    contents: contents, session: session, toggleHidden: { _ in }, toggleSuppressed: { _ in }, delete: { _ in }
                )
                let size = CGSize(width: 270, height: 520)
                let host = NSHostingView(rootView: AnyView(list.frame(width: size.width, height: size.height)
                    .background(Color(nsColor: .windowBackgroundColor))))
                host.frame = CGRect(origin: .zero, size: size)
                let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
                window.contentView = host
                // And with the study's row folded away, which takes the
                // picture with it.
                var sidebars = [CGImage]()
                for folded in [false, true] {
                    if folded { session.collapsedRows.insert(study.uuidString) }
                    host.layoutSubtreeIfNeeded()
                    try? await Task.sleep(for: .milliseconds(400))
                    if let drawn = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                        host.cacheDisplayLessGlass(in: host.bounds, to: drawn)
                        if let image = drawn.cgImage {
                            sidebars.append(image)
                            CanvasSnapshot.writePNG(image, to: URL(fileURLWithPath: "\(output)-\(name)-sidebar\(folded ? "-folded" : "").png"))
                        }
                    }
                }
                session.collapsedRows.remove(study.uuidString)
                if sidebars.count == 2 {
                    let (_, differing) = pictureDifference(sidebars[0], sidebars[1])
                    check(differing > 0.01, String(format: "%@: folding the study takes its picture away, %.0f %% of the sidebar changing", name, differing * 100))
                }
                // A study with nothing under it but what it found, which
                // has its arrow to fold that away too.
                let bare = FeatureList(
                    contents: DocumentContents(features: contents.features.filter { !$0.isCondition }),
                    session: session, toggleHidden: { _ in }, toggleSuppressed: { _ in }, delete: { _ in }
                )
                host.rootView = AnyView(bare.frame(width: size.width, height: size.height)
                    .background(Color(nsColor: .windowBackgroundColor)))
                host.layoutSubtreeIfNeeded()
                try? await Task.sleep(for: .milliseconds(400))
                if let drawn = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                    host.cacheDisplayLessGlass(in: host.bounds, to: drawn)
                    if let image = drawn.cgImage {
                        CanvasSnapshot.writePNG(image, to: URL(fileURLWithPath: "\(output)-\(name)-sidebar-bare.png"))
                    }
                }
                // The space held for a picture, as tall as the picture.
                for width in [150.0, 214] {
                    let held = NSHostingView(rootView: SidebarPicture(image: nil, aspect: StudyPictures.aspect).frame(width: width))
                    let shown = NSHostingView(rootView: SidebarPicture(image: picture, aspect: StudyPictures.aspect).frame(width: width))
                    check(abs(held.fittingSize.height - shown.fittingSize.height) < 0.5,
                          "\(name): \(Int(width)) points across, the space held is \(held.fittingSize.height) points tall and the picture \(shown.fittingSize.height)")
                }
            }
            if made.count == 2 {
                let (mean, differing) = pictureDifference(made[0], made[1])
                check(mean < 0.02 && differing < 0.03, String(
                    format: "%@: drawn on a copy of the parts as the build draws it: they differ by %.2f %% on average, %.2f %% of the picture noticeably",
                    name, mean * 100, differing * 100
                ))
            }
        }
        for times in [1.0, 10] {
            guard var contents = try? DocumentContents(script: structuralExample) else { continue }
            for at in contents.features.indices {
                if case var .structural(.load(load)) = contents.features[at].kind, case let .force(force) = load.kind {
                    load.kind = .force(force * times)
                    contents.features[at].kind = .structural(.load(load))
                }
            }
            let session = DocumentSession()
            session.documentChanged(to: contents)
            session.rebuild(contents, fileName: "Ringed.dimensional")
            try? await Task.sleep(for: .milliseconds(50))
            while session.isBuilding { try? await Task.sleep(for: .milliseconds(100)) }
            let model = session.model
            let most = model.parts.flatMap(\.highest).max() ?? 0
            let ringed = model.parts.filter { $0.highest.contains { $0 >= 1 } }
            check(!ringed.isEmpty && most >= 1, String(format: "%gx: the most stressed tenth of the parts is on %d of them, up to %.2f times where it begins", times, ringed.count, most))
            check(!model.parts.contains { $0.isStudyGlyph && $0.object.name.hasSuffix(".max") }, "\(Int(times))x: and nothing marks the most stressed point")
            if times > 1 {
                check(model.parts.contains { $0.yielding.contains { $0 > 1 } }, "\(Int(times))x: past yield, which is striped")
            }
            var viewpoint = Viewpoint()
            viewpoint.apply(.isometric)
            viewpoint.fit(model.bounds)
            viewpoint.fitRadius = model.bounds.radius * 0.8
            var appearance = CanvasScene.Appearance()
            appearance.isLight = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua
            if let image = try? await CanvasSnapshot.render(model, viewpoint: viewpoint, appearance: appearance, size: CGSize(width: 900, height: 700)) {
                CanvasSnapshot.writePNG(image, to: URL(fileURLWithPath: "\(output)-ringed-\(Int(times)).png"))
            }
            if times == 1, let index = contents.features.firstIndex(where: \.isStudyHead),
               case var .structural(.study(study)) = contents.features[index].kind {
                // Colored by how far it moves: the largest is marked, and
                // nothing is ringed.
                study.quantity = .displacement
                contents.features[index].kind = .structural(.study(study))
                session.rebuild(contents, fileName: "Ringed.dimensional")
                try? await Task.sleep(for: .milliseconds(50))
                while session.isBuilding { try? await Task.sleep(for: .milliseconds(100)) }
                check(session.model.parts.contains { $0.isStudyGlyph && $0.object.name.hasSuffix(".max") }
                      && session.model.parts.allSatisfy(\.highest.isEmpty),
                      "colored by displacement, the largest is marked and nothing is ringed")
            }
        }
        // The detector's spot, folded away by the detector's arrow.
        if let contents = try? DocumentContents(script: """
            Lens = lens(front = 51.5, back = -51.5, thickness = 5.3, diameter = 25.4, material = "glass", axis = [0, 1, 0], angle = 90deg)
            On Axis = lightSource(shape = point, halfAngle = 5deg, rays = 61, wavelength = 587.6, position = [-100, 0, 0], axis = [0, 1, 0], angle = 90deg)
            Image Plane = detector(width = 16, height = 16, focus = follow, position = [100, 0, 0], axis = [0, 1, 0], angle = 90deg)
            """), let detector = contents.features.first(where: { if case .detector = $0.kind { true } else { false } }) {
            let session = DocumentSession()
            session.documentChanged(to: contents)
            session.rebuild(contents, fileName: "Light.dimensional")
            try? await Task.sleep(for: .milliseconds(50))
            while session.isBuilding { try? await Task.sleep(for: .milliseconds(100)) }
            check(session.evaluation.optics?.spot?.points.isEmpty == false, "light: the detector has a spot")
            let list = FeatureList(
                contents: contents, session: session, toggleHidden: { _ in }, toggleSuppressed: { _ in }, delete: { _ in }
            )
            var sidebars = [CGImage]()
            for folded in [false, true] {
                if folded { session.collapsedRows.insert(detector.id.uuidString) }
                if let image = await drawn(list, CGSize(width: 270, height: 420)) {
                    sidebars.append(image)
                    CanvasSnapshot.writePNG(image, to: URL(fileURLWithPath: "\(output)-light-sidebar\(folded ? "-folded" : "").png"))
                }
            }
            if sidebars.count == 2 {
                let (_, differing) = pictureDifference(sidebars[0], sidebars[1])
                check(differing > 0.01, String(format: "light: folding the detector takes its spot away, %.0f %% of the sidebar changing", differing * 100))
            }
        } else {
            check(false, "light: the example reads, with a detector")
        }
        // A render's or a drawing's picture, folded away by its row's arrow.
        if let anyPicture {
            let session = DocumentSession(), id = UUID()
            func row() -> some View {
                SidebarOpenRow(
                    id: id, session: session, title: "Render", symbol: "photo", isOpen: false, preview: anyPicture,
                    foldsPicture: true, openHelp: "", placeholder: "Render", toggle: {}
                )
                .frame(width: 240)
            }
            let shown = NSHostingView(rootView: row()).fittingSize.height
            session.collapsedRows.insert(SidebarOpenRow<EmptyView>.pictureID(id))
            let folded = NSHostingView(rootView: row()).fittingSize.height
            check(shown > folded + 50, "a render's row folded is \(folded) points tall, its picture shown \(shown)")
            session.collapsedRows.remove(SidebarOpenRow<EmptyView>.pictureID(id))
            for isFolded in [false, true] {
                if isFolded { session.collapsedRows.insert(SidebarOpenRow<EmptyView>.pictureID(id)) }
                if let image = await drawn(List { row() }, CGSize(width: 270, height: 200)) {
                    CanvasSnapshot.writePNG(image, to: URL(fileURLWithPath: "\(output)-render-row\(isFolded ? "-folded" : "").png"))
                }
            }
        }
        print("Dimensional: \(failures == 0 ? "every check passed" : "\(failures) checks failed")")
        exit(failures == 0 ? 0 : 1)
    }

    /// How far apart two pictures of a size are: the mean difference of
    /// their colors, from 0 to 1, and the part of the picture where they
    /// differ by more than a tenth.
    static func pictureDifference(_ a: CGImage, _ b: CGImage) -> (mean: Double, differing: Double) {
        let (width, height) = (a.width, a.height)
        guard b.width == width, b.height == height else { return (1, 1) }
        func pixels(_ image: CGImage) -> [UInt8] {
            var bytes = [UInt8](repeating: 0, count: width * height * 4)
            bytes.withUnsafeMutableBytes { buffer in
                let context = CGContext(
                    data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                )
                context?.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            }
            return bytes
        }
        let (first, second) = (pixels(a), pixels(b))
        var total = 0.0
        var differing = 0
        for pixel in 0..<(width * height) {
            var most = 0.0
            for channel in 0..<3 {
                let difference = abs(Double(first[pixel * 4 + channel]) - Double(second[pixel * 4 + channel])) / 255
                total += difference
                most = max(most, difference)
            }
            if most > 0.1 { differing += 1 }
        }
        let count = Double(width * height)
        return (total / (count * 3), Double(differing) / count)
    }
}
#endif

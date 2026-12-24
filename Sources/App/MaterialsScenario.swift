// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

#if DEBUG && os(macOS)
import AppKit
import DimensionalCore
import SwiftUI
import simd

/// The first menu to open, closed again at once.
@MainActor
private final class MenuWatch: NSObject {
    var opened: NSMenu?

    @objc func began(_ note: Notification) {
        guard opened == nil, let menu = note.object as? NSMenu else { return }
        opened = menu
        menu.cancelTrackingWithoutAnimation()
    }
}

extension SnapshotLauncher {
    /// The Materials sidebar, used as the window uses it: a plate, a boss
    /// on its top face and a block beside, all of no material at first. The
    /// plate, picked by a face, is made aluminum with a click; the boss and
    /// the block, selected together, brass; wood dropped on the block from
    /// the panel makes it wood; and the plate cleared again. Then a material
    /// of the design's own, derived from brass, is made, given to the boss,
    /// changed, and kept while the boss is made of it. Checks what the
    /// panel lists as used and what the design weighs at each step, and
    /// writes the canvas and the panel: out-1-canvas.png, out-2-panel.png.
    ///
    ///     DIMENSIONAL_SCENARIO=materials DIMENSIONAL_SNAPSHOT=out Dimensional
    @MainActor
    static func materialsScenario(output: String) async {
        let document = DimensionalDocument()
        let session = DocumentSession()
        session.commit = { _, change in change(&document.contents) }
        let size = CGSize(width: 1200, height: 800)
        session.viewpoint.aspect = Float(size.width / size.height)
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
        var window: DocumentView { DocumentView(document: document, session: session) }
        var solids: [MaterialsPanel.Solid] { MaterialsPanel.solids(in: document.contents, session: session) }
        func made(_ id: UUID) -> PartMaterial? { solids.first { $0.id == id }?.material }
        func usage() -> String {
            MaterialsPanel.usage(of: solids)
                .map { "\($0.material?.title ?? "None") \($0.solids.count)" }.joined(separator: ", ")
        }
        func number(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(0...1))) }

        // The plate, 60 × 60 × 10.
        var outline = Feature.Sketch()
        let corners = [SIMD2(0.0, 0), SIMD2(60, 0), SIMD2(60, 60), SIMD2(0, 60)]
        for index in 0..<4 { outline.add(.line(from: corners[index], to: corners[(index + 1) % 4])) }
        let sketch = document.contents.add(.sketch(outline), named: "Sketch")
        var extrude = Feature.Extrude(sketch: sketch.id)
        extrude.extent = .length(10)
        let pad = document.contents.add(.extrude(extrude), named: "Plate")
        if let index = document.contents.features.firstIndex(where: { $0.id == pad.id }) {
            document.contents.features[index].bodyName = "Plate"
        }
        await settle()
        guard let plate = session.evaluation.partID(of: pad.id),
              let top = session.model.parts.first(where: { $0.id == plate })?.mesh.vertices.first(where: { $0.normal.z > 0.99 })?.faceID,
              let topName = session.state(of: pad.id)?.topology?.reference(toFace: Int(top))
        else { fail("the plate has no top face") }
        // A boss on its top face, a solid of its own, and a block beside.
        var circle = Feature.Sketch()
        circle.add(.circle(center: SIMD2(0, 0), radius: 8))
        circle.attachment = Feature.Sketch.Attachment(face: topName)
        let bossSketch = document.contents.add(.sketch(circle), named: "Boss Sketch")
        var bossExtrude = Feature.Extrude(sketch: bossSketch.id)
        bossExtrude.extent = .length(12)
        let boss = document.contents.add(.extrude(bossExtrude), named: "Boss")
        var box = Feature.Box()
        box.length = 20
        box.width = 20
        box.height = 20
        box.corner = Placement(position: SIMD3(80, 20, 0))
        let block = document.contents.add(.box(box), named: "Block")
        await settle()
        session.viewpoint.fit(session.model.bounds)
        session.viewpoint.azimuth += 0.35

        check(solids.count == 3, "the panel lists three solids: \(solids.map(\.label))")
        check(usage() == "None 3", "all of no material at first: \(usage())")

        // The plate picked by its top face, as a click on the canvas picks
        // it: a click on Aluminum makes it of aluminum.
        session.subSelection = [DimensionalSubElement(objectID: plate, element: .face(Int(top)))]
        var targets = MaterialsPanel.targets(in: document.contents, session: session, among: solids)
        check(targets.map(\.id) == [pad.id], "a face picked stands for its solid: \(targets.map(\.label))")
        window.applyMaterial(.aluminum, to: targets.map(\.id))
        await settle()
        check(made(pad.id) == .aluminum, "a click on Aluminum makes the plate aluminum")
        let plateMass = solids.first { $0.id == pad.id }?.mass ?? 0
        check(abs(plateMass - 60 * 60 * 10 * PartMaterial.aluminum.properties.density * 1e-6) < 0.5,
              "and it weighs \(number(plateMass)) g")

        // The boss and the block selected together, both made brass.
        session.subSelection = []
        session.selection = [boss.id, block.id]
        targets = MaterialsPanel.targets(in: document.contents, session: session, among: solids)
        check(Set(targets.map(\.id)) == [boss.id, block.id], "two solids selected are both given it")
        window.applyMaterial(.brass, to: targets.map(\.id))
        await settle()
        check(made(boss.id) == .brass && made(block.id) == .brass && made(pad.id) == .aluminum,
              "the boss and the block are brass, and the plate still aluminum")
        check(usage() == "Brass 2, Aluminum 1", "brass, used most, first: \(usage())")

        // Wood dragged from the panel and let go of over the block.
        session.selection = []
        guard let at = session.viewpoint.project(SIMD3<Float>(90, 30, 10), in: size, model: session.model) else {
            fail("the block is off screen")
        }
        check(window.dropMaterial([MaterialDrag.token(.wood)], at: at, in: size), "wood is let go of over the block")
        await settle()
        check(made(block.id) == .wood && made(boss.id) == .brass, "the block is wood, and the boss still brass")
        check(!window.dropMaterial(["some text"], at: at, in: size), "text from elsewhere is not a material")
        check(usage() == "Aluminum 1, Brass 1, Wood 1", "each used once, by name: \(usage())")
        if let index = document.contents.features.firstIndex(where: { $0.id == block.id }) {
            document.contents.features[index].isHidden = true
            await settle()
            check(usage() == "Aluminum 1, Brass 1, Wood 1", "and still with the block hidden: \(usage())")
            document.contents.features[index].isHidden = false
            await settle()
        }
        let total = solids.compactMap(\.mass).reduce(0, +)
        print("Dimensional: the design weighs \(number(total)) g")

        // The pictures: the canvas, with nothing selected to tint what it
        // is made of, and the panel with the boss selected.
        session.selection = []
        await settle()
        do {
            var appearance = CanvasScene.Appearance(drawStyle: session.viewpoint.drawStyle, selectedObjects: session.selectedParts)
            appearance.isLight = Self.isLight
            appearance.lines = session.viewpoint.lines
            var viewpoint = session.viewpoint
            viewpoint.aspect = Float(size.width / size.height)
            let image = try await CanvasSnapshot.render(session.model, viewpoint: viewpoint, appearance: appearance, size: size)
            let path = "\(output)-1-canvas.png"
            CanvasSnapshot.writePNG(image, to: URL(fileURLWithPath: path))
            print("Dimensional: wrote \(path)")
        } catch {
            fail(error.localizedDescription)
        }
        session.selection = [boss.id]
        do {
            let panel = CGSize(width: 320, height: 1300)
            let blank = CGContext(
                data: nil, width: Int(panel.width), height: Int(panel.height), bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )!
            blank.setFillColor(Self.isLight ? .white : CGColor(gray: 0.12, alpha: 1))
            blank.fill(CGRect(origin: .zero, size: panel))
            let view = MaterialsPanel(contents: document.contents, session: session, shown: .brass, apply: { _, _ in })
            let host = NSHostingView(rootView: view.frame(width: panel.width, height: panel.height))
            host.frame = CGRect(origin: .zero, size: panel)
            let holder = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            holder.contentView = host
            host.layoutSubtreeIfNeeded()
            try? await Task.sleep(for: .milliseconds(200))
            if let drawn = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                host.cacheDisplayLessGlass(in: host.bounds, to: drawn)
                if let image = drawn.cgImage {
                    let path = "\(output)-2-panel.png"
                    CanvasSnapshot.writePNG(image, to: URL(fileURLWithPath: path))
                    print("Dimensional: wrote \(path)")
                }
            }
        }

        // The plate cleared: of no material, last in the list, and not
        // weighed in the whole.
        window.applyMaterial(nil, to: [pad.id])
        await settle()
        check(made(pad.id) == nil && usage() == "Brass 1, Wood 1, None 1", "the plate cleared goes last: \(usage())")
        check(solids.compactMap(\.mass).count == 2, "and is not weighed")

        // A material of the design's own, derived from brass and saying
        // only its density: the boss made of it weighs by that, a change
        // to it shows in the boss, and it stays while the boss is of it.
        let brassMass = solids.first { $0.id == boss.id }?.mass ?? 0
        var dense = DocumentMaterial(name: "Dense Brass", base: "brass")
        dense.figures[.density] = 2 * PartMaterial.brass.properties.density
        check(window.setMaterials([dense], as: "New Material") == nil, "a material derived from brass is made")
        if let made = document.contents.material(named: "dense brass") { window.applyMaterial(made, to: [boss.id]) }
        await settle()
        check(made(boss.id)?.name == "Dense Brass" && usage() == "Dense Brass 1, Wood 1, None 1",
              "the boss is made of the design's own: \(usage())")
        var bossMass = solids.first { $0.id == boss.id }?.mass ?? 0
        check(brassMass > 0 && abs(bossMass - 2 * brassMass) < 1e-6 * brassMass, "and weighs twice what it did in brass: \(number(bossMass)) g")
        check(made(boss.id)?.properties.youngsModulus == PartMaterial.brass.properties.youngsModulus && made(boss.id)?.isMetal == true,
              "with all else brass's")
        func groups() -> [String] { document.contents.materialGroups.filter { $0.materials.contains { !$0.isBuiltIn } }.map(\.name) }
        check(groups() == ["Metals"], "it is in brass's group: \(groups())")
        dense.group = "Heavy Alloys"
        check(window.setMaterials([dense], as: "Change Material Group") == nil && groups() == ["Heavy Alloys"],
              "and is put in one of its own: \(groups())")
        // The Inspector's menu of them: a submenu for each group, and a
        // choice in one gives the material.
        do {
            var chosen: PartMaterial?
            let menu = MaterialMenu(
                title: "Material", none: "None", groups: document.contents.materialGroups, selection: made(boss.id)
            ) { chosen = $0 }
            let host = NSHostingView(rootView: menu)
            host.frame = CGRect(origin: .zero, size: host.fittingSize)
            let holder = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            holder.contentView = host
            host.layoutSubtreeIfNeeded()
            try? await Task.sleep(for: .milliseconds(200))
            /// As opening it does: SwiftUI fills a menu when it is asked for.
            func items(_ menu: NSMenu?) -> [NSMenuItem] {
                guard let menu else { return [] }
                menu.delegate?.menuNeedsUpdate?(menu)
                menu.update()
                return menu.items.filter { !$0.isSeparatorItem && !$0.isHidden && !$0.title.isEmpty }
            }
            // Pressed, and closed again as soon as it opens.
            let watch = MenuWatch()
            NotificationCenter.default.addObserver(
                watch, selector: #selector(MenuWatch.began), name: NSMenu.didBeginTrackingNotification, object: nil
            )
            holder.orderBack(nil)
            try? await Task.sleep(for: .milliseconds(100))
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                guard let event = NSEvent.mouseEvent(
                    with: type, location: CGPoint(x: host.frame.maxX - 14, y: host.frame.midY), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: holder.windowNumber, context: nil,
                    eventNumber: 0, clickCount: 1, pressure: 1
                ) else { continue }
                NSApp.postEvent(event, atStart: false)
            }
            for _ in 0..<40 where watch.opened == nil { try? await Task.sleep(for: .milliseconds(50)) }
            NotificationCenter.default.removeObserver(watch)
            holder.orderOut(nil)
            check(watch.opened != nil, "the material menu opens")
            let top = items(watch.opened)
            let submenus = top.filter(\.hasSubmenu)
            check(submenus.map(\.title) == ["Metals", "Plastics", "Glass", "Ceramics & Crystals", "Other", "Heavy Alloys"],
                  "the material menu has a submenu for each group: \(top.map(\.title))")
            let heavy = items(submenus.last?.submenu)
            check(heavy.map(\.title) == ["Dense Brass"] && heavy.first?.state == .on, "the boss's own is checked in its group: \(heavy.map(\.title))")
            let metals = items(submenus.first?.submenu)
            check(metals.map(\.title) == ["Aluminum", "Copper", "Brass", "Steel", "Stainless Steel", "Cast Iron"],
                  "and Metals has the metals: \(metals.map(\.title))")
            if let steel = metals.firstIndex(where: { $0.title == "Steel" }), let menu = metals[steel].menu {
                menu.performActionForItem(at: menu.index(of: metals[steel]))
            }
            try? await Task.sleep(for: .milliseconds(50))
            check(chosen == .steel, "choosing Steel there gives steel: \(chosen?.title ?? "nothing")")
        }
        dense.figures[.density] = 3 * PartMaterial.brass.properties.density
        check(window.setMaterials([dense], as: "Change Material") == nil, "its density is changed")
        await settle()
        bossMass = solids.first { $0.id == boss.id }?.mass ?? 0
        check(abs(bossMass - 3 * brassMass) < 1e-6 * brassMass, "and the boss weighs by it: \(number(bossMass)) g")
        let refused = window.setMaterials([], as: "Delete Material")
        check(refused != nil && document.contents.materials.count == 1, "it is not deleted while the boss is made of it: \(refused ?? "deleted")")
        window.applyMaterial(.brass, to: [boss.id])
        check(window.setMaterials([], as: "Delete Material") == nil && document.contents.materials.isEmpty, "and is once nothing is")

        print("Dimensional: \(failures == 0 ? "every check passed" : "\(failures) checks failed")")
        exit(failures == 0 ? 0 : 1)
    }
}
#endif

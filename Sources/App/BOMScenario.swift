// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

#if DEBUG && os(macOS)
import AppKit
import DimensionalCore
import SwiftUI

extension SnapshotLauncher {
    /// Bills of materials as the window shows them: the sidebar with its
    /// list of them, the table of the one that is up, and its settings in
    /// the Inspector. Of the document given, read and not changed, with a
    /// structured list of everything and a flattened one; and of a small
    /// frame with screws, a list of everything costed with a margin on the
    /// hardware, and a list of the hardware alone.
    ///
    ///     DIMENSIONAL_SCENARIO=bom DIMENSIONAL_SNAPSHOT=out Dimensional [model]   → out-1-structured.png …
    @MainActor
    static func bomScenario(output: String, input: String?) async {
        func fail(_ why: String) -> Never {
            print("Dimensional: scenario failed: \(why)")
            exit(1)
        }
        let size = CGSize(width: 1640, height: 860)
        func picture(_ view: some View) async -> CGImage {
            let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height)
                .background(Color(nsColor: .windowBackgroundColor)))
            host.frame = CGRect(origin: .zero, size: size)
            let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            try? await Task.sleep(for: .milliseconds(400))
            guard let drawn = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { fail("nothing was drawn") }
            host.cacheDisplayLessGlass(in: host.bounds, to: drawn)
            guard let image = drawn.cgImage else { fail("nothing was drawn") }
            return image
        }
        func shot(_ contents: DocumentContents, open: UUID, row: String? = nil, _ name: String) async {
            let session = DocumentSession()
            session.documentChanged(to: contents)
            session.openBOM = open
            session.bomRow = row
            guard let bom = contents.bom(open) else { fail("no list") }
            let view = HStack(spacing: 0) {
                FeatureList(contents: contents, session: session, toggleHidden: { _ in }, toggleSuppressed: { _ in }, delete: { _ in })
                    .frame(width: 270)
                Divider()
                BOMTableView(bom: bom, contents: contents, session: session)
                Divider()
                Form {
                    BOMInspector(bom: bom, contents: contents, session: session, edit: { _, _ in }, exportCSV: {})
                }
                .formStyle(.grouped)
                .frame(width: 330)
            }
            let path = "\(output)-\(name).png"
            CanvasSnapshot.writePNG(await picture(view), to: URL(fileURLWithPath: path))
            let table = contents.table(of: bom)
            print("Dimensional: wrote \(path): \(table.itemCount) items, \(table.rows.count) rows")
        }

        if let input {
            var contents: DocumentContents
            do { contents = try DocumentContents.open(URL(fileURLWithPath: input)).contents } catch {
                fail(error.localizedDescription)
            }
            var all = contents.addBOM(named: "Assembly")
            all.layout = .structured
            all.buildQuantity = 2
            contents.boms.lists[0] = all
            let flat = contents.addBOM(named: "Parts to Order")
            await shot(contents, open: all.id, "1-structured")
            await shot(contents, open: flat.id, "2-flattened")
        }

        let frame = """
        Frame = part() {
          Base Plate = body() {
            plate = box(length = 120, width = 80, height = 6, position = [60, 40, 3])
          }
          Leg = body() {
            leg = cylinder(radius = 6, height = 60, position = [0, 0, 30])
          }
          Leg 2 = instance(Leg.leg, position = [100, 0, 0])
          Leg 3 = instance(Leg.leg, position = [0, 60, 0])
          Leg 4 = instance(Leg.leg, position = [100, 60, 0])
          s1 = fastener("ISO4762", size = "M5", length = 16, position = [0, 0, 6])
          s2 = fastener("ISO4762", size = "M5", length = 16, position = [100, 0, 6])
          s3 = fastener("ISO4762", size = "M5", length = 16, position = [0, 60, 6])
          s4 = fastener("ISO4762", size = "M5", length = 16, position = [100, 60, 6])
          w1 = fastener("ISO7089", size = "M5", position = [0, 0, 6])
          w2 = fastener("ISO7089", size = "M5", position = [100, 0, 6])
          w3 = fastener("ISO7089", size = "M5", position = [0, 60, 6])
          w4 = fastener("ISO7089", size = "M5", position = [100, 60, 6])
          Sensor Mount = part() {
            Bracket = body() {
              bracket = box(length = 30, width = 20, height = 3, position = [15, 10, 1.5])
            }
            IMU Breakout = importStep(text = "")
            m1 = fastener("ISO7380-1", size = "M3", length = 8, position = [5, 5, 3])
            m2 = fastener("ISO7380-1", size = "M3", length = 8, position = [25, 5, 3])
          }
          Sensor Mount 2 = instance(Sensor Mount, position = [60, 0, 6])
        }
        """
        var contents: DocumentContents
        do { contents = try DocumentContents(script: frame, settling: false) } catch { fail(error.localizedDescription) }
        func cost(_ key: String, _ amount: Double, pack: Int? = nil, number: String = "", vendor: String = "") {
            var info = contents.bomInfo(key)
            info.unitCost = amount
            info.packSize = pack
            info.partNumber = number
            info.vendor = vendor
            contents.setBOMInfo(info, for: key)
        }
        cost("plate", 38, number: "FR-001")
        cost("leg", 6.5, number: "FR-002")
        cost("bracket", 4.2, number: "SM-001")
        cost("IMU Breakout", 29.95, number: "IMU-9DOF", vendor: "Adafruit")
        for item in contents.bomItems where item.automaticCategory == .hardware {
            switch item.label {
            case let label where label.contains("4762"): cost(item.key, 0.09, pack: 100, number: "91292A126", vendor: "McMaster-Carr")
            case let label where label.contains("7089"): cost(item.key, 0.02, pack: 100, number: "93475A240", vendor: "McMaster-Carr")
            default: cost(item.key, 0.11, pack: 50, number: "92095A181", vendor: "McMaster-Carr")
            }
        }
        var build = contents.addBOM(named: "Frame, 25 Built")
        build.buildQuantity = 25
        build.marginPercent = 10
        build.marginMinimum = 4
        contents.boms.lists[0] = build
        var screws = contents.addBOM(named: "Screws and Hardware")
        screws.categories = [.hardware]
        screws.buildQuantity = 25
        screws.marginPercent = 10
        screws.marginMinimum = 4
        contents.boms.lists[1] = screws
        var tree = contents.addBOM(named: "Frame, Structured")
        tree.layout = .structured
        contents.boms.lists[2] = tree
        let picked = contents.table(of: screws).rows.first?.id
        await shot(contents, open: build.id, "3-costed")
        await shot(contents, open: screws.id, row: picked, "4-hardware")
        await shot(contents, open: tree.id, "5-frame-structured")
        print("Dimensional: --- CSV of \(screws.name) ---")
        print(contents.table(of: screws).csv(for: screws), terminator: "")
        exit(0)
    }
}
#endif

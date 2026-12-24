// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

#if DEBUG && os(macOS)
import AppKit
import DimensionalCore
import SwiftUI
import simd

extension SnapshotLauncher {
    /// Opens a drawing that dimensions itself the way the window does, and
    /// checks that it gives what the history drives. A plate 40 by 20 is
    /// padded 5, its width said by the named value `plate width`, with a
    /// notch cut in its top that its sketch sizes but places nowhere.
    /// From above the drawing says the outline and the notch; from the
    /// front, the pad. Ordinates turned on place the notch, once each way,
    /// from the plate's origin. The names said under the sizes say "plate
    /// width". The pad made thicker changes the figure and keeps the
    /// dimension. The drawing's text is read back as it was written.
    /// Writes a picture of the sheet at each step.
    ///
    ///     DIMENSIONAL_SCENARIO=intentdimensions DIMENSIONAL_SNAPSHOT=out Dimensional
    ///         → out-1-intent.png, out-2-ordinates.png, out-3-names.png, out-4-thicker.png
    @MainActor
    static func intentDimensionsScenario(output: String) async {
        var failures = 0
        func check(_ isTrue: Bool, _ what: String) {
            print("Dimensional: \(isTrue ? "ok" : "FAILED"): \(what)")
            if !isTrue { failures += 1 }
        }
        func fail(_ why: String) -> Never {
            print("Dimensional: scenario failed: \(why)")
            exit(1)
        }

        let text = """
        @settings(defaultLengthUnit = mm)

        Bracket = body() {
          outline = sketch(on = XY) {
            bottom = line(start = [0, 0], end = [38, 1])
            right = line(start = [38, 1], end = [41, 19])
            top = line(start = [41, 19], end = [1, 22])
            left = line(start = [1, 22], end = [0, 0])
            coincident([bottom.end, right.start])
            coincident([right.end, top.start])
            coincident([top.end, left.start])
            coincident([left.end, bottom.start])
            coincident([bottom.start, ORIGIN])
            horizontal(bottom)
            horizontal(top)
            vertical(left)
            vertical(right)
            horizontalDistance([bottom.start, bottom.end], var 40 <= plate width)
            verticalDistance([bottom.start, top.end], 20)
          }
          plate = extrude(outline, length = 5)
          notch = sketch(on = offsetPlane(XY, offset = 5)) {
            a = line(start = [20, 8], end = [26, 8])
            b = line(start = [26, 8], end = [26, 12])
            c = line(start = [26, 12], end = [20, 12])
            d = line(start = [20, 12], end = [20, 8])
            coincident([a.end, b.start])
            coincident([b.end, c.start])
            coincident([c.end, d.start])
            coincident([d.end, a.start])
            horizontalDistance([a.start, a.end], 6)
            verticalDistance([d.end, d.start], 4)
          }
          pocket = extrudeCut(notch, length = 2)
        }
        """
        guard var contents = try? DocumentContents(script: text),
              let pocket = contents.features.first(where: { $0.name == "pocket" })
        else { fail("the plate's text did not read") }
        var drawing = contents.addDrawing(of: [pocket.id], extents: SIMD3(40, 20, 5))
        drawing.isAutomatic = true
        if let index = contents.drawings.firstIndex(where: { $0.id == drawing.id }) {
            contents.drawings[index] = drawing
        } else {
            contents.drawings.append(drawing)
        }

        let session = DocumentSession()
        session.commit = { _, change in change(&contents) }
        /// Builds the document, and the open drawing's views from it.
        func settle() async {
            session.rebuild(contents, fileName: "Scenario")
            try? await Task.sleep(for: .milliseconds(20))
            while session.isBuilding { try? await Task.sleep(for: .milliseconds(5)) }
            session.openDrawing = drawing.id
            session.refreshDrawing(in: contents)
            try? await Task.sleep(for: .milliseconds(20))
            var waited = 0
            while session.isProjecting || session.drawingGeometry.views.isEmpty, waited < 6000 {
                try? await Task.sleep(for: .milliseconds(5))
                waited += 1
            }
        }
        /// The drawing as the window shows it, with `alter` made to it.
        func shown(_ alter: (inout Drawing) -> Void = { _ in }) -> Drawing {
            guard var current = contents.drawing(drawing.id) else { fail("the drawing went") }
            alter(&current)
            return current.resolved(in: session.drawingGeometry)
        }
        func said(_ shown: Drawing, ordinates: Bool = false) -> [String: [String]] {
            var said = [String: [String]]()
            let geometry = session.drawingGeometry
            for dimension in shown.dimensions where dimension.isOrdinate == ordinates {
                guard let view = shown.view(dimension.view), let measure = geometry.measure(dimension, on: view) else { continue }
                said[view.name, default: []].append(Drawing.text(of: dimension, measuring: measure))
            }
            return said.mapValues { $0.sorted() }
        }
        var shot = 0
        func picture(_ name: String, of shown: Drawing) {
            shot += 1
            let sheet = shown.rendered(session.drawingGeometry)
            let perMillimeter = 4.0
            let width = Int(sheet.size.x * perMillimeter), height = Int(sheet.size.y * perMillimeter)
            guard let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { fail("no room to draw the sheet") }
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.scaleBy(x: perMillimeter, y: perMillimeter)
            sheet.draw(in: context, ink: CGColor(gray: 0, alpha: 1), finest: 0.5 / perMillimeter)
            guard let image = context.makeImage() else { fail("the sheet did not draw") }
            let path = "\(output)-\(shot)-\(name).png"
            CanvasSnapshot.writePNG(image, to: URL(fileURLWithPath: path))
            print("Dimensional: wrote \(path)")
        }

        await settle()
        check(!session.drawingGeometry.views.isEmpty, "the drawing's views are worked out")

        // What the history drives, and nothing read off the lines.
        let intent = shown()
        let first = said(intent)
        check(first["top"] == ["20", "4", "40", "6"], "from above, the outline and the notch: \(first["top"] ?? [])")
        check(first["front"] == ["2", "5"], "from the front, the pad and the notch's depth: \(first["front"] ?? [])")
        check(intent.dimensions.allSatisfy { $0.driver != nil }, "every dimension gives a number of the history")
        check(intent.driversNotShown(in: session.drawingGeometry).isEmpty, "every number is shown")
        check(said(intent, ordinates: true).isEmpty, "no ordinates until asked for")
        picture("intent", of: intent)

        // Ordinates place the notch, from the plate's origin.
        let placed = shown { $0.ordinates.isOn = true }
        let figures = said(placed, ordinates: true)
        check(figures["top"] == ["0", "0", "20", "8"], "the notch placed once each way from the origin: \(figures["top"] ?? [])")
        check(
            placed.dimensions.filter(\.isOrdinate).allSatisfy { $0.anchors.first == .origin },
            "the ordinates count from the origin, which follows the part"
        )
        picture("ordinates", of: placed)

        // The named value under its size.
        let named = shown { $0.valueNames = .under }
        let width = named.dimensions.first { $0.valueName == "plate width" }
        check(width != nil, "the width gives the named value plate width")
        let labels = named.rendered(session.drawingGeometry).labels.filter { $0.view == width?.id }.map(\.text)
        check(labels == ["40", "plate width"], "the width says its name under it: \(labels)")
        picture("names", of: named)

        // Thicker, and the same dimension says so.
        guard let padIndex = contents.features.firstIndex(where: { $0.name == "plate" }),
              case var .extrude(extrude) = contents.features[padIndex].kind
        else { fail("the pad went") }
        extrude.extent = .length(9)
        contents.features[padIndex].kind = .extrude(extrude)
        await settle()
        let thicker = shown()
        check(said(thicker)["front"] == ["2", "9"], "the thicker pad says 9: \(said(thicker)["front"] ?? [])")
        check(Set(thicker.dimensions.map(\.id)) == Set(intent.dimensions.map(\.id)), "each dimension is the one it was")
        picture("thicker", of: thicker)

        // The settings are written, and read back as they were.
        if let index = contents.drawings.firstIndex(where: { $0.id == drawing.id }) {
            contents.drawings[index].ordinates = .init(isOn: true)
            contents.drawings[index].valueNames = .under
        }
        let written = contents.script
        let read = try? DocumentContents(script: written)
        check(read?.script == written, "the drawing's text reads back as it was written")
        check(read?.drawings.first?.ordinates.isOn == true && read?.drawings.first?.valueNames == .under, "ordinates and names are kept")

        print("Dimensional: \(failures == 0 ? "all checks passed" : "\(failures) check(s) failed")")
        exit(failures == 0 ? 0 : 1)
    }
}
#endif

// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import Testing
import simd
@testable import DimensionalCore

/// Shaded views: the part behind a view's lines as a picture, which views
/// have one, and how it is carried onto the sheet and into its files.
@Suite struct DrawingShadingTests {
    /// A plate with a hole down through its middle.
    private let plate = """
    Body = body() {
      block = box(length = 40, width = 20, height = 10, position = [20, 10, 5])
      drill = cylinder(radius = 3, height = 10, position = [20, 10, 5], union = false)
      plate = cut(drill)
    }
    """

    private func sources(_ text: String, of names: [String]) async throws -> (DocumentContents, [DrawingSource]) {
        let contents = try DocumentContents(script: text)
        let evaluator = Evaluator()
        _ = await evaluator.evaluate(contents)
        let ids = names.compactMap { name in contents.features.first { $0.name == name }?.id }
        let sources = await evaluator.drawingSources(ids, in: contents)
        #expect(sources.count == names.count)
        return (contents, sources)
    }

    /// The pixel of `picture` at a place on its view, in the view's own
    /// millimeters: red, green, blue and how solid. Nil off the picture.
    private func pixel(_ picture: ProjectedDecal, at point: SIMD2<Double>) -> [UInt8]? {
        let size = picture.high - picture.low
        let column = Int(((point.x - picture.low.x) / size.x * Double(picture.width)).rounded(.down))
        let row = Int(((picture.high.y - point.y) / size.y * Double(picture.height)).rounded(.down))
        guard column >= 0, column < picture.width, row >= 0, row < picture.height else { return nil }
        let at = picture.pixels.startIndex + (row * picture.width + column) * 4
        return Array(picture.pixels[at..<(at + 4)])
    }

    @Test func aShadedViewIsThePartAndClearRoundIt() async throws {
        let (_, sources) = try await sources(plate, of: ["plate"])
        let origin = SIMD3<Double>(20, 10, 5)
        let pictures = DrawingShading.project(sources, frame: DrawingProjection.top.frame, origin: origin)
        let picture = try #require(pictures.first)
        #expect(pictures.count == 1)
        // As large as the plate is from above, and a pixel more all round.
        let pitch = (picture.high.x - picture.low.x) / Double(picture.width)
        #expect(abs(picture.low.x + 20) < 2 * pitch && abs(picture.high.x - 20) < 2 * pitch)
        #expect(abs(picture.low.y + 10) < 2 * pitch && abs(picture.high.y - 10) < 2 * pitch)
        #expect(max(picture.width, picture.height) <= DrawingShading.largestSide)
        // Solid on the plate, clear through the hole and outside it.
        let on = try #require(pixel(picture, at: SIMD2(12, 4)))
        #expect(on[3] == 255)
        #expect(pixel(picture, at: SIMD2(0, 0))?[3] == 0)
        #expect(pixel(picture, at: SIMD2(0, 2.5))?[3] == 0 && pixel(picture, at: SIMD2(0, 3.5))?[3] == 255)
        #expect(pixel(picture, at: SIMD2(20 + pitch * 0.6, 0))?[3] == 0)
        // A flat face seen square on is one tone all over, and light
        // enough for a black line to stand on.
        #expect(pixel(picture, at: SIMD2(-15, -8)) == on)
        #expect(on[0] > 150 && on[0] < 250)
    }

    @Test func aBlockSeenCornerwiseHasThreeTones() async throws {
        let (_, sources) = try await sources("block = box(length = 30, width = 30, height = 30, position = [15, 15, 15])", of: ["block"])
        let frame = DrawingProjection.isometric.frame
        let origin = SIMD3<Double>(15, 15, 15)
        let picture = try #require(DrawingShading.project(sources, frame: frame, origin: origin).first)
        // The middle of each face that looks at the viewer.
        var faces = [(normal: SIMD3<Double>, tone: Int, across: Double)]()
        for axis in 0..<3 {
            for side in [-1.0, 1.0] {
                var normal = SIMD3<Double>.zero
                normal[axis] = side
                guard simd_dot(normal, frame.toward) > 0.1 else { continue }
                let flat = frame.project(origin + normal * 15, from: origin)
                let seen = try #require(pixel(picture, at: SIMD2(flat.x, flat.y)))
                #expect(seen[3] == 255)
                faces.append((normal, Int(seen[0]) + Int(seen[1]) + Int(seen[2]), flat.x))
            }
        }
        #expect(faces.count == 3)
        // Lit from above and to the left: the top is the lightest, and of
        // the two sides the one on the left is lighter than the other.
        let top = try #require(faces.first { $0.normal.z > 0.5 })
        let sides = faces.filter { $0.normal.z < 0.5 }.sorted { $0.across < $1.across }
        #expect(sides.count == 2)
        #expect(top.tone > sides[0].tone && sides[0].tone > sides[1].tone)
        // Clear beyond the block's corners.
        #expect(pixel(picture, at: SIMD2(picture.low.x + 0.5, picture.high.y - 0.5))?[3] == 0)
    }

    @Test func onlyAShadedViewHasAPicture() async throws {
        let (contents, sources) = try await sources(plate, of: ["plate"])
        var copy = contents
        var drawing = copy.addDrawing(of: sources.map(\.feature), extents: SIMD3(40, 20, 10))
        let plain = DrawingGeometry.build(drawing, sources: sources)
        // Nothing is made, or drawn, until it is asked for.
        #expect(plain.views.values.filter { !$0.shading.isEmpty }.isEmpty)
        #expect(drawing.rendered(plain).shading.isEmpty && !drawing.rendered(plain).svg().contains("shading"))

        // The sheet shaded: every view, from the lines there already were.
        drawing.showsShading = true
        let shaded = DrawingGeometry.build(drawing, sources: sources, reusing: plain)
        for view in drawing.views {
            #expect(shaded.views[view.id]?.shading.count == 1)
            #expect(shaded.views[view.id]?.lines.count == plain.views[view.id]?.lines.count)
        }
        let sheet = drawing.rendered(shaded)
        #expect(sheet.shading.count == drawing.views.count)
        // On the sheet at the view's place and scale.
        let above = try #require(drawing.view(showing: .top))
        let placed = try #require(sheet.shading.first { $0.view == above.id })
        let scale = drawing.scale(of: above)
        #expect(simd_length(placed.low - (above.position + SIMD2(-20, -10) * scale)) < 0.2)
        #expect(simd_length(placed.high - (above.position + SIMD2(20, 10) * scale)) < 0.2)
        // In the SVG inside the file, before the lines; and in the PDF.
        let svg = sheet.svg()
        let group = try #require(svg.range(of: "<g id=\"shading\">"))
        let visible = try #require(svg.range(of: "<g id=\"visible\""))
        #expect(group.lowerBound < visible.lowerBound)
        #expect(svg.contains("href=\"data:image/png;base64,iVBOR"))
        let bare = try #require(drawing.rendered(plain).pdf())
        #expect(try #require(sheet.pdf()).count > bare.count)

        // Made once: asked again of the same solids, the pictures are kept.
        let again = DrawingGeometry.build(drawing, sources: sources, reusing: shaded)
        #expect(again.views[above.id]?.shading.first?.id == shaded.views[above.id]?.shading.first?.id)

        // One view shaded and not the sheet: that one alone.
        drawing.showsShading = false
        let picture = try #require(drawing.views.firstIndex { $0.isIsometric })
        drawing.views[picture].showsShading = true
        let one = DrawingGeometry.build(drawing, sources: sources, reusing: again)
        #expect(one.views.filter { !$0.value.shading.isEmpty }.map(\.key) == [drawing.views[picture].id])
        #expect(drawing.rendered(one).shading.map(\.view) == [drawing.views[picture].id])
        // And a view that says it is not, on a sheet that is.
        drawing.showsShading = true
        drawing.views[picture].showsShading = false
        let rest = drawing.rendered(DrawingGeometry.build(drawing, sources: sources, reusing: one)).shading
        #expect(!rest.isEmpty && !rest.contains { $0.view == drawing.views[picture].id })
        // Front says for the views projected from it.
        drawing.showsShading = false
        drawing.views[picture].showsShading = nil
        let front = try #require(drawing.views.firstIndex { $0.projection == .front })
        drawing.views[front].showsShading = true
        #expect(drawing.views.allSatisfy { drawing.showsShading(in: $0) })
    }

    @Test func shadingIsSavedInTheDrawingsText() async throws {
        var contents = DocumentContents()
        var drawing = contents.addDrawing(of: [], extents: SIMD3(40, 20, 10))
        contents.drawings = [drawing]
        #expect(!contents.script.contains("shaded"))

        drawing.showsShading = true
        let above = try #require(drawing.views.firstIndex { $0.projection == .top })
        drawing.views[above].showsShading = false
        contents.drawings = [drawing]
        let text = contents.script
        #expect(text.contains("shaded = true") && text.contains("shaded = false"))
        let read = try #require(try DocumentContents(script: text).drawings.first)
        #expect(read.showsShading)
        #expect(read.view(showing: .top)?.showsShading == false && read.view(showing: .front)?.showsShading == nil)
        // One view alone is said as well.
        var other = drawing
        other.showsShading = false
        other.views[above].showsShading = true
        contents.drawings = [other]
        #expect(contents.script.contains("shaded = true") && !contents.script.contains("shaded = false"))
    }

    @Test func aSectionADetailAndABreakAreShadedAsTheyAreDrawn() async throws {
        let (contents, sources) = try await sources(plate, of: ["plate"])
        var copy = contents
        var drawing = copy.addDrawing(of: sources.map(\.feature), extents: SIMD3(40, 20, 10))
        drawing.showsShading = true
        let above = try #require(drawing.view(showing: .top))
        let front = try #require(drawing.view(showing: .front))
        // Cut across the plate through its hole, and looked at.
        let cutting = drawing.addSection(of: above.id, axis: .x, position: 20, at: SIMD2(300, 200))
        let cut = try #require(cutting)
        // A circle on the view from above, drawn larger.
        let circled = drawing.addDetail(of: above.id, center: SIMD3(8, 10, 10), radius: 4, at: SIMD2(80, 200))
        let detail = try #require(circled)
        var geometry = DrawingGeometry.build(drawing, sources: sources)

        // The section: what the plane left, its cut face one flat tone and
        // nothing of what was cut away.
        let section = try #require(geometry.views[cut.id]?.shading.first)
        let lines = try #require(geometry.views[cut.id])
        let pitch = (section.high.x - section.low.x) / Double(section.width)
        #expect(abs(section.low.x - lines.low.x) < 3 * pitch && abs(section.high.x - lines.high.x) < 3 * pitch)
        #expect(abs(section.low.y - lines.low.y) < 3 * pitch && abs(section.high.y - lines.high.y) < 3 * pitch)
        let face = try #require(pixel(section, at: SIMD2(lines.low.x + 2, 0)))
        #expect(face[3] == 255 && pixel(section, at: SIMD2(lines.high.x - 2, 3)) == face)
        // Through the hole the far wall of it is seen, and is not clear.
        #expect(pixel(section, at: SIMD2((lines.low.x + lines.high.x) / 2, 0))?[3] == 255)

        // The detail: its parent's picture, moved and shown inside its circle.
        let parent = try #require(geometry.views[above.id]?.shading.first)
        let inside = try #require(geometry.views[detail.id]?.shading.first)
        #expect(inside.id == parent.id && inside.round?.radius == 4)
        #expect(simd_length((inside.high - inside.low) - (parent.high - parent.low)) < 1e-9)
        let sheet = drawing.rendered(geometry)
        let shown = try #require(sheet.shading.first { $0.view == detail.id })
        let scale = drawing.scale(of: detail)
        #expect(simd_length((shown.round?.center ?? .zero) - detail.position) < 1e-9)
        #expect(abs((shown.round?.radius ?? 0) - 4 * scale) < 1e-9)
        #expect(sheet.svg().contains("<clipPath id=\"shading-round-"))
        #expect(sheet.pdf() != nil)

        // A detail shaded on a sheet that is not: its parent's picture is
        // made for it, and is not drawn on the parent.
        drawing.showsShading = false
        let index = try #require(drawing.views.firstIndex { $0.id == detail.id })
        drawing.views[index].showsShading = true
        geometry = DrawingGeometry.build(drawing, sources: sources, reusing: geometry)
        #expect(geometry.views[above.id]?.shading.count == 1 && geometry.views[front.id]?.shading.isEmpty == true)
        #expect(drawing.rendered(geometry).shading.map(\.view) == [detail.id])

        // A break: the picture in two pieces, one either side of the gap,
        // each shown only on its own side.
        drawing.showsShading = true
        let broken = drawing.addBreak(on: front.id, along: .x, from: 12, to: 28)
        #expect(broken != nil)
        geometry = DrawingGeometry.build(drawing, sources: sources, reusing: geometry)
        let pieces = try #require(drawing.shown(front, in: geometry)?.shading)
        #expect(pieces.count == 2 && pieces.allSatisfy { $0.clip != nil })
        let ends = pieces.compactMap(\.clip).sorted { $0.low.x < $1.low.x }
        #expect(ends[0].high.x <= ends[1].low.x + 1e-9)
        #expect(drawing.rendered(geometry).shading.filter { $0.view == front.id }.count == 2)
    }
}

/// The title block's material: from what is drawn, or as the drawing says.
@Suite struct DrawingMaterialTests {
    private func sources(_ text: String, of names: [String]) async throws -> (DocumentContents, [DrawingSource]) {
        let contents = try DocumentContents(script: text)
        let evaluator = Evaluator()
        _ = await evaluator.evaluate(contents)
        let ids = names.compactMap { name in contents.features.first { $0.name == name }?.id }
        let sources = await evaluator.drawingSources(ids, in: contents)
        #expect(sources.count == names.count)
        return (contents, sources)
    }

    private func cell(_ sheet: SheetDrawing, under caption: String) -> String? {
        guard let head = sheet.labels.first(where: { $0.text == caption }) else { return nil }
        // The value is set below its caption, from the same left edge.
        return sheet.labels.first {
            abs($0.position.x - head.position.x) < 1e-6 && $0.position.y < head.position.y
                && head.position.y - $0.position.y < 8 && $0.text != caption
        }?.text
    }

    @Test func anAssemblysMaterialsAreSaidHeaviestFirstAsFarAsThereIsRoom() async throws {
        // The steel is less of the whole than the aluminum and weighs more.
        let text = """
        light = box(length = 30, width = 30, height = 30, position = [15, 15, 15], material = "aluminum")
        heavy = box(length = 22, width = 22, height = 22, position = [61, 11, 11], material = "steel")
        trim = box(length = 5, width = 5, height = 5, position = [92.5, 2.5, 2.5], material = "stainless steel")
        wood = box(length = 10, width = 10, height = 10, position = [115, 5, 5], material = "wood")
        lid = box(length = 8, width = 8, height = 8, position = [134, 4, 4], material = "black delrin")
        lens = box(length = 6, width = 6, height = 6, position = [153, 3, 3], material = "fused silica")
        seal = box(length = 4, width = 4, height = 4, position = [172, 2, 2], material = "PTFE")
        """
        let names = ["light", "heavy", "trim", "wood", "lid", "lens", "seal"]
        let (contents, all) = try await sources(text, of: names)
        #expect(all.allSatisfy { $0.volume > 0 })
        var copy = contents
        let drawing = copy.addDrawing(of: all.map(\.feature), extents: SIMD3(180, 30, 30))

        let two = DrawingGeometry.build(drawing, sources: [all[0], all[1]])
        #expect(two.material == "Steel, Aluminum")
        #expect(drawing.material(in: two) == "Steel, Aluminum")

        // Every one, by weight, with all the room there is.
        let every = DrawingGeometry.build(drawing, sources: all)
        let byMass = every.materialsByMass
        #expect(byMass.first == .steel && byMass.count == 7)
        #expect(every.material == byMass.map(\.title).joined(separator: ", "))
        // In the title block, as many as its cell has room for, the
        // heaviest first, and then "other".
        let said = drawing.material(in: every)
        #expect(said.hasPrefix("Steel, Aluminum, ") && said.hasSuffix(", other"))
        let listed = said.components(separatedBy: ", ").dropLast()
        #expect(Array(listed) == byMass.prefix(listed.count).map(\.title) && listed.count < byMass.count)
        let label = try #require(drawing.rendered(every).labels.first { $0.text == said })
        #expect(label.height >= 1.8)
        #expect(Drawing.titleWidth(of: said, capitals: label.height) <= Drawing.titleBlockWidth * Drawing.materialShare - 3 + 1e-9)
    }

    @Test func theTitleBlockSaysWhatThePartIsMadeOf() async throws {
        let text = """
        block = box(length = 40, width = 20, height = 10, position = [20, 10, 5], material = "brass")
        other = box(length = 10, width = 10, height = 10, position = [65, 5, 5], material = "steel")
        bare = box(length = 10, width = 10, height = 10, position = [85, 5, 5])
        """
        let (contents, all) = try await sources(text, of: ["block", "other", "bare"])
        #expect(all.map(\.material) == [.brass, .steel, nil])
        var copy = contents
        var drawing = copy.addDrawing(of: [all[0].feature], extents: SIMD3(40, 20, 10))

        // Of one part: its material, where the sheet's size used to be said.
        let one = DrawingGeometry.build(drawing, sources: [all[0]])
        #expect(one.material == "Brass" && drawing.material(in: one) == "Brass")
        let sheet = drawing.rendered(one)
        #expect(cell(sheet, under: "MATERIAL") == "Brass")
        #expect(cell(sheet, under: "UNITS") == "mm")
        #expect(!sheet.labels.contains { $0.text == "SIZE" })
        // The three cells of its row, the material's the widest.
        let captions = ["MATERIAL", "UNITS", "PROJ. ANG."].compactMap { name in sheet.labels.first { $0.text == name } }
        #expect(captions.count == 3)
        #expect(captions[1].position.x - captions[0].position.x > 2 * (captions[2].position.x - captions[1].position.x))

        // Of several: each, the heaviest first, and "other" for what is
        // of none.
        #expect(DrawingGeometry.build(drawing, sources: [all[0], all[1]]).material == "Brass, Steel")
        #expect(DrawingGeometry.build(drawing, sources: [all[0], all[2]]).material == "Brass, other")
        #expect(DrawingGeometry.build(drawing, sources: [all[1], all[0], all[2]]).material == "Brass, Steel, other")
        #expect(DrawingGeometry.build(drawing, sources: [all[2]]).material == "")
        #expect(cell(drawing.rendered(DrawingGeometry.build(drawing, sources: [all[2]])), under: "MATERIAL") == nil)

        // What the drawing is told is said instead, and is kept in its text.
        drawing.fields["material"] = "6061-T6 aluminum, anodized black to MIL-A-8625 Type II"
        #expect(drawing.material(in: one).hasPrefix("6061-T6"))
        let long = try #require(drawing.rendered(one).labels.first { $0.text.hasPrefix("6061-T6") })
        // Set smaller, to fit its cell.
        #expect(long.height < 3.2 && long.height >= 1.8)
        copy.drawings = [drawing]
        let read = try #require(try DocumentContents(script: copy.script).drawings.first)
        #expect(read.fields["material"] == drawing.fields["material"])
    }
}

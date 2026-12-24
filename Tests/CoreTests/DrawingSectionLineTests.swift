// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import Testing
import simd
@testable import DimensionalCore

/// A block with a hole down through it: 40 along X, 20 along Y, 10 high,
/// so its middle is at (20, 10, 5).
private let fixture = """
Body = body() {
  block = box(length = 40, width = 20, height = 10, position = [20, 10, 5])
  drill = cylinder(radius = 3, height = 10, position = [20, 10, 5], union = false)
  plate = cut(drill)
}
"""

/// A section made by drawing its cutting line on a view and dragging the
/// section out to one side: what the pointer's places come to.
@Suite struct DrawingSectionLineTests {
    /// A drawing of the plate with its four standard views, and their lines.
    private func plate(_ angle: Drawing.Angle = .first) async throws -> (Drawing, DrawingGeometry, [DrawingSource]) {
        var contents = try DocumentContents(script: fixture)
        let evaluator = Evaluator()
        _ = await evaluator.evaluate(contents)
        let id = try #require(contents.features.first { $0.name == "plate" }?.id)
        let sources = await evaluator.drawingSources([id], in: contents)
        var drawing = contents.addDrawing(of: [id], extents: SIMD3(40, 20, 10))
        drawing.isAutomatic = false
        drawing.angle = angle
        // At three to one, which the places below are worked out for,
        // whatever scale a new drawing of the plate chooses.
        drawing.scale = 3
        drawing.rearrange(extents: SIMD3(40, 20, 10))
        return (drawing, DrawingGeometry.build(drawing, sources: sources), sources)
    }

    @Test func aViewOffersItsCornersMiddlesAndCenters() async throws {
        let (drawing, geometry, _) = try await plate()
        let front = try #require(drawing.view(showing: .front))
        let top = try #require(drawing.view(showing: .top))
        let isometric = try #require(drawing.view(showing: .isometric))
        let scale = drawing.scale
        let all = drawing.references(in: geometry)

        func has(_ kind: SheetReference.Kind, _ view: Drawing.View, _ point: SIMD2<Double>) -> Bool {
            all.contains { $0.view == view.id && $0.kind == kind && simd_distance($0.position, view.position + point * scale) < 1e-6 }
        }
        // Front shows the plate 40 wide and 10 high about its middle.
        #expect(has(.corner, front, SIMD2(-20, -5)))
        #expect(has(.corner, front, SIMD2(20, 5)))
        #expect(has(.middle, front, SIMD2(0, 5)))
        #expect(has(.middle, front, SIMD2(0, -5)))
        #expect(has(.middle, front, SIMD2(-20, 0)))
        // The hole is a circle seen from above.
        #expect(has(.center, top, .zero))
        // A view that cannot be cut offers nothing.
        #expect(!all.contains { $0.view == isometric.id })
        // One of a kind at a place, however many edges meet there.
        let corners = all.filter { $0.view == front.id && $0.kind == .corner && simd_distance($0.position, front.position + SIMD2(20, 5) * scale) < 1e-6 }
        #expect(corners.count == 1)

        let near = drawing.reference(near: front.position + SIMD2(0.4, 5.3) * scale, within: 2, in: geometry)
        #expect(near?.kind == .middle)
        #expect(drawing.reference(near: front.position + SIMD2(8, 0) * scale, within: 2, in: geometry) == nil)
    }

    @Test func aLineBetweenTwoMiddlesCutsThroughThem() async throws {
        let (drawing, geometry, _) = try await plate()
        let front = try #require(drawing.view(showing: .front))
        let scale = drawing.scale
        // A little off the middles of Front's top and bottom edges.
        let made = drawing.sectionLine(
            from: front.position + SIMD2(0.5, 5.4) * scale, to: front.position + SIMD2(-0.3, -5.2) * scale, in: geometry
        )
        let line = try #require(made)
        #expect(line.parent == front.id)
        #expect(line.axis == .x)
        #expect(line.tilt == 0)
        #expect(abs(line.position - 20) < 1e-9)
        #expect(line.caught.map(\.kind) == [.middle, .middle])
        // Upright through Front's middle, and 8 past it above and below.
        #expect(abs(line.from.x - front.position.x) < 1e-9)
        #expect(abs(line.to.x - front.position.x) < 1e-9)
        let ends = [line.from.y, line.to.y].sorted()
        #expect(abs(ends[0] - (front.position.y - 5 * scale - 8)) < 1e-6)
        #expect(abs(ends[1] - (front.position.y + 5 * scale + 8)) < 1e-6)
        #expect(line.across == SIMD2(1, 0))
    }

    @Test func aFreeLineIsSquaredAndRoundedUnlessToldNotTo() async throws {
        let (drawing, geometry, _) = try await plate()
        let front = try #require(drawing.view(showing: .front))
        let scale = drawing.scale
        // A stroke a few degrees off upright, clear of every corner and
        // middle, 7.3 right of the middle where it starts.
        let start = front.position + SIMD2(7.3, 2.5) * scale, end = front.position + SIMD2(7.9, -2.5) * scale
        let rounded = try #require(drawing.sectionLine(from: start, to: end, in: geometry, reach: 1, step: 1))
        #expect(rounded.axis == .x)
        #expect(rounded.caught.isEmpty)
        #expect(abs(rounded.position - 27) < 1e-9)
        #expect(abs(rounded.from.x - rounded.to.x) < 1e-9)
        let coarse = try #require(drawing.sectionLine(from: start, to: end, in: geometry, reach: 1, step: 5))
        #expect(abs(coarse.position - 25) < 1e-9)
        // Told not to, it is as it was drawn: sloped, and through its start.
        let free = try #require(drawing.sectionLine(from: start, to: end, in: geometry, reach: 1, step: 1, snaps: false))
        #expect(abs(abs(free.tilt) - atan2(0.6, 5) * 180 / .pi) < 1e-5)
        #expect(abs(simd_dot(start - (free.from + free.to) / 2, free.across)) < 1e-9)
        let plumb = try #require(drawing.sectionLine(
            from: start, to: start - SIMD2(0, 5) * scale, in: geometry, reach: 1, step: 1, snaps: false
        ))
        #expect(plumb.tilt == 0)
        #expect(abs(plumb.position - 27.3) < 1e-9)

        // A stroke nearer level cuts square to what is up on the view.
        let level = try #require(drawing.sectionLine(
            from: front.position + SIMD2(-12, 1.2) * scale, to: front.position + SIMD2(12, 2) * scale, in: geometry, reach: 0.1
        ))
        #expect(level.axis == .z)
        #expect(abs(level.position - 6.2) < 1e-9)
        #expect(level.across == SIMD2(0, 1))
        #expect(abs(level.from.y - level.to.y) < 1e-9)

        // No plane goes clear of the model, and a stroke of no length is no line.
        let past = try #require(drawing.sectionLine(
            from: front.position + SIMD2(30, 4) * scale, to: front.position + SIMD2(30, -4) * scale, in: geometry, reach: 1, snaps: false
        ))
        #expect(abs(past.position - 40) < 1e-9)
        #expect(drawing.sectionLine(from: start, to: start, in: geometry, snaps: false) == nil)
    }

    @Test func aLineThroughAHoleIsCaughtByItsCenter() async throws {
        let (drawing, geometry, _) = try await plate()
        let top = try #require(drawing.view(showing: .top))
        let scale = drawing.scale
        // From Top's upper edge, off its middle, down to the hole.
        let made = drawing.sectionLine(
            from: top.position + SIMD2(0.5, 14) * scale, to: top.position + SIMD2(0.3, -0.2) * scale, in: geometry
        )
        let line = try #require(made)
        #expect(line.parent == top.id)
        #expect(line.axis == .x)
        #expect(abs(line.position - 20) < 1e-9)
        #expect(line.caught.map(\.kind) == [.center])
    }

    @Test func aLineBetweenTwoCornersSlopesAndSoDoesItsPlane() async throws {
        var (drawing, geometry, sources) = try await plate()
        let front = try #require(drawing.view(showing: .front))
        let scale = drawing.scale
        // From Front's bottom left corner to its top right: 40 along and
        // 10 up, so 14.04° off level.
        let made = drawing.sectionLine(
            from: front.position + SIMD2(-20.2, -5.1) * scale, to: front.position + SIMD2(19.8, 5.2) * scale, in: geometry
        )
        let line = try #require(made)
        let slope = atan2(10.0, 40) * 180 / .pi
        #expect(line.caught.map(\.kind) == [.corner, .corner])
        // Nearer level than upright, so tilted from square to Z.
        #expect(line.axis == .z)
        #expect(abs(line.tilt - slope) < 1e-5)
        // The plane holds the two corners, in the model.
        let plane = Drawing.View.Section(parent: front.id, axis: line.axis, position: line.position, tilt: line.tilt)
        let facing = plane.normal(seenThrough: front.frame)
        #expect(abs(simd_dot(facing, SIMD3(0, 3, 0)) - line.position) < 1e-5)
        #expect(abs(simd_dot(facing, SIMD3(40, 17, 10)) - line.position) < 1e-5)
        #expect(abs(simd_dot(facing, SIMD3(0, 1, 0))) < 1e-12)
        // The line runs corner to corner and 8 past each.
        let length = simd_distance(line.from, line.to)
        #expect(abs(length - (sqrt(40.0 * 40 + 10 * 10) * scale + 16)) < 1e-6)

        // Dragged out square to the line, the section is in line with
        // Front along the way the plane faces.
        let pointer = line.middle + line.across * 70 + SIMD2(-line.across.y, line.across.x) * 11
        let placed = drawing.addSection(along: line, toward: pointer)
        let section = try #require(placed)
        #expect(section.section?.tilt == line.tilt)
        #expect(simd_distance(section.position, front.position + line.across * 70) < 1e-5)

        // Cut: the face is the diagonal of the plate's long side by its
        // width, 41.23 by 20, less the hole. It is turned on the sheet to
        // lie along its line: its long side runs the way the line does.
        geometry = DrawingGeometry.build(drawing, sources: sources)
        let cut = try #require(geometry.views[section.id]?.cuts.first)
        let along = SIMD2(-line.across.y, line.across.x)
        var low = SIMD2<Double>(repeating: .greatestFiniteMagnitude), high = -low
        for piece in cut {
            for point in [piece.from, piece.to] {
                let turned = SIMD2(simd_dot(point, along), simd_dot(point, line.across))
                low = simd_min(low, turned)
                high = simd_max(high, turned)
            }
        }
        #expect(abs(high.x - low.x - sqrt(40.0 * 40 + 10 * 10)) < 1e-2)
        #expect(abs(high.y - low.y - 20) < 1e-3)
        // A place in the model is where the section shows it: the corner
        // the line began at, on the cut face's edge.
        let corner = geometry.frame(of: section).project(SIMD3(0, 0, 0), from: geometry.origin)
        #expect(cut.contains { simd_distance($0.from, SIMD2(corner.x, corner.y)) < 1e-2 })
        // And the room it was shown going to is the room of the box turned.
        let placement = try #require(drawing.sectionPlacement(of: line, toward: pointer))
        let room = drawing.sectionRoom(of: line, placed: placement, in: geometry)
        let turn = line.tilt * .pi / 180
        #expect(abs(room.size.x - (40 * cos(turn) + 20 * sin(turn)) * scale) < 1e-6)
        // Its cutting line on Front is the line that was drawn.
        let marks = drawing.rendered(geometry).strokes.filter { stroke in
            if case .cutting = stroke.weight { true } else { false }
        }
        let ends = try #require(marks.first?.points)
        #expect(simd_distance(ends[0], line.from) < 1e-5 || simd_distance(ends[0], line.to) < 1e-5)
        #expect(simd_distance(ends[1], line.from) < 1e-5 || simd_distance(ends[1], line.to) < 1e-5)

        // It is written with its slope, and read back the same.
        var contents = try DocumentContents(script: fixture)
        drawing.sources = contents.features.filter { $0.name == "plate" }.map(\.id)
        contents.drawings = [drawing]
        let text = contents.script
        #expect(text.contains("plane = XY"))
        #expect(text.contains("tilt = 14.036243deg"))
        let read = try DocumentContents(script: text)
        #expect(read.script == text)
        #expect(abs((read.drawings.first?.views.last?.section?.tilt ?? 0) - line.tilt) < 1e-6)

        // Sloped another way in the inspector, the line turns where it is.
        var turned = plane
        turned.slope(to: 30, about: geometry.origin, seenThrough: front.frame)
        let before = geometry.origin + facing * (plane.position - simd_dot(facing, geometry.origin))
        #expect(abs(simd_dot(turned.normal(seenThrough: front.frame), before) - turned.position) < 1e-9)
    }

    @Test func aSlopedSectionCutOnTopLiesAlongItsLineToo() async throws {
        var (drawing, geometry, sources) = try await plate()
        let top = try #require(drawing.view(showing: .top))
        let scale = drawing.scale
        // Steeply across Top, through its middle: 10 along and 20 up, so
        // the plane is nearest square to X, whose standard view shows the
        // line level where Top shows it upright.
        let made = drawing.sectionLine(
            from: top.position + SIMD2(-5, -10) * scale, to: top.position + SIMD2(5, 10) * scale, in: geometry, snaps: false
        )
        let line = try #require(made)
        #expect(line.axis == .x)
        #expect(line.tilt != 0)
        let placed = drawing.addSection(along: line, toward: line.middle + line.across * 70)
        let section = try #require(placed)
        geometry = DrawingGeometry.build(drawing, sources: sources)
        // The cut face is as long as the line is across the plate, by the
        // plate's height, and its length runs the way the line does.
        let along = SIMD2(-line.across.y, line.across.x)
        var low = SIMD2<Double>(repeating: .greatestFiniteMagnitude), high = -low
        for piece in try #require(geometry.views[section.id]?.cuts.first) {
            for point in [piece.from, piece.to] {
                let turned = SIMD2(simd_dot(point, along), simd_dot(point, line.across))
                low = simd_min(low, turned)
                high = simd_max(high, turned)
            }
        }
        #expect(abs(high.x - low.x - sqrt(10.0 * 10 + 20 * 20)) < 1e-2)
        #expect(abs(high.y - low.y - 10) < 1e-3)
        // Square to X on Top, a section is the standard view it was.
        var square = drawing
        let added = square.addSection(of: top.id, axis: .x, position: 20)
        let upright = try #require(added)
        #expect(square.frame(of: upright) == upright.frame)
    }

    @Test func aFreeStrokeSlopesByFifteenDegrees() async throws {
        let (drawing, geometry, _) = try await plate()
        let front = try #require(drawing.view(showing: .front))
        let scale = drawing.scale
        // 18.8° off upright, caught by nothing: brought to 15°, through
        // where it began.
        let start = front.position + SIMD2(7.3, 2.5) * scale, end = front.position + SIMD2(9, -2.5) * scale
        let line = try #require(drawing.sectionLine(from: start, to: end, in: geometry, reach: 1, step: 1))
        #expect(line.axis == .x)
        #expect(abs(abs(line.tilt) - 15) < 1e-6)
        #expect(abs(simd_dot(start - line.middle, line.across)) < 1e-5)
        // A stroke at 45° is as near one axis as the other, and is one of them.
        let even = try #require(drawing.sectionLine(
            from: front.position + SIMD2(-3, -3) * scale, to: front.position + SIMD2(1, 1) * scale, in: geometry, reach: 0.1
        ))
        #expect(abs(abs(even.tilt) - 45) < 1e-6)
    }

    @Test func aSectionMovedAlongItsLineCarriesItsRow() async throws {
        let made = try await plate()
        var drawing = made.0
        let geometry = made.1
        let front = try #require(drawing.view(showing: .front))
        let scale = drawing.scale
        let upright = try #require(drawing.sectionLine(
            from: front.position + SIMD2(0, 5) * scale, to: front.position + SIMD2(0, -5) * scale, in: geometry
        ))
        let added = drawing.addSection(along: upright, toward: front.position + SIMD2(120, 0))
        let section = try #require(added)
        let before = drawing

        // Out and up: out, it goes alone; up, Front and the side view
        // level with it come too, and Top, in Front's column, stays.
        drawing.move(view: section.id, to: section.position + SIMD2(15, 7), within: 3)
        for view in drawing.views {
            let was = try #require(before.view(view.id)).position
            switch view.id {
            case section.id: #expect(view.position == was + SIMD2(15, 7))
            case front.id: #expect(view.position == was + SIMD2(0, 7))
            default:
                let isLevel = abs(was.y - front.position.y) < 1e-6
                #expect(view.position == was + SIMD2(0, isLevel ? 7 : 0))
            }
        }
        #expect(drawing.views.contains { $0.projection == .right && $0.position.y == front.position.y + 7 })
        #expect(drawing.view(showing: .top)?.position == before.view(showing: .top)?.position)

        // With Command down it goes alone, out of line; then it is its
        // own to move, and comes back into line when brought near.
        var loose = before
        loose.move(view: section.id, to: section.position + SIMD2(15, 20), freely: true)
        #expect(loose.view(section.id)?.position == section.position + SIMD2(15, 20))
        #expect(loose.view(front.id)?.position == front.position)
        loose.move(view: section.id, to: section.position + SIMD2(4, 12), within: 3)
        #expect(loose.view(section.id)?.position == section.position + SIMD2(4, 12))
        #expect(loose.view(front.id)?.position == front.position)
        loose.move(view: section.id, to: section.position + SIMD2(4, 2), within: 3)
        #expect(loose.view(section.id)?.position == section.position + SIMD2(4, 0))

        // A sloped section has no row: along its line it takes every view.
        var sloped = before
        let diagonal = try #require(sloped.sectionLine(
            from: front.position + SIMD2(-20, -5) * scale, to: front.position + SIMD2(20, 5) * scale, in: geometry
        ))
        let second = sloped.addSection(along: diagonal, toward: diagonal.middle + diagonal.across * 60)
        let slanted = try #require(second)
        let along = SIMD2(-diagonal.across.y, diagonal.across.x)
        let start = sloped
        sloped.move(view: slanted.id, to: slanted.position + along * 9 + diagonal.across * 4)
        for view in sloped.views {
            let was = try #require(start.view(view.id)).position
            let moved = view.id == slanted.id ? along * 9 + diagonal.across * 4 : along * 9
            #expect(simd_distance(view.position, was + moved) < 1e-9)
        }
    }

    @Test func theSideASectionIsDraggedToSaysWhichWayItLooks() async throws {
        for angle in [Drawing.Angle.first, .third] {
            var (drawing, geometry, sources) = try await plate(angle)
            let front = try #require(drawing.view(showing: .front))
            let scale = drawing.scale
            let line = try #require(drawing.sectionLine(
                from: front.position + SIMD2(10, 5) * scale, to: front.position + SIMD2(10, -5) * scale, in: geometry, reach: 0.1, snaps: false
            ))
            #expect(abs(line.position - 30) < 1e-9)
            // On the line there is no side yet.
            #expect(drawing.sectionPlacement(of: line, toward: line.middle + SIMD2(0, 3)) == nil)

            let left = try #require(drawing.sectionPlacement(of: line, toward: front.position + SIMD2(-90, 14)))
            let right = try #require(drawing.sectionPlacement(of: line, toward: front.position + SIMD2(75, -20)))
            // In line with Front, under the pointer across the line.
            #expect(left.position == SIMD2(front.position.x - 90, front.position.y))
            #expect(right.position == SIMD2(front.position.x + 75, front.position.y))
            #expect(left.side == -1)
            #expect(right.side == 1)
            // Third angle puts a view on the side it is seen from; first
            // angle on the far side. Unflipped is seen from further along X.
            #expect(left.isFlipped == (angle == .third))
            #expect(right.isFlipped == (angle == .first))

            let made = drawing.addSection(along: line, toward: front.position + SIMD2(-90, 14))
            let section = try #require(made)
            #expect(section.name == "A")
            #expect(drawing.nextSectionName == "B")
            #expect(section.section?.axis == .x)
            #expect(section.section?.position == line.position)
            #expect(section.section?.isFlipped == left.isFlipped)
            #expect(section.position == left.position)
            // And it is cut: the face the plane leaves is there to hatch.
            geometry = DrawingGeometry.build(drawing, sources: sources)
            let cut = try #require(geometry.views[section.id])
            #expect(cut.cuts.contains { !$0.isEmpty })
            // Its cutting line is the line that was drawn.
            let sheet = drawing.rendered(geometry)
            let marks = sheet.strokes.filter { stroke in
                if case .cutting = stroke.weight { true } else { false }
            }
            #expect(marks.count == 1)
            let ends = try #require(marks.first?.points)
            #expect(simd_distance(ends[0], line.from) < 1e-6 || simd_distance(ends[0], line.to) < 1e-6)
        }
    }

    @Test func aSectionMovedNearItsRowComesBackIntoLine() async throws {
        let made = try await plate()
        var drawing = made.0
        let geometry = made.1
        let front = try #require(drawing.view(showing: .front))
        let top = try #require(drawing.view(showing: .top))
        let scale = drawing.scale
        let upright = try #require(drawing.sectionLine(
            from: front.position + SIMD2(0, 5) * scale, to: front.position + SIMD2(0, -5) * scale, in: geometry
        ))
        let first = drawing.addSection(along: upright, toward: front.position + SIMD2(-80, 0))
        let beside = try #require(first)
        // Within reach of Front's row it is put back in it; further off it
        // is left where it was put.
        let near = drawing.settled(view: beside.id, at: front.position + SIMD2(-60, 2.5), within: 3)
        #expect(near == front.position + SIMD2(-60, 0))
        let far = drawing.settled(view: beside.id, at: front.position + SIMD2(-60, 9), within: 3)
        #expect(far == front.position + SIMD2(-60, 9))
        // Which is something to tell the hand of only for one that has left
        // its row: in it, it is carried along it and comes back to nothing.
        #expect(!drawing.settles(view: beside.id, at: front.position + SIMD2(-60, 2.5), within: 3))
        drawing.move(view: beside.id, to: front.position + SIMD2(-60, 9), freely: true)
        #expect(drawing.settles(view: beside.id, at: front.position + SIMD2(-60, 2.5), within: 3))
        #expect(!drawing.settles(view: beside.id, at: front.position + SIMD2(-60, 4), within: 3))
        #expect(!drawing.settles(view: top.id, at: front.position + SIMD2(-60, 0), within: 3))
        drawing.move(view: beside.id, to: front.position + SIMD2(-80, 2.5), within: 3)
        #expect(drawing.view(beside.id)?.position == front.position + SIMD2(-80, 0))

        // One cut on a level line is kept in its column.
        let level = try #require(drawing.sectionLine(
            from: front.position + SIMD2(-20, 0) * scale, to: front.position + SIMD2(20, 0) * scale, in: geometry
        ))
        #expect(level.axis == .z)
        let second = drawing.addSection(along: level, toward: front.position + SIMD2(3, -70))
        let below = try #require(second)
        #expect(below.position == front.position + SIMD2(0, -70))
        #expect(drawing.settled(view: below.id, at: front.position + SIMD2(-1.5, -50), within: 3) == front.position + SIMD2(0, -50))

        // A view that is not a section rests where it is put.
        #expect(drawing.settled(view: top.id, at: SIMD2(31, 47), within: 3) == SIMD2(31, 47))
    }
}

// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd
import Testing
@testable import DimensionalCore

/// A polar pattern turned about something of the model: a round face, an
/// edge, a piece of a sketch or a datum axis, found where it is each time
/// the history is built, and said so in the script.
@Suite struct PolarAxisTests {
    /// A plate with a round hub on it at `hub`, a peg 15 to the right of
    /// the hub, and the peg turned four times about `axis`.
    private func document(hub: SIMD2<Double> = SIMD2(10, 5), axis: String, then rest: String = "") -> String {
        """
        Body = body() {
          outline = sketch(on = XY) {
            e0 = line(start = [-40, -40], end = [40, -40])
            e1 = line(start = [40, -40], end = [40, 40])
            e2 = line(start = [40, 40], end = [-40, 40])
            e3 = line(start = [-40, 40], end = [-40, -40])
          }
          plate = extrude(outline, length = 5)
          round = sketch(on = offsetPlane(XY, offset = 5)) {
            e0 = circle(center = [\(hub.x), \(hub.y)], radius = 6)
            e1 = line(start = [\(hub.x - 10), \(hub.y)], end = [\(hub.x - 10), \(hub.y + 8)], construction = true)
          }
          hub = extrude(round, length = 8)
          post = sketch(on = offsetPlane(XY, offset = 5)) {
            e0 = circle(center = [\(hub.x + 15), \(hub.y)], radius = 2)
          }
          peg = extrude(post, length = 4)
          ring = circularPattern([peg], instances = 4, axis = \(axis))
          \(rest)
        }
        """
    }

    private func build(_ text: String) async throws -> (contents: DocumentContents, evaluation: Evaluation) {
        let contents = try DocumentContents(script: text)
        let saved = contents.script
        #expect(try DocumentContents(script: saved).script == saved, "it reads back as it was written")
        return (contents, await Evaluator().evaluate(contents))
    }

    private func state(_ name: String, in built: (contents: DocumentContents, evaluation: Evaluation)) throws -> Evaluation.State {
        let feature = try #require(built.contents.features.first { $0.name == name })
        return try #require(built.evaluation.states[feature.id])
    }

    private func pattern(_ contents: DocumentContents) throws -> Feature.PolarPattern {
        guard case let .polarPattern(pattern) = contents.features.first(where: { $0.name == "ring" })?.kind else {
            throw KernelError("ring is not a polar pattern")
        }
        return pattern
    }

    /// Whether `line` is the vertical line through `point`.
    private func isUpright(_ line: AxisLine?, through point: SIMD2<Double>) -> Bool {
        guard let line else { return false }
        let across = SIMD2(line.origin.x, line.origin.y) - point
        return abs(abs(line.direction.z) - 1) < 1e-9 && simd_length(across) < 1e-6
    }

    /// The volume the ring comes to: the plate, the hub and four pegs.
    private let whole = 80.0 * 80 * 5 + .pi * 36 * 8 + 4 * .pi * 4 * 4

    @Test func aRoundFaceIsTurnedAboutAndFollowed() async throws {
        let built = try await build(document(axis: "hub.e0"))
        let ring = try state("ring", in: built)
        #expect(ring.error == nil, "\(ring.error ?? "")")
        #expect(isUpright(ring.patternAxis, through: SIMD2(10, 5)))
        #expect(ring.references["hub.e0"] == .found)
        #expect(abs(try #require(ring.info).volume - whole) < 0.5)
        let pattern = try pattern(built.contents)
        #expect(pattern.axisReference == .face("hub.e0") && pattern.axisDatum == nil && !pattern.isReversed)
        let written = built.contents.script
        #expect(written.contains("ring = circularPattern([peg], instances = 4, axis = hub.e0)\n"), "\(written)")
        #expect(!written.contains("hub.e0, center"))

        // The hub moved: the pattern turns about where it is now.
        let moved = try await build(document(hub: SIMD2(-12, 3), axis: "hub.e0"))
        #expect(isUpright(try state("ring", in: moved).patternAxis, through: SIMD2(-12, 3)))
        #expect(abs(try #require(try state("ring", in: moved).info).volume - whole) < 0.5)
    }

    @Test func aRoundEdgeAndAStraightOne() async throws {
        let circle = try await build(document(axis: "edge(hub.e0, hub.end)"))
        let ring = try state("ring", in: circle)
        #expect(ring.error == nil, "\(ring.error ?? "")")
        #expect(isUpright(ring.patternAxis, through: SIMD2(10, 5)))
        #expect(circle.contents.script.contains("axis = edge(hub.e0, hub.end))"))
        if case .edge = try pattern(circle.contents).axisReference {} else { Issue.record("not an edge") }

        // An upright edge of the plate: the copies go round its corner.
        let corner = try await build(document(axis: "edge(plate.e1, plate.e2)"))
        #expect(isUpright(try state("ring", in: corner).patternAxis, through: SIMD2(40, 40)))
    }

    @Test func aPieceOfASketch() async throws {
        // The circle the hub is swept from, square to its sketch through
        // its center; and the sketch's line, along it.
        let circle = try await build(document(axis: "round.e0"))
        let ring = try state("ring", in: circle)
        #expect(ring.error == nil, "\(ring.error ?? "")")
        #expect(isUpright(ring.patternAxis, through: SIMD2(10, 5)))
        #expect(ring.references["round.e0"] == .found)
        guard case let .sketch(id, piece) = try pattern(circle.contents).axisReference else {
            Issue.record("not a sketch's piece")
            return
        }
        #expect(id == circle.contents.features.first { $0.name == "round" }?.id && piece == "e0")
        #expect(circle.contents.script.contains("axis = round.e0)"))

        let line = try await build(document(axis: "round.e1"))
        let along = try #require(try state("ring", in: line).patternAxis)
        #expect(abs(abs(along.direction.y) - 1) < 1e-9)
        #expect(abs(along.origin.x - 0) < 1e-6 && abs(along.origin.z - 5) < 1e-6)

        // Renamed, the sketch is still the one turned about.
        var renamed = circle.contents
        let index = try #require(renamed.features.firstIndex { $0.name == "round" })
        renamed.features[index].name = "disc"
        #expect(renamed.script.contains("axis = disc.e0)"))
    }

    @Test func reversedTurnsTheOtherWay() async throws {
        let built = try await build(document(axis: "hub.e0").replacingOccurrences(
            of: "axis = hub.e0)", with: "axis = hub.e0, reversed = true)"
        ))
        let ahead = try await build(document(axis: "hub.e0"))
        let back = try #require(try state("ring", in: built).patternAxis)
        let forth = try #require(try state("ring", in: ahead).patternAxis)
        #expect(simd_dot(back.direction, forth.direction) < -1 + 1e-9)
        #expect(try pattern(built.contents).isReversed)
        #expect(built.contents.script.contains("axis = hub.e0, reversed = true)"))
        // Of a line given by numbers, reversed is the line the other way.
        let numbers = try DocumentContents(script: document(axis: "[0, 0, 1], reversed = true"))
        let flipped = try pattern(numbers)
        #expect(!flipped.isReversed && flipped.axis == SIMD3(0, 0, -1))
        #expect(numbers.script.contains("axis = [0, 0, -1], center = [0, 0, 0])"))
    }

    @Test func aDatumAxisReversed() async throws {
        let text = document(axis: "spindle, reversed = true").replacingOccurrences(
            of: "Body = body() {", with: "Body = body() {\n  spindle = datumAxis([Z])"
        )
        let built = try await build(text)
        let ring = try state("ring", in: built)
        #expect(ring.error == nil, "\(ring.error ?? "")\n\(built.contents.script)")
        let line = try #require(ring.patternAxis)
        #expect(abs(line.direction.z + 1) < 1e-9)
        #expect(built.contents.script.contains("axis = spindle, reversed = true)"))
    }

    @Test func aFlatFaceHasNoAxis() async throws {
        let built = try await build(document(axis: "hub.end"))
        let error = try #require(try state("ring", in: built).error)
        #expect(error.contains("not round"), "\(error)")
    }

    /// `PolarAxes.FCStd` (see `Tests/Fixtures/polaraxes.py`): polar patterns
    /// about an edge of the solid, each its name, what it turns about here,
    /// and what FreeCAD measures it at in its body and where it centers it.
    static let fromFreeCAD: [(String, String, Double, SIMD3<Double>)] = [
        ("AboutFoot", "RoundHub", 33105.8406, SIMD3(0.334, 0.167, 2.705)),
        ("AboutRim", "RimHub", 33055.5751, SIMD3(0.3583, 0.1986, 2.6984)),
        ("AboutCorner", "CornerPlate", 33005.3096, SIMD3(0.3334, 0.1633, 2.6919)),
    ]

    @Test func freeCADsEdgeAxesComeInLiveAndMeasureAsFreeCADs() async throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures").appendingPathComponent("PolarAxes.FCStd")
        let imported = try FCStdImport(data: try Data(contentsOf: url))
        let contents = imported.contents
        #expect(imported.skipped.isEmpty, "\(imported.skipped)")
        let evaluation = await Evaluator().evaluate(contents)
        #expect(evaluation.failures == 0)
        for (name, source, volume, center) in Self.fromFreeCAD {
            let made = try #require(contents.features.first { $0.name == name }, "\(name) is missing")
            guard case let .polarPattern(pattern) = made.kind, case let .edge(edge)? = pattern.axisReference else {
                Issue.record("\(name) does not turn about an edge: \(made.kind)")
                continue
            }
            #expect(edge.a.source == source || edge.b.source == source, "\(name) turns about \(edge.title)")
            let info = try #require(evaluation.states[made.id]?.infoInBody, "\(name) is not built")
            #expect(abs(info.volume - volume) < 1e-3, "\(name) measures \(info.volume)")
            #expect(simd_length(info.center - center) < 1e-3, "\(name) is centered at \(info.center)")
        }
        // Read back from what is written, the same.
        #expect(try DocumentContents(script: contents.script).script == contents.script)
    }

    @Test func whatHasAnAxis() {
        typealias Face = SolidLandmarks.Face
        typealias Edge = SolidLandmarks.Edge
        let up = SIMD3<Double>(0, 0, 1)
        #expect(Face.cylinder(at: SIMD3(1, 2, 0), axis: up * 3, radius: 2, isInner: false).axisLine
            == AxisLine(origin: SIMD3(1, 2, 0), direction: up))
        #expect(Face.cone(at: .zero, axis: up, isInner: true).axisLine != nil)
        #expect(Face.torus(at: .zero, axis: up).axisLine != nil)
        #expect(Face.plane(at: .zero, normal: up).axisLine == nil)
        #expect(Face.sphere(at: .zero, radius: 1, isInner: false).axisLine == nil)
        #expect(Face.other.axisLine == nil)
        #expect(Edge.line(from: .zero, to: SIMD3(0, 4, 0)).axisLine == AxisLine(origin: SIMD3(0, 2, 0), direction: SIMD3(0, 1, 0)))
        #expect(Edge.circle(at: .zero, axis: up, radius: 1, isFull: false).axisLine?.direction == up)
        #expect(Edge.other.axisLine == nil)
        let landmarks = SolidLandmarks(faces: [.plane(at: .zero, normal: up), .torus(at: .zero, axis: up)], edges: [.other, .line(from: .zero, to: up)])
        #expect(!landmarks.hasAxis(.face(1)) && landmarks.hasAxis(.face(2)) && !landmarks.hasAxis(.face(3)))
        #expect(!landmarks.hasAxis(.edge(1)) && landmarks.hasAxis(.edge(2)))
    }
}

// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import DimensionalCore
import os

// Opens each file named on the command line the way the app would, builds it
// through the kernel and says what came of every feature. With `--step DIR`
// it also writes each resulting solid there as STEP. With `--precise` it gives
// volumes, boxes and centers to 1e-6 rather than 1e-3, so that two builds on
// different kernel revisions can be compared line by line (see "Moving the
// springrep pin" in docs/development.md).

var paths = Array(CommandLine.arguments.dropFirst())
var stepDirectory: URL?
if let flag = paths.firstIndex(of: "--step"), paths.indices.contains(flag + 1) {
    stepDirectory = URL(fileURLWithPath: paths[flag + 1])
    paths.removeSubrange(flag...(flag + 1))
}
var number = "%.3f"
if let flag = paths.firstIndex(of: "--precise") {
    number = "%.6f"
    paths.remove(at: flag)
}
// With `--arrivals` it says when the first solid of the build could be
// drawn, as a window opening the file would draw it (`BuildArrival`), and
// when the whole build was in.
var timesArrivals = false
if let flag = paths.firstIndex(of: "--arrivals") {
    timesArrivals = true
    paths.remove(at: flag)
}
// With `--order` it says the order the history is built in and what each
// feature waits for, which bodies are built in turns because each needs
// something of another, and what no order builds.
var showsOrder = false
if let flag = paths.firstIndex(of: "--order") {
    showsOrder = true
    paths.remove(at: flag)
}
// With `--move NAME` it times what letting go of a move costs: the part of
// that name put 10 mm along x and the history built again, three times.
var movedName: String?
if let flag = paths.firstIndex(of: "--move"), paths.indices.contains(flag + 1) {
    movedName = paths[flag + 1]
    paths.removeSubrange(flag...(flag + 1))
}
var saveDirectory: URL?
if let flag = paths.firstIndex(of: "--save"), paths.indices.contains(flag + 1) {
    saveDirectory = URL(fileURLWithPath: paths[flag + 1])
    paths.removeSubrange(flag...(flag + 1))
}
guard !paths.isEmpty else {
    print("usage: dimensional-probe [--step DIR] [--save DIR] [--precise] [--order] [--move NAME] FILE…   (.FCStd, .step, .dimensional, .cadmium)")
    exit(2)
}

print(Kernel.version)
var failed = false
for path in paths {
    let url = URL(fileURLWithPath: path)
    print("\n== \(url.lastPathComponent)")
    do {
        let opened = try DocumentContents.open(url)
        for entry in opened.report where entry.outcome != .translated {
            switch entry.outcome {
            case let .approximated(why): print("  ~ \(entry.label) [\(entry.type)]: \(why)")
            case let .skipped(why): print("  ✗ \(entry.label) [\(entry.type)]: \(why)")
            case .translated: break
            }
        }
        if let saveDirectory {
            try FileManager.default.createDirectory(at: saveDirectory, withIntermediateDirectories: true)
            let out = saveDirectory.appendingPathComponent(url.deletingPathExtension().lastPathComponent + ".dimensional")
            try DocumentPackage(opened.contents).write(to: out)
            print("  saved \(out.path)")
        }
        let evaluator = Evaluator()
        let start = Date()
        // When each solid could first be drawn, and whether as a mesh.
        let boxTimes = OSAllocatedUnfairLock(initialState: [Double]())
        let meshTimes = OSAllocatedUnfairLock(initialState: [Double]())
        var arrivals: (@Sendable (BuildArrival) -> Void)?
        if timesArrivals {
            arrivals = { (arrival: BuildArrival) in
                let seconds = Date().timeIntervalSince(start)
                if arrival.mesh == nil {
                    boxTimes.withLock { $0.append(seconds) }
                } else {
                    meshTimes.withLock { $0.append(seconds) }
                }
            }
        }
        let evaluation = await evaluator.evaluate(opened.contents, fileName: url.lastPathComponent, arrivals: arrivals)
        let seconds = Date().timeIntervalSince(start)
        if timesArrivals {
            let boxes: [Double] = boxTimes.withLock { $0 }.sorted()
            let meshes: [Double] = meshTimes.withLock { $0 }.sorted()
            func at(_ times: [Double], _ share: Double) -> String {
                guard !times.isEmpty else { return "-" }
                let index = min(times.count - 1, Int(Double(times.count - 1) * share))
                return String(format: "%.2f s", times[index])
            }
            var line = "  arrivals: \(boxes.count) boxes, first \(at(boxes, 0)); "
            line += "\(meshes.count) meshes, first \(at(meshes, 0)), half \(at(meshes, 0.5)), last \(at(meshes, 1)); "
            line += "whole build " + String(format: "%.2f s", seconds) + ", \(evaluation.model.parts.count) parts"
            print(line)
        }
        for feature in opened.contents.features {
            guard let state = evaluation.states[feature.id] else { continue }
            var line = "  \(state.error == nil ? "✓" : "!") \(feature.label) (\(feature.kindTitle))"
            if let error = state.error {
                line += ": \(error)"
                failed = true
            } else if let info = state.info {
                line += String(format: "  volume \(number)  faces %d", info.volume, info.faces)
                if !state.isConsumed {
                    line += String(format: "  box [\(number) \(number) \(number)]…[\(number) \(number) \(number)]", info.min.x, info.min.y, info.min.z, info.max.x, info.max.y, info.max.z)
                    line += String(format: "  center [\(number) \(number) \(number)]", info.center.x, info.center.y, info.center.z)
                }
            }
            if case let .sketch(sketch) = feature.kind {
                line += "  \(sketch.geometry.count) pieces, \(sketch.constraints.count) constraints"
                if let state = try? sketch.solved().state {
                    line += state.hasConflicts ? ", conflicting" : ", \(state.degreesOfFreedom) DoF"
                }
            }
            if !state.isConsumed, state.error == nil, !feature.isSketch { line += feature.isHidden ? "  [hidden]" : "  [drawn]" }
            print(line)
        }
        // The history as the sidebar shows it.
        func show(_ node: FeatureNode, depth: Int) {
            let pad = String(repeating: "  ", count: depth + 2)
            switch node.content {
            case let .body(label, _, _): print("\(pad)▾ \(label)")
            case let .feature(feature): print("\(pad)\(feature.label) (\(feature.kindTitle))")
            case .constraints: print("\(pad)▾ Constraints")
            }
            for child in node.children { show(child, depth: depth + 1) }
        }
        print("  tree:")
        for node in opened.contents.tree { show(node, depth: 0) }
        if showsOrder {
            let order = opened.contents.buildOrder
            let names = Dictionary(order.steps.map { ($0.feature, $0.name) }, uniquingKeysWith: { first, _ in first })
            print("  order:")
            for (number, step) in order.steps.enumerated() {
                var line = "    \(number + 1). \(step.name)"
                if let body = step.body { line += "  in \(body)" }
                if !step.needs.isEmpty { line += "  after \(step.needs.compactMap { names[$0] }.joined(separator: ", "))" }
                print(line)
            }
            if !order.turns.isEmpty { print("  in turns: \(order.turns.joined(separator: ", "))") }
            // What one body is built from of another, the bodies as their
            // solids' features: about what the sidebar draws lines for,
            // which goes by the bodies as its rows list them.
            var bodyOf = opened.contents.bodyMembership
            for body in opened.contents.bodies {
                for id in body.features { bodyOf[id] = body.base }
            }
            let between = opened.contents.buildNeeds.filter { (bodyOf[$0.needed] ?? $0.needed) != (bodyOf[$0.needing] ?? $0.needing) }
            if !between.isEmpty {
                print("  between bodies: \(between.count) need(s) of \(Set(between.map(\.needed)).count) feature(s)")
            }
            for ring in order.rings {
                print("  no order builds: \(ring.compactMap { names[$0] }.joined(separator: ", "))")
            }
        }
        // DIMENSIONAL_TIMING times a section view at a few places along each axis.
        if ProcessInfo.processInfo.environment["DIMENSIONAL_TIMING"] != nil {
            let bounds = evaluation.model.bounds
            for axis in SectionPlane.Axis.allCases {
                let (low, high) = switch axis {
                case .x: (Double(bounds.min.x), Double(bounds.max.x))
                case .y: (Double(bounds.min.y), Double(bounds.max.y))
                case .z: (Double(bounds.min.z), Double(bounds.max.z))
                }
                var line = "  section \(axis.title):"
                for step in 1...4 {
                    let began = Date()
                    let cut = await evaluator.evaluate(
                        opened.contents, section: SectionPlane(axis: axis, position: low + (high - low) * Double(step) / 5)
                    )
                    let cap = cut.model.parts.filter(\.isSectionCap).reduce(0) { $0 + $1.mesh.triangleCount }
                    line += String(format: "  %.1f ms (%d cap triangles)", Date().timeIntervalSince(began) * 1000, cap)
                }
                print(line)
            }
            // And square to none of them, as a sketch's plane can be: through
            // the same places along the box's diagonal.
            let low = SIMD3<Double>(bounds.min), high = SIMD3<Double>(bounds.max)
            var line = "  section slanted:"
            for step in 1...4 {
                let began = Date()
                let plane = SectionPlane(origin: low + (high - low) * Double(step) / 5, normal: SIMD3(1, 2, 3))
                let cut = await evaluator.evaluate(opened.contents, section: plane)
                let cap = cut.model.parts.filter(\.isSectionCap).reduce(0) { $0 + $1.mesh.triangleCount }
                line += String(format: "  %.1f ms (%d cap triangles)", Date().timeIntervalSince(began) * 1000, cap)
            }
            print(line)
        }
        if let movedName {
            var contents = opened.contents
            if let feature = contents.features.first(where: { $0.name == movedName && $0.movablePlacement != nil }),
               var placement = feature.movablePlacement {
                var line = "  move \(movedName):"
                for _ in 1...3 {
                    placement.position.x += 10
                    contents.place(contents.things.thing(of: feature.id) ?? .part(feature.id), at: placement)
                    let began = Date()
                    let moved = await evaluator.evaluate(contents, fileName: url.lastPathComponent)
                    line += String(format: "  %.1f ms (%d parts)", Date().timeIntervalSince(began) * 1000, moved.model.parts.count)
                }
                print(line)
            } else {
                print("  move \(movedName): nothing of that name stands anywhere of its own")
            }
        }
        let triangles = evaluation.model.parts.reduce(0) { $0 + $1.mesh.triangleCount }
        print(String(format: "  %d part(s), %d triangles, built in %.2f s", evaluation.model.parts.count, triangles, seconds))
        for warning in evaluation.model.warnings { print("  warning: \(warning)") }

        if let stepDirectory {
            try FileManager.default.createDirectory(at: stepDirectory, withIntermediateDirectories: true)
            for feature in opened.contents.features {
                guard let state = evaluation.states[feature.id], !state.isConsumed, state.error == nil,
                      let solid = await evaluator.solid(of: feature.id) else { continue }
                let out = stepDirectory.appendingPathComponent("\(url.deletingPathExtension().lastPathComponent)-\(feature.name).step")
                try Kernel.step(solid, name: feature.name).write(to: out, atomically: true, encoding: .utf8)
                print("  wrote \(out.path)")
            }
        }
    } catch {
        print("  failed: \(error.localizedDescription)")
        failed = true
    }
}
exit(failed ? 1 : 0)

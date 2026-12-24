// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd
import Testing
@testable import DimensionalCore

private func near(_ a: SIMD3<Double>, _ b: SIMD3<Double>, _ tolerance: Double = 1e-3) -> Bool {
    simd_reduce_max(abs(a - b)) < tolerance
}

/// The area of a hexagon `s` across its flats.
private func hexagon(_ s: Double) -> Double { sqrt(3) / 2 * s * s }

/// A frustum of a cone, `h` high, between radii `a` and `b`.
private func frustum(_ h: Double, _ a: Double, _ b: Double) -> Double { Double.pi * h / 3 * (a * a + a * b + b * b) }

/// A round shank of radius `r`, `length` long, chamfered at its tip as a
/// fastener's is.
private func shank(_ r: Double, pitch: Double, length: Double) -> Double {
    let c = min(0.6134 * pitch, r * 0.5)
    return Double.pi * r * r * (length - c) + frustum(c, r, r - c)
}

/// The tables of standard sizes.
@Suite struct FastenerTableTests {
    @Test func everyStandardsTableHoldsTogether() throws {
        for standard in FastenerCatalog.standards {
            #expect(FastenerCatalog.standard(standard.id)?.id == standard.id)
            var last = 0.0
            for row in standard.sizes {
                let named = "\(standard.id) \(row.name)"
                // Named for their diameter, and growing: a thread's with an
                // M, a pin's or a ring's without. An inch size by its
                // thread, coarse then fine, or a washer's by its screw's.
                let threaded = standard.shape.kind != .pin && standard.shape.kind != .ring
                if standard.isWood {
                    // A wood screw by its diameter or its gauge, with no M
                    // and a thread of its own, its core inside it.
                    #expect(row.name == (standard.isInch ? row.name : ScriptNumber.text(row.diameter)), "\(named)")
                    #expect(row.diameter > last && row.pitch > 0 && (row["d3"] ?? .infinity) < row.diameter, "\(named)")
                } else if standard.isInch {
                    let thread = ThreadSize.all.first { $0.isInch && $0.screwName == row.name }
                    let screw = ThreadSize.all.first { $0.isInch && $0.screwName.hasPrefix(row.name + "-") }
                    #expect(abs(((thread ?? screw)?.diameter ?? 0) - row.diameter) < 1e-9, "\(named)")
                    #expect(row.diameter >= last, "\(named)")
                    #expect(thread != nil ? abs(row.pitch - (thread?.pitch ?? 0)) < 1e-9 : row.pitch == 0, "\(named)")
                } else {
                    #expect(row.name == (threaded ? "M" : "") + ScriptNumber.text(row.diameter), "\(named)")
                    #expect(row.diameter > last, "\(named)")
                    #expect(threaded ? row.pitch > 0 && row.pitch < row.diameter / 3 : row.pitch == 0, "\(named)")
                }
                last = row.diameter
                switch standard.shape {
                case .cylinderHead, .buttonHead, .panHead, .countersunk, .raisedCountersunk, .shoulder:
                    #expect(row.width > row.diameter, "\(named)")
                    #expect(!standard.lengths(of: row).isEmpty, "\(named)")
                    // The recess fits inside the head, and is shallower
                    // than the head is high or the cone is deep; a
                    // Phillips recess is as deep as its cone goes.
                    if standard.drive != .cross {
                        #expect(row.driveDepth > 0 && row.driveDepth < row.height + (row["f"] ?? 0), "\(named)")
                    }
                    switch standard.drive {
                    case .hexSocket: #expect(row.drive / sqrt(3) < row.width / 2, "\(named)")
                    case .hexalobular: #expect((row.recess.flatMap { FastenerCatalog.torx[$0] }?.a ?? .infinity) < row.width, "\(named)")
                    case .cross:
                        let cross = try #require(row.recess.flatMap { FastenerCatalog.phillips[$0] }, "\(named)")
                        #expect(row.drive > cross.g && row.drive < row.width, "\(named)")
                    case .slot: #expect(row.drive > 0 && row.drive < row.diameter, "\(named)")
                    case .none: Issue.record("\(named) has no drive")
                    }
                case .setScrew:
                    #expect(row.drive > 0 && row.drive < row.diameter && !standard.lengths(of: row).isEmpty, "\(named)")
                case .hexHead, .flangeHead, .hexNut, .lockNut, .flangeNut, .pcbStandoff:
                    #expect(row.width > row.diameter, "\(named)")
                case .washer, .lockWasher:
                    #expect(row.bore > row.diameter && row.width > row.bore, "\(named)")
                case .dowelPin, .springPin, .pressStandoff, .pressStud:
                    #expect(!standard.lengths(of: row).isEmpty, "\(named)")
                case .heatInsert, .pressNut:
                    #expect((standard.holeDiameter(row) ?? 0) > row.diameter, "\(named)")
                case .threadedRod:
                    break
                case .externalRing, .internalRing, .eClip:
                    #expect(row.height > 0, "\(named)")
                }
                // What goes into a hole of its own says how wide that is.
                #expect(standard.shape.takesOwnHole == (standard.holeDiameter(row) != nil), "\(named)")
            }
        }
        // A countersunk head is the 90° cone from its theoretical diameter
        // to the shank's, and really a little narrower.
        for row in FastenerCatalog.iso10642.sizes {
            #expect(abs((row.width - row.diameter) / 2 - row.height) < 0.05, "\(row.name)")
            #expect((row.head ?? 0) < row.width && (row.head ?? 0) > row.width - 2 * row.height, "\(row.name)")
        }
    }

    @Test func theTablesSayWhatTheStandardsSay() throws {
        let m6 = try #require(FastenerCatalog.iso4762.size("M6"))
        #expect(m6.width == 10 && m6.height == 6 && m6.drive == 5.06 && m6.driveDepth == 3 && m6.pitch == 1)
        #expect(FastenerCatalog.iso4762.lengths(of: m6) == [8, 10, 12, 14, 16, 20, 25, 30, 35, 40, 45, 50, 55, 60])
        let nut = try #require(FastenerCatalog.iso4032.size("M8"))
        #expect(nut.width == 13 && nut.height == 6.8)
        let washer = try #require(FastenerCatalog.iso7089.size("M10"))
        #expect(washer.bore == 10.5 && washer.width == 20 && washer.height == 2)
        #expect(FastenerCatalog.iso4017.size("M12")?.height == 7.5)
        #expect(FastenerCatalog.iso7380.size("M2") == nil)
        #expect(FastenerCatalog.standard("ISO 7380")?.id == "ISO7380-1")
        // DIN 933 and 934 are wider across flats than ISO 4017 and 4032
        // at M10 and M12, and a DIN 934 nut is lower.
        #expect(FastenerCatalog.din933.size("M10")?.width == 17 && FastenerCatalog.iso4017.size("M10")?.width == 16)
        #expect(FastenerCatalog.din934.size("M12")?.width == 19 && FastenerCatalog.din934.size("M6")?.height == 5)
        // ISO 4014 is threaded 2d + 6 from the tip.
        for row in FastenerCatalog.iso4014.sizes where row.diameter >= 3 {
            #expect(row.threadLength == 2 * row.diameter + 6, "\(row.name)")
        }
        #expect(FastenerCatalog.din912.sizes == FastenerCatalog.iso4762.sizes)
        // Every size there is a table for has a clearance hole, wider than
        // it; a counterbore is wider than the head, and a countersink the
        // head's own diameter, 90° or an inch head's 82°.
        for standard in FastenerCatalog.standards where !standard.isWood {
            for row in standard.sizes where row.pitch > 0 {
                let clearance = FastenerCatalog.clearance[row.name] ?? ThreadSize.named(row.name).map(HoleRecipe.clearance(for:))
                #expect((clearance ?? 0) > row.diameter, "\(row.name)")
                switch standard.mouth(row) {
                case let .counterbore(diameter, depth)?: #expect(diameter > row.width && depth > row.height, "\(standard.id) \(row.name)")
                case let .countersink(diameter, angle)?:
                    #expect(abs(diameter - row.width) < 0.5 && angle == (standard.isInch ? 82 : 90), "\(standard.id) \(row.name)")
                case nil: #expect(!standard.shape.isCountersunk, "\(standard.id) \(row.name)")
                default: Issue.record("\(standard.id) \(row.name) has a counterdrill")
                }
            }
        }
    }

    @Test func theSizeThatFitsAHoleIsTheLargestItTakes() throws {
        // A clearance hole for an M5 is 5.5; a tapped hole for one, 4.2.
        #expect(FastenerCatalog.size(of: FastenerCatalog.iso4762, fitting: 5.5)?.name == "M5")
        #expect(FastenerCatalog.size(of: FastenerCatalog.iso4762, fitting: 6.0)?.name == "M6")
        #expect(FastenerCatalog.size(of: FastenerCatalog.iso4762, fitting: 1.5) == nil)
        // A countersunk screw goes by its head, on the countersink's rim.
        #expect(FastenerCatalog.size(of: FastenerCatalog.iso10642, fitting: 13.5)?.name == "M6")
    }

    @Test func changingStandardOrSizeKeepsWhatStillFits() throws {
        var fastener = Feature.Fastener(standard: "ISO4762", size: "M2", length: 20)
        fastener.choose(standard: "ISO7380-1")
        // There is no M2 button head: the nearest is M3, and an M3 button
        // head is made no longer than 12.
        #expect(fastener.size == "M3" && fastener.length == 12)
        fastener.choose(size: "M8")
        #expect(fastener.length == 12)
    }
}

/// Fasteners built, against their volumes and extents worked out by hand.
@Suite struct FastenerSolidTests {
    private func built(_ fastener: Feature.Fastener) async throws -> SolidInfo {
        var contents = DocumentContents()
        let feature = contents.add(.fastener(fastener), named: "Screw")
        let state = try #require(await Evaluator().evaluate(contents).states[feature.id])
        #expect(state.error == nil, "\(state.error ?? "")")
        return try #require(state.info)
    }

    @Test func aSocketHeadCapScrew() async throws {
        let info = try await built(Feature.Fastener(standard: "ISO4762", size: "M6", length: 20))
        let volume = Double.pi * 25 * 6 + shank(3, pitch: 1, length: 20) - hexagon(5.06) * 3
        #expect(abs(info.volume - volume) < 1e-3 * volume, "\(info.volume) against \(volume)")
        #expect(near(info.min, SIMD3(-5, -5, -20)) && near(info.max, SIMD3(5, 5, 6)), "\(info.min) … \(info.max)")
        #expect(info.solids == 1)
    }

    @Test func aHexHeadScrew() async throws {
        let info = try await built(Feature.Fastener(standard: "ISO4017", size: "M8", length: 30))
        let volume = hexagon(13) * 5.3 + shank(4, pitch: 1.25, length: 30)
        #expect(abs(info.volume - volume) < 1e-3 * volume, "\(info.volume) against \(volume)")
        // Corners along X, flats across Y.
        #expect(near(info.min, SIMD3(-13 / sqrt(3), -6.5, -30)) && near(info.max, SIMD3(13 / sqrt(3), 6.5, 5.3)), "\(info.min) … \(info.max)")
        #expect(info.solids == 1)
    }

    @Test func aCountersunkScrewIsFlushWithItsSeat() async throws {
        let info = try await built(Feature.Fastener(standard: "ISO10642", size: "M6", length: 20))
        // The head 12 across at the top, straight down to the cone from the
        // theoretical 13.44, which closes to the shank 3.72 down.
        let (k, land) = (3.72, 0.72)
        let volume = Double.pi * 36 * land + frustum(k - land, 6, 3) + shank(3, pitch: 1, length: 20 - k) - hexagon(4.06) * 2.2
        #expect(abs(info.volume - volume) < 1e-3 * volume, "\(info.volume) against \(volume)")
        #expect(near(info.min, SIMD3(-6, -6, -20)) && near(info.max, SIMD3(6, 6, 0)), "\(info.min) … \(info.max)")
    }

    @Test func aButtonHeadScrew() async throws {
        let info = try await built(Feature.Fastener(standard: "ISO7380-1", size: "M6", length: 16))
        let (rim, k, s, t) = (5.25, 3.3, 4.05, 2.08)
        let sphere = (rim * rim + k * k) / (2 * k)
        let center = k - sphere
        func dome(_ rho: Double) -> Double { center + sqrt(sphere * sphere - rho * rho) }
        let cap = Double.pi * k * k * (3 * sphere - k) / 3
        // The socket takes what of the dome is over its hexagon, down to
        // its depth below the top: summed over the hexagon.
        var socket = 0.0
        let steps = 600
        let step = s / Double(steps)
        for i in 0..<steps {
            for j in 0..<steps {
                let x = -s / 2 + (Double(i) + 0.5) * step, y = -s / 2 + (Double(j) + 0.5) * step
                // Inside the hexagon whose flats are across y, corners on x.
                guard abs(y) <= s / 2, abs(y) + sqrt(3) * abs(x) <= s else { continue }
                socket += (dome(sqrt(x * x + y * y)) - (k - t)) * step * step
            }
        }
        let volume = cap + shank(3, pitch: 1, length: 16) - socket
        #expect(abs(info.volume - volume) < 1e-3 * volume, "\(info.volume) against \(volume)")
        // Highest at the middle of the socket's flats.
        #expect(near(info.min, SIMD3(-5.25, -5.25, -16)) && near(info.max, SIMD3(5.25, 5.25, dome(s / 2))), "\(info.min) … \(info.max)")
    }

    @Test func aNutAndAWasher() async throws {
        let nut = try await built(Feature.Fastener(standard: "ISO4032", size: "M6"))
        // Bored to the thread's minor diameter.
        let minor = 3 - 5.0 / 8 * 0.8660254
        let nutVolume = (hexagon(10) - Double.pi * minor * minor) * 5.2
        #expect(abs(nut.volume - nutVolume) < 1e-3 * nutVolume, "\(nut.volume) against \(nutVolume)")
        #expect(abs(nut.min.z) < 1e-6 && abs(nut.max.z - 5.2) < 1e-6)

        let washer = try await built(Feature.Fastener(standard: "ISO7089", size: "M6"))
        let washerVolume = Double.pi / 4 * (144 - 6.4 * 6.4) * 1.6
        #expect(abs(washer.volume - washerVolume) < 1e-3 * washerVolume, "\(washer.volume) against \(washerVolume)")
        #expect(near(washer.min, SIMD3(-6, -6, 0)) && near(washer.max, SIMD3(6, 6, 1.6)))
    }

    @Test func itStandsWhereItsPlacementPutsIt() async throws {
        // Turned to lie along +X, and moved.
        let placement = Placement(position: SIMD3(10, 20, 30), axis: SIMD3(0, 1, 0), angle: 90)
        let info = try await built(Feature.Fastener(standard: "ISO4762", size: "M4", length: 10, placement: placement))
        #expect(near(info.min, SIMD3(0, 16.5, 26.5)) && near(info.max, SIMD3(14, 23.5, 33.5)), "\(info.min) … \(info.max)")
    }

    @Test func anUnknownSizeSaysSo() async throws {
        var contents = DocumentContents()
        let feature = contents.add(.fastener(Feature.Fastener(standard: "ISO7380-1", size: "M2")), named: "Screw")
        let state = try #require(await Evaluator().evaluate(contents).states[feature.id])
        #expect(state.error?.contains("no size M2") == true, "\(state.error ?? "")")
    }
}

/// Seated on a hole.
@Suite struct FastenerPlacingTests {
    @Test func aCircleIsFoundFromPointsOnIt() throws {
        let points = (0..<12).map { index -> SIMD3<Double> in
            let angle = Double(index) * .pi / 6
            return SIMD3(1 + 2 * cos(angle), 2, 3 + 2 * sin(angle))
        }
        let circle = try #require(EdgeCircle.fit(points))
        #expect(near(circle.center, SIMD3(1, 2, 3)) && abs(circle.radius - 2) < 1e-9)
        #expect(abs(abs(circle.normal.y) - 1) < 1e-9)
        #expect(EdgeCircle.fit([SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(2, 0, 0)]) == nil)
        // A seat facing +Z is the frame as it is.
        #expect(EdgeCircle(center: .zero, normal: SIMD3(0, 0, 1), radius: 1).seat.isIdentity)
    }

    @Test func aScrewSeatedOnTheRimOfAHoleGoesIntoIt() async throws {
        var contents = try DocumentContents(script: """
        Body = body() {
          plate = box(length = 30, width = 30, height = 10, position = [15, 15, 5])
          rod = cylinder(radius = 3.2, height = 20, position = [12, 15, 5], union = false)
          drilled = cut(rod)
        }
        """)
        let evaluation = await Evaluator().evaluate(contents)
        let drilled = try #require(contents.features.first { $0.name == "drilled" })
        let state = try #require(evaluation.states[drilled.id])
        let part = try #require(evaluation.model.parts.first { $0.id == state.partID })
        // The hole's two rims, each facing out of the hole: up from the
        // top, down from the bottom.
        let rims = Set(part.mesh.edgeIDs).compactMap { part.mesh.circle(ofEdge: Int($0)) }
        #expect(rims.count == 2, "\(rims)")
        let top = try #require(rims.first { $0.center.z > 5 })
        let bottom = try #require(rims.first { $0.center.z < 5 })
        #expect(near(top.center, SIMD3(12, 15, 10)) && abs(top.radius - 3.2) < 1e-3)
        #expect(near(top.normal, SIMD3(0, 0, 1), 1e-6), "\(top.normal)")
        #expect(near(bottom.normal, SIMD3(0, 0, -1), 1e-6), "\(bottom.normal)")

        // A screw there takes the M6 the 6.4 hole is drilled for, and goes
        // down into it from the top.
        var screw = Feature.Fastener(standard: "ISO4762", size: "M3", length: 16)
        screw.fit(to: top)
        #expect(screw.size == "M6" && screw.length == 16)
        // A nut on the bottom rim stands below the plate.
        var nut = Feature.Fastener(standard: "ISO4032", size: "M3")
        nut.fit(to: bottom)
        #expect(nut.size == "M6")
        let made = contents.add(.fastener(screw), named: "Screw")
        let held = contents.add(.fastener(nut), named: "Nut")
        let after = await Evaluator().evaluate(contents)
        let info = try #require(after.states[made.id]?.infoInBody)
        #expect(near(info.min, SIMD3(7, 10, -6)) && near(info.max, SIMD3(17, 20, 16)), "\(info.min) … \(info.max)")
        let nutInfo = try #require(after.states[held.id]?.infoInBody)
        #expect(abs(nutInfo.max.z) < 1e-6 && abs(nutInfo.min.z + 5.2) < 1e-6, "\(nutInfo.min) … \(nutInfo.max)")
    }
}

/// Written and read back.
@Suite struct FastenerScriptTests {
    @Test func fastenersAreWrittenAndReadBack() throws {
        let text = """
        cap = fastener("ISO4762", size = "M6", length = 20, position = [1, 2, 3], axis = [1, 0, 0], angle = 180deg)
        nut = fastener("ISO4032", size = "M6", position = [1, 2, -10])
        washer = fastener("ISO7089", size = "M8")
        button = fastener("ISO7380-1", size = "M4", length = 10)
        """
        let contents = try DocumentContents(script: text)
        let saved = contents.script
        for line in text.split(separator: "\n") {
            #expect(saved.contains(line), "\(saved)")
        }
        #expect(try DocumentContents(script: saved).script == saved)
        guard case let .fastener(cap) = contents.features[0].kind else {
            Issue.record("the cap screw came back as a fastener")
            return
        }
        #expect(cap.standard == "ISO4762" && cap.size == "M6" && cap.length == 20)
        #expect(contents.features[0].kindTitle == "Screw" && contents.features[1].kindTitle == "Nut")
    }

    @Test func aStandardOrSizeThereIsNoTableForIsRefused() throws {
        #expect(throws: ScriptError.self) { try DocumentContents(script: #"a = fastener("DIN7991", size = "M6", length = 10)"#) }
        #expect(throws: ScriptError.self) { try DocumentContents(script: #"a = fastener("ISO4762", size = "M7", length = 10)"#) }
        #expect(throws: ScriptError.self) { try DocumentContents(script: #"a = fastener("ISO4762", size = "M6")"#) }
    }
}

/// The Fasteners workbench's objects in an FCStd.
@Suite struct FastenerImportTests {
    private static func enumeration(_ name: String, _ chosen: Int, _ values: [String]) -> String {
        let choices: String = values.map { "<Enum value=\"\($0)\"/>" }.joined()
        return "<Property name=\"\(name)\" type=\"App::PropertyEnumeration\"><Integer value=\"\(chosen)\"/>"
            + "<CustomEnumList count=\"\(values.count)\">" + choices + "</CustomEnumList></Property>"
    }

    private static func fastener(
        _ name: String, type: String, diameter: String, length: String?, at: SIMD3<Double>, thread: Bool = false
    ) -> String {
        let proxy = "<Property name=\"Proxy\" type=\"App::PropertyPythonObject\"><Python value=\"bnVsbA==\" encoded=\"yes\" module=\"FastenersCmd\" class=\"FSScrewObject\"/></Property>"
        let threaded = "<Property name=\"Thread\" type=\"App::PropertyBool\"><Bool value=\"\(thread)\"/></Property>"
        let placed = "<Property name=\"Placement\" type=\"App::PropertyPlacement\"><PropertyPlacement Px=\"\(at.x)\" Py=\"\(at.y)\" Pz=\"\(at.z)\" Q0=\"0\" Q1=\"0\" Q2=\"0\" Q3=\"1\"/></Property>"
        var properties: [String] = [proxy, enumeration("Type", 1, ["ISO4017", type]), enumeration("Diameter", 1, ["Auto", diameter, "M99"])]
        if let length { properties.append(enumeration("Length", 0, [length, "Custom"])) }
        properties += [threaded, placed]
        return "<Object name=\"\(name)\"><Properties>" + properties.joined() + "</Properties></Object>"
    }

    @Test func aFastenerOfTheWorkbenchComesAcrossAsAFastener() async throws {
        let names = ["Screw", "Nut"]
        let data: [String] = [
            Self.fastener("Screw", type: "ISO4762", diameter: "M5", length: "16", at: SIMD3(1, 2, 3), thread: true),
            Self.fastener("Nut", type: "ISO4032", diameter: "M5", length: nil, at: SIMD3(1, 2, -8)),
        ]
        let declared: String = names.map { "<Object type=\"Part::FeaturePython\" name=\"\($0)\"/>" }.joined()
        let xml = "<Document SchemaVersion=\"4\" ProgramVersion=\"1.0.0\"><Objects Count=\"2\">" + declared
            + "</Objects><ObjectData Count=\"2\">" + data.joined() + "</ObjectData></Document>"
        let imported = try FCStdImport(documentXML: Data(xml.utf8))
        let contents = imported.contents
        guard case let .fastener(screw) = contents.features.first(where: { $0.name == "Screw" })?.kind,
              case let .fastener(nut) = contents.features.first(where: { $0.name == "Nut" })?.kind
        else {
            Issue.record("the workbench's screw and nut came across as fasteners: \(imported.report)")
            return
        }
        #expect(screw.standard == "ISO4762" && screw.size == "M5" && screw.length == 16)
        #expect(near(screw.placement.position, SIMD3(1, 2, 3)))
        #expect(nut.standard == "ISO4032" && nut.size == "M5")
        // Its thread was modeled, and is here too.
        #expect(screw.isThreadModeled && !nut.isThreadModeled)
        #expect(imported.approximated.isEmpty, "\(imported.report)")
        let evaluation = await Evaluator().evaluate(contents)
        let info = try #require(evaluation.states[contents.features[0].id]?.info)
        #expect(near(info.min, SIMD3(-3.25, -2.25, -13)) && near(info.max, SIMD3(5.25, 6.25, 8)), "\(info.min) … \(info.max)")
    }
}

/// A thread cut as a helix.
@Suite struct FastenerThreadTests {
    private func built(_ fastener: Feature.Fastener) async throws -> SolidInfo {
        var contents = DocumentContents()
        let feature = contents.add(.fastener(fastener), named: "Screw")
        let state = try #require(await Evaluator().evaluate(contents).states[feature.id])
        #expect(state.error == nil, "\(state.error ?? "")")
        return try #require(state.info)
    }

    @Test func aScrewsThreadTakesAHelicalGrooveOffItsShank() async throws {
        var screw = Feature.Fastener(standard: "ISO4762", size: "M6", length: 20)
        let plain = try await built(screw)
        screw.isThreadModeled = true
        let threaded = try await built(screw)
        // A groove 5H/8 deep, screwed 18
        // turns (b is longer than the screw: threaded to two pitches
        // under the head) about its middle.
        // ISO 68-1's basic profile: P/4 across at the root, 60° flanks.
        let depth = 5.0 / 8 * 0.8660254
        let groove = depth * (0.25 + depth * tan(Double.pi / 6)) * 2 * Double.pi * (3 - depth / 2) * 18
        let taken = plain.volume - threaded.volume
        #expect(taken > 0.8 * groove && taken < 1.15 * groove, "\(taken) against about \(groove)")
        #expect(threaded.solids == 1)
        #expect(near(threaded.min, plain.min, 0.05) && near(threaded.max, plain.max, 0.05), "\(threaded.min) … \(threaded.max)")

        // Left-handed, the same groove the other way round.
        screw.isLeftHanded = true
        let left = try await built(screw)
        #expect(abs(left.volume - threaded.volume) < 1e-3 * threaded.volume)
    }

    @Test func aBoltIsThreadedOnlyBFromItsTip() async throws {
        // ISO 4014 M6×50: threaded 18 from the tip, 32 under the head.
        var bolt = Feature.Fastener(standard: "ISO4014", size: "M6", length: 50)
        bolt.isThreadModeled = true
        let (standard, row) = try bolt.resolved()
        #expect(abs(bolt.threadTop(standard, row) + 32) < 1e-9)
        let threaded = try await built(bolt)
        bolt.isThreadModeled = false
        let plain = try await built(bolt)
        // ISO 68-1's basic profile: P/4 across at the root, 60° flanks.
        let depth = 5.0 / 8 * 0.8660254
        let groove = depth * (0.25 + depth * tan(Double.pi / 6)) * 2 * Double.pi * (3 - depth / 2) * 18
        let taken = plain.volume - threaded.volume
        #expect(taken > 0.8 * groove && taken < 1.15 * groove, "\(taken) against about \(groove)")
    }

    @Test func aNutsThreadIsCutOutOfItsBore() async throws {
        var nut = Feature.Fastener(standard: "ISO4032", size: "M6")
        nut.isThreadModeled = true
        let info = try await built(nut)
        let minor = 3 - 5.0 / 8 * 0.8660254
        let hexagon = sqrt(3) / 2 * 100
        // Less than the nut bored to the thread's minor diameter, as a
        // cosmetic one is, more than one bored to its major.
        #expect(info.volume < (hexagon - Double.pi * minor * minor) * 5.2 - 1)
        #expect(info.volume > (hexagon - Double.pi * 9) * 5.2 + 1)
        #expect(info.solids == 1)
    }
}

/// A fastener that sits on a hole and follows it, and a hole fitted to
/// one.
@Suite struct FastenerSeatTests {
    private static func text(height: Double, near x: Double) -> String {
        """
        Body = body() {
          block = box(length = 30, width = 20, height = \(ScriptNumber.text(height)), position = [15, 10, \(ScriptNumber.text(height / 2))])
          marks = sketch(on = block.end) {
            a = circle(center = [8, 10], radius = 1)
            b = circle(center = [22, 10], radius = 1)
          }
          drill = hole(marks, diameter = 4, extent = throughAll)
        }
        screw = fastener("ISO4762", size = "M3", length = 16, on = Body.drill, seat = edge(Body.block.end, Body.drill.e1), position = [\(ScriptNumber.text(x)), 10, \(ScriptNumber.text(height))])
        """
    }

    private func info(_ contents: DocumentContents, _ name: String) async throws -> SolidInfo {
        let feature = try #require(contents.features.first { $0.name == name })
        let state = try #require(await Evaluator().evaluate(contents).states[feature.id])
        #expect(state.error == nil, "\(state.error ?? "")")
        return try #require(state.info)
    }

    @Test func aSeatedScrewFollowsItsHole() async throws {
        let contents = try DocumentContents(script: Self.text(height: 10, near: 22))
        let saved = contents.script
        #expect(saved.contains("on = Body.drill, seat = edge(Body.block.end, Body.drill.e1)"), "\(saved)")
        #expect(try DocumentContents(script: saved).script == saved)
        // In the hole nearest where it was: of the two the edge names, the
        // one at x = 22.
        let screw = try await info(contents, "screw")
        #expect(near(screw.min, SIMD3(19.25, 7.25, -6)) && near(screw.max, SIMD3(24.75, 12.75, 13)), "\(screw.min) … \(screw.max)")
        // The block it sits on stays in the model.
        let evaluation = await Evaluator().evaluate(contents)
        let drill = try #require(contents.features.first { $0.name == "drill" })
        #expect(evaluation.states[drill.id]?.isConsumed == false)
        #expect(evaluation.states[drill.id]?.infoInBody != nil)

        // The other hole, from where it was.
        let other = try await info(try DocumentContents(script: Self.text(height: 10, near: 8)), "screw")
        #expect(abs(other.min.x - 5.25) < 1e-3, "\(other.min)")

        // A taller block carries it up, from where it was.
        let taller = try await info(try DocumentContents(script: Self.text(height: 14, near: 22).replacingOccurrences(of: "position = [22, 10, 14]", with: "position = [22, 10, 10]")), "screw")
        #expect(abs(taller.max.z - 17) < 1e-3 && abs(taller.min.z + 2) < 1e-3, "\(taller.min) … \(taller.max)")
    }

    @Test func itsSeatIsOffsetTurnedAndFlipped() async throws {
        var contents = try DocumentContents(script: Self.text(height: 10, near: 22))
        guard let index = contents.features.firstIndex(where: { $0.name == "screw" }),
              case var .fastener(fastener) = contents.features[index].kind else {
            Issue.record("the screw is a fastener")
            return
        }
        fastener.seat?.offset = 2
        fastener.seat?.angle = 30
        contents.features[index].kind = .fastener(fastener)
        #expect(contents.script.contains("offset = 2, turn = 30deg"), "\(contents.script)")
        #expect(try DocumentContents(script: contents.script).script == contents.script)
        let raised = try await info(contents, "screw")
        #expect(abs(raised.max.z - 15) < 1e-3)
        fastener.seat?.offset = 0
        fastener.seat?.isFlipped = true
        contents.features[index].kind = .fastener(fastener)
        // Turned round, its head is below the top, its shank up out of it.
        let flipped = try await info(contents, "screw")
        #expect(abs(flipped.min.z - 7) < 1e-3 && abs(flipped.max.z - 26) < 1e-3, "\(flipped.min) … \(flipped.max)")
    }

    @Test func aHoleFittedToItsScrewIsCounterboredAndTheScrewSitsInIt() async throws {
        var contents = try DocumentContents(script: Self.text(height: 10, near: 22))
        let screw = try #require(contents.features.first { $0.name == "screw" })
        #expect(contents.hole(under: screw.id)?.name == "drill")
        try contents.fitHole(under: screw.id)
        guard case let .hole(hole) = contents.features.first(where: { $0.name == "drill" })?.kind else {
            Issue.record("the hole is still a hole")
            return
        }
        // M3: a 3.4 clearance hole, counterbored 6 across and 3.4 deep.
        #expect(hole.diameter == 3.4 && hole.mouth == .counterbore(diameter: 6, depth: 3.4))
        // Its head down in the counterbore, 0.4 under the top.
        let sunk = try await info(contents, "screw")
        #expect(abs(sunk.max.z - 9.6) < 1e-3 && abs(sunk.min.z + 9.4) < 1e-3, "\(sunk.min) … \(sunk.max)")
        #expect(abs(sunk.min.x - 19.25) < 1e-3)
        #expect(try DocumentContents(script: contents.script).script == contents.script)

        // Made countersunk, the hole is countersunk, and the screw flush.
        guard let index = contents.features.firstIndex(where: { $0.id == screw.id }),
              case var .fastener(fastener) = contents.features[index].kind else { return }
        fastener.choose(standard: "ISO10642")
        contents.features[index].kind = .fastener(fastener)
        try contents.fitHole(under: screw.id)
        guard case let .hole(sunkHole) = contents.features.first(where: { $0.name == "drill" })?.kind else { return }
        #expect(sunkHole.mouth == .countersink(diameter: 6.7, angle: 90))
        let flush = try await info(contents, "screw")
        #expect(abs(flush.max.z - 10) < 1e-3, "\(flush.min) … \(flush.max)")
    }

    @Test func aSeatOnAnEdgeThatIsGoneSaysSo() async throws {
        let text = Self.text(height: 10, near: 22).replacingOccurrences(of: "drill.e1)", with: "drill.e7)")
        let contents = try DocumentContents(script: text)
        let screw = try #require(contents.features.first { $0.name == "screw" })
        let state = try #require(await Evaluator().evaluate(contents).states[screw.id])
        #expect(state.error?.contains("is gone") == true, "\(state.error ?? "")")
    }
}

/// `Fasteners.FCStd`, written by FreeCAD with the Fasteners workbench (see
/// `Tests/Fixtures/fasteners.py`, which prints what FreeCAD measures).
@Suite struct FCStdFastenerTests {
    private static func fixture() throws -> Data {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures").appendingPathComponent("Fasteners.FCStd")
        return try Data(contentsOf: url)
    }

    /// What the workbench labels each object of the fixture.
    private static let labels = [
        "Cap": "M6x20-Screw", "Bolt": "M6x30-Screw", "Nut": "M6-Nut", "Washer": "M6-Washer", "Flat": "M6x17LH-Screw", "Other": "M6x16-Screw",
    ]

    private func fastener(_ name: String, in contents: DocumentContents) throws -> Feature.Fastener {
        guard case let .fastener(found)? = contents.features.first(where: { $0.name == Self.labels[name] })?.kind else {
            throw KernelError("\(name) did not come across as a fastener")
        }
        return found
    }

    @Test func theWorkbenchsFastenersComeAcrossSeatedWhereFreeCADPutThem() async throws {
        let imported = try FCStdImport(data: try Self.fixture())
        let contents = imported.contents
        let cap = try fastener("Cap", in: contents)
        #expect(cap.standard == "ISO4762" && cap.size == "M6" && cap.length == 20)
        let bolt = try fastener("Bolt", in: contents)
        #expect(bolt.standard == "ISO4017" && bolt.length == 30 && !bolt.isThreadModeled)
        let nut = try fastener("Nut", in: contents)
        #expect(nut.standard == "ISO4032" && !nut.isThreadModeled)
        let washer = try fastener("Washer", in: contents)
        #expect(washer.standard == "ISO7089" && washer.seat?.offset == 2)
        let flat = try fastener("Flat", in: contents)
        #expect(flat.standard == "ISO10642" && flat.length == 17 && flat.isLeftHanded && flat.seat == nil)
        // Each put on an edge sits on it here, on the drilled plate.
        for (name, found) in [("Cap", cap), ("Bolt", bolt), ("Nut", nut), ("Washer", washer)] {
            #expect(found.seat?.solid == "Drilled", "\(name): \(String(describing: found.seat))")
        }
        // The DIN 7984 low head screw, which there is now a table for,
        // comes across as well.
        let other = try fastener("Other", in: contents)
        #expect(other.standard == "DIN7984" && other.size == "M6" && other.length == 16 && other.seat == nil)
        #expect(imported.approximated.isEmpty, "\(imported.report)")

        // Where FreeCAD put each, as TRUTH has it: the drilled plate's top
        // is z = 12 and its bottom z = 0.
        let evaluation = await Evaluator().evaluate(contents)
        func info(_ name: String) throws -> SolidInfo {
            let feature = try #require(contents.features.first { $0.name == Self.labels[name] ?? name })
            let state = try #require(evaluation.states[feature.id])
            #expect(state.error == nil, "\(name): \(state.error ?? "")")
            return try #require(state.info)
        }
        let capInfo = try info("Cap")
        #expect(abs(capInfo.min.z + 8) < 1e-3 && abs(capInfo.max.z - 18) < 1e-3, "\(capInfo.min) … \(capInfo.max)")
        #expect(abs(capInfo.center.x - 12) < 1e-3 && abs(capInfo.center.y - 12) < 1e-3)
        let boltInfo = try info("Bolt")
        #expect(abs(boltInfo.max.z - 16) < 1e-3 && abs(boltInfo.min.z + 18) < 0.05, "\(boltInfo.min) … \(boltInfo.max)")
        let nutInfo = try info("Nut")
        #expect(abs(nutInfo.min.z + 5.2) < 1e-3 && abs(nutInfo.max.z) < 1e-3, "\(nutInfo.min) … \(nutInfo.max)")
        let washerInfo = try info("Washer")
        #expect(near(washerInfo.min, SIMD3(42, 6, 14)) && near(washerInfo.max, SIMD3(54, 18, 15.6)), "\(washerInfo.min) … \(washerInfo.max)")
        let flatInfo = try info("Flat")
        #expect(near(flatInfo.min, SIMD3(94, 0, -6)) && near(flatInfo.max, SIMD3(106, 17, 6)), "\(flatInfo.min) … \(flatInfo.max)")
        let otherInfo = try info("Other")
        #expect(near(otherInfo.min, SIMD3(-5, 55, -16)) && near(otherInfo.max, SIMD3(5, 65, 4)), "\(otherInfo.min) … \(otherInfo.max)")

        // As much metal as FreeCAD's: the washer exactly; the others
        // within a few percent, FreeCAD's heads being chamfered and
        // filleted and its sockets coned at the bottom.
        for (name, freecad, within) in [
            ("Washer", 129.483883, 1e-4), ("Cap", 948.049363, 0.03), ("Nut", 346.10973, 0.03),
            ("Flat", 612.328337, 0.03), ("Bolt", 1187.926327, 0.03), ("Other", 709.651047, 0.03),
        ] {
            let volume = try info(name).volume
            #expect(abs(volume - freecad) < within * freecad, "\(name): \(volume) against FreeCAD's \(freecad)")
        }
    }
}

/// The standards there are tables for, built.
@Suite struct FastenerCatalogSolidTests {
    private func built(_ fastener: Feature.Fastener) async -> (SolidInfo?, String?) {
        var contents = DocumentContents()
        let feature = contents.add(.fastener(fastener), named: "Part")
        let state = await Evaluator().evaluate(contents).states[feature.id]
        return (state?.info, state?.error)
    }

    /// A length it is sold in, or one that suits it.
    private func length(_ standard: FastenerStandard, _ row: FastenerStandard.Size) -> Double {
        let lengths = standard.lengths(of: row)
        guard !lengths.isEmpty else { return standard.shape.hasLength ? 4 * row.diameter : 0 }
        return lengths[lengths.count / 2]
    }

    /// Its smallest and its largest, where a head, a recess or a chamfer
    /// is out of proportion if it is anywhere: `everyStandardsTableHoldsTogether`
    /// has the sizes between.
    @Test func theSmallestAndLargestOfEveryStandardBuildOneSolid() async throws {
        for standard in FastenerCatalog.standards {
            for row in Set([standard.sizes.first, standard.sizes.last].compactMap { $0 }) {
                let (info, error) = await built(Feature.Fastener(standard: standard.id, size: row.name, length: length(standard, row)))
                #expect(error == nil, "\(standard.id) \(row.name): \(error ?? "")")
                #expect(info?.solids == 1, "\(standard.id) \(row.name): \(info?.solids ?? 0) solids")
                #expect((info?.volume ?? 0) > 0, "\(standard.id) \(row.name)")
            }
        }
    }

    /// One standard of each shape, a wood screw's thread being another:
    /// what is cut goes by those, and by nothing else a standard says.
    @Test func aThreadIsModeledOnEveryThreadedShape() async throws {
        var tried = Set<String>()
        for standard in FastenerCatalog.standards where standard.shape.kind != .washer && standard.sizes.contains(where: { $0.pitch > 0 }) {
            guard tried.insert("\(standard.shape) \(standard.isWood)").inserted else { continue }
            let row = standard.sizes.first { $0.name == "M6" } ?? standard.sizes[standard.sizes.count / 2]
            // As short as it is sold: each turn takes as long as the last.
            let short = standard.lengths(of: row).first ?? length(standard, row)
            var fastener = Feature.Fastener(standard: standard.id, size: row.name, length: short)
            let (plain, _) = await built(fastener)
            fastener.isThreadModeled = true
            let (threaded, error) = await built(fastener)
            #expect(error == nil, "\(standard.id) \(row.name): \(error ?? "")")
            #expect(threaded?.solids == 1, "\(standard.id) \(row.name)")
            // A groove cut out of it.
            #expect((threaded?.volume ?? 0) < (plain?.volume ?? 0), "\(standard.id) \(row.name)")
        }
    }

    /// What FreeCAD 26.3's Fasteners workbench measures of each, with the
    /// lengths here: its volume and how far it reaches below its seat and
    /// above it. Its heads are chamfered, its recesses coned and its
    /// inserts knurled where these are not, so the volumes agree only
    /// roughly. FreeCAD's bounding boxes are loose round a curved top, so
    /// the top of a domed head is not held to it (nil).
    @Test func eachIsAboutAsMuchMetalAsFreeCADs() async throws {
        let freecad: [(String, String, Double, Double, (Double, Double?), Double)] = [
            ("DIN7984", "M6", 16, 709.651047, (-16, 4), 0.03), ("ISO14579", "M6", 20, 977.765625, (-20, 6), 0.03),
            // FreeCAD's DIN 6912 has a pilot recess under its socket.
            ("DIN6912", "M6", 16, 674.131463, (-16, 4), 0.06),
            ("ISO14580", "M6", 20, 835.381205, (-20, 4.4), 0.05), ("ISO1207", "M6", 20, 825.526141, (-20, 3.9), 0.04),
            // FreeCAD's flange bolt's head is its mean height, worked out
            // from the flange; here it is k, the largest the standard allows.
            ("ISO4162", "M6", 20, 983.513935, (-20, nil), 0.12),
            ("ISO7380-2", "M6", 16, 685.415211, (-16, nil), 0.05), ("ISO1580", "M6", 20, 908.138628, (-20, 3.6), 0.05),
            ("ISO7045", "M6", 20, 928.229467, (-20, nil), 0.05), ("ISO14583", "M6", 20, 966.527671, (-20, nil), 0.05),
            ("ISO2009", "M6", 20, 671.860935, (-20, 0), 0.04), ("ISO7046", "M6", 20, 657.133271, (-20, 0), 0.04),
            ("ISO14581", "M6", 20, 652.396244, (-20, 0), 0.04), ("ISO14582", "M6", 20, 749.686343, (-20, 0), 0.04),
            ("ISO2010", "M6", 20, 727.440555, (-20, nil), 0.04), ("ISO7047", "M6", 20, 720.938863, (-20, nil), 0.04),
            ("ISO14584", "M6", 20, 737.526956, (-20, nil), 0.04),
            ("ISO4026", "M6", 10, 254.838261, (-10, 0), 0.05), ("ISO4027", "M6", 10, 223.405579, (-10, 0), 0.06),
            ("ISO4029", "M6", 10, 250.001462, (-10, 0), 0.05),
            ("ISO8734", "6", 20, 558.473477, (-20, 0), 0.01), ("ISO2338", "6", 20, 558.473477, (-20, 0), 0.01),
            // FreeCAD's spring pins are as they are before they are pressed
            // in, d1 across; here as they are in their hole.
            ("ISO8752", "6", 20, 379.343695, (-20, 0), 0.15), ("ISO13337", "6", 20, 264.218015, (-20, 0), 0.15),
            ("ISO4033", "M6", 0, 379.91495, (0, 5.7), 0.05), ("ISO4035", "M6", 0, 210.888851, (0, 3.2), 0.05),
            ("ISO7040", "M6", 0, 479.56057, (0, 8), 0.08), ("ISO10511", "M6", 0, 350.165574, (0, 6), 0.08),
            ("DIN985", "M6", 0, 358.46581, (0, 6), 0.08), ("ISO4161", "M6", 0, 497.758881, (0, 6), 0.08),
            ("EN1661", "M6", 0, 496.267606, (0, 6), 0.08),
            // ISO 7090's outer edge is chamfered, and not here.
            ("ISO7090", "M6", 0, 126.534975, (0, 1.6), 0.03), ("ISO7092", "M6", 0, 100.58123, (0, 1.6), 1e-4),
            ("ISO7093-1", "M6", 0, 355.678554, (0, 1.6), 1e-4),
            // Its knurls and lead-in as the workbench's are not.
            ("IUTHeatInsert", "M3", 0, 53.323196, (-5.74, 0), 0.15),
            ("PEMPressNut", "M3", 0, 49.019082, (-0.97, 1.5), 0.15), ("PEMStandoff", "M3", 10, 78.950441, (-10, 0), 0.2),
            ("PEMStud", "M3", 10, 75.742909, (-10, 0), 0.05),
        ]
        for (id, size, length, volume, reach, within) in freecad {
            let (info, error) = await built(Feature.Fastener(standard: id, size: size, length: length))
            #expect(error == nil, "\(id): \(error ?? "")")
            guard let info else { continue }
            #expect(abs(info.volume - volume) < within * volume, "\(id): \(info.volume) against FreeCAD's \(volume)")
            #expect(abs(info.min.z - reach.0) < 0.05 && abs(info.max.z - (reach.1 ?? info.max.z)) < 0.05, "\(id): \(info.min.z) … \(info.max.z)")
        }
    }
}

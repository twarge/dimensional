// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import CoreGraphics
import Foundation
import ImageIO
import Testing
import simd

@testable import DimensionalCore

/// Decals: a picture on a face, saved as a file of the document's package,
/// drawn as a patch of the face and no part of the solid.
@Suite struct DecalTests {
    /// A picture made here, `width` by `height` pixels, a different color
    /// in each quarter and clear in the last, as a PNG or a JPEG.
    private static func picture(width: Int = 4, height: Int = 2, type: String = "public.png") throws -> Data {
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        let w = CGFloat(width) / 2, h = CGFloat(height) / 2
        for (index, color) in [(1.0, 0.0, 0.0, 1.0), (0.0, 1.0, 0.0, 1.0), (0.0, 0.0, 1.0, 1.0), (0.0, 0.0, 0.0, 0.0)].enumerated() {
            context.setFillColor(red: color.0, green: color.1, blue: color.2, alpha: color.3)
            context.fill(CGRect(x: CGFloat(index % 2) * w, y: CGFloat(index / 2) * h, width: w, height: h))
        }
        let image = try #require(context.makeImage())
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, type as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
        return data as Data
    }

    /// A block, 40 by 20 and 10 high, and the name of the face on top of it.
    private func block() async throws -> (DocumentContents, top: String) {
        let contents = try DocumentContents(script: "block = box(length = 40, width = 20, height = 10, position = [20, 10, 5])")
        return (contents, try await face(of: "block", in: contents) { $0.normal.z > 0.9 })
    }

    /// The name of the face of a feature's solid that has a vertex `where`.
    private func face(
        of name: String, in contents: DocumentContents, where isIt: (DimensionalVertex) -> Bool
    ) async throws -> String {
        let feature = try #require(contents.features.first { $0.name == name })
        let evaluation = await Evaluator().evaluate(contents)
        let part = try #require(evaluation.model.parts.first { $0.id == evaluation.partID(of: feature.id) })
        let vertex = try #require(part.mesh.vertices.first { $0.faceID > 0 && isIt($0) })
        let topology = try #require(evaluation.states[feature.id]?.topology)
        return try #require(topology.names(ofFace: Int(vertex.faceID)).first)
    }

    /// The patch drawn of the one decal in `contents`, or why there is none.
    private func patch(_ contents: DocumentContents) async throws -> (patch: DecalPatch?, error: String?) {
        let decal = try #require(contents.features.first { $0.isDecal })
        let evaluation = await Evaluator().evaluate(contents)
        // One off the edge of its face is there, with nothing to draw.
        let patches = evaluation.model.parts.flatMap(\.decals).filter { !$0.indices.isEmpty }
        #expect(patches.count <= 1)
        return (patches.first, evaluation.states[decal.id]?.error)
    }

    private func bounds(_ patch: DecalPatch) -> (min: SIMD3<Float>, max: SIMD3<Float>) {
        var low = SIMD3<Float>(repeating: .greatestFiniteMagnitude), high = -low
        for vertex in patch.vertices {
            low = simd_min(low, vertex.position)
            high = simd_max(high, vertex.position)
        }
        return (low, high)
    }

    // MARK: The picture

    @Test func aPictureIsAPNGOrAJPEGAndKnowsItsShape() throws {
        let png = try #require(DecalImage(data: try Self.picture(width: 6, height: 2)))
        #expect(png.width == 6 && png.height == 2 && png.isPNG && png.fileExtension == "png")
        #expect(abs(png.aspect - 1.0 / 3) < 1e-12)
        let jpeg = try #require(DecalImage(data: try Self.picture(width: 8, height: 8, type: "public.jpeg")))
        #expect(jpeg.width == 8 && jpeg.height == 8 && !jpeg.isPNG && jpeg.fileExtension == "jpg")
        #expect(DecalImage(data: Data("not a picture".utf8)) == nil)
        #expect(DecalImage(data: Data()) == nil)
        // Two pictures are the same when their bytes are.
        #expect(png == DecalImage(data: try Self.picture(width: 6, height: 2)))
        #expect(png != DecalImage(data: try Self.picture(width: 2, height: 6)))
    }

    // MARK: The file

    @Test func aDecalIsSavedAsAFileOfThePackageAndReadsBack() async throws {
        let (block, top) = try await block()
        var contents = block
        let bytes = try Self.picture()
        var decal = Feature.Decal(on: contents.features[0].id, face: top, image: try #require(DecalImage(data: bytes)))
        decal.width = 20
        decal.offset = SIMD2(5, -2)
        decal.rotation = 15
        decal.opacity = 0.8
        contents.add(.decal(decal), named: "Logo")
        // The same picture again, on the same face, and one of its own.
        var second = decal
        second.offset = .zero
        second.rotation = 0
        second.opacity = 1
        contents.add(.decal(second), named: "Logo")
        let other = try Self.picture(width: 8, height: 8, type: "public.jpeg")
        contents.add(
            .decal(Feature.Decal(on: contents.features[0].id, face: top, image: try #require(DecalImage(data: other)))),
            named: "Plate"
        )

        // As a package: the picture is a file, the very bytes it came as,
        // and the history names it.
        let package = DocumentPackage(contents)
        #expect(package.files["Decals/Logo.png"] == bytes)
        #expect(package.files["Decals/Plate.jpg"] == other)
        #expect(package.files.keys.sorted() == ["Decals/Logo.png", "Decals/Plate.jpg", "model.cadmium"])
        let model = String(decoding: try #require(package.files[DocumentPackage.modelFile]), as: UTF8.self)
        #expect(model.contains(
            "Logo = decal(block, face = \(top), image = \"Decals/Logo.png\", width = 20, offset = [5, -2], rotation = 15deg, opacity = 0.8)\n"
        ))
        #expect(model.contains("Logo 2 = decal(block, face = \(top), image = \"Decals/Logo.png\", width = 20)\n"))
        #expect(model.contains("Plate = decal(block, face = \(top), image = \"Decals/Plate.jpg\", width = 20)\n"))
        let opened = try package.contents()
        #expect(opened.features.count == 4)
        guard case let .decal(read) = opened.features[1].kind else {
            Issue.record("the decal was read as something else")
            return
        }
        var expected = decal
        expected.on = opened.features[0].id
        #expect(read == expected)
        #expect(read.image.data == bytes)
        #expect(DocumentPackage(opened).files == package.files)

        // Through a folder on disk and back.
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("decal-\(UUID().uuidString).dimensional")
        defer { try? FileManager.default.removeItem(at: folder) }
        try package.write(to: folder)
        #expect(try Data(contentsOf: folder.appendingPathComponent("Decals/Logo.png")) == bytes)
        #expect(DocumentPackage(try DocumentContents.open(folder).contents).files == package.files)

        // As one file, where there is no folder to keep a picture in: its
        // bytes are in the statement.
        let text = contents.script
        #expect(text.contains("Logo = decal(block, face = \(top), data = \"\(bytes.base64EncodedString())\", width = 20, offset"))
        let single = try DocumentContents(data: try contents.encoded())
        #expect(single.script == text)
        #expect(DocumentPackage(single).files == package.files)
    }

    @Test func aDecalWrittenByHandIsReadAndItsMistakesSaid() throws {
        let picture = try Self.picture()
        func read(_ arguments: String, files: [String: Data] = ["Decals/logo.png": picture]) throws -> Feature.Decal? {
            let contents = try DocumentContents(
                script: "block = box(length = 40, width = 20, height = 10, position = [20, 10, 5])\nlogo = decal(\(arguments))\n", files: files
            )
            if case let .decal(decal) = contents.features.last?.kind { return decal }
            return nil
        }
        func failure(_ arguments: String, files: [String: Data] = ["Decals/logo.png": picture]) -> String {
            do {
                _ = try read(arguments, files: files)
                return "read"
            } catch {
                return error.localizedDescription
            }
        }
        // Units, and whatever is left out.
        let decal = try #require(try read("block, face = block.end, image = \"Decals/logo.png\", width = 2cm, rotation = 0.5rad"))
        #expect(decal.width == 20 && decal.offset == .zero && decal.opacity == 1 && decal.face == "block.end")
        #expect(abs(decal.rotation - 90 / .pi) < 1e-9)
        #expect(abs(decal.height - 10) < 1e-12)

        #expect(failure("block, face = block.end, image = \"Decals/other.png\"").contains("There is no file 'Decals/other.png'"))
        #expect(failure("block, face = block.end, image = \"Decals/logo.png\"", files: ["Decals/logo.png": Data("text".utf8)])
            .contains("is a PNG or a JPEG"))
        #expect(failure("block, face = block.end").contains("'decal' needs a picture"))
        #expect(failure("block, face = block.end, data = \"@@\"").contains("base64"))
        #expect(failure("block, image = \"Decals/logo.png\"").contains("'decal' needs 'face = …'"))
        #expect(failure("nothing, face = block.end, image = \"Decals/logo.png\"").contains("no feature named 'nothing'"))
        #expect(failure("block, face = block.end, image = \"Decals/logo.png\", opacity = 2").contains("from 0 to 1"))
        #expect(failure("block, face = block.end, image = \"Decals/logo.png\", width = 0").contains("width"))
        #expect(failure("block, face = block.end, image = \"Decals/logo.png\", size = 3").contains("does not take an argument 'size'"))
    }

    // MARK: The patch

    @Test func aDecalLeavesItsSolidAsItWas() async throws {
        let (block, top) = try await block()
        var contents = block
        let id = contents.features[0].id
        let bare = await Evaluator().evaluate(contents)
        contents.add(
            .decal(Feature.Decal(on: id, face: top, image: try #require(DecalImage(data: try Self.picture())))),
            named: "Logo"
        )
        let evaluator = Evaluator()
        let dressed = await evaluator.evaluate(contents)
        #expect(dressed.failures == 0)
        #expect(dressed.states[id]?.info == bare.states[id]?.info)
        #expect(abs((dressed.states[id]?.info?.volume ?? 0) - 8000) < 1e-6)
        #expect(dressed.states[id]?.topology == bare.states[id]?.topology)
        #expect(dressed.states[id]?.isConsumed == false)
        // One part, the block, with the faces and edges it had: what is
        // picked in it is what was.
        #expect(dressed.model.parts.count == 1 && bare.model.parts.count == 1)
        let before = try #require(bare.model.parts.first), after = try #require(dressed.model.parts.first)
        #expect(after.mesh.indices == before.mesh.indices)
        #expect(after.mesh.vertices.map(\.faceID) == before.mesh.vertices.map(\.faceID))
        #expect(after.mesh.vertices.map(\.position) == before.mesh.vertices.map(\.position))
        #expect(after.mesh.edgeIDs == before.mesh.edgeIDs)
        #expect(before.decals.isEmpty && after.decals.count == 1)
        #expect(dressed.model.bounds.min == bare.model.bounds.min && dressed.model.bounds.max == bare.model.bounds.max)

        // Moving the decal builds nothing again, and says the patch changed.
        guard case var .decal(decal) = contents.features[1].kind else { return }
        decal.offset = SIMD2(3, 0)
        contents.features[1].kind = .decal(decal)
        let moved = await evaluator.evaluate(contents)
        #expect(moved.rebuilt == 0)
        #expect(moved.model.parts.first?.revision == after.revision)
        #expect(moved.model.parts.first?.decals.first?.revision != after.decals.first?.revision)
    }

    @Test func aDecalLiesOnItsFaceAndIsCutToIt() async throws {
        let (block, top) = try await block()
        var contents = block
        // Four by two pixels: twice as wide as high.
        var decal = Feature.Decal(
            on: contents.features[0].id, face: top, image: try #require(DecalImage(data: try Self.picture()))
        )
        decal.width = 20
        contents.add(.decal(decal), named: "Logo")
        func placed(_ change: (inout Feature.Decal) -> Void) async throws -> (patch: DecalPatch?, error: String?) {
            var changed = decal
            change(&changed)
            contents.features[1].kind = .decal(changed)
            return try await patch(contents)
        }

        // In the middle of the top, 20 by 10, a hair above it.
        let middle = try #require(try await placed { _ in }.patch)
        #expect(abs(middle.area - 200) < 1e-3)
        var box = bounds(middle)
        #expect(isClose(box.min, SIMD3(10, 5, box.min.z), tolerance: 1e-4) && isClose(box.max, SIMD3(30, 15, box.max.z), tolerance: 1e-4))
        #expect(box.min.z > 10 && box.max.z < 10.05 && box.min.z == box.max.z)
        #expect(middle.opacity == 1)
        // The picture's bottom left is at the low corner: across is along
        // X and up along Y, as the top is seen from above.
        for vertex in middle.vertices {
            let expected = SIMD2((vertex.position.x - 10) / 20, (vertex.position.y - 5) / 10)
            #expect(simd_length(vertex.uv - expected) < 1e-5)
            #expect(isClose(vertex.normal, SIMD3(0, 0, 1)))
        }

        // Moved 15 across, a quarter of it is over the edge and is not drawn.
        let over = try #require(try await placed { $0.offset = SIMD2(15, 0) }.patch)
        #expect(abs(over.area - 150) < 1e-3)
        box = bounds(over)
        #expect(abs(box.min.x - 25) < 1e-4 && abs(box.max.x - 40) < 1e-4)
        #expect(over.vertices.map(\.uv.x).max()! < 0.7501 && over.vertices.map(\.uv.x).min()! < 1e-5)

        // Turned a quarter turn it stands 10 across and 20 up, and the
        // picture's bottom left is at the low end of X and the high of Y…
        let turned = try #require(try await placed { $0.rotation = 90 }.patch)
        #expect(abs(turned.area - 200) < 1e-3)
        box = bounds(turned)
        #expect(abs(box.min.x - 15) < 1e-4 && abs(box.max.x - 25) < 1e-4 && abs(box.min.y) < 1e-4 && abs(box.max.y - 20) < 1e-4)
        let corner = try #require(turned.vertices.first { simd_length($0.uv) < 1e-4 })
        #expect(abs(corner.position.x - 25) < 1e-4 && abs(corner.position.y) < 1e-4)

        // … and at 45 degrees its corners are cut off by nothing.
        let slanted = try #require(try await placed { $0.rotation = 45; $0.width = 10 }.patch)
        #expect(abs(slanted.area - 50) < 1e-3)

        // Half as clear.
        #expect(try await placed { $0.opacity = 0.5 }.patch?.opacity == 0.5)

        // Off the face altogether, or on a face the solid has not got.
        let off = try await placed { $0.offset = SIMD2(100, 0) }
        #expect(off.patch == nil && off.error == "It is off the edge of its face.")
        let lost = try await placed { $0.face = "block.nothing" }
        #expect(lost.patch == nil && lost.error == "block.nothing is no longer a face of block.")
    }

    @Test func aDecalOnASideStandsUpright() async throws {
        var contents = try DocumentContents(script: "block = box(length = 40, width = 20, height = 10, position = [20, 10, 5])")
        // The side that faces -Y, which is the front.
        let front = try await face(of: "block", in: contents) { $0.normal.y < -0.9 }
        var decal = Feature.Decal(
            on: contents.features[0].id, face: front, image: try #require(DecalImage(data: try Self.picture()))
        )
        decal.width = 10
        contents.add(.decal(decal), named: "Logo")
        let patch = try #require(try await patch(contents).patch)
        // Across is along X and up along Z, seen from in front.
        for vertex in patch.vertices {
            let expected = SIMD2((vertex.position.x - 15) / 10, (vertex.position.z - 2.5) / 5)
            #expect(simd_length(vertex.uv - expected) < 1e-5)
            #expect(vertex.position.y < 0 && vertex.position.y > -0.05)
        }
        #expect(abs(patch.area - 50) < 1e-3)
    }

    @Test func aDecalFollowsItsFaceThroughWhatIsDoneToItsSolid() async throws {
        let (block, top) = try await block()
        var contents = block
        var decal = Feature.Decal(
            on: contents.features[0].id, face: top, image: try #require(DecalImage(data: try Self.picture()))
        )
        decal.width = 20
        contents.add(.decal(decal), named: "Logo")
        let text = contents.script

        // A hole drilled down through the middle of it, and the lot moved:
        // in the braces of a body that starts at the block.
        let drilled = try DocumentContents(script: text.replacingOccurrences(
            of: "block = box(", with: "Body = body() {\nblock = box("
        ) + """
        drill = cylinder(radius = 3, height = 10, position = [20, 10, 5], union = false)
        plate = cut(drill)
        moved = move(by = [100, 0, 0])
        }
        """)
        let evaluation = await Evaluator().evaluate(drilled)
        #expect(evaluation.failures == 0)
        let part = try #require(evaluation.model.parts.first { !$0.decals.isEmpty })
        #expect(evaluation.featureIDs[part.id] == drilled.features.last?.id)
        let patch = try #require(part.decals.first)
        // What is left of the picture is the face's: none of it over the hole.
        #expect(abs(patch.area - (200 - .pi * 9)) < 0.3 && patch.area >= 200 - .pi * 9)
        let box = bounds(patch)
        #expect(abs(box.min.x - 110) < 1e-4 && abs(box.max.x - 130) < 1e-4)
        // Still about the middle of the face.
        #expect(patch.vertices.allSatisfy { abs(($0.position.x - 110) / 20 - $0.uv.x) < 1e-5 })

        // The block longer, upstream: the decal is still in the middle of
        // its top.
        let longer = try DocumentContents(script: text.replacingOccurrences(
            of: "length = 40, width = 20, height = 10, position = [20,", with: "length = 60, width = 20, height = 10, position = [30,"
        ))
        let grown = try #require(try await self.patch(longer).patch)
        #expect(abs(bounds(grown).min.x - 20) < 1e-4 && abs(bounds(grown).max.x - 40) < 1e-4)

        // Cut by a section, it is cut where the solid is.
        let cut = await Evaluator().evaluate(contents, section: SectionPlane(axis: .x, position: 15))
        let left = try #require(cut.model.parts.first { !$0.isSectionCap }?.decals.first)
        #expect(abs(left.area - 50) < 0.01, "\(left.area) \(bounds(left))")
        #expect(cut.failures == 0)

        // Hidden, it is not drawn and the block is; suppressed likewise.
        var hidden = contents
        hidden.features[1].isHidden = true
        var shown = await Evaluator().evaluate(hidden)
        #expect(shown.model.parts.count == 1 && shown.model.parts[0].decals.isEmpty && shown.failures == 0)
        hidden.features[1].isHidden = false
        hidden.features[1].isSuppressed = true
        shown = await Evaluator().evaluate(hidden)
        #expect(shown.model.parts.count == 1 && shown.model.parts[0].decals.isEmpty && shown.failures == 0)
        // The block hidden, there is nothing for it to be seen on.
        hidden.features[1].isSuppressed = false
        hidden.features[0].isHidden = true
        shown = await Evaluator().evaluate(hidden)
        #expect(shown.model.parts.isEmpty && shown.failures == 0)

        // Deleted, it goes and the block stays; the block deleted, both go.
        var without = contents
        without.remove([contents.features[1].id])
        #expect(without.features.map(\.name) == ["block"])
        without = drilled
        without.remove([drilled.features[0].id])
        #expect(!without.features.contains { $0.isDecal })
        // What was built onto the block deleted, it is on the block again.
        without = drilled
        without.remove([try #require(drilled.features.last).id])
        #expect(without.features.contains { $0.isDecal })
        #expect(try await self.patch(without).patch != nil)
    }

    @Test func aDecalIsListedWithTheBodyItIsOnAndIsNoBody() async throws {
        let (block, top) = try await block()
        var contents = block
        let image = try #require(DecalImage(data: try Self.picture()))
        let logo = contents.add(.decal(Feature.Decal(on: contents.features[0].id, face: top, image: image)), named: "Logo")
        // Nothing is built onto a decal: the block is still the one body,
        // and the one that what comes next goes onto.
        #expect(contents.bodies.map(\.base) == [contents.features[0].id])
        #expect(contents.body(containing: logo.id) == nil)
        #expect(logo.inputs.isEmpty && logo.target == nil)
        let tree = contents.tree
        #expect(tree.count == 1 && tree[0].isBody)
        #expect(tree[0].features == [contents.features[0].id, logo.id])

        // Its face has a room to fit a new decal to, and a middle.
        let evaluation = await Evaluator().evaluate(contents)
        let mesh = try #require(evaluation.model.parts.first).mesh
        let number = Int(try #require(mesh.vertices.first { $0.normal.z > 0.9 }).faceID)
        let frame = try DecalFrame(of: mesh, faces: [number])
        #expect(isClose(frame.extent(of: mesh, faces: [number]), SIMD2(40, 20)))
        #expect(simd_length(frame.origin - SIMD3(20, 10, 10)) < 1e-5 && frame.radius == nil)
        #expect(simd_length(frame.point(at: SIMD2(5, -3)).position - SIMD3(25, 7, 10)) < 1e-5)

        // Another document's decal comes with it, on its own block.
        var both = contents
        both.merge(contents)
        #expect(both.features.map(\.name) == ["block", "Logo", "block 2", "Logo 2"])
        guard case let .decal(second) = both.features[3].kind else { return }
        #expect(second.on == both.features[2].id && second.face.name == "block 2" + top.dropFirst(5))
        #expect(await Evaluator().evaluate(both).model.parts.map(\.decals.count) == [1, 1])
    }

    @Test func aDecalWrapsRoundACylinder() async throws {
        var contents = try DocumentContents(script: "post = cylinder(radius = 10, height = 30, position = [0, 0, 15])")
        let side = try await face(of: "post", in: contents) { abs($0.normal.z) < 0.1 }
        // A quarter of the way round, and half as high.
        var decal = Feature.Decal(
            on: contents.features[0].id, face: side, image: try #require(DecalImage(data: try Self.picture()))
        )
        decal.width = .pi * 5
        contents.add(.decal(decal), named: "Label")
        func placed(_ change: (inout Feature.Decal) -> Void) async throws -> DecalPatch {
            var changed = decal
            change(&changed)
            contents.features[1].kind = .decal(changed)
            let found = try await patch(contents)
            #expect(found.error == nil)
            return try #require(found.patch)
        }

        let label = try await placed { _ in }
        let expected = decal.width * decal.width / 2
        // The facets are a little inside the cylinder they stand for.
        #expect(abs(label.area - expected) < expected * 0.01)
        for vertex in label.vertices {
            let radial = SIMD2(vertex.position.x, vertex.position.y)
            #expect(abs(simd_length(radial) - 10) < 0.05)
            // Up the axis, about the middle of its height; across round it,
            // by how far along the surface, from the front.
            #expect(abs((vertex.position.z - 15) / Float(decal.height) + 0.5 - vertex.uv.y) < 1e-4)
            let angle = atan2(vertex.position.x, -vertex.position.y)
            #expect(abs(angle * 10 / Float(decal.width) + 0.5 - vertex.uv.x) < 2e-3)
        }
        // Its middle faces the front, and it reaches an eighth of a turn
        // to each side.
        #expect(label.vertices.allSatisfy { $0.position.y < 0 })
        let reach = label.vertices.map { atan2($0.position.x, -$0.position.y) }
        #expect(abs(reach.max()! - .pi / 4) < 1e-3 && abs(reach.min()! + .pi / 4) < 1e-3)

        // Wherever round it is put it is all there, the back included,
        // where across starts again.
        for across in stride(from: -40.0, through: 40, by: 7) {
            let moved = try await placed { $0.offset = SIMD2(across, 3) }
            #expect(abs(moved.area - expected) < expected * 0.01)
            #expect(moved.vertices.allSatisfy { $0.uv.x > -1e-4 && $0.uv.x < 1.0001 && $0.uv.y > -1e-4 && $0.uv.y < 1.0001 })
        }
        // Too high for the cylinder, it is cut off at the ends.
        let tall = try await placed { $0.rotation = 90; $0.width = 40 }
        #expect(abs(tall.area - 30 * 20) < 30 * 20 * 0.01)

        // The wall of a hole is a cylinder seen from inside.
        let bored = try DocumentContents(script: """
        Body = body() {
          block = box(length = 40, width = 40, height = 20, position = [20, 20, 10])
          drill = cylinder(radius = 8, height = 20, position = [20, 20, 10], union = false)
          plate = cut(drill)
        }
        """)
        let wall = try await face(of: "plate", in: bored) { vertex in
            abs(vertex.normal.z) < 0.1 && simd_length(SIMD2(vertex.position.x - 20, vertex.position.y - 20)) < 8.1
        }
        var inside = bored
        var lining = Feature.Decal(on: bored.features[2].id, face: wall, image: decal.image)
        lining.width = 8
        inside.add(.decal(lining), named: "Lining")
        let found = try await patch(inside)
        #expect(found.error == nil)
        let liner = try #require(found.patch)
        #expect(abs(liner.area - 32) < 0.32)
        // Just inside the wall, towards the axis.
        #expect(liner.vertices.allSatisfy {
            let radius = simd_length(SIMD2($0.position.x - 20, $0.position.y - 20))
            return radius < 8 && radius > 7.9
        })

        // A sphere is neither flat nor a cylinder, and is told so.
        var ball = try DocumentContents(script: "ball = sphere(radius = 10)")
        let skin = try await face(of: "ball", in: ball) { _ in true }
        ball.add(.decal(Feature.Decal(on: ball.features[0].id, face: skin, image: decal.image)), named: "Label")
        let round = try await patch(ball)
        #expect(round.patch == nil && round.error == "Its face is neither flat nor a cylinder.")
        // The ball is drawn all the same.
        #expect(await Evaluator().evaluate(ball).model.parts.count == 1)
    }

    // MARK: Taking hold of it

    /// A block with a decal 20 wide and 10 high in the middle of its top.
    private func labeled() async throws -> (contents: DocumentContents, model: DimensionalModel, patch: DecalPatch) {
        let (block, top) = try await block()
        var contents = block
        var decal = Feature.Decal(
            on: contents.features[0].id, face: top, image: try #require(DecalImage(data: try Self.picture()))
        )
        decal.width = 20
        contents.add(.decal(decal), named: "Logo")
        let model = await Evaluator().evaluate(contents).model
        return (contents, model, try #require(model.parts.flatMap(\.decals).first))
    }

    /// The line of sight that comes down on a place of a decal's face from
    /// `height` off it, leaning by `lean` across.
    private func sight(at place: SIMD2<Double>, of placement: DecalPlacement, height: Double = 30, lean: Double = 0) -> DimensionalRay {
        let (position, normal) = placement.frame.point(at: place)
        let from = position + normal * height + placement.frame.y * lean
        return DimensionalRay(origin: SIMD3<Float>(from), direction: SIMD3<Float>(position - from))
    }

    @Test func aDecalIsStruckWhereItShowsAndNotThroughItsSolid() async throws {
        let (contents, model, patch) = try await labeled()
        let placement = patch.placement
        #expect(placement.width == 20 && abs(placement.height - 10) < 1e-12 && placement.offset == .zero)
        #expect(model.decal(hitBy: sight(at: .zero, of: placement)) == contents.features[1].id)
        #expect(model.decal(hitBy: sight(at: SIMD2(9, 4), of: placement, lean: 12)) == contents.features[1].id)
        // Beside the picture is the face, and no decal.
        #expect(model.decal(hitBy: sight(at: SIMD2(12, 0), of: placement)) == nil)
        #expect(model.decal(hitBy: sight(at: SIMD2(0, 6), of: placement)) == nil)
        // From underneath the block is in the way.
        #expect(model.decal(hitBy: sight(at: .zero, of: placement, height: -30)) == nil)
        #expect(placement.contains(SIMD2(9, 4)) && !placement.contains(SIMD2(12, 0)))
    }

    @Test func aLineOfSightFindsItsPlaceOnTheFace() async throws {
        let (_, _, patch) = try await labeled()
        let flat = patch.placement
        for place in [SIMD2<Double>(0, 0), SIMD2(7, -3), SIMD2(-15, 8)] {
            let found = try #require(flat.frame.place(under: sight(at: place, of: flat, lean: 20)))
            #expect(simd_length(found - place) < 1e-4)
        }
        // From behind the face there is nothing to take hold of.
        #expect(flat.frame.place(under: sight(at: .zero, of: flat, height: -30)) == nil)

        // Round a cylinder: across is along the surface.
        var contents = try DocumentContents(script: "post = cylinder(radius = 10, height = 30, position = [0, 0, 15])")
        let side = try await face(of: "post", in: contents) { abs($0.normal.z) < 0.1 }
        var decal = Feature.Decal(on: contents.features[0].id, face: side, image: patch.image)
        decal.width = 10
        contents.add(.decal(decal), named: "Label")
        let round = try #require(try await self.patch(contents).patch).placement
        #expect(abs(try #require(round.frame.radius) - 10) < 0.05)
        for place in [SIMD2<Double>(0, 0), SIMD2(12, 5), SIMD2(-25, -9)] {
            let found = try #require(round.frame.place(under: sight(at: place, of: round, lean: 6)))
            #expect(simd_length(found - place) < 1e-3)
        }
        // A line of sight that passes the cylinder by strikes nothing.
        let past = DimensionalRay(
            origin: SIMD3<Float>(round.frame.origin + round.frame.normal * 40 + round.frame.x * 25),
            direction: SIMD3<Float>(-round.frame.normal)
        )
        #expect(round.frame.place(under: past) == nil)

        // The wall of a hole is struck where the line comes out of it.
        var bored = try DocumentContents(script: """
        Body = body() {
          block = box(length = 40, width = 40, height = 20, position = [20, 20, 10])
          drill = cylinder(radius = 8, height = 20, position = [20, 20, 10], union = false)
          plate = cut(drill)
        }
        """)
        let wall = try await face(of: "plate", in: bored) { vertex in
            abs(vertex.normal.z) < 0.1 && simd_length(SIMD2(vertex.position.x - 20, vertex.position.y - 20)) < 8.1
        }
        var lining = Feature.Decal(on: bored.features[2].id, face: wall, image: patch.image)
        lining.width = 8
        bored.add(.decal(lining), named: "Lining")
        let inside = try #require(try await self.patch(bored).patch).placement
        #expect(try #require(inside.frame.radius) < 0)
        for place in [SIMD2<Double>(0, 0), SIMD2(6, 3)] {
            // Looked at from the axis, a little above.
            let (position, normal) = inside.frame.point(at: place)
            let from = position + normal * 7 + inside.frame.y * 4
            let ray = DimensionalRay(origin: SIMD3<Float>(from), direction: SIMD3<Float>(position - from))
            let found = try #require(inside.frame.place(under: ray))
            #expect(simd_length(found - place) < 1e-3)
        }
    }

    @Test func draggingADecalMovesSizesAndTurnsIt() async throws {
        let (_, _, patch) = try await labeled()
        let start = patch.placement

        // By its body it moves by as much as the pointer does.
        var move = DecalDrag(.body, of: start, at: SIMD2(3, 2))
        #expect(simd_length(move.moved(to: SIMD2(8.04, -1.52), snaps: false, reach: 1).offset - SIMD2(5.04, -3.52)) < 1e-12)
        // In tenths, and onto the middle of the face from near it, each way
        // on its own.
        #expect(move.moved(to: SIMD2(8.04, -1.52), snaps: true, reach: 1).offset == SIMD2(5, -3.5))
        #expect(move.moved(to: SIMD2(3.6, -4), snaps: true, reach: 1).offset == SIMD2(0, -6))
        #expect(move.moved(to: SIMD2(2.5, 2.9), snaps: true, reach: 1).offset == .zero)
        #expect(simd_length(move.moved(to: SIMD2(2.5, 2.9), snaps: false, reach: 1).offset - SIMD2(-0.5, 0.9)) < 1e-12)
        #expect(move.moved(to: SIMD2(3, 2), snaps: true, reach: 1) == start)
        // The middle keeps hold of it half as far again as it took to catch
        // it, and past that lets it go.
        #expect(move.moved(to: SIMD2(4.3, 2), snaps: true, reach: 1).offset == .zero)
        #expect(move.moved(to: SIMD2(4.6, 2), snaps: true, reach: 1).offset == SIMD2(1.6, 0))
        #expect(move.moved(to: SIMD2(4.3, 2), snaps: true, reach: 1).offset == SIMD2(1.3, 0))

        // By a corner it grows from the corner across, in its own shape.
        var size = DecalDrag(.corner(2), of: start, at: start.corners[2] + SIMD2(0.3, 0.1))
        let grown = size.moved(to: SIMD2(20.3, 10.1), snaps: true, reach: 1)
        #expect(abs(grown.width - 30) < 1e-9 && abs(grown.height - 15) < 1e-9)
        #expect(simd_length(grown.corners[0] - start.corners[0]) < 1e-9)
        #expect(simd_length(grown.corners[2] - SIMD2(20, 10)) < 1e-9)
        // A pointer off the diagonal sizes it by how far along it has gone.
        let slid = size.moved(to: SIMD2(20.3, 0.1), snaps: false, reach: 1)
        #expect(abs(slid.width - 20 * (30.0 * 20 + 10 * 5) / (20 * 20 + 10 * 10)) < 1e-9)
        #expect(simd_length(slid.corners[0] - start.corners[0]) < 1e-9)
        // And never to nothing, or inside out.
        let crushed = size.moved(to: SIMD2(-40, -40), snaps: true, reach: 1)
        #expect(crushed.width > 0 && crushed.width < 1)
        // The bottom left is taken the other way.
        var other = DecalDrag(.corner(0), of: start, at: start.corners[0])
        let shrunk = other.moved(to: SIMD2(-5, -2.5), snaps: true, reach: 1)
        #expect(abs(shrunk.width - 15) < 1e-9 && simd_length(shrunk.corners[2] - start.corners[2]) < 1e-9)

        // By its knob it turns about its middle, in steps of fifteen degrees.
        var turn = DecalDrag(.turn, of: start, at: start.turnHandle(stem: 4))
        #expect(start.turnHandle(stem: 4) == SIMD2(0, 9))
        #expect(turn.moved(to: SIMD2(-9, 0.4), snaps: true, reach: 1).rotation == 90)
        #expect(abs(turn.moved(to: SIMD2(-9, 9), snaps: false, reach: 1).rotation - 45) < 1e-9)
        #expect(turn.moved(to: SIMD2(-9, 8), snaps: true, reach: 1).rotation == 45)
        #expect(turn.moved(to: SIMD2(1, -9), snaps: true, reach: 1).rotation == 180)
        #expect(turn.moved(to: SIMD2(9, -1), snaps: true, reach: 1).rotation == -90)
        let turned = turn.moved(to: SIMD2(-9, 0), snaps: true, reach: 1)
        #expect(turned.offset == start.offset && turned.width == start.width)
        // Turned, its corners and its knob go round with it.
        #expect(simd_length(turned.corners[0] - SIMD2(5, -10)) < 1e-9)
        #expect(simd_length(turned.turnHandle(stem: 4) - SIMD2(-9, 0)) < 1e-9)

        // Its handles on screen, looked at from straight above at 10 points
        // to the unit.
        let frame = start.frame
        func project(_ point: SIMD3<Double>, _ normal: SIMD3<Double>) -> SIMD2<Float>? {
            let from = point - frame.origin
            return simd_dot(normal, frame.normal) > 0
                ? SIMD2(Float(simd_dot(from, frame.x)) * 10, Float(-simd_dot(from, frame.y)) * 10) : nil
        }
        #expect(start.handle(under: SIMD2(103, -48), reach: 8, stem: 4, project: project) == .corner(2))
        #expect(start.handle(under: SIMD2(-97, 52), reach: 8, stem: 4, project: project) == .corner(0))
        #expect(start.handle(under: SIMD2(2, -91), reach: 8, stem: 4, project: project) == .turn)
        #expect(start.handle(under: SIMD2(0, 0), reach: 8, stem: 4, project: project) == nil)
        #expect(start.outline().count == 4)
        // Looked at from underneath, none of them is there to take hold of.
        #expect(start.handle(under: SIMD2(103, -48), reach: 8, stem: 4) { _, _ in nil } == nil)
    }

    @Test func aDecalDraggedRoundACylinderFollowsItPastTheSeam() async throws {
        var contents = try DocumentContents(script: "post = cylinder(radius = 10, height = 30, position = [0, 0, 15])")
        let side = try await face(of: "post", in: contents) { abs($0.normal.z) < 0.1 }
        var decal = Feature.Decal(
            on: contents.features[0].id, face: side, image: try #require(DecalImage(data: try Self.picture()))
        )
        decal.width = 10
        decal.offset = SIMD2(25, 0)
        contents.add(.decal(decal), named: "Label")
        let start = try #require(try await patch(contents).patch).placement
        let round = try #require(start.frame.circumference)
        #expect(abs(round - 20 * .pi) < 0.2)

        // Taken hold of near the back, and carried on round: the line of
        // sight says a place within half a turn of the front, and the decal
        // goes on from where it was all the same.
        var drag = DecalDrag(.body, of: start, at: SIMD2(26, 1))
        var moved = start
        for step in 1...8 {
            let along = 26 + Double(step)
            let seen = along > round / 2 ? along - round : along
            moved = drag.moved(to: SIMD2(seen, 1), snaps: false, reach: 1)
            #expect(abs(moved.offset.x - (25 + Double(step))) < 1e-9)
        }
        #expect(moved.offset.x > round / 2)
        // Its outline follows the surface: every point of it on the cylinder.
        let outline = moved.outline()
        #expect(outline.count > 4)
        #expect(outline.allSatisfy {
            let from = $0.position - start.frame.origin
            let out = from - simd_dot(from, start.frame.y) * start.frame.y
            return abs(simd_length(out) - abs(start.frame.radius ?? 0)) < 1e-9
                && simd_length(simd_normalize(out) - $0.normal) < 1e-9
        })
    }

    // MARK: On a drawing

    /// The color of a view's decal at a place of the view's plane, as
    /// red, green, blue and how solid, each from 0 to 255.
    private func color(_ decal: ProjectedDecal, at place: SIMD2<Double>) -> [Int] {
        let across = (place - decal.low) / (decal.high - decal.low)
        let column = min(max(Int(across.x * Double(decal.width)), 0), decal.width - 1)
        let row = min(max(Int((1 - across.y) * Double(decal.height)), 0), decal.height - 1)
        return (0..<4).map { Int(decal.pixels[(row * decal.width + column) * 4 + $0]) }
    }

    @Test func aViewShowsTheDecalsOnTheFacesItLooksAt() async throws {
        let (block, top) = try await block()
        var contents = block
        // 20 by 10 in the middle of the top: red and green below, blue
        // and clear above.
        var decal = Feature.Decal(
            on: contents.features[0].id, face: top, image: try #require(DecalImage(data: try Self.picture(width: 40, height: 20)))
        )
        decal.width = 20
        contents.add(.decal(decal), named: "Logo")
        let evaluator = Evaluator()
        _ = await evaluator.evaluate(contents)
        let sources = await evaluator.drawingSources([contents.features[0].id], in: contents)
        #expect(sources.count == 1 && sources[0].decals.count == 1)
        let origin = SIMD3<Double>(20, 10, 5)

        // From above it is there, the way up it is on the face.
        let above = DrawingDecals.project(sources, frame: DrawingProjection.top.frame, origin: origin)
        let seen = try #require(above.first)
        #expect(above.count == 1 && seen.id == contents.features[1].id)
        #expect(simd_length(seen.low - SIMD2(-10, -5)) < 0.05 && simd_length(seen.high - SIMD2(10, 5)) < 0.05)
        #expect(seen.width == 40 && seen.height == 20)
        #expect(color(seen, at: SIMD2(-5, -2.5)) == [255, 0, 0, 255])
        #expect(color(seen, at: SIMD2(5, -2.5)) == [0, 255, 0, 255])
        #expect(color(seen, at: SIMD2(-5, 2.5)) == [0, 0, 255, 255])
        #expect(color(seen, at: SIMD2(5, 2.5)) == [0, 0, 0, 0])
        #expect(seen.image != nil)
        #expect(try #require(seen.png).prefix(4) == Data([0x89, 0x50, 0x4e, 0x47]))
        // From the side its face is edge on, and from below it faces away.
        #expect(DrawingDecals.project(sources, frame: DrawingProjection.front.frame, origin: origin).isEmpty)
        #expect(DrawingDecals.project(sources, frame: DrawingProjection.bottom.frame, origin: origin).isEmpty)
        // Isometric, it is there and squashed.
        let slanted = try #require(DrawingDecals.project(sources, frame: DrawingProjection.isometric.frame, origin: origin).first)
        #expect(slanted.high.y - slanted.low.y < slanted.high.x - slanted.low.x)

        // Half as solid, it is half there.
        decal.opacity = 0.5
        contents.features[1].kind = .decal(decal)
        let faint = await evaluator.drawingSources([contents.features[0].id], in: contents)
        let half = try #require(DrawingDecals.project(faint, frame: DrawingProjection.top.frame, origin: origin).first)
        #expect(color(half, at: SIMD2(-5, -2.5)) == [128, 0, 0, 128])
        #expect(DrawingGeometry.keys(of: Drawing(name: "D"), sources: faint) == [:])

        // Suppressed, it is on no drawing.
        contents.features[1].isSuppressed = true
        #expect(await evaluator.drawingSources([contents.features[0].id], in: contents)[0].decals.isEmpty)
    }

    @Test func aDecalBehindSomethingIsHiddenAsFarAsItIs() async throws {
        // A lid over the left half of the block's top, clear of it.
        var contents = try DocumentContents(script: """
        block = box(length = 40, width = 20, height = 10, position = [20, 10, 5])
        lid = box(length = 20, width = 20, height = 2, position = [10, 10, 13])
        """)
        let top = try await face(of: "block", in: contents) { $0.normal.z > 0.9 }
        var decal = Feature.Decal(
            on: contents.features[0].id, face: top, image: try #require(DecalImage(data: try Self.picture(width: 40, height: 20)))
        )
        decal.width = 20
        contents.add(.decal(decal), named: "Logo")
        let evaluator = Evaluator()
        _ = await evaluator.evaluate(contents)
        let sources = await evaluator.drawingSources(contents.features.prefix(2).map(\.id), in: contents)
        #expect(sources.count == 2)
        let origin = SIMD3<Double>(20, 10, 7)
        let seen = try #require(DrawingDecals.project(sources, frame: DrawingProjection.top.frame, origin: origin).first)
        // Under the lid there is none of it; beside the lid it is as it was.
        #expect(color(seen, at: SIMD2(-5, -2.5)) == [0, 0, 0, 0])
        #expect(color(seen, at: SIMD2(-5, 2.5)) == [0, 0, 0, 0])
        #expect(color(seen, at: SIMD2(-0.5, -2.5)) == [0, 0, 0, 0])
        #expect(color(seen, at: SIMD2(0.5, -2.5)) == [0, 255, 0, 255])
        #expect(color(seen, at: SIMD2(5, -2.5)) == [0, 255, 0, 255])

        // With the lid over all of it, the view has no decal.
        let covered = try DocumentContents(script: """
        block = box(length = 40, width = 20, height = 10, position = [20, 10, 5])
        lid = box(length = 40, width = 20, height = 2, position = [20, 10, 13])
        """)
        var under = covered
        under.add(.decal(decal), named: "Logo")
        // The decal is on the block of this document.
        if case var .decal(moved) = under.features[2].kind {
            moved.on = under.features[0].id
            under.features[2].kind = .decal(moved)
        }
        _ = await evaluator.evaluate(under)
        let both = await evaluator.drawingSources(under.features.prefix(2).map(\.id), in: under)
        #expect(both[0].decals.count == 1)
        #expect(DrawingDecals.project(both, frame: DrawingProjection.top.frame, origin: origin).isEmpty)
    }

    @Test func aSheetDrawsItsDecalsWhenAsked() async throws {
        let (block, top) = try await block()
        var contents = block
        var decal = Feature.Decal(
            on: contents.features[0].id, face: top, image: try #require(DecalImage(data: try Self.picture(width: 40, height: 20)))
        )
        decal.width = 20
        contents.add(.decal(decal), named: "Logo")
        let evaluator = Evaluator()
        _ = await evaluator.evaluate(contents)
        let sources = await evaluator.drawingSources([contents.features[0].id], in: contents)
        var drawing = contents.addDrawing(of: [contents.features[0].id], extents: SIMD3(40, 20, 10))
        let above = try #require(drawing.view(showing: .top))
        let geometry = DrawingGeometry.build(drawing, sources: sources)
        #expect(geometry.views[above.id]?.decals.count == 1)
        // Left out until the sheet is told to show them.
        #expect(!drawing.showsDecals && drawing.rendered(geometry).pictures.isEmpty)
        drawing.showsDecals = true

        // On the sheet at the view's place and scale, under its lines.
        let sheet = drawing.rendered(geometry)
        let picture = try #require(sheet.pictures.first { $0.view == above.id })
        let scale = drawing.scale(of: above)
        #expect(simd_length(picture.low - (above.position + SIMD2(-10, -5) * scale)) < 0.1)
        #expect(simd_length(picture.high - (above.position + SIMD2(10, 5) * scale)) < 0.1)
        // In the SVG as a picture inside the file, before the lines.
        let svg = sheet.svg()
        let image = try #require(svg.range(of: "<image x="))
        #expect(svg.contains("href=\"data:image/png;base64,iVBOR"))
        #expect(image.lowerBound < (try #require(svg.range(of: "<g id=\"visible\""))).lowerBound)
        let pdf = try #require(sheet.pdf())

        // Switched off for the sheet, and back on for the one view.
        drawing.showsDecals = false
        let without = drawing.rendered(geometry)
        #expect(without.pictures.isEmpty && !without.svg().contains("<image"))
        #expect(try #require(without.pdf()).count < pdf.count)
        let index = try #require(drawing.views.firstIndex { $0.id == above.id })
        drawing.views[index].showsDecals = true
        #expect(drawing.rendered(geometry).pictures.count == sheet.pictures.filter { $0.view == above.id }.count)

        // Both switches are in the drawing's text, and read back.
        contents.drawings = [drawing]
        let text = contents.script
        #expect(!text.contains("decals = false") && text.contains("decals = true"))
        let read = try #require(try DocumentContents(script: text).drawings.first)
        #expect(read.showsDecals == false)
        #expect(read.view(showing: .top)?.showsDecals == true && read.view(showing: .front)?.showsDecals == nil)

        // A view is worked out again when a decal on its solid changes.
        decal.offset = SIMD2(5, 0)
        contents.features[1].kind = .decal(decal)
        let moved = await evaluator.drawingSources([contents.features[0].id], in: contents)
        #expect(DrawingGeometry.keys(of: drawing, sources: moved) != DrawingGeometry.keys(of: drawing, sources: sources))
        let again = DrawingGeometry.build(drawing, sources: moved, reusing: geometry)
        let shifted = try #require(again.views[above.id]?.decals.first)
        #expect(abs(shifted.low.x - -5) < 0.05)
    }
}

// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import simd
import Testing
@testable import DimensionalCore

/// A block as STEP some other system wrote: nothing in it names a face.
private func foreignBlock() throws -> String {
    let block = try Kernel.run(["op": "block", "frame": Placement.identity.frame, "size": [50.0, 30.0, 20.0], "name": "b"])
    let text = try Kernel.step(block, name: "part")
    #expect(text.contains("'springrep'"))
    return text.replacingOccurrences(of: "'springrep'", with: "'another'")
}

/// The same file with the faces of its shell listed the other way round.
private func facesReversed(_ text: String) throws -> String {
    let open = try #require(text.range(of: "CLOSED_SHELL('',("))
    let close = try #require(text.range(of: ")", range: open.upperBound..<text.endIndex))
    let faces = text[open.upperBound..<close.lowerBound].split(separator: ",")
    #expect(faces.count == 6)
    return text[..<open.upperBound] + faces.reversed().joined(separator: ",") + text[close.lowerBound...]
}

/// The names of an import's flat faces, each with where its face is.
private func faces(of text: String, named name: String) throws -> [String: [SIMD3<Double>]] {
    let solid = try Kernel.run(json: Kernel.encode(["op": "step", "text": text, "name": name]))
    var found = [String: [SIMD3<Double>]]()
    for face in try Kernel.flatFaces(solid) {
        #expect(face.names.count == 1)
        found[face.names[0]] = [face.origin, face.normal]
    }
    return found
}

/// The faces of an import are named for what they are, not for where the
/// file lists them: see docs/design/import-export.md.
@Suite struct ImportedFaceNameTests {
    @Test func theSameShapeWithItsFacesInAnotherOrderHasTheSameNames() throws {
        let text = try foreignBlock()
        let one = try faces(of: text, named: "Block")
        let other = try faces(of: try facesReversed(text), named: "Block")
        #expect(one.count == 6)
        #expect(Set(one.keys) == Set(other.keys))
        for (name, place) in one {
            #expect(name.hasPrefix("Block.face_") && name.count == "Block.face_".count + 12)
            // The same face, not only the same name: it looks the same way.
            #expect(simd_length(place[1] - (other[name]?[1] ?? .zero)) < 1e-9)
        }
        // Counted, the two files gave each number to a different face.
        let counted = try Kernel.stepFaceNames(text, name: "Block")
        let recounted = try Kernel.stepFaceNames(try facesReversed(text), name: "Block")
        #expect(counted.map(\.old) == (0..<6).map { "Block.face_\($0)" })
        #expect(counted.map(\.old) == recounted.map(\.old))
        #expect(counted.map(\.new) == recounted.map(\.new).reversed())
    }

    @Test func aDocumentSavedWhenFacesWereCountedStillFindsItsFaces() async throws {
        let text = try foreignBlock()
        let counted = try Kernel.stepFaceNames(text, name: "Block")
        var contents = DocumentContents()
        let block = contents.add(.step(Feature.StepImport(text: text)), named: "Block")
        // As it was saved then: a shell open at the file's third face, and
        // one at a face the file does not have.
        let open = contents.add(.shell(Feature.Shell(target: block.id, faces: ["Block.face_2"], thickness: 2)), named: "Shell")
        let gone = contents.add(.shell(Feature.Shell(target: block.id, faces: ["Block.face_60"], thickness: 2)), named: "Gone")
        let saved = contents.script
        #expect(saved.contains("Block.face_2") && saved.contains("Block.face_60"))

        let read = try DocumentContents(script: saved)
        let shell = try #require(read.features.first { $0.name == open.name })
        guard case let .shell(opened) = shell.kind else { return }
        // The third face of the file, by the name it has now.
        #expect(opened.faces == [FaceReference(counted[2].new)])
        #expect(!read.script.contains("Block.face_2\""))
        let evaluation = await Evaluator().evaluate(read)
        #expect(evaluation.states[shell.id]?.error == nil)

        // The same shell from the file with its faces the other way round
        // is the same solid: the name went with the face.
        let hollow = try #require(evaluation.states[shell.id]?.info?.volume)
        var turned = DocumentContents()
        let again = turned.add(.step(Feature.StepImport(text: try facesReversed(text))), named: "Block")
        let same = turned.add(.shell(Feature.Shell(target: again.id, faces: opened.faces, thickness: 2)), named: "Shell")
        let other = await Evaluator().evaluate(turned)
        #expect(abs(try #require(other.states[same.id]?.info?.volume) - hollow) < 1e-6)

        // A count the import has no face for is left as written, and the
        // shell says its face is not there: it is given no other.
        let lost = try #require(read.features.first { $0.name == gone.name })
        guard case let .shell(missing) = lost.kind else { return }
        #expect(missing.faces == ["Block.face_60"])
        #expect(evaluation.states[lost.id]?.error?.contains("Block.face_60") == true)
    }

    @Test func namesFromAFileThisApplicationWroteAreTheImportsOwn() async throws {
        // A block called Pad in another document, written out and brought
        // into one with a Pad of its own.
        let pad = try Kernel.run(["op": "block", "frame": Placement.identity.frame, "size": [50.0, 30.0, 20.0], "name": "Pad"])
        let text = try Kernel.step(pad, name: "part")
        let names = try Kernel.stepFaceNames(text, name: "Bracket")
        #expect(names.count == 6)
        #expect(names.allSatisfy { $0.old.hasPrefix("Pad.") && $0.new == "Bracket." + $0.old })
        #expect(Set(try faces(of: text, named: "Bracket").keys) == Set(names.map(\.new)))

        // Saved when the import's faces were plain `Pad.…`, with no Pad in
        // the document: the name is followed to the import's.
        var contents = DocumentContents()
        let bracket = contents.add(.step(Feature.StepImport(text: text)), named: "Bracket")
        let shell = contents.add(.shell(Feature.Shell(target: bracket.id, faces: [FaceReference(names[0].old)], thickness: 2)), named: "Shell")
        let read = try DocumentContents(script: contents.script)
        guard case let .shell(opened) = try #require(read.feature(shell.id) ?? read.features.last).kind else { return }
        #expect(opened.faces == [FaceReference(names[0].new)])
        let evaluation = await Evaluator().evaluate(read)
        #expect(evaluation.states[try #require(read.features.last).id]?.error == nil)
    }
}

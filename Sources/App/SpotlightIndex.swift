// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import CoreSpotlight
import DimensionalCore
import Foundation
import UniformTypeIdentifiers

/// What Spotlight knows of a document: the names in it.
///
/// Spotlight sees a `.dimensional` as one file and reads nothing inside it,
/// and the kind of extension that would read it for Spotlight does nothing
/// on a Mac. So the application says what is in each document it has open:
/// its parts, bodies and features by name, its drawings, its named values.
/// A search for "Bracket bore" then finds the document, once it has been
/// opened here. One never opened is found by its file name alone.
enum SpotlightIndex {
    static let domain = "com.twarge.app.dimensional.documents"

    /// What is said of one document.
    private struct Entry: Sendable {
        var names: [String]
        var text: String
        var summary: String
    }

    /// What has yet to be told to Spotlight. On an iPad or an iPhone it asks
    /// the file provider about the file before it takes the item, and waits
    /// for the answer, which at times does not come. So it is told off the
    /// main thread, the newest of each document only.
    private static let telling = NewestHandOff<URL, Entry>(label: "com.twarge.app.dimensional.spotlight") { tell($0, at: $1) }

    /// Puts a document's names in the index, in place of what was there
    /// for the same file. This gathers them and returns; Spotlight has them
    /// a while later.
    static func update(_ contents: DocumentContents, at url: URL) {
        guard url.pathExtension.lowercased() == "dimensional" else { return }
        var names = [String]()
        var seen = Set<String>()
        func add(_ name: String) {
            if !name.isEmpty, seen.insert(name).inserted { names.append(name) }
        }
        for body in contents.bodies { add(body.label) }
        for feature in contents.features {
            add(feature.label)
            if let material = feature.material { add(material.title) }
        }
        for drawing in contents.drawings { add(drawing.title) }
        let values = (contents.valueReport().scopes[.document]?.names ?? []).map { "\($0.name) = \($0.value)" }
        telling.hand(
            Entry(names: names, text: (names + values).joined(separator: "\n"), summary: summary(of: contents)), for: url
        )
    }

    /// Hands Spotlight what is said of the document at `url`. It may be long
    /// in coming back, or never do so: not for the main thread.
    private static func tell(_ entry: Entry, at url: URL) {
        let attributes = CSSearchableItemAttributeSet(contentType: .dimensionalDocument)
        attributes.contentURL = url
        attributes.title = url.deletingPathExtension().lastPathComponent
        attributes.displayName = attributes.title
        attributes.keywords = entry.names
        attributes.textContent = entry.text
        attributes.contentDescription = entry.summary
        let item = CSSearchableItem(
            uniqueIdentifier: url.standardizedFileURL.path, domainIdentifier: domain, attributeSet: attributes
        )
        CSSearchableIndex.default().indexSearchableItems([item]) { error in
            if let error { Trace.log.error("Spotlight would not take \(url.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)") }
        }
    }

    private static func summary(of contents: DocumentContents) -> String {
        var parts = [String]()
        let bodies = contents.bodies.filter(\.isShown).count
        if bodies > 0 { parts.append(bodies == 1 ? "1 body" : "\(bodies) bodies") }
        parts.append(contents.features.count == 1 ? "1 feature" : "\(contents.features.count) features")
        if !contents.drawings.isEmpty {
            parts.append(contents.drawings.count == 1 ? "1 drawing" : "\(contents.drawings.count) drawings")
        }
        return parts.joined(separator: ", ")
    }
}

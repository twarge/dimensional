// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

#if os(macOS)
import AppKit
#endif
import DimensionalCore
import UniformTypeIdentifiers

/// Asks for the picture a decal shows: a PNG or a JPEG, read as it is, so
/// that the document keeps the very file.
@MainActor
enum DecalPicker {
    /// The picture, and what to call a decal of it. Nil when nothing was
    /// chosen. `problem` is told of a file that is no picture a decal can
    /// show.
    static func choose(problem: (String) -> Void = { _ in }) -> (image: DecalImage, name: String)? {
        #if os(macOS)
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = "Choose a picture for the decal"
        panel.prompt = "Choose"
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        guard let data = try? Data(contentsOf: url), let image = DecalImage(data: data) else {
            problem("\(url.lastPathComponent) is not a PNG or a JPEG that can be read.")
            return nil
        }
        return (image, name(for: url))
        #else
        // An iPad has no panel to wait on: a picture is dropped on the
        // face from Files or Photos instead.
        problem("Drop a PNG or a JPEG on the window to put it on the selected face.")
        return nil
        #endif
    }

    /// What a new decal is called: its picture's file, as a name a feature
    /// can have.
    static func name(for url: URL) -> String {
        let plain = url.deletingPathExtension().lastPathComponent.filter { $0.isLetter || $0.isNumber || $0 == "_" }
        return plain.first?.isLetter == true ? plain : "Decal"
    }
}

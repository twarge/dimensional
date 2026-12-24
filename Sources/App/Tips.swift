// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import SwiftUI
import TipKit

/// How the view is turned, said once, the first time a model is on screen.
struct TurningTip: Tip {
    var title: Text { Text("Turn the view") }
    var message: Text? {
        #if os(macOS)
        Text("Two fingers on the trackpad turn it, with Shift they slide it, and a pinch zooms. A mouse turns it with the right button and zooms with the wheel.")
        #else
        Text("Two fingers turn it, a pinch zooms, and one finger slides it, or drags the part it lands on. An Apple Pencil selects and draws.")
        #endif
    }
    var image: Image? { Image(systemName: "rotate.3d") }
}

/// That every tool has a key, and that any of them is found by name.
struct ToolKeysTip: Tip {
    var title: Text { Text("Every tool has a key") }
    var message: Text? {
        Text("The key is beside each tool's name: S to sketch, E to extrude. Command-F finds any tool by name.")
    }
    var image: Image? { Image(systemName: "keyboard") }
    var options: [any TipOption] { MaxDisplayCount(2) }
}

/// How a sheet is arranged, said once, the first time a drawing is open.
struct DrawingTip: Tip {
    var title: Text { Text("Arrange the sheet") }
    var message: Text? {
        Text("Drag a view to move it. Front carries the others, which stay in line with it. Drag a dimension by its figures.")
    }
    var image: Image? { Image(systemName: "doc.richtext") }
}

enum Onboarding {
    /// Tips are for people. A run that draws pictures for a test or for
    /// the web page, or works from the command line, shows none.
    static func start() {
        let environment = ProcessInfo.processInfo.environment
        guard environment["DIMENSIONAL_SNAPSHOT"] == nil, environment["DIMENSIONAL_SCENARIO"] == nil,
              !ScreenshotMode.isOn else { return }
        try? Tips.configure([.displayFrequency(.daily)])
    }
}

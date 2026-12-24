// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import SwiftUI

#if os(macOS)
import AppKit
import QuickLookUI
typealias PlatformViewController = NSViewController
#else
import QuickLook
import UIKit
typealias PlatformViewController = UIViewController
#endif

/// What the space bar shows for a document in the Finder, and a tap on one
/// in Files: the model, to turn about, and each of its drawings.
///
/// Nothing of it is kept in the document. The preview reads the document
/// and builds it as the app does, with the same kernel, and draws it with
/// the canvas's own scene; a drawing is the sheet the app would export.
final class PreviewViewController: PlatformViewController, QLPreviewingController {
    private let preview = Preview()

    #if os(macOS)
    override func loadView() {
        view = NSHostingView(rootView: PreviewView(preview: preview))
        view.frame = CGRect(x: 0, y: 0, width: 900, height: 640)
    }
    #else
    override func viewDidLoad() {
        super.viewDidLoad()
        let host = UIHostingController(rootView: PreviewView(preview: preview))
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
    }
    #endif

    /// Quick Look waits on this with its own spinner, so it returns when
    /// there is a model to show; the drawings follow as each is worked out.
    func preparePreviewOfFile(at url: URL) async throws {
        try await preview.open(url)
    }
}

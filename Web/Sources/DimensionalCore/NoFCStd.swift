// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
/// FreeCAD's documents are not read or written in the page.
public struct FCStdImport: Sendable {
    public struct Entry: Identifiable, Sendable { public var id = "" }
    public var contents = DocumentContents(), report = [Entry](), summary = ""
    init(data: Data) throws { throw KernelError("FreeCAD documents are not opened here.") }
}

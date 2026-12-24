// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation

extension String {
    /// Whether it is one line with nothing in it that is not to be seen: no
    /// line break, tab or other control character. What a thing is called
    /// is, and a drawing's title: each is a row in a list, a cell of a
    /// title block, the name of a file.
    var isOneLine: Bool { !unicodeScalars.contains(where: Self.isControl) }

    /// It as one line: a space for each run of line breaks and tabs, and
    /// no other control character.
    var oneLine: String {
        guard !isOneLine else { return self }
        var line = String.UnicodeScalarView()
        for scalar in unicodeScalars {
            if !Self.isControl(scalar) {
                line.append(scalar)
            } else if scalar.properties.isWhitespace, let last = line.last, last != " " {
                line.append(" ")
            }
        }
        return String(line).trimmingCharacters(in: .whitespaces)
    }

    private static func isControl(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .control, .lineSeparator, .paragraphSeparator: true
        default: false
        }
    }

    /// It as the text of an XML element or of an attribute in double
    /// quotes. A character XML has no way to say, which is most of the
    /// control characters, is left out: one is enough for the whole file
    /// to be refused.
    var xmlEscaped: String {
        var out = String.UnicodeScalarView()
        for scalar in unicodeScalars {
            switch scalar {
            case "&": out.append(contentsOf: "&amp;".unicodeScalars)
            case "<": out.append(contentsOf: "&lt;".unicodeScalars)
            case ">": out.append(contentsOf: "&gt;".unicodeScalars)
            case "\"": out.append(contentsOf: "&quot;".unicodeScalars)
            case "\t", "\n", "\r": out.append(scalar)
            case "\u{0}"..<" ", "\u{FFFE}", "\u{FFFF}": break
            default: out.append(scalar)
            }
        }
        return String(out)
    }
}

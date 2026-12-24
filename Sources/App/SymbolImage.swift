// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import SwiftUI

// Drawing a `Symbol`: the system's by name, Dimensional's own from the
// asset catalog. Both follow the font's size and weight and the symbol
// rendering mode alike, being symbol images either way.

extension Image {
    init(symbol: Symbol) {
        switch symbol.source {
        case .system: self.init(systemName: symbol.name)
        case .catalog: self.init(symbol.name)
        }
    }
}

extension Label where Title == Text, Icon == Image {
    init(_ titleKey: LocalizedStringKey, symbol: Symbol) {
        self.init { Text(titleKey) } icon: { Image(symbol: symbol) }
    }

    @_disfavoredOverload
    init(_ title: some StringProtocol, symbol: Symbol) {
        self.init { Text(title) } icon: { Image(symbol: symbol) }
    }
}

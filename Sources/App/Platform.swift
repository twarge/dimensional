// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import RealityKit
import SwiftUI

// The few places a Mac and an iPad name the same thing differently, or one
// has it and the other does not, kept here so that the code that uses them
// reads the same on both.

#if os(macOS)
import AppKit
typealias PlatformColor = NSColor
#else
import UIKit
typealias PlatformColor = UIColor
#endif

extension EnvironmentResource.CreateOptions.SamplingQuality {
    /// The finest sampling there is: a Mac has one finer than an iPad's.
    static var finest: Self {
        #if os(macOS)
        .high
        #else
        .normal
        #endif
    }
}

extension View {
    /// The Delete key and Edit ▸ Delete, where the platform has a command
    /// for them.
    @ViewBuilder
    func onDelete(perform action: @escaping () -> Void) -> some View {
        #if os(macOS)
        onDeleteCommand(perform: action)
        #else
        self
        #endif
    }
}

extension View {
    /// A button that reads as a link in running text: the Mac has a style
    /// for it, an iPad's borderless one is the same thing.
    @ViewBuilder
    func linkButtonStyle() -> some View {
        #if os(macOS)
        buttonStyle(.link)
        #else
        buttonStyle(.borderless)
        #endif
    }
}

// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

#if os(macOS)
import AppKit
import SwiftUI
#else
import UIKit
import SwiftUI
#endif

/// What the hand is told when something lands where it belongs. A trackpad
/// that can, ticks; anything else does nothing, so a tick is never the only
/// sign of what it tells.
///
/// It is told of arriving, and never of leaving or of a number only
/// changing: a tick at every step of a drag is a buzz that says nothing.
@MainActor
enum Haptics {
    /// The two things a tick says, which do not feel the same.
    enum Feel: String {
        /// In line with something that is there: a point on an end or a
        /// middle, a solid on a face, a view square to the document.
        case alignment
        /// On a mark of a scale: an eighth of a turn, a round number of
        /// millimeters, the end of how far a thing goes.
        case detent
    }

    static func alignment() { give(.alignment) }
    static func detent() { give(.detent) }

    /// The least time between one tick and the next, in seconds: two things
    /// arrived at in the same moment are one tick, and a drag that crosses
    /// marks faster than this is not a buzz.
    static let gap = 0.05
    private static var last = -Double.infinity

    #if os(iOS)
    private static let selection = UISelectionFeedbackGenerator()
    private static let impact = UIImpactFeedbackGenerator(style: .rigid)
    #endif

    private static func give(_ feel: Feel) {
        #if DEBUG
        // What a scripted scenario, which has no hand, is told instead.
        if ProcessInfo.processInfo.environment["DIMENSIONAL_HAPTICS"] != nil { print("Dimensional: haptic \(feel.rawValue)") }
        #endif
        let now = ProcessInfo.processInfo.systemUptime
        guard now - last >= gap else { return }
        last = now
        #if os(macOS)
        NSHapticFeedbackManager.defaultPerformer.perform(
            feel == .alignment ? .alignment : .levelChange, performanceTime: .default
        )
        #elseif os(iOS)
        switch feel {
        case .alignment: selection.selectionChanged()
        case .detent: impact.impactOccurred()
        }
        #endif
    }
}

/// The view's moves from one place to another: eased, unless the Mac has
/// been asked to reduce motion, and then at once.
@MainActor
enum Motion {
    static var isReduced: Bool {
        #if os(macOS)
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        #else
        UIAccessibility.isReduceMotionEnabled
        #endif
    }

    static func eased(_ change: () -> Void) {
        if isReduced {
            change()
        } else {
            withAnimation(.easeInOut(duration: 0.35), change)
        }
    }
}

// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import SwiftUI

/// Whether the app is light or dark, or as the system is: Settings ▸
/// General ▸ Appearance, and on an iPad, which has no Settings window, the
/// View menu (`WindowChromeMenuContent`).
///
/// On a Mac it is the application's own appearance (`NSApp.appearance`),
/// so that everything of it follows: the document windows, the Settings
/// window, the menus, and the panels for opening and saving. On an iPad it
/// is each document window's preferred color scheme (`DocumentWindow`).
/// The canvas, a sheet and the small pictures in the sidebar draw
/// themselves for the color scheme their window has, so they follow too.
///
/// Kept on the device and not in iCloud with the settings that are
/// (`CloudSettings`): what suits one screen and room need not suit another.
enum AppAppearance: String, CaseIterable, Identifiable {
    case system, light, dark

    /// Where it is kept: `Preference.appearance`.
    static let key = "appearance"
    var id: Self { self }

    /// What the setting says now: the system's until it is changed.
    static var now: AppAppearance {
        UserDefaults.standard.string(forKey: key).flatMap(AppAppearance.init(rawValue:)) ?? .system
    }

    var title: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    /// The color scheme a window is to prefer; none for the system's.
    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }

    #if os(macOS)
    /// What was last given to the application: it is told again only when
    /// the setting itself changes, since the notice of a change is of any
    /// default's, and a probe or a picture that has set the application's
    /// appearance for itself is to keep it.
    @MainActor private static var applied = AppAppearance.system

    /// Has the application look as the setting says, now and whenever the
    /// setting changes. Called once, before the application launches.
    @MainActor
    static func start() {
        let center = NotificationCenter.default
        // NSApp is not made yet: it is told as it launches.
        center.addObserver(forName: NSApplication.willFinishLaunchingNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { apply() }
        }
        center.addObserver(forName: UserDefaults.didChangeNotification, object: UserDefaults.standard, queue: .main) { _ in
            MainActor.assumeIsolated { apply() }
        }
    }

    @MainActor
    private static func apply() {
        let wanted = now
        guard wanted != applied, let application = NSApp else { return }
        applied = wanted
        switch wanted {
        case .system: application.appearance = nil
        case .light: application.appearance = NSAppearance(named: .aqua)
        case .dark: application.appearance = NSAppearance(named: .darkAqua)
        }
    }
    #endif
}

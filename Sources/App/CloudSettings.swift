// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import DimensionalCore
import Foundation

extension UserDefaults: @retroactive SettingsStore {
    public func setting(_ key: String) -> Any? { object(forKey: key) }
    public func set(_ value: Any, forSetting key: String) { set(value, forKey: key) }
}

extension NSUbiquitousKeyValueStore: @retroactive SettingsStore {
    public func setting(_ key: String) -> Any? { object(forKey: key) }
    public func set(_ value: Any, forSetting key: String) { set(value, forKey: key) }
}

/// The settings that follow the user from one device to another, through
/// iCloud's key-value store.
///
/// Views go on reading `@AppStorage`: the device's defaults are what the
/// application knows, and this copies between them and iCloud (see
/// `SettingsSync`). With no iCloud account, or in a build not entitled to
/// the store, the settings simply stay on the device.
@MainActor
final class CloudSettings {
    static let shared = CloudSettings()

    /// What is worth having the same everywhere. Not the sizes of panels,
    /// which suit a screen, nor a window's view, which is the window's.
    static let keys = [
        Preference.hidesRailNames, Preference.neverShowsRailNames, Preference.hidesRails, Preference.showsCrumb,
        Preference.sketchSection, Preference.motionDetail, Preference.showsIntensityFirst,
        Preference.transitionPace, Preference.sketchDimming, Preference.moveStep, Preference.turnStep,
    ]

    private let sync = SettingsSync(keys: keys, local: UserDefaults.standard, cloud: NSUbiquitousKeyValueStore.default)
    private var observers: [any NSObjectProtocol] = []

    /// Begins keeping the two in step. Once, as the application starts.
    func start() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        let store = NSUbiquitousKeyValueStore.default
        observers.append(center.addObserver(
            forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification, object: store, queue: .main
        ) { note in
            let reason = note.userInfo?[NSUbiquitousKeyValueStoreChangeReasonKey] as? Int
            let changed = note.userInfo?[NSUbiquitousKeyValueStoreChangedKeysKey] as? [String]
            MainActor.assumeIsolated { CloudSettings.shared.cloudChanged(reason: reason, keys: changed) }
        })
        observers.append(center.addObserver(
            forName: UserDefaults.didChangeNotification, object: UserDefaults.standard, queue: .main
        ) { _ in
            MainActor.assumeIsolated { CloudSettings.shared.send() }
        })
        // Asks iCloud for what it has; what this device already holds of it
        // is taken now, and the rest arrives as a change.
        store.synchronize()
        sync.pull()
        send()
    }

    private func cloudChanged(reason: Int?, keys: [String]?) {
        switch reason {
        case NSUbiquitousKeyValueStoreQuotaViolationChange:
            Trace.log.error("iCloud has no room for the settings")
        case NSUbiquitousKeyValueStoreAccountChange:
            // Another person's settings: all of them, not the ones named.
            sync.pull()
        default:
            sync.pull(changed: keys)
        }
    }

    private func send() {
        sync.push()
    }
}

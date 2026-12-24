// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation

/// Somewhere settings are kept by name: the device's own defaults, or the
/// user's iCloud key-value store.
public protocol SettingsStore: AnyObject {
    /// What is kept under a name, or nil when nothing has been set.
    func setting(_ key: String) -> Any?
    func set(_ value: Any, forSetting key: String)
}

/// Keeps a few named settings the same on the device and in iCloud.
///
/// The device's defaults stay what the application reads; this only copies.
/// What iCloud holds wins when it arrives, since it is the later word from
/// another device, and what has been set here and iCloud lacks is sent. A
/// value is written only where it differs, so a copy one way is not answered
/// by a copy back.
public struct SettingsSync {
    public let keys: [String]
    let local: any SettingsStore
    let cloud: any SettingsStore

    public init(keys: [String], local: any SettingsStore, cloud: any SettingsStore) {
        self.keys = keys
        self.local = local
        self.cloud = cloud
    }

    /// Takes what iCloud holds: every setting, or the ones it says changed.
    /// Returns the names whose values here were changed by it.
    @discardableResult
    public func pull(changed: [String]? = nil) -> [String] {
        copy(changed.map { names in keys.filter(names.contains) } ?? keys, from: cloud, to: local)
    }

    /// Sends what has been set here and differs from what iCloud holds.
    /// Returns the names sent.
    @discardableResult
    public func push() -> [String] {
        copy(keys, from: local, to: cloud)
    }

    private func copy(_ names: [String], from source: any SettingsStore, to target: any SettingsStore) -> [String] {
        names.filter { key in
            guard let value = source.setting(key) else { return false }
            if let held = target.setting(key), (held as AnyObject).isEqual(value) { return false }
            target.set(value, forSetting: key)
            return true
        }
    }
}

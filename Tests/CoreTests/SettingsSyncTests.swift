// SPDX-License-Identifier: Apache-2.0
// Copyright 2026 Twarge LLC

import Foundation
import Testing
@testable import DimensionalCore

/// A store in memory that counts what is written to it.
private final class MemoryStore: SettingsStore {
    var values: [String: Any]
    var writes = 0

    init(_ values: [String: Any] = [:]) { self.values = values }

    func setting(_ key: String) -> Any? { values[key] }
    func set(_ value: Any, forSetting key: String) {
        values[key] = value
        writes += 1
    }
}

@Suite struct SettingsSyncTests {
    @Test func whatICloudHoldsIsTaken() {
        let local = MemoryStore(["hidesRails": false])
        let cloud = MemoryStore(["hidesRails": true])
        let sync = SettingsSync(keys: ["hidesRails"], local: local, cloud: cloud)
        #expect(sync.pull() == ["hidesRails"])
        #expect(local.values["hidesRails"] as? Bool == true)
        #expect(cloud.writes == 0)
    }

    @Test func whatICloudLacksIsLeftAloneHereAndSent() {
        let local = MemoryStore(["hidesRailNames": false])
        let cloud = MemoryStore()
        let sync = SettingsSync(keys: ["hidesRailNames", "hidesRails"], local: local, cloud: cloud)
        #expect(sync.pull().isEmpty)
        #expect(local.values["hidesRailNames"] as? Bool == false)
        #expect(sync.push() == ["hidesRailNames"])
        #expect(cloud.values["hidesRailNames"] as? Bool == false)
        // Never set here, so not sent: the other device keeps its own default.
        #expect(cloud.values["hidesRails"] == nil)
    }

    @Test func aCopyIsNotAnsweredByACopyBack() {
        let local = MemoryStore()
        let cloud = MemoryStore(["hidesRails": true])
        let sync = SettingsSync(keys: ["hidesRails"], local: local, cloud: cloud)
        sync.pull()
        #expect(sync.push().isEmpty)
        #expect(sync.pull().isEmpty)
        #expect(local.writes == 1)
        #expect(cloud.writes == 0)
    }

    @Test func onlyTheNamedSettingsThatChangedAreTaken() {
        let local = MemoryStore(["hidesRails": false, "valuesPanelHeight": 200.0])
        let cloud = MemoryStore(["hidesRails": true, "hidesRailNames": false, "valuesPanelHeight": 500.0])
        let sync = SettingsSync(keys: ["hidesRails", "hidesRailNames"], local: local, cloud: cloud)
        #expect(sync.pull(changed: ["hidesRailNames", "valuesPanelHeight"]) == ["hidesRailNames"])
        #expect(local.values["hidesRails"] as? Bool == false)
        // Not one of the settings that sync, whatever iCloud says of it.
        #expect(local.values["valuesPanelHeight"] as? Double == 200.0)
    }
}

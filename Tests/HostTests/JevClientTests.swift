// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
import Testing

@testable import Host

@Suite("JevClient")
struct JevClientTests {
    @Test("defaults to off even when env key exists and respects explicit opt-in/opt-out")
    func configDefaultsAndOverrides() throws {
        let suite = "front-desk-jev-test-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let off = JevConfig.load(defaults: defaults, environment: [:])
        #expect(!off.enabled)
        #expect(!off.isReady)

        // Having TYPESAFE_API_KEY in the shell must never silently enable outbound calls.
        let envOnly = JevConfig.load(defaults: defaults, environment: ["TYPESAFE_API_KEY": "test-key"])
        #expect(!envOnly.enabled)
        #expect(!envOnly.isReady)
        #expect(envOnly.apiKey == "test-key")

        JevConfig.save(enabled: true, defaults: defaults)
        let enabledWithEnv = JevConfig.load(defaults: defaults, environment: ["TYPESAFE_API_KEY": "test-key"])
        #expect(enabledWithEnv.enabled)
        #expect(enabledWithEnv.isReady)

        JevConfig.save(enabled: false, defaults: defaults)
        let disabledWithEnv = JevConfig.load(defaults: defaults, environment: ["TYPESAFE_API_KEY": "test-key"])
        #expect(!disabledWithEnv.enabled)
        #expect(!disabledWithEnv.isReady)

        JevConfig.save(enabled: true, apiKey: "stored-key", defaults: defaults)
        let stored = JevConfig.load(defaults: defaults, environment: [:])
        #expect(stored.enabled)
        #expect(stored.isReady)
        #expect(stored.apiKey == "stored-key")
    }

    @Test("converts normalized Jev box to viewport center point")
    func boxCenterPoint() {
        let box = JevBox(left: 0.2, top: 0.4, right: 0.6, bottom: 0.8, confidence: 0.95)
        let center = box.centerPoint(viewportWidth: 1000, viewportHeight: 500)
        #expect(abs(center.x - 400) < 0.01)
        #expect(abs(center.y - 300) < 0.01)
    }
}

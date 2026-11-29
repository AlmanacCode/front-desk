// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
import Testing

@testable import Host

/// An update restarts the host, so it installs only while no agent holds an app.
@MainActor
struct UpdatesTests {
    @Test func installsAtOnceWhenNoAgentIsWorking() {
        let marker = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { Updates.clearMarker(marker) }
        let updates = Updates(marker: marker)
        var installs = 0
        updates.agentsWorking(false)
        updates.hold {
            #expect(FileManager.default.fileExists(atPath: marker.path))
            installs += 1
        }
        #expect(installs == 1)
    }

    @Test func waitsForTheFirstSweepWithNoAgentWorking() {
        let marker = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { Updates.clearMarker(marker) }
        let updates = Updates(marker: marker)
        var installs = 0
        updates.agentsWorking(true)
        updates.hold {
            #expect(FileManager.default.fileExists(atPath: marker.path))
            installs += 1
        }
        updates.agentsWorking(true)
        #expect(installs == 0)
        #expect(!FileManager.default.fileExists(atPath: marker.path))
        updates.agentsWorking(false)
        updates.agentsWorking(false)
        #expect(installs == 1)
    }

    @Test func theRestartAfterAnUpdateIsQuietOnce() throws {
        let name = "computer-use-updates-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(!Updates.restartedByUpdate(defaults))
        defaults.set(true, forKey: "restartedByUpdate")
        #expect(Updates.restartedByUpdate(defaults))
        #expect(!Updates.restartedByUpdate(defaults))
    }
}

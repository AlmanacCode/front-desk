// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
import Testing

@testable import computer

struct UpdateMarkerTests {
    @Test func aFreshMarkerBlocksLaunchButAnAbandonedOneDoesNot() throws {
        let marker = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: marker) }
        #expect(!HostClient.updateInProgress(marker))
        try Data().write(to: marker)
        #expect(HostClient.updateInProgress(marker))
        try FileManager.default.setAttributes(
            [.modificationDate: Date() - Timing.abandonedUpdate.timeInterval - 1], ofItemAtPath: marker.path)
        #expect(!HostClient.updateInProgress(marker))
    }
}

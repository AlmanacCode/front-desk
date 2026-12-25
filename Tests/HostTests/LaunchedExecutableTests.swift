// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
import Testing

@testable import Host

/// An updater that swaps the app under a running host leaves a new file at the same path.
struct LaunchedExecutableTests {
    @Test func noticesANewFileAtItsPathAndNothingElse() throws {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appending(path: "cu-executable-\(UUID())")
        defer { try? files.removeItem(at: folder) }
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let path = folder.appending(path: "host")
        try Data("old".utf8).write(to: path)
        let launched = LaunchedExecutable(path)
        #expect(!launched.isReplaced)

        // Moved aside as an updater does, so the old file keeps its inode while the new one lands.
        try files.moveItem(at: path, to: folder.appending(path: "old"))
        #expect(!launched.isReplaced, "half way through a swap there is nothing to restart into")
        try Data("new".utf8).write(to: path)
        #expect(launched.isReplaced)
    }
}

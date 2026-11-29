// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
import Testing

@testable import Core

struct SessionFilesTests {
    @Test func unchangedValuesReuseTheirFileAndChangedValuesKeepTheOldExport() throws {
        let files = SessionFiles(folder: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        defer { _ = try? FileManager.default.removeItem(at: files.folder) }
        let prefix = String(repeating: "field ", count: 300)
        let old = prefix + "a"
        let new = prefix + "b"
        let first = try #require(files.saveValue(old))
        #expect(files.saveValue(old) == first)
        let second = try #require(files.saveValue(new))
        #expect(first != second)
        #expect(try String(contentsOfFile: first, encoding: .utf8) == old)
        #expect(try String(contentsOfFile: second, encoding: .utf8) == new)
        // An agent may edit the exported file without changing the control in the app.
        try new.write(toFile: first, atomically: true, encoding: .utf8)
        #expect(files.saveValue(old) == first)
        #expect(try String(contentsOfFile: first, encoding: .utf8) == old)
        try FileManager.default.removeItem(atPath: first)
        #expect(files.saveValue(old) == first)
        #expect(try String(contentsOfFile: first, encoding: .utf8) == old)
    }
}

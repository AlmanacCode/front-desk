// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
import Testing
import Wire

/// The name people and agents read is the enclosing app's own, so a copy carried inside another app
/// never calls itself something macOS does not list.
struct ProductTests {
    @Test(arguments: ["Contents/MacOS/Front Desk", "Contents/Helpers/computer"])
    func isNamedByTheAppAroundIt(_ executable: String) throws {
        let app = FileManager.default.temporaryDirectory
            .appending(path: "ProductTests-\(UUID())/Almanac Computer Use.app")
        defer { try? FileManager.default.removeItem(at: app.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(
            at: app.appending(path: "Contents"), withIntermediateDirectories: true)
        try PropertyListEncoder().encode(["CFBundleName": "Almanac Computer Use"])
            .write(to: app.appending(path: "Contents/Info.plist"))
        #expect(Product.name(around: app.appending(path: executable)) == "Almanac Computer Use")
    }

    @Test func isFrontDeskOutsideAnApp() {
        #expect(Product.name(around: URL(filePath: "/usr/local/bin/computer")) == "Front Desk")
        #expect(Product.name(around: nil) == "Front Desk")
        #expect(Product.name == "Front Desk")
    }
}

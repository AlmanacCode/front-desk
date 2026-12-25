// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
import Testing
import Wire

/// A copy carried in another app's Contents/Helpers is installed where that app is.
struct InstalledAppTests {
    private let home = URL(filePath: "/Users/you")
    private static let carried = "Almanac.app/Contents/Helpers/Almanac Computer Use.app"

    @Test(arguments: ["/Applications/\(carried)", "/Users/you/Applications/\(carried)"])
    func aCarriedCopyIsInstalledWithItsCarrier(_ path: String) {
        #expect(InstalledApp.isAllowed(URL(filePath: path), home: home))
    }

    @Test(arguments: [
        "/Users/you/Downloads/\(carried)",
        "/Volumes/Almanac/\(carried)",
        "/private/var/folders/a/AppTranslocation/b/d/\(carried)",
        "/Applications/Almanac.app/Contents/Resources/Almanac Computer Use.app",
        "/Applications/Almanac/Contents/Helpers/Almanac Computer Use.app",
        "/Applications/Tools/\(carried)",
    ])
    func anywhereElseIsRefused(_ path: String) {
        #expect(!InstalledApp.isAllowed(URL(filePath: path), home: home))
    }

    @Test func theCarrierIsTheOuterAppOrTheAppItself() {
        let carried = URL(filePath: "/Applications/\(Self.carried)")
        #expect(InstalledApp.carrier(of: carried).path == "/Applications/Almanac.app")
        let standalone = URL(filePath: "/Applications/Front Desk.app")
        #expect(InstalledApp.carrier(of: standalone) == standalone)
    }
}

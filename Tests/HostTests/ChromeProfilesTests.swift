// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
import Testing
import Wire

@testable import Host

struct ChromeProfilesTests {
    @Test func existingProfilesCanShareANameAndOnlyRecentOnesLead() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        for id in ["Default", "Profile 2", "Profile 11", "Guest Profile"] {
            try FileManager.default.createDirectory(at: root.appending(path: id), withIntermediateDirectories: true)
        }
        let state = """
            {"profile":{"last_active_profiles":["Profile 11"],"last_used":"Profile 11","info_cache":{
              "Default":{"name":"Personal"},"Profile 2":{"name":"Work"},"Profile 11":{"name":"Work"},
              "Profile 9":{"name":"Deleted"},"Guest Profile":{"name":"Guest"},"..":{"name":"Escape"}
            }}}
            """
        try Data(state.utf8).write(to: root.appending(path: "Local State"))
        let profiles = ChromeProfile.read(at: root)
        #expect(profiles.map(\.id) == ["Profile 11", "Default", "Profile 2"])
        let active = try #require(profiles.first)
        #expect(active.lastActive)
        #expect(!active.missingExtension(at: root))
        let preferences = root.appending(path: active.id).appending(path: "Secure Preferences")
        try Data(#"{"extensions":{"settings":{"unrelated":{}}}}"#.utf8).write(to: preferences)
        #expect(active.missingExtension(at: root))
        let installed = #"{"extensions":{"settings":{"\#(BrowserIdentity.extensionID)":{}}}}"#
        try Data(installed.utf8).write(to: preferences)
        #expect(!active.missingExtension(at: root))
    }
}

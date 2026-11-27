// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
import Testing
import Wire

@testable import Host

struct SetupDecisionTests {
    @Test(arguments: Permission.allCases)
    func liveAndFreshAnswers(_ permission: Permission) {
        for live in [false, true] {
            for fresh: Bool? in [nil, false, true] {
                var facts = SetupDecision.Facts(
                    installed: true, live: [.accessibility: true, .screenRecording: true])
                facts.live[permission] = live
                facts.fresh[permission] = fresh
                let expected: SetupDecision.Step
                if let fresh, fresh != live {
                    expected = .restart(permission)
                } else {
                    expected = live ? .finish : .permission(permission)
                }
                let decision = SetupDecision(facts)
                #expect(decision.step == expected)
                let usable = live && fresh != false
                #expect((permission == .accessibility ? decision.allowsApps : decision.allowsScreen) == usable)

                facts.attempted = [permission]
                let resumed = SetupDecision(facts)
                #expect(resumed.step == (expected == .finish ? .finish : .reopen(permission)))
                facts.live[permission] = true
                facts.fresh[permission] = nil
                #expect(SetupDecision(facts).step == .finish)
            }
        }
    }

    @Test func installCopyAndAccessibilityPrecedeScreen() {
        var facts = SetupDecision.Facts(
            installed: false, wrongCopy: true,
            live: [.accessibility: false, .screenRecording: false],
            fresh: [.accessibility: true, .screenRecording: true])
        #expect(SetupDecision(facts).step == .move)
        #expect(!SetupDecision(facts).allowsApps)
        facts.installed = true
        #expect(SetupDecision(facts).step == .chooseCopy)
        #expect(!SetupDecision(facts).allowsApps)
        facts.wrongCopy = false
        #expect(SetupDecision(facts).step == .restart(.accessibility))
        facts.fresh.removeValue(forKey: .accessibility)
        facts.acknowledged = [.accessibility]
        #expect(SetupDecision(facts).step == .repair(.accessibility))
    }

    @Test func optionalScreenAccessDoesNotBlockApps() {
        var facts = SetupDecision.Facts(installed: true, live: [.accessibility: true, .screenRecording: false])
        #expect(SetupDecision(facts).step == .permission(.screenRecording))
        #expect(SetupDecision(facts).allowsApps)
        #expect(!SetupDecision(facts).allowsScreen)
        facts.live[.screenRecording] = true
        facts.capturePending = true
        #expect(SetupDecision(facts).step == .permission(.screenRecording))
        #expect(!SetupDecision(facts).allowsScreen)
        facts.screenLater = true
        #expect(SetupDecision(facts).step == .finish)
        #expect(!SetupDecision(facts).allowsScreen)
        facts.live[.accessibility] = false
        #expect(SetupDecision(facts).step == .permission(.accessibility))
        #expect(!SetupDecision(facts).allowsApps)
    }

    @Test func installChecksCanonicalRunningLocation() throws {
        let files = FileManager.default
        let home = files.temporaryDirectory.appending(path: "fd-location-\(UUID())")
        defer { try? files.removeItem(at: home) }
        let userApp = home.appending(path: "Applications/Front Desk.app", directoryHint: .isDirectory)
        let elsewhere = home.appending(path: "Downloads/Front Desk.app", directoryHint: .isDirectory)
        try files.createDirectory(at: userApp, withIntermediateDirectories: true)
        try files.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        let alias = home.appending(path: "Applications/Alias.app")
        try files.createSymbolicLink(at: alias, withDestinationURL: elsewhere)
        #expect(InstalledApp.isAllowed(URL(filePath: "/Applications/Front Desk.app"), home: home))
        #expect(InstalledApp.isAllowed(userApp, home: home))
        #expect(!InstalledApp.isAllowed(alias, home: home))
        #expect(!InstalledApp.isAllowed(elsewhere, home: home))
        #expect(!InstalledApp.isAllowed(URL(filePath: "/Volumes/Installer/Front Desk.app"), home: home))
        #expect(
            !InstalledApp.isAllowed(
                URL(filePath: "/private/var/folders/a/AppTranslocation/b/d/Front Desk.app"), home: home))
    }
}

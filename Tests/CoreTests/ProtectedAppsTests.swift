// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Testing
import Wire

@testable import Core

struct ProtectedAppsTests {
    private let apps = ProtectedApps(ownBundleIDs: ["com.usealmanac.computeruse", "com.usealmanac.computeruse.dev"])

    private func tier(_ bundleID: String, in apps: ProtectedApps? = nil) -> ProtectedApps.Tier? {
        (apps ?? self.apps).listing(for: bundleID)?.tier
    }

    /// Bundle IDs that are always protected (Front Desk itself and macOS OS security prompts).
    @Test(arguments: [
        "com.usealmanac.computeruse", "com.usealmanac.computeruse.dev",
        "com.apple.SecurityAgent", "com.apple.UserNotificationCenter", "com.apple.LocalAuthenticationRemoteService",
        "com.apple.LocalAuthentication.UIAgent", "com.apple.loginwindow",
    ])
    func alwaysOut(_ bundleID: String) {
        #expect(tier(bundleID) == .builtIn)
    }

    @Test(arguments: [
        "com.apple.Passwords", "com.apple.keychainaccess", "com.1password.1password", "com.agilebits.onepassword7",
        "com.bitwarden.desktop", "com.dashlane.dashlanephonefinal", "com.lastpass.LastPass", "com.nordsec.nordpass",
        "me.proton.pass.electron", "com.apple.ScreenContinuity", "com.apple.systempreferences",
    ])
    func outByDefault(_ bundleID: String) {
        #expect(tier(bundleID) == .byDefault)
    }

    @Test func everydayAppsAndDeveloperAppsAreFine() {
        for bundleID in [
            "com.apple.TextEdit", "com.apple.Notes", "com.tinyspeck.slackmacgap", "com.usealmanac.computeruse.practice",
            "com.s.hyper", "com.openai.chat", "com.openai.codex", "com.anthropic.claudefordesktop",
            "com.apple.Terminal", "com.microsoft.VSCode", "com.t3tools.t3code",
        ] {
            #expect(tier(bundleID) == nil, "\(bundleID)")
        }
    }

    @Test func theUserLetsADefaultInButNeverOneThatIsAlwaysOut() {
        var apps = apps
        apps.allow("system-settings")
        apps.allow("security-agent")
        #expect(tier("com.apple.systempreferences", in: apps) == nil)
        #expect(tier("com.apple.SecurityAgent", in: apps) == .builtIn)
        apps.keepOut("system-settings")
        #expect(tier("com.apple.systempreferences", in: apps) == .byDefault)
    }

    @Test func theUserAddsAndRemovesApps() throws {
        var apps = apps
        apps.add(ProtectedApps.ChosenApp(bundleID: "com.bank.app", name: "Bank"))
        apps.add(ProtectedApps.ChosenApp(bundleID: "com.apple.SecurityAgent", name: "SecurityAgent"))
        #expect(apps.choices.added.map(\.bundleID) == ["com.bank.app"])
        #expect(throws: SessionError.appProtected(app: "Bank")) {
            try apps.check(App(pid: 9, name: "Bank", bundleID: "com.bank.app"))
        }
        apps.remove(chosen: "com.bank.app")
        try apps.check(App(pid: 9, name: "Bank", bundleID: "com.bank.app"))
    }

    @Test func theRefusalNamesTheApp() {
        let problem = SessionError.appProtected(app: "Keychain Access").problem
        #expect(problem.type == .appProtected && problem.category == .invalid && problem.exitStatus == 64)
    }
}

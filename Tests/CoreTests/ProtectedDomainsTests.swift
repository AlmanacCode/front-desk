// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import Testing

@Suite("ProtectedDomains")
struct ProtectedDomainsTests {
    @Test("blocks browser internal schemes")
    func blocksInternalSchemes() {
        let domains = ProtectedDomains()
        #expect(domains.match(urlString: "chrome://settings") != nil)
        #expect(domains.match(urlString: "chrome-extension://abcdef/popup.html") != nil)
        #expect(domains.match(urlString: "file:///etc/passwd") != nil)
    }

    @Test("blocks default password manager domains and subdomains")
    func blocksPasswordManagers() {
        let domains = ProtectedDomains()
        #expect(domains.match(urlString: "https://my.1password.com/vaults") != nil)
        #expect(domains.match(urlString: "https://vault.bitwarden.com/#/") != nil)
        #expect(domains.match(urlString: "https://pass.proton.me/") != nil)
    }

    @Test("allows ordinary web apps and respects custom domains")
    func allowsOrdinaryAppsAndBlocksCustom() {
        let domains = ProtectedDomains(extraDomains: ["chase.com"])
        #expect(domains.match(urlString: "https://docs.google.com/spreadsheets/d/123/edit") == nil)
        #expect(domains.match(urlString: "https://secure.chase.com/web/auth") != nil)
    }
}

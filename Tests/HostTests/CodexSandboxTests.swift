// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
import Testing

@testable import Host

/// Setup's section in Codex's config: added without touching the user's settings, the default only
/// when it is the sandbox the user already chose, and taken out exactly.
struct CodexSandboxTests {
    private let socket = "/Users/you/Library/Application Support/com.usealmanac.computeruse/host.sock"

    private let fullAccess = """
        model = "gpt-6"
        sandbox_mode = "danger-full-access"

        [projects."/tmp/x"]
        trust_level = "trusted"

        [features]
        memories = true

        [hooks.state]
        """

    @Test func fullAccessGetsTheProfileButKeepsItsSandbox() {
        let (text, outcome) = CodexSandbox.adding(to: fullAccess, socket: socket)
        #expect(outcome == .added)
        #expect(!text.contains("default_permissions"))
        #expect(text.contains("[features]\nnetwork_proxy = true \(CodexSandbox.mark)\nmemories = true"))
        #expect(text.components(separatedBy: "[features]").count == 2, "one [features] table")
        #expect(text.contains("[permissions.front-desk]\nextends = \":workspace\""))
        #expect(text.contains("unix_sockets = { \"\(socket)\" = \"allow\" }"))
        #expect(text.hasPrefix("model = \"gpt-6\"\nsandbox_mode = \"danger-full-access\"\n"))
    }

    @Test func workspaceWriteMakesItTheDefaultBeforeTheFirstTable() {
        let config = "sandbox_mode = \"workspace-write\" # mine\n\n[tui]\ntheme = \"dark\"\n"
        let (text, outcome) = CodexSandbox.adding(to: config, socket: socket)
        #expect(outcome == .on)
        #expect(text.hasPrefix("default_permissions = \"front-desk\" \(CodexSandbox.mark)\nsandbox_mode"))
        #expect(text.contains("\(CodexSandbox.begin)\n[features]\nnetwork_proxy = true\n"))
    }

    @Test func removingGivesBackTheFileAsItWas() {
        for config in [fullAccess + "\n", "sandbox_mode = \"workspace-write\"\n\n[tui]\ntheme = \"dark\"\n", ""] {
            let (text, _) = CodexSandbox.adding(to: config, socket: socket)
            #expect(text != config)
            #expect(CodexSandbox.removing(from: text) == config)
        }
    }

    @Test func addingTwiceChangesNothingAndANewSocketReplacesTheOld() {
        let once = CodexSandbox.adding(to: fullAccess, socket: socket).text
        #expect(CodexSandbox.adding(to: once, socket: socket).text == once)
        let moved = CodexSandbox.adding(to: once, socket: "/tmp/other.sock").text
        #expect(moved.contains("/tmp/other.sock") && !moved.contains(socket))
        #expect(moved.components(separatedBy: CodexSandbox.begin).count == 2)
    }

    @Test func theUsersOwnChoicesAreLeftAlone() {
        let cases = [
            "[features]\nnetwork_proxy = false\n",
            "[features.network_proxy]\nenabled = true\n",
            "features.network_proxy = true\n",
            "[permissions.front-desk]\nextends = \":read-only\"\n",
        ]
        for config in cases {
            let (text, outcome) = CodexSandbox.adding(to: config, socket: socket)
            #expect(text == config)
            if case .skipped = outcome {} else { Issue.record("\(config) was changed") }
        }
        let own = "default_permissions = \"mine\"\nsandbox_mode = \"workspace-write\"\n"
        let (text, outcome) = CodexSandbox.adding(to: own, socket: socket)
        #expect(outcome == .added)
        #expect(text.hasPrefix(own))
    }

    @Test func aLinkedConfigIsEditedWhereItLives() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appending(path: "fd-codex-\(UUID().uuidString.prefix(8))")
        defer {
            do { try files.removeItem(at: root) } catch { Issue.record("Could not clean up: \(error)") }
        }
        let home = root.appending(path: "home")
        try files.createDirectory(at: home.appending(path: ".codex"), withIntermediateDirectories: true)
        let real = root.appending(path: "dotfiles-config.toml")
        try Data((fullAccess + "\n").utf8).write(to: real)
        try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: real.path)
        try files.createSymbolicLink(at: home.appending(path: ".codex/config.toml"), withDestinationURL: real)

        let config = CodexConfig(home: home)
        #expect(config.configure(socket: URL(filePath: socket), mcpCommand: nil).sandbox == .added)
        let link = try files.destinationOfSymbolicLink(atPath: home.appending(path: ".codex/config.toml").path)
        #expect(link == real.path)
        #expect(try String(contentsOf: real, encoding: .utf8).contains("[permissions.front-desk]"))
        #expect(try files.attributesOfItem(atPath: real.path)[.posixPermissions] as? Int == 0o600)
        #expect(config.remove().isEmpty)
        #expect(try String(contentsOf: real, encoding: .utf8) == fullAccess + "\n")
    }
}

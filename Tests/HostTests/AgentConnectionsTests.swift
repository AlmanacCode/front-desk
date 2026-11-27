// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
import Testing

@testable import Host

/// Each agent gets the skill in its own folder, and the record lists exactly what was written.
struct AgentConnectionsTests {
    @Test func eachAgentGetsItsOwnFolder() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appending(path: "cu-connect-\(UUID().uuidString.prefix(8))")
        defer {
            do { try files.removeItem(at: root) } catch { Issue.record("Could not clean up: \(error)") }
        }
        let home = root.appending(path: "home")
        let bundle = root.appending(path: "Front Desk.app")
        let support = root.appending(path: "support")
        for folder in [".claude", ".codex", ".gemini"] {
            try files.createDirectory(at: home.appending(path: folder), withIntermediateDirectories: true)
        }
        try files.createDirectory(at: support, withIntermediateDirectories: true)
        let skill = bundle.appending(path: "Contents/Resources/skill")
        try files.createDirectory(at: skill, withIntermediateDirectories: true)
        try Data("skill".utf8).write(to: skill.appending(path: "SKILL.md"))

        let native = "[mcp_servers.cua_repl]\ncommand = \"native-cua\"\n"
        try native.write(to: home.appending(path: ".codex/config.toml"), atomically: true, encoding: .utf8)

        var connections = AgentConnections(supportDirectory: support)
        connections.home = home
        connections.bundle = bundle
        let result = connections.connect()

        let folders = Dictionary(
            uniqueKeysWithValues: result.agents.map { ($0.name, $0.skill?.deletingLastPathComponent().path) })
        #expect(folders["Claude Code"] == home.appending(path: ".claude/skills/computer").path)
        #expect(folders["Codex"] == home.appending(path: ".agents/skills/computer").path)
        #expect(folders["Gemini"] == home.appending(path: ".gemini/skills/computer").path)
        for agent in result.agents {
            #expect(
                AgentConnections.skillFolder(for: agent.name, home: home)?.path
                    == agent.skill?.deletingLastPathComponent().path)
        }
        #expect(result.command?.path == home.appending(path: ".local/bin/computer").path)
        let written = WrittenFiles(file: support.appending(path: "written.json")).load()
        #expect(written.contains(home.appending(path: ".agents/skills/computer/SKILL.md").path))
        #expect(written.contains(home.appending(path: ".local/bin/computer").path))
        // Codex's sandbox profile, in a config setup created; not the default, since the user chose none.
        #expect(result.codexConfig?.path == home.appending(path: ".codex/config.toml").path)
        #expect(!result.codexSandboxOn)

        let config = try #require(result.codexConfig)
        let before = try String(contentsOf: config, encoding: .utf8)
        #expect(before.contains(native))
        #expect(!connections.connect().codexMCPOn)
        #expect(try String(contentsOf: config, encoding: .utf8) == before)

        connections.codexMCPEnabled = true
        #expect(connections.connect().codexMCPOn)
        let enabled = try String(contentsOf: config, encoding: .utf8)
        #expect(enabled.contains(native))
        #expect(enabled.contains("[mcp_servers.front_desk]"))
        #expect(enabled.contains("command = \"\(bundle.path)/Contents/Helpers/computer\""))
        #expect(WrittenFiles(file: support.appending(path: "written.json")).load().contains(config.path))
        #expect(connections.connect().codexMCPOn)
        #expect(try String(contentsOf: config, encoding: .utf8) == enabled)
        #expect(connections.setCodexMCP(enabled: false) == false)
        #expect(try String(contentsOf: config, encoding: .utf8) == before)

        #expect(connections.setCodexMCP(enabled: true) == true)
        #expect(CodexConfig(home: home).remove().isEmpty)
        #expect(try String(contentsOf: config, encoding: .utf8) == native)

        // A replacement placed by the user remains their command at the fixed path.
        let link = try #require(result.command)
        try files.removeItem(at: link)
        try Data("user command".utf8).write(to: link)
        #expect(connections.connect().command == nil)
        #expect(try String(contentsOf: link, encoding: .utf8) == "user command")
    }

    @Test func aUserOwnedRegistrationIsNeverReplaced() {
        for config in [
            "[mcp_servers.front_desk]\ncommand = 'custom'\n",
            "mcp_servers.'front_desk'.command = 'custom'\n",
            "[ mcp_servers ]\nfront_desk = {command = 'custom'}\n",
            "mcp_servers = {front_desk = {command = 'custom'}}\n",
        ] {
            #expect(CodexMCP.adding(to: config, command: "/other/computer") == nil)
            #expect(CodexMCP.removing(from: config) == config)
        }
    }

    @MainActor @Test func pathsInTheHomeFolderAreShownWithATilde() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        #expect(
            SettingsView.abbreviated(home.appending(path: ".gemini/skills/computer")) == "~/.gemini/skills/computer")
        #expect(SettingsView.abbreviated(URL(filePath: "/opt/homebrew/bin/computer")) == "/opt/homebrew/bin/computer")
    }
}

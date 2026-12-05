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
        for folder in [".claude", ".codex", ".gemini", ".cursor"] {
            try files.createDirectory(at: home.appending(path: folder), withIntermediateDirectories: true)
        }
        try files.createDirectory(at: support, withIntermediateDirectories: true)
        let skill = bundle.appending(path: "Contents/Resources/skill")
        try files.createDirectory(at: skill, withIntermediateDirectories: true)
        try Data("---\nname: computer\n---\nFront Desk latest\n".utf8).write(to: skill.appending(path: "SKILL.md"))

        // Pre-existing Front Desk skill outside written.json gets refreshed on connect.
        let preexisting = home.appending(path: ".cursor/skills/computer")
        try files.createDirectory(at: preexisting, withIntermediateDirectories: true)
        try Data("---\nname: computer\n---\nFront Desk older\n".utf8)
            .write(to: preexisting.appending(path: "SKILL.md"))

        let native = "[mcp_servers.cua_repl]\ncommand = \"native-cua\"\n"
        try native.write(to: home.appending(path: ".codex/config.toml"), atomically: true, encoding: .utf8)

        var connections = AgentConnections(supportDirectory: support)
        connections.home = home
        connections.brewBins = []
        connections.bundle = bundle
        let result = connections.connect()

        let folders = Dictionary(
            uniqueKeysWithValues: result.agents.map { ($0.name, $0.skill?.deletingLastPathComponent().path) })
        #expect(folders["Claude Code"] == home.appending(path: ".claude/skills/computer").path)
        #expect(folders["Codex"] == home.appending(path: ".agents/skills/computer").path)
        #expect(folders["Gemini"] == home.appending(path: ".gemini/skills/computer").path)
        #expect(folders["Cursor"] == home.appending(path: ".cursor/skills/computer").path)
        #expect(
            try String(contentsOf: preexisting.appending(path: "SKILL.md"), encoding: .utf8)
                .contains("Front Desk latest"))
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

    @Test func connectionRetryReportsActualFilesAndKeepsUserConfiguration() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appending(path: "fd-connect-\(UUID())")
        defer { try? files.removeItem(at: root) }
        let home = root.appending(path: "home")
        let bundle = root.appending(path: "Front Desk.app")
        let support = root.appending(path: "support")
        let source = bundle.appending(path: "Contents/Resources/skill")
        let target = bundle.appending(path: "Contents/Helpers/computer")
        let brewBin = root.appending(path: "brew/bin")
        for directory in [home, source, support, brewBin, target.deletingLastPathComponent()] {
            try files.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        try Data("skill".utf8).write(to: source.appending(path: "SKILL.md"))
        try Data().write(to: target)
        var connections = AgentConnections(supportDirectory: support)
        connections.bundle = bundle
        connections.home = home
        connections.brewBins = [brewBin]
        #expect(connections.connect().agents.isEmpty)
        let local = home.appending(path: ".local/bin/computer")
        #expect(local.resolvingSymlinksInPath() == target.resolvingSymlinksInPath())

        let brew = brewBin.appending(path: "computer")
        try files.createSymbolicLink(at: brew, withDestinationURL: target)
        let skills = home.appending(path: ".claude/skills")
        let configDir = home.appending(path: ".codex")
        for directory in [skills.deletingLastPathComponent(), configDir] {
            try files.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        try Data("keep".utf8).write(to: skills)
        let config = configDir.appending(path: "config.toml")
        let malformed = CodexSandbox.begin + "\nuser_setting = true\n"
        try malformed.write(to: config, atomically: true, encoding: .utf8)
        let failed = connections.connect()
        #expect(failed.command == brew)
        #expect(!files.fileExists(atPath: local.path))
        #expect(failed.agents.count == 2)
        #expect(failed.agents.allSatisfy { !$0.connected && $0.issue != nil })
        #expect(try String(contentsOf: config, encoding: .utf8) == malformed)
        #expect(CodexConfig(home: home).remove() == [config.path])

        try files.removeItem(at: skills)
        try Data("sandbox_mode = \"workspace-write\"\n".utf8).write(to: config)
        let repaired = connections.connect()
        #expect(repaired.agents.allSatisfy { $0.connected })
        #expect(repaired.codexSandboxOn)
        #expect(connections.connect() == repaired)
        #expect(CodexConfig(home: home).remove().isEmpty)
        #expect(CodexConfig(home: home).remove().isEmpty)
    }

    @Test func aSymlinkedConfigKeepsItsLinkAndReportsUnwritableOrConflictingTargets() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appending(path: "fd-config-\(UUID())")
        let home = root.appending(path: "home")
        let parents = root.appending(path: "dotfiles")
        let target = parents.appending(path: "shared.toml")
        let link = home.appending(path: ".codex/config.toml")
        defer {
            try? files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: parents.path)
            try? files.removeItem(at: root)
        }
        try files.createDirectory(at: parents, withIntermediateDirectories: true)
        try files.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        try files.createSymbolicLink(at: link, withDestinationURL: target)
        let socket = root.appending(path: "host.sock")
        let config = CodexConfig(home: home)
        let userProfile = "[permissions.front-desk]\nextends = \":workspace\"\n"
        try userProfile.write(to: target, atomically: true, encoding: .utf8)
        if case .skipped = config.configure(socket: socket, mcpCommand: nil).sandbox {
            #expect(try String(contentsOf: target, encoding: .utf8) == userProfile)
        } else {
            Issue.record("The user's profile was not recognized")
        }

        let native = "sandbox_mode = \"workspace-write\"\n"
        try native.write(to: target, atomically: true, encoding: .utf8)
        try files.setAttributes([.posixPermissions: 0o500], ofItemAtPath: parents.path)
        #expect(config.configure(socket: socket, mcpCommand: nil).sandbox == nil)
        #expect(try String(contentsOf: target, encoding: .utf8) == native)
        try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: parents.path)
        #expect(config.configure(socket: socket, mcpCommand: nil).sandbox == .on)
        #expect(try files.destinationOfSymbolicLink(atPath: link.path) == target.path)
        #expect(CodexConfig(home: home).remove().isEmpty)
        #expect(try String(contentsOf: target, encoding: .utf8) == native)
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

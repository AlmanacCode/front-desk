// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import Foundation
import Wire

/// Connects detected agents from the Ready screen or an explicit retry. Only recorded files
/// and marked configuration are owned by Front Desk.
struct AgentConnections: Sendable {
    struct Agent: Sendable, Equatable, Identifiable {
        let name: String
        /// Where its skill is, or nil when its folder could not be written.
        let skill: URL?
        var issue: String? = nil
        var id: String { name }
        var connected: Bool { skill != nil && issue == nil }
    }

    struct Result: Sendable, Equatable {
        let agents: [Agent]
        /// Where `computer` is on the user's PATH.
        let command: URL?
        /// Codex's config, when setup added the sandbox profile to it; nil when Codex is not here
        /// or nothing was written.
        var codexConfig: URL? = nil
        /// Whether that profile is Codex's default sandbox.
        var codexSandboxOn = false
        var codexMCPOn = false
    }

    /// An agent, found by its home folder, and where it looks for skills.
    private struct Kind {
        let name: String
        let homes: [String]
        let skills: String
    }

    private static let kinds = [
        Kind(name: "Claude Code", homes: [".claude"], skills: ".claude/skills"),
        Kind(name: "Codex", homes: [".codex", ".agents"], skills: ".agents/skills"),
        Kind(name: "Gemini", homes: [".gemini"], skills: ".gemini/skills"),
        Kind(name: "Cursor", homes: [".cursor"], skills: ".cursor/skills"),
    ]

    /// Where an agent's skill folder is, under the home folder: "~/.agents/skills/computer" for Codex.
    static func skillFolder(for agent: String, home: URL) -> URL? {
        kinds.first { $0.name == agent }.map {
            home.appending(path: $0.skills, directoryHint: .isDirectory).appending(
                path: "computer", directoryHint: .isDirectory)
        }
    }

    let supportDirectory: URL
    var home = FileManager.default.homeDirectoryForCurrentUser
    var bundle = Bundle.main.bundleURL
    var brewBins = [URL(filePath: "/opt/homebrew/bin"), URL(filePath: "/usr/local/bin")]

    private var record: WrittenFiles { WrittenFiles(file: supportDirectory.appending(path: "written.json")) }

    var codexMCPEnabled = false

    static func codexConfigPath(in home: URL) -> String {
        home.appending(path: ".codex/config.toml").path(percentEncoded: false)
    }

    private var commandPath: String {
        bundle.appending(path: "Contents/Helpers/computer").path(percentEncoded: false)
    }

    func setCodexMCP(enabled: Bool) -> Bool? {
        var written = record.load()
        let on = CodexConfig(home: home).setMCP(command: enabled ? commandPath : nil)
        if let on {
            recordCodexMCP(on, in: &written)
            record.save(written)
        }
        return on
    }

    func connect() -> Result {
        var written = record.load()
        var agents: [Agent] = []
        for kind in Self.kinds where kind.homes.contains(where: { exists(home.appending(path: $0)) }) {
            let skill = installSkill(into: home.appending(path: kind.skills), &written)
            let file = home.appending(path: kind.skills).appending(path: "computer/SKILL.md")
            agents.append(Agent(name: kind.name, skill: skill, issue: skill == nil ? "Check \(file.path)." : nil))
        }
        let command: URL?
        do {
            command = try CommandLink(home: home, brewBins: brewBins)
                .install(target: URL(filePath: commandPath), written: &written)
        } catch {
            command = nil
            Log.setup.error("Could not install the command link: \(error, privacy: .private)")
        }
        var result = Result(agents: agents, command: command)
        if let codex = agents.firstIndex(where: { $0.name == "Codex" && $0.connected }) {
            let config = CodexConfig(home: home)
            let configured = config.configure(
                socket: HostPaths.socket(in: supportDirectory), mcpCommand: codexMCPEnabled ? commandPath : nil)
            switch configured.sandbox {
            case .on:
                result.codexConfig = config.file
                result.codexSandboxOn = true
            case .added: result.codexConfig = config.file
            case .skipped(let reason): agents[codex].issue = reason + " (" + config.file.path + ")."
            case nil: agents[codex].issue = "Check \(config.file.path)."
            }
            if codexMCPEnabled, !configured.mcp, agents[codex].issue == nil {
                agents[codex].issue = "Check the Front Desk server in \(config.file.path)."
            }
            if configured.sandbox != nil { recordCodexMCP(configured.mcp, in: &written) }
            result.codexMCPOn = configured.mcp
        }
        if command == nil {
            for index in agents.indices where agents[index].connected {
                agents[index].issue = "Check the computer command with computer doctor."
            }
        }
        result = Result(
            agents: agents, command: command, codexConfig: result.codexConfig,
            codexSandboxOn: result.codexSandboxOn, codexMCPOn: result.codexMCPOn)
        record.save(written)
        return result
    }

    private func recordCodexMCP(_ on: Bool, in written: inout Set<String>) {
        let path = Self.codexConfigPath(in: home)
        if on { written.insert(path) } else { written.remove(path) }
    }

    /// `<skills>/computer/SKILL.md`, copied from the app and refreshed when the app's copy changes.
    /// A copy, not a link: some agents skip linked folders when they list their skills.
    private func installSkill(into skills: URL, _ written: inout Set<String>) -> URL? {
        let source = bundle.appending(path: "Contents/Resources/skill/SKILL.md")
        let folder = skills.appending(path: "computer", directoryHint: .isDirectory)
        let file = folder.appending(path: "SKILL.md")
        do {
            let text = try Data(contentsOf: source)
            if exists(folder), !written.contains(folder.path(percentEncoded: false)) {
                let existing: Data?
                do {
                    existing = try Data(contentsOf: file)
                } catch {
                    existing = nil
                }
                if existing == text {
                    written.insert(file.path(percentEncoded: false))
                    return file
                }
                guard let existing, Self.isFrontDeskSkill(existing) else { return nil }
            }
            if !exists(folder) { try create(folder, &written) }
            if (try? Data(contentsOf: file)) != text {
                try text.write(to: file, options: .atomic)
            }
            guard try Data(contentsOf: file) == text else { return nil }
            written.insert(file.path(percentEncoded: false))
            return file
        } catch {
            let path = skills.path(percentEncoded: false)
            Log.setup.error("Could not give \(path, privacy: .public) the skill: \(error, privacy: .public)")
            return nil
        }
    }

    /// Whether an existing `SKILL.md` was written by Front Desk, so an update can refresh it
    /// safely without touching an unrelated user skill that happens to share the folder name.
    private static func isFrontDeskSkill(_ data: Data) -> Bool {
        guard let content = String(data: data, encoding: .utf8) else { return false }
        return content.contains("name: computer") && content.contains("Front Desk")
    }

    /// Creates `folder` and any missing parents, recording each one it created.
    private func create(_ folder: URL, _ written: inout Set<String>) throws {
        var missing: [URL] = []
        var next = folder
        while !exists(next), next.path(percentEncoded: false) != "/" {
            missing.append(next)
            next = next.deletingLastPathComponent()
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for created in missing { written.insert(created.path(percentEncoded: false)) }
    }

    private func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path(percentEncoded: false))
    }
}

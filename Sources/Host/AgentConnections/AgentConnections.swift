// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import Foundation
import Wire

/// Connects the agents on this Mac: the `computer` skill in each agent's own skill folder, and the
/// `computer` command on the user's PATH. Silent and repeated at every launch, so a newly
/// installed agent is connected and an app update refreshes the skill. Every file and folder it
/// creates is recorded, so removing Front Desk can take each one away again. It writes only its
/// own files and marked sections in Codex's config, which removing takes out.
struct AgentConnections: Sendable {
    struct Agent: Sendable, Equatable, Identifiable {
        let name: String
        /// Where its skill is, or nil when its folder could not be written.
        let skill: URL?
        var id: String { name }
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
            agents.append(Agent(name: kind.name, skill: skill))
        }
        let command = linkCommand(&written)
        var result = Result(agents: agents, command: command)
        if agents.contains(where: { $0.name == "Codex" }) {
            let config = CodexConfig(home: home)
            let configured = config.configure(
                socket: HostPaths.socket(in: supportDirectory), mcpCommand: codexMCPEnabled ? commandPath : nil)
            switch configured.sandbox {
            case .on:
                result.codexConfig = config.file
                result.codexSandboxOn = true
            case .added: result.codexConfig = config.file
            case .skipped, nil: break
            }
            result.codexMCPOn = configured.mcp
            if configured.sandbox != nil { recordCodexMCP(configured.mcp, in: &written) }
        }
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
                // Another copy of Front Desk (a development build, say) put it there.
                return exists(file) ? file : nil
            }
            if !exists(folder) { try create(folder, &written) }
            if (try? Data(contentsOf: file)) != text {
                try text.write(to: file, options: .atomic)
            }
            written.insert(file.path(percentEncoded: false))
            return file
        } catch {
            let path = skills.path(percentEncoded: false)
            Log.setup.error("Could not give \(path, privacy: .public) the skill: \(error, privacy: .public)")
            return nil
        }
    }

    /// Installs at a fixed location without running the user's shell startup files.
    private func linkCommand(_ written: inout Set<String>) -> URL? {
        let target = commandPath
        let folder = home.appending(path: ".local/bin", directoryHint: .isDirectory)
        let link = folder.appending(path: "computer")
        let linkPath = link.path(percentEncoded: false)
        do {
            if let existing = try? FileManager.default.destinationOfSymbolicLink(atPath: linkPath) {
                if existing == target {
                    written.insert(linkPath)
                    return link
                }
                return nil
            }
            if !exists(folder) { try create(folder, &written) }
            try FileManager.default.createSymbolicLink(atPath: linkPath, withDestinationPath: target)
            written.insert(linkPath)
            return link
        } catch {
            Log.setup.error("Could not link the command into the user's bin folder: \(error, privacy: .private)")
            return nil
        }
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

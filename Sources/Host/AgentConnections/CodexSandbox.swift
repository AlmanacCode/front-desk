// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import Foundation

/// Lets `computer` run inside Codex's `workspace-write` sandbox, which blocks unix sockets. Setup
/// adds a permission profile to Codex's `config.toml` that extends the workspace sandbox with the
/// host's socket and nothing else: Codex's network proxy is on with no allowed domains, so the
/// internet stays blocked.
///
/// The edit is additive and marked. One block at the end holds the profile; at most two marked
/// lines go where TOML needs them (`default_permissions` before the first table, `network_proxy`
/// inside an existing `[features]` table). Removing takes away exactly those lines. Nothing else in
/// the file is rewritten.
///
/// The profile becomes Codex's default only when the user chose `sandbox_mode = "workspace-write"`:
/// it is that sandbox plus the socket. `default_permissions` overrides `sandbox_mode`, so for
/// `danger-full-access` (where `computer` already works) or `read-only` it would change what the
/// user chose; there the profile is only added, and `codex -c default_permissions='"front-desk"'`
/// picks it. Codex's `-s` flag ignores permission profiles.
enum CodexSandbox {
    static let profile = "front-desk"
    static let begin = "# >>> Front Desk: lets the `computer` command reach Front Desk from Codex's sandbox >>>"
    static let end = "# <<< Front Desk <<<"
    /// Ends each single line setup writes outside the block.
    static let mark = "# added by Front Desk"

    enum Outcome: Sendable, Equatable {
        /// The profile is Codex's default.
        case on
        /// The profile is there for `-c default_permissions`; the user's own sandbox choice stands.
        case added
        /// Nothing was written, for this reason (logged, not shown).
        case skipped(String)
    }

    /// The file with the profile added for `socket`, and what that means. The text comes back
    /// unchanged when it is already right.
    static func adding(to text: String, socket: String) -> (text: String, outcome: Outcome) {
        guard validMarkers(in: text) else {
            return (text, .skipped("config.toml has an incomplete Front Desk block"))
        }
        let clean = removing(from: text)
        var lines = clean.isEmpty ? [] : clean.components(separatedBy: "\n")
        let firstTable = lines.firstIndex { isTableHeader($0) } ?? lines.endIndex
        let topLevel = lines[..<firstTable]
        if lines.contains(where: {
            isHeader($0, "permissions.\(profile)") || isHeader($0, "permissions.\"\(profile)\"")
        }) {
            return (text, .skipped("config.toml already defines a \(profile) profile"))
        }
        if lines.contains(where: { isHeader($0, "features.network_proxy") }) {
            return (text, .skipped("config.toml configures Codex's network proxy itself"))
        }
        if topLevel.contains(where: { key($0)?.hasPrefix("features") == true }) {
            return (text, .skipped("config.toml sets features at the top level"))
        }
        let features = lines.firstIndex { isHeader($0, "features") }
        var proxyNeeded = true
        if let features {
            let next = lines[(features + 1)...].firstIndex { isTableHeader($0) } ?? lines.endIndex
            if let proxy = lines[(features + 1)..<next].first(where: { key($0) == "network_proxy" }) {
                guard value(proxy) == "true" else {
                    return (text, .skipped("config.toml turns Codex's network proxy off"))
                }
                proxyNeeded = false
            }
        }
        let on =
            topLevel.contains { key($0) == "sandbox_mode" && value($0) == "\"workspace-write\"" }
            && !topLevel.contains { key($0) == "default_permissions" }

        var block = ["", begin]
        if proxyNeeded && features == nil { block += ["[features]", "network_proxy = true", ""] }
        block += [
            "[permissions.\(profile)]",
            "extends = \":workspace\"",
            "",
            "[permissions.\(profile).network]",
            "enabled = true",
            "unix_sockets = { \(quoted(socket)) = \"allow\" }",
            end,
        ]
        while lines.last == "" { lines.removeLast() }
        lines += block
        if proxyNeeded, let features { lines.insert("network_proxy = true \(mark)", at: features + 1) }
        if on { lines.insert("default_permissions = \"\(profile)\" \(mark)", at: 0) }
        let added = lines.joined(separator: "\n") + "\n"
        return (added == text ? text : added, on ? .on : .added)
    }

    static func validMarkers(in text: String, start: String = begin, finish: String = end) -> Bool {
        let lines = text.components(separatedBy: .newlines)
        let markers = lines.filter { $0 == start || $0 == finish }
        return markers.isEmpty || markers == [start, finish]
    }

    /// The file without anything setup added.
    static func removing(from text: String) -> String {
        guard validMarkers(in: text) else { return text }
        var kept: [String] = []
        var inBlock = false
        for line in text.components(separatedBy: "\n") {
            if line == begin {
                inBlock = true
                while kept.last == "" { kept.removeLast() }
                continue
            }
            if inBlock {
                if line == end { inBlock = false }
                continue
            }
            if line.hasSuffix(" \(mark)") { continue }
            kept.append(line)
        }
        return kept.joined(separator: "\n")
    }

    // A small reading of TOML lines: enough to find tables and top-level keys, never to rewrite.

    private static func isTableHeader(_ line: String) -> Bool {
        line.trimmingCharacters(in: .whitespaces).hasPrefix("[")
    }

    private static func isHeader(_ line: String, _ name: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("[\(name)]") else { return false }
        let rest = trimmed.dropFirst(name.count + 2).trimmingCharacters(in: .whitespaces)
        return rest.isEmpty || rest.hasPrefix("#")
    }

    /// The key of a `key = value` line, without quotes; nil for anything else.
    private static func key(_ line: String) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard !trimmed.hasPrefix("#"), !trimmed.hasPrefix("["), let equals = trimmed.firstIndex(of: "=") else {
            return nil
        }
        return trimmed[..<equals].trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "\"", with: "")
    }

    /// The value of a `key = value` line, without a trailing comment.
    private static func value(_ line: String) -> String? {
        guard let equals = line.firstIndex(of: "=") else { return nil }
        var value = line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces)
        if !value.hasPrefix("\""), let hash = value.firstIndex(of: "#") {
            value = value[..<hash].trimmingCharacters(in: .whitespaces)
        } else if value.hasPrefix("\""), let close = value.dropFirst().firstIndex(of: "\"") {
            value = String(value[...close])
        }
        return value
    }

    /// A TOML basic string.
    static func quoted(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }
}

/// Reads and writes Front Desk's marked sections in Codex's config, keeping the file's permissions.
struct CodexConfig: Sendable {
    private let requested: URL

    // A config linked from a dotfiles folder is edited where it lives. Resolve it again
    // when the user retries so a previously missing target can become readable.
    var file: URL { requested.resolvingSymlinksInPath() }

    init(home: URL) {
        requested = home.appending(path: ".codex/config.toml")
    }

    /// Configure both marked sections with one write.
    func configure(socket: URL, mcpCommand: String?) -> (sandbox: CodexSandbox.Outcome?, mcp: Bool) {
        guard FileManager.default.fileExists(atPath: file.deletingLastPathComponent().path) else { return (nil, false) }
        do {
            let text = try read()
            guard CodexSandbox.validMarkers(in: text), CodexMCP.validMarkers(in: text) else {
                return (.skipped("config.toml has an incomplete Front Desk block"), false)
            }
            let clean = CodexMCP.removing(from: text)
            let (profile, outcome) = CodexSandbox.adding(to: clean, socket: socket.path(percentEncoded: false))
            if case .skipped = outcome { return (outcome, false) }
            let mcp = mcpCommand.flatMap { CodexMCP.adding(to: profile, command: $0) }
            let updated = mcp ?? profile
            if updated != text { try write(updated) }
            guard try read() == updated else { return (nil, false) }
            return (outcome, mcp != nil)
        } catch {
            Log.setup.error("Could not update Codex's config: \(error, privacy: .public)")
            return (nil, false)
        }
    }

    /// Adds or removes only the marked MCP registration when the setting changes.
    func setMCP(command: String?) -> Bool? {
        guard FileManager.default.fileExists(atPath: file.deletingLastPathComponent().path) else { return nil }
        do {
            let text = try read()
            guard CodexMCP.validMarkers(in: text) else { return nil }
            let clean = CodexMCP.removing(from: text)
            let updated: String
            if let command {
                guard let added = CodexMCP.adding(to: clean, command: command) else { return false }
                updated = added
            } else {
                updated = clean
            }
            if updated != text { try write(updated) }
            return command != nil
        } catch {
            Log.setup.error("Could not update Codex's Front Desk connection: \(error, privacy: .public)")
            return nil
        }
    }

    /// Takes away what `add` wrote. Returns the file's path when that failed.
    func remove() -> [String] {
        do {
            let text = try read()
            guard CodexSandbox.validMarkers(in: text), CodexMCP.validMarkers(in: text) else { return [file.path] }
            let removed = CodexSandbox.removing(from: CodexMCP.removing(from: text))
            if removed != text { try write(removed) }
            return []
        } catch {
            Log.setup.error("Could not take the profile out of Codex's config: \(error, privacy: .public)")
            return [file.path(percentEncoded: false)]
        }
    }

    /// Replaces the file in one step, with the permissions it had: Codex keeps it private (0600),
    /// and an atomic write would otherwise leave it readable by everyone.
    private func write(_ text: String) throws {
        let path = file.path(percentEncoded: false)
        let attributes = try? FileManager.default.attributesOfItem(atPath: path)
        guard attributes?[.type] as? FileAttributeType != .typeSymbolicLink else {
            throw CocoaError(.fileWriteNoPermission)
        }
        let permissions = attributes?[.posixPermissions]
        try text.write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: permissions ?? 0o600], ofItemAtPath: path)
    }

    private func read() throws -> String {
        do {
            return try String(contentsOf: file, encoding: .utf8)
        } catch CocoaError.fileReadNoSuchFile {
            return ""
        }
    }
}

// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation

/// Owns one marked section of Codex's config. Other servers and settings belong to Codex or the user.
enum CodexMCP {
    private static let begin = "# >>> Front Desk MCP >>>"
    private static let end = "# <<< Front Desk MCP <<<"

    static func adding(to clean: String, command: String) -> String? {
        let lines = clean.components(separatedBy: .newlines)
        // Avoid duplicate tables including quoted keys, dotted assignments and inline tables.
        let server = #"(?:"front_desk"|'front_desk'|front_desk)"#
        let servers = #"(?:"mcp_servers"|'mcp_servers'|mcp_servers)"#
        let dotted = #"\s*\.\s*"#
        let prefix = "^\\s*(?:\\[\\[?\\s*)?"
        let registration = prefix + servers + dotted + server + #"(?=\s*[.\]=])"#
        let inline = "^\\s*" + servers + #"\s*="#
        let serversTable = "^\\s*\\[\\s*" + servers + #"\s*\]"#
        let localKey = "^\\s*" + server + #"(?=\s*[.=])"#
        var inServers = false
        for line in lines {
            if line.range(of: registration, options: .regularExpression) != nil
                || line.range(of: inline, options: .regularExpression) != nil
                || (inServers && line.range(of: localKey, options: .regularExpression) != nil)
            {
                return nil
            }
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("[") {
                inServers = line.range(of: serversTable, options: .regularExpression) != nil
            }
        }
        let separator = clean.isEmpty || clean.hasSuffix("\n") ? "" : "\n"
        return clean + separator
            + [
                begin, "[mcp_servers.front_desk]", "command = \(CodexSandbox.quoted(command))",
                #"args = ["mcp"]"#, end, "",
            ].joined(separator: "\n")
    }

    static func validMarkers(in text: String) -> Bool {
        CodexSandbox.validMarkers(in: text, start: begin, finish: end)
    }

    static func removing(from text: String) -> String {
        guard validMarkers(in: text) else { return text }
        guard
            let start = text.range(of: begin + "\n", options: .anchored)
                ?? text.range(of: "\n" + begin + "\n").map({ text.index(after: $0.lowerBound)..<$0.upperBound }),
            let finish = text.range(of: "\n" + end + "\n", range: start.upperBound..<text.endIndex)
        else { return text }
        return String(text[..<start.lowerBound]) + String(text[finish.upperBound...])
    }
}

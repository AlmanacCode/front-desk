// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

/// The agent shell running a command, from its environment. Only waits depend on it; a wrong
/// answer changes a time limit, never what an agent may do, so the host takes the CLI's word.
public enum AgentShell: String, Sendable, Equatable, Codable {
    case codex
    case claudeCode = "claude_code"
    case antigravity
    case other

    public init(environment: [String: String]) {
        if Self.present("CODEX_THREAD_ID", in: environment) {
            self = .codex
        } else if Self.present("ANTIGRAVITY_AGENT", in: environment)
            || Self.present("ANTIGRAVITY_CONVERSATION_ID", in: environment)
        {
            self = .antigravity
        } else if Self.present("CLAUDE_CODE_SESSION_ID", in: environment)
            || Self.present("CLAUDECODE", in: environment)
            || Self.present("CLAUDE_AGENT_SDK_VERSION", in: environment)
        {
            self = .claudeCode
        } else {
            self = .other
        }
    }

    private static func present(_ key: String, in environment: [String: String]) -> Bool {
        guard let value = environment[key] else { return false }
        return !value.isEmpty
    }
}

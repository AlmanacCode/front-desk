// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

/// The agent shell running a command, from its environment. Only waits depend on it; a wrong
/// answer changes a time limit, never what an agent may do, so the host takes the CLI's word.
public enum AgentShell: String, Sendable, Equatable, Codable {
    case codex
    case claudeCode = "claude_code"
    case other

    public init(environment: [String: String]) {
        if environment["CODEX_THREAD_ID"] != nil {
            self = .codex
        } else if environment["CLAUDE_CODE_SESSION_ID"] != nil {
            self = .claudeCode
        } else {
            self = .other
        }
    }
}

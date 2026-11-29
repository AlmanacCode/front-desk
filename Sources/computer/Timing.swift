// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Wire

/// Every duration the CLI waits for, each with its reason.
enum Timing {
    /// The whole call, from start to printed answer, must end before the agent's shell gives up
    /// on it, or the agent sees nothing at all.
    static func callBudget(for shell: AgentShell) -> Duration {
        switch shell {
        // Codex's shell yields a command at 10 s and then needs an extra poll; leave margin.
        case .codex: .milliseconds(9_500)
        // Claude Code's Bash tool times out at 120 s by default.
        case .claudeCode: .seconds(110)
        // An unknown shell may impose a short command deadline.
        case .other: .milliseconds(9_500)
        }
    }

    static let mcpIdleConnectionMilliseconds: Int32 = 60_000
    /// `wait --for 30m` sets its own budget: the agent runs it where its shell allows that long
    /// (Claude Code's background commands), and is told when it returns.
    static func waitBudget(_ lines: [BatchLine]) -> Duration? {
        guard lines.count == 1, case .wait(_, let seconds?) = lines[0].command else { return nil }
        return .seconds(seconds)
    }

    static let mcpDefaultMilliseconds = 30_000
    static let mcpMaximumMilliseconds = 55_000

    /// The wait before the next attempt to connect while Front Desk starts: short at first,
    /// because a host that is already starting answers soon, then longer while a cold launch loads.
    /// The last value repeats until the call's deadline.
    static func connectRetryDelay(afterAttempt attempt: Int) -> Duration {
        connectRetryDelays[min(attempt, connectRetryDelays.count - 1)]
    }

    private static let connectRetryDelays: [Duration] = [
        .milliseconds(50), .milliseconds(100), .milliseconds(200), .milliseconds(400), .milliseconds(800),
    ]
}

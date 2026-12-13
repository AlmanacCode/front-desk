// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
import Wire

/// Every duration the CLI waits for, each with its reason.
enum Timing {
    /// The whole call, from start to printed answer, must end before the agent's shell gives up
    /// on it, or the agent sees nothing at all.
    static func callBudget(for shell: AgentShell) -> Duration {
        switch shell {
        // Codex's shell yields a command at 10 s and then needs an extra poll; leave margin.
        case .codex: .milliseconds(9_500)
        // Claude Code and Antigravity allow long-running commands (120 s+ / backgrounded).
        case .claudeCode, .antigravity: .seconds(110)
        // An unknown shell may impose a short command deadline.
        case .other: .milliseconds(9_500)
        }
    }

    /// 1 s: the host is asked to finish this much before the CLI stops waiting for it, so the host's
    /// answer (what ran, the state after it) arrives before the CLI gives up. The CLI's own read
    /// timeout is the shell's limit; with the same deadline on both sides, a call that used all of
    /// it was cut off on the way back and the agent heard only "stopped answering" after an input
    /// that had landed.
    static let replyGrace: Duration = .seconds(1)

    static let updateWait: Duration = .seconds(8)
    // This starts at installation, after Sparkle's download and preparation.
    static let abandonedUpdate: Duration = .seconds(600)

    /// `wait --for 30m` sets its own budget: the agent runs it where its shell allows that long
    /// (Claude Code's background commands), and is told when it returns.
    static func waitBudget(_ lines: [BatchLine]) -> Duration? {
        guard lines.count == 1, case .wait(_, let seconds?) = lines[0].command else { return nil }
        return .seconds(seconds)
    }

    /// Multi-step browser transactions, parallel multi-tab fan-outs, and saved skills routinely
    /// navigate and wait longer than 9.5 s (and may specify explicit `timeoutMs` values). Never
    /// starve an explicit wait with a shorter CLI socket deadline; cap at 110 s.
    static func browserBudget(for action: BrowserAction, shell: AgentShell) -> Duration {
        let base = callBudget(for: shell)
        let cap: Duration = .seconds(110)
        switch action {
        case .transaction(_, _, let url, _, _, let stepsJSON):
            let explicitMs = transactionWaitMs(fromJSON: stepsJSON)
            let headroomMs = (url != nil ? 12_000 : 6_000) + 2_000
            let neededMs = explicitMs > 0 || url != nil ? max(25_000, explicitMs + headroomMs) : 0
            guard neededMs > 0 else { return base }
            return min(cap, max(base, .milliseconds(neededMs)))
        case .parallel(_, let tasksJSON):
            let neededMs = max(30_000, parallelWaitMs(fromJSON: tasksJSON) + 12_000)
            return min(cap, max(base, .milliseconds(neededMs)))
        case .skill(let op, _, _) where op.lowercased() == "run":
            return min(cap, max(base, .seconds(30)))
        default:
            return base
        }
    }

    static func browserBatchBudget(for steps: [BrowserBatchStep], shell: AgentShell) -> Duration {
        let base = callBudget(for: shell)
        let cap: Duration = .seconds(110)
        var best = base
        for step in steps {
            if case .browser(let action) = step {
                best = max(best, browserBudget(for: action, shell: shell))
            }
        }
        return min(cap, best)
    }

    private static func transactionWaitMs(fromJSON json: String) -> Int {
        let decoded: JSONValue
        do {
            decoded = try WireCoding.decode(JSONValue.self, from: Data(json.utf8))
        } catch {
            return 0
        }
        guard case .array(let steps) = decoded else { return 0 }
        return stepsWaitMs(steps)
    }

    private static func parallelWaitMs(fromJSON json: String) -> Int {
        let decoded: JSONValue
        do {
            decoded = try WireCoding.decode(JSONValue.self, from: Data(json.utf8))
        } catch {
            return 0
        }
        guard case .array(let tasks) = decoded else { return 0 }
        var longest = 0
        for task in tasks {
            guard case .object(let obj) = task else { continue }
            var total = 0
            if let ms = obj["timeoutMs"]?.numberValue, ms > 0 {
                total += Int(ms)
            }
            if case .array(let steps) = obj["steps"] {
                total += stepsWaitMs(steps)
            }
            longest = max(longest, total)
        }
        return longest
    }

    private static func stepsWaitMs(_ steps: [JSONValue]) -> Int {
        var total = 0
        for step in steps {
            guard case .object(let obj) = step else { continue }
            if let ms = obj["timeoutMs"]?.numberValue, ms > 0 {
                total += Int(ms)
            } else if let op = (obj["op"]?.stringValue ?? obj["action"]?.stringValue)?.lowercased(),
                op == "waitfor" || op == "wait"
            {
                total += 6_000
            }
        }
        return total
    }

    static let mcpCleanup: Duration = .seconds(2)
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

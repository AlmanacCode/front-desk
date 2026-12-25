// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Wire

/// How a piece of code ended when it did not end by itself: the runner had to be ended, or could not
/// start. Each one costs the session its JavaScript variables.
public enum ScriptReset: Sendable, Equatable {
    /// JavaScript ran past the call's deadline without calling `computer`.
    case timeLimit(seconds: Int)
    case memory
    /// The user pressed Stop and the code kept running for a second after it.
    case stopped
    /// The agent's shell gave up on the call and the code kept running for a second after it.
    case cutOff
    /// The runner ended without finishing, or broke the exchange.
    case crashed
    /// Not the code's doing; reported on the session's next call.
    case restarted
    case idle
    /// `computer js --reset`.
    case forgotten

    /// The line that starts the session's next `js` output.
    public var note: String? {
        let reason: String
        switch self {
        case .timeLimit: reason = "your code ran past the time limit without calling computer"
        case .memory: reason = "your code used more than 1 GB of memory"
        case .stopped: reason = "you were stopped while your code kept running"
        case .cutOff: reason = "your last call was cut off while your code kept running"
        case .crashed: reason = "code mode stopped unexpectedly"
        case .restarted: reason = "\(Product.name) restarted"
        case .idle: reason = "this conversation was idle for 30 minutes"
        case .forgotten: return nil
        }
        return "Your JavaScript variables were reset because \(reason)."
    }
}

/// Code mode's own Problems. The sentences say whether anything ran, as every detail does; `ran` is
/// whether any action ran before the code stopped, which the output then lists.
enum ScriptError {
    static func thrown(_ description: String, line: Int?, ran: Bool) -> Problem {
        let place = line.map { " (line \($0))" } ?? String()
        return Problem(
            .scriptError,
            detail: ran
                ? "Your code threw \(description)\(place). The actions before it ran; they are listed above. Fix the "
                    + "code and run the rest."
                : "Your code threw \(description)\(place), so it stopped; no action ran before it. Fix the code and "
                    + "run it again.",
            effect: ran ? .partial : .none)
    }

    static func syntax(_ message: String, line: Int?) -> Problem {
        Problem(
            .scriptError,
            detail:
                "Your code has a syntax error\(line.map { " at line \($0)" } ?? String()): \(message), so nothing ran. "
                + "Fix the code and run it again.")
    }

    static func unsettled(ran: Bool) -> Problem {
        Problem(
            .scriptError,
            detail: "Your code awaited a promise that nothing can settle, so it stopped there. Calls are "
                + "synchronous and there are no timers, so remove that await. "
                + (ran ? "The actions before it ran; they are listed above." : "No action ran before it."),
            effect: ran ? .partial : .none)
    }

    /// Before an action (or a read) that would start too close to the shell's time limit.
    static func deadlineReached(shell: AgentShell, before what: String) -> Problem {
        Problem(
            .deadlineReached,
            detail: "This shell allows about \(CallError.seconds(shell)) seconds per command, so your code stopped "
                + "before \(what). The state above is current and your variables are kept; run the rest of your code.",
            effect: .partial)
    }

    /// Why the runner was ended mid-code, as the Problem the call fails with.
    static func ended(_ reset: ScriptReset, ran: Bool) -> Problem {
        let listed = ran ? "The actions that ran are listed above." : "No action ran."
        let effect: Problem.Effect = ran ? .partial : .none
        switch reset {
        case .timeLimit(let seconds):
            return Problem(
                .scriptReset,
                detail: "Your code ran for \(seconds) seconds without calling computer, so it was ended and your "
                    + "JavaScript variables were reset. Look for a loop that never ends; "
                    + (ran ? "the actions that ran are listed above." : "no action ran."),
                effect: effect)
        case .memory:
            return Problem(
                .scriptReset,
                detail: "Your code used more than 1 GB of memory, so it was ended and your JavaScript variables were "
                    + "reset. \(listed)",
                effect: effect)
        case .stopped:
            return Problem(
                .userStopped,
                detail: "The user stopped you, so your code was ended and your JavaScript variables were reset. Stop, "
                    + "tell them what you finished, and say you can continue when they ask.",
                effect: effect)
        case .crashed, .cutOff, .restarted, .idle, .forgotten:
            return Problem(
                .scriptReset,
                detail: "Code mode stopped unexpectedly, so your code was ended and your JavaScript variables were "
                    + "reset. \(listed) Check the state before you run the rest.",
                effect: ran ? .unknown : .none)
        }
    }

    /// The runner could not be started at all.
    static var notStarted: Problem {
        Problem(
            .internalError,
            detail: "Code mode could not start, so nothing ran. Use commands and batches instead, and tell the user "
                + "`computer doctor` may show why.",
            category: .unavailable)
    }
}

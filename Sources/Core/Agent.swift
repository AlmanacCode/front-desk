// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

public import Wire

/// The agent behind a call, as the host identified it from the calling process and its parents.
/// Nothing here comes from the environment, which any program can set.
public struct Agent: Sendable, Equatable {
    /// What the user sees: the agent's own name ("Claude Code", "Codex") when its code signature
    /// proves it, else "Unknown program (<executable>)".
    public let name: String
    /// The agent's own process. Stop binds to it, so a new session key from the same agent is
    /// still stopped.
    public let process: ProcessIdentity

    public init(name: String, process: ProcessIdentity) {
        self.name = name
        self.process = process
    }

    /// The session a call belongs to: the conversation the agent's shell names, else this agent
    /// process, so an agent whose shell names none still gets one session for its whole life.
    public func session(claimed: SessionKey?) -> SessionKey {
        claimed ?? SessionKey("process:\(process)")
    }
}

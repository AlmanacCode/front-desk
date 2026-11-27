// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import Wire

/// Agents the host named from a verified code signature in their process tree, by the session
/// their shell claimed and the app macOS holds responsible for them.
///
/// A `computer` an agent starts detached (`( computer app Notes & )`: its shell exits, so it
/// hangs off launchd) has no agent left in its ancestry. Its session key comes from its
/// environment, which any program can set, so the key alone never names anyone. What macOS
/// keeps across the detach is the responsible process: it is set when a process starts, from
/// the process that started it, and does not change when the parent exits. A caller with the
/// same claimed session and the same responsible process, while the agent named earlier still
/// runs, is that agent's own command; it is named, and stopped, as that agent.
actor VerifiedCallers {
    private struct Entry {
        let agent: Agent
        let responsible: ProcessIdentity
    }

    private var entries: [SessionKey: Entry] = [:]
    private let alive: @Sendable (ProcessIdentity) -> Bool

    init(alive: @escaping @Sendable (ProcessIdentity) -> Bool = { ProcessAncestry.isAlive($0) }) {
        self.alive = alive
    }

    /// Remembers an agent whose name came from its verified signature. Entries for agents that
    /// have exited go at the same time, so the store holds at most the live sessions.
    func record(_ agent: Agent, session: SessionKey, responsible: ProcessIdentity) {
        entries = entries.filter { alive($0.value.agent.process) }
        entries[session] = Entry(agent: agent, responsible: responsible)
    }

    /// The agent verified earlier in `session`, when it shares the caller's responsible process
    /// and still runs.
    func agent(in session: SessionKey, responsible: ProcessIdentity) -> Agent? {
        guard let entry = entries[session], entry.responsible == responsible, alive(entry.agent.process) else {
            return nil
        }
        return entry.agent
    }
}

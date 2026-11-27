// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

public import Foundation
public import Wire
import os

/// The user's Stop: which agents are stopped, and since when they last tried a call.
///
/// A Stop binds two things at once: the session, and the agent process that made its calls, so an
/// agent that starts a new session key is still stopped. It lasts until that agent has made no call
/// for `Timing.stopClear`; every refused call starts that wait again. Marks are saved to a file, so
/// quitting and reopening the host does not lift them.
///
/// Synchronous and lock-guarded rather than part of the `Sessions` actor: the ⌃⌘⎋ hotkey arrives on
/// the main run loop, and a Stop must take effect at once, never queued behind an agent's call.
public final class StopSwitch: Sendable {
    /// What one Stop binds.
    public struct Mark: Sendable, Hashable, Codable {
        public let session: SessionKey
        /// Nil when the session was never seen calling (a Stop restored for a session the host has
        /// not met since).
        public let agent: ProcessIdentity?

        public init(session: SessionKey, agent: ProcessIdentity?) {
            self.session = session
            self.agent = agent
        }
    }

    private struct Marked: Sendable {
        let mark: Mark
        var lastCall: ContinuousClock.Instant
    }

    /// A session that has called recently, so Stop all can reach it.
    private struct Seen: Sendable {
        let agent: ProcessIdentity
        let lastCall: ContinuousClock.Instant
    }

    private struct State: Sendable {
        var seen: [SessionKey: Seen] = [:]
        var marked: [Marked] = []
        var allLastCall: ContinuousClock.Instant?
    }

    private struct Saved: Codable {
        let marks: [Mark]
        let all: Bool
    }

    private let state: OSAllocatedUnfairLock<State>
    private let file: URL?

    /// Restores the marks saved in `file`. A restored mark counts as called at `now`, so it lasts at
    /// least `Timing.stopClear` after a restart even if the host was down for longer: the stricter
    /// reading of a Stop the user pressed before the restart.
    public init(file: URL?, now: ContinuousClock.Instant) {
        self.file = file
        let restored = file.map(Self.load) ?? Saved(marks: [], all: false)
        state = .init(
            initialState: State(
                marked: restored.marks.map { Marked(mark: $0, lastCall: now) },
                allLastCall: restored.all ? now : nil))
    }

    /// Records a call from `session` by `agent`. Returns false when the agent is stopped, by its
    /// session or by its process; the refused call restarts the wait before the Stop clears.
    public func admit(_ session: SessionKey, agent: Agent, at now: ContinuousClock.Instant) -> Bool {
        state.withLock { state in
            state.seen[session] = Seen(agent: agent.process, lastCall: now)
            var stopped = state.allLastCall != nil
            if stopped { state.allLastCall = now }
            for index in state.marked.indices {
                let mark = state.marked[index].mark
                guard mark.session == session || mark.agent == agent.process else { continue }
                state.marked[index].lastCall = now
                stopped = true
            }
            return !stopped
        }
    }

    /// Stops one session and the agent process behind it. Returns the new mark.
    @discardableResult
    public func stop(_ session: SessionKey, at now: ContinuousClock.Instant) -> Mark {
        state.withLock { state in
            let mark = Mark(session: session, agent: state.seen[session]?.agent)
            add([mark], to: &state, at: now)
            return mark
        }
    }

    /// Pauses all callers, including new ones, and returns marks for the sessions already seen.
    @discardableResult
    public func stopAll(at now: ContinuousClock.Instant) -> [Mark] {
        state.withLock { state in
            state.allLastCall = now
            let marks = state.seen.map { Mark(session: $0.key, agent: $0.value.agent) }
            add(marks, to: &state, at: now)
            return marks
        }
    }

    /// Lifts every Stop whose agent has made no call for `Timing.stopClear`, and forgets sessions
    /// that have not called for `Timing.sessionRecord`. Returns the lifted marks.
    @discardableResult
    public func clearExpired(at now: ContinuousClock.Instant) -> [Mark] {
        state.withLock { state in
            state.seen = state.seen.filter { now - $0.value.lastCall < Timing.sessionRecord }
            let lifted = state.marked.filter { now - $0.lastCall >= Timing.stopClear }
            let allLifted = state.allLastCall.map { now - $0 >= Timing.stopClear } ?? false
            guard allLifted || !lifted.isEmpty else { return [] }
            if allLifted { state.allLastCall = nil }
            state.marked.removeAll { now - $0.lastCall >= Timing.stopClear }
            save(state)
            return lifted.map(\.mark)
        }
    }

    /// The marks in force, for the menu.
    public var marks: [Mark] {
        state.withLock { $0.marked.map(\.mark) }
    }

    private func add(_ marks: [Mark], to state: inout State, at now: ContinuousClock.Instant) {
        for mark in marks {
            state.marked.removeAll { $0.mark == mark }
            state.marked.append(Marked(mark: mark, lastCall: now))
        }
        save(state)
    }

    /// Writes under the lock, so two changes can never land in the file out of order. The file is a
    /// few hundred bytes and changes only when the user presses Stop or a Stop lifts.
    private func save(_ state: State) {
        guard let file else { return }
        do {
            let saved = Saved(marks: state.marked.map(\.mark), all: state.allLastCall != nil)
            try JSONEncoder().encode(saved).write(to: file, options: .atomic)
        } catch {
            Log.sessions.error("Could not save the Stop marks: \(error, privacy: .public)")
        }
    }

    private static func load(_ file: URL) -> Saved {
        let empty = Saved(marks: [], all: false)
        let data: Data
        do {
            data = try Data(contentsOf: file)
        } catch CocoaError.fileReadNoSuchFile {
            return empty
        } catch {
            Log.sessions.error("Could not read the Stop marks: \(error, privacy: .public)")
            return empty
        }
        do {
            return try JSONDecoder().decode(Saved.self, from: data)
        } catch DecodingError.typeMismatch {
            // Existing installations stored only the individual marks.
            do {
                return Saved(marks: try JSONDecoder().decode([Mark].self, from: data), all: false)
            } catch {
                Log.sessions.error("The previous Stop marks are unreadable: \(error, privacy: .private)")
                return empty
            }
        } catch {
            Log.sessions.error("The Stop marks file is unreadable; starting without it: \(error, privacy: .public)")
            return empty
        }
    }
}

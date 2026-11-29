// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

public import Wire

/// Every open and recently resolved ask, and the rules that move them: one open ask per session,
/// joined when the same need comes again; answered by the person; done when Front Desk sees it
/// done; withdrawn when nobody waits. Pure and clocked from outside, so `Sessions` holds it and
/// tests drive it with chosen instants.
public struct Asks: Sendable {
    private(set) var all: [Ask] = []
    private var counter: Int

    /// `start` seeds the ids. The host picks it at random, so an id from before a restart names
    /// no ask now; tests pick it.
    public init(start: Int) {
        counter = start
    }

    /// The open asks, oldest first: what the tiles and the menu show.
    public var open: [Ask] { all.filter(\.isOpen) }

    public func ask(_ id: String) -> Ask? { all.first { $0.id == id } }

    /// The session's open ask, or its latest resolved one that its agent has not heard yet.
    public func current(for session: SessionKey) -> Ask? {
        all.last { $0.session == session && $0.isOpen } ?? all.last { $0.session == session }
    }

    /// Opens an ask, or joins the session's open one when it is the same need (same reason, app
    /// and window): an agent that runs its command again must not ask twice. Another need
    /// replaces it: the agent moved on.
    public mutating func open(
        session: SessionKey, agent: String, nameTag: String, reason: AskReason, app: App, window: Window?,
        untilGone: Ask.Gone? = nil, step: String? = nil, says: String? = nil, at now: ContinuousClock.Instant
    ) -> Ask {
        if let index = all.firstIndex(where: {
            $0.session == session && $0.isOpen && $0.reason == reason
                && ($0.app.isRunning ? $0.app.pid == app.pid : $0.app == app) && $0.window == window
        }) {
            all[index].lastWaited = now
            return all[index]
        }
        all.removeAll { $0.session == session }
        counter += 1
        let ask = Ask(
            id: Self.name(counter), session: session, agent: agent, nameTag: nameTag, reason: reason, app: app,
            window: window, untilGone: untilGone, step: step, says: says, at: now)
        all.append(ask)
        return ask
    }

    /// "a7f3": a letter, so it never reads as an element ID, then three hex digits. Unique among
    /// the next 4,096 asks, far more than are alive at once.
    static func name(_ number: Int) -> String {
        let hex = String(number & 0xFFF, radix: 16)
        return "a" + String(repeating: "0", count: 3 - hex.count) + hex
    }

    /// The agent is waiting on its ask now; returns it. Nil when the ask is not the session's.
    public mutating func waited(_ id: String?, by session: SessionKey, at now: ContinuousClock.Instant) -> Ask? {
        guard let index = index(id, session) else { return nil }
        if all[index].isOpen { all[index].lastWaited = now }
        return all[index]
    }

    /// The person clicked the primary button: the window is put in front for them.
    public mutating func personsTurn(_ id: String, at now: ContinuousClock.Instant) -> Ask? {
        guard let index = all.firstIndex(where: { $0.id == id }), all[index].phase == .waiting else { return nil }
        all[index].phase = .personsTurn(since: now)
        return all[index]
    }

    /// The person chose Not now.
    public mutating func decline(_ id: String, at now: ContinuousClock.Instant) -> Ask? {
        guard let index = all.firstIndex(where: { $0.id == id }), all[index].isOpen else { return nil }
        all[index].phase = .declined
        all[index].endedAt = now
        return all[index]
    }

    /// Front Desk saw the step done, or the person said so.
    public mutating func done(_ id: String, _ how: Ask.Done, at now: ContinuousClock.Instant) -> Ask? {
        guard let index = all.firstIndex(where: { $0.id == id }), all[index].isOpen else { return nil }
        all[index].phase = .done(how, at: now)
        all[index].endedAt = now
        return all[index]
    }

    /// The agent heard how its ask ended: it is gone for good.
    public mutating func heard(_ id: String) {
        all.removeAll { $0.id == id && !$0.isOpen }
    }

    /// The person stopped these sessions: their asks go with them.
    public mutating func stopped(_ sessions: Set<SessionKey>, at now: ContinuousClock.Instant) -> Bool {
        var changed = false
        for index in all.indices where sessions.contains(all[index].session) && all[index].isOpen {
            all[index].phase = .expired(.stopped)
            all[index].endedAt = now
            changed = true
        }
        return changed
    }

    /// Withdraws asks nobody answered in `Timing.askLifetime`, or whose agent stopped waiting for
    /// `Timing.askAbandoned` while the person had not started; forgets resolved asks no agent came
    /// back for. Returns whether an open ask changed.
    public mutating func sweep(at now: ContinuousClock.Instant) -> Bool {
        var changed = false
        for index in all.indices where all[index].isOpen {
            if now - all[index].openedAt >= Timing.askLifetime {
                all[index].phase = .expired(.unanswered)
            } else if all[index].phase == .waiting, now - all[index].lastWaited >= Timing.askAbandoned {
                all[index].phase = .expired(.abandoned)
            } else {
                continue
            }
            all[index].endedAt = now
            changed = true
        }
        all.removeAll { ask in ask.endedAt.map { now - $0 >= Timing.askKept } ?? false }
        return changed
    }

    /// The ask whose window the person may be typing a secret into now: nobody reads it.
    public func holding(_ window: Window) -> Ask? {
        all.first { $0.isPersonsTurn && $0.reason.isPrivate && $0.window == window }
    }

    private func index(_ id: String?, _ session: SessionKey) -> Int? {
        if let id { return all.firstIndex { $0.id == id && $0.session == session } }
        return all.lastIndex { $0.session == session && $0.isOpen } ?? all.lastIndex { $0.session == session }
    }
}

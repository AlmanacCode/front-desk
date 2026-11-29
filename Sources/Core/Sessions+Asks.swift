// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

public import Wire

/// The ask loop's side of `Sessions`: agents open asks and wait on them, the person answers them
/// from the tile or the menu, and the host and the waiting call mark them done.
extension Sessions {
    /// Opens an ask for the session, or joins its open one for the same need.
    public func openAsk(
        _ session: SessionKey, reason: AskReason, app: App, window: Window?, untilGone: Ask.Gone? = nil,
        step: String? = nil, says: String? = nil, at now: ContinuousClock.Instant
    ) -> Ask {
        let tag = nameTag(of: session) ?? "An agent"
        let agent = agentName(of: session) ?? tag
        let before = asks.current(for: session)
        let ask = asks.open(
            session: session, agent: agent, nameTag: tag, reason: reason, app: app, window: window,
            untilGone: untilGone, step: step, says: says, at: now)
        if before?.id != ask.id {
            Log.sessions.info(
                "Asked the person: \(reason.rawValue, privacy: .public) in \(app.name, privacy: .private)")
            publishAsks()
        }
        return ask
    }

    /// The agent waits on its ask (the open one, or the one named): passes the Stop gate, keeps
    /// the session's apps held, and returns the ask as it is now. Nil when the session has none.
    public func waitOn(
        _ id: String?, for session: SessionKey, agent: Agent, at now: ContinuousClock.Instant
    ) throws(SessionError) -> Ask? {
        try begin(session, agent: agent, at: now)
        return asks.waited(id, by: session, at: now)
    }

    /// The ask with this id, from any session.
    public func ask(_ id: String) -> Ask? {
        asks.ask(id)
    }

    /// The person clicked the primary button: the window is in front for them from now.
    @discardableResult
    public func personsTurn(_ id: String, at now: ContinuousClock.Instant) -> Ask? {
        let ask = asks.personsTurn(id, at: now)
        if ask != nil { publishAsks() }
        return ask
    }

    /// The person chose Not now.
    public func decline(_ id: String, at now: ContinuousClock.Instant) {
        guard asks.decline(id, at: now) != nil else { return }
        publishAsks()
    }

    /// The step is done: the person said so, or the waiting call saw it.
    public func finish(_ id: String, _ how: Ask.Done, at now: ContinuousClock.Instant) {
        guard let ask = asks.done(id, how, at: now) else { return }
        Log.sessions.info("An ask was done: \(String(describing: how), privacy: .public)")
        note(.personDid(ask.reason), app: ask.app.name, session: ask.session)
        publishAsks()
    }

    /// The agent heard how its ask ended.
    public func heard(_ id: String) {
        asks.heard(id)
    }

    /// The ask that holds every read of this window: the person may be typing a password in it.
    public func holdingAsk(_ window: Window) -> Ask? {
        asks.holding(window)
    }
}

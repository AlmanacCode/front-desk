// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Wire

/// Who has control of an app, checked before every input: the user always comes first.
extension Call {
    /// Lets an input through only when the agent's picture of the app is current and the user is
    /// not using it.
    ///
    /// - An app released since the agent last saw it (after a minute without calls, or `end`) was
    ///   watched by no one meanwhile, so the first input refuses with `app_changed` and the state
    ///   is printed instead.
    /// - While the user is using the app, the input waits until they have been quiet for
    ///   `Timing.userQuiet`, looking again every `Timing.userPoll`, for at most the shell's wait
    ///   cap across the whole call; then `user_acting`, and the agent runs it again.
    /// - Once they are quiet, an input on an app the user touched since the agent's last output
    ///   refuses with `app_changed`, and the state is printed.
    func yieldToUser(_ focus: SessionState.Focus, _ run: inout Progress) async throws {
        let pid = focus.app.pid
        // The person was typing while Front Desk gave them back their keyboard from this
        // session's apps: they come first for a while.
        if await sessions.isPaused(session, at: clock.now()) {
            throw SessionError.userActing(app: focus.app.name, typing: true)
        }
        if run.state.released.contains(pid) {
            throw SessionError.appChanged(app: focus.app.name, byUser: false)
        }
        try await waitForUser(
            in: focus.app.name, lastOutput: run.state.lastOutput[pid], &run, lastInput: { lastUserInput(focus) })
    }

    /// Waits while the user is active, by `YieldRule`, for at most what is left of the shell's cap.
    private func waitForUser(
        in app: String, lastOutput: ContinuousClock.Instant?, _ run: inout Progress, lastInput: () -> UserInput?
    ) async throws {
        let cap = min(Timing.userWaitCap(for: shell) - run.waited, deadline.remaining - Timing.lineReserve)
        let rule = YieldRule(cap: max(.zero, cap))
        let started = clock.now()
        defer { run.trace.add("yield", since: started, now: clock.now()) }
        var waiting = false
        while true {
            let decision = rule.decide(
                app: app, lastInput: lastInput(), lastOutput: lastOutput, waitStarted: started, now: clock.now())
            guard case .waitUntil = decision else {
                run.waited += clock.now() - started
                if waiting { await sessions.waiting(session, in: nil) }
                if case .refuse(let error) = decision { throw error }
                return
            }
            if !waiting {
                waiting = true
                await sessions.waiting(session, in: app)
                await sessions.note(.waited, app: app, session: session)
            }
            guard await sessions.admits(session, agent: agent, at: clock.now()) else {
                await sessions.waiting(session, in: nil)
                throw SessionError.stopped
            }
            // An agent whose shell gave up on the call is not waiting any more either.
            guard connected() else {
                await sessions.waiting(session, in: nil)
                throw SessionError.userActing(app: app, typing: true)
            }
            do {
                try await clock.sleep(Timing.userPoll)
            } catch {
                await sessions.waiting(session, in: nil)
                throw error
            }
        }
    }

    /// Input can arrive during cursor startup or while reading the keyboard. Recheck with no
    /// wait here: any earlier keyboard snapshot and pointer target would be stale after waiting.
    func checkForNewUserInput(_ focus: SessionState.Focus, _ run: Progress) throws {
        let now = clock.now()
        let decision = YieldRule(cap: .zero).decide(
            app: focus.app.name, lastInput: lastUserInput(focus), lastOutput: run.state.lastOutput[focus.app.pid],
            waitStarted: now, now: now)
        if case .refuse(let error) = decision { throw error }
    }

    /// The user's latest input in the app, or in the window's own process when another process
    /// draws it (a sandboxed app's Open and Save panels).
    func lastUserInput(_ focus: SessionState.Focus) -> UserInput? {
        let inputs =
            [mac.lastUserInput(focus.app.pid)]
            + (focus.pid == focus.app.pid ? [] : [mac.lastUserInput(focus.pid)])
        return inputs.compactMap { $0 }.max { $0.at < $1.at }
    }
}

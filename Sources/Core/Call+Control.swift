// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Wire

/// Who has control of an app, checked before every input: the user always comes first.
extension Call {
    /// Lets an input through only when the user is not using the app and nothing that changed since
    /// the agent's last output clashes with it.
    ///
    /// - While the user is using the app, the input waits until they have been quiet for
    ///   `Timing.userQuiet`, looking again every `Timing.userPoll`, for at most the shell's wait
    ///   cap across the whole call; then `user_acting`, and the agent runs it again.
    /// - Once they are quiet, an input on an app the user touched since the agent's last output,
    ///   or on an app released since then (after a minute without calls, or `end`), reads the
    ///   window once and compares it with that output (`ChangeCheck`). It runs unless what changed
    ///   is what it depends on, and the output then says what changed before it ran. A clash
    ///   refuses with `app_changed`, and the state is printed.
    /// - `kind` nil is an input whose target was fixed before this check: it cannot be checked
    ///   against a new read, so a stale picture refuses it.
    func clearToAct(
        _ focus: SessionState.Focus, _ run: inout Progress, for kind: InputKind?, input: EngineInput? = nil
    ) async throws {
        let pid = focus.app.pid
        // The person was typing while Front Desk gave them back their keyboard from this
        // session's apps: they come first for a while.
        if await sessions.isPaused(session, at: clock.now()) {
            throw SessionError.userActing(app: focus.app.name, typing: true)
        }
        let wholeApp = input?.requiresWholeApp ?? (kind == .menu)
        let keyboard = input?.usesAppKeyboard ?? (kind == .keyboard)
        let looked = run.looked[focus.destination]
        let unwatched = run.state.released.contains(pid) && looked == nil
        let news = try await waitForUser(
            in: focus, lastOutput: lastOutput(focus, run, wholeApp: wholeApp), looked: looked, &run,
            lastInput: { await userHoldingInput(focus, wholeApp: wholeApp, keyboard: keyboard) })
        if let news {
            try await look(focus, &run, for: kind, by: .person(typing: news.typing))
        } else if unwatched {
            try await look(focus, &run, for: kind, by: .app)
        }
    }

    /// Reads the window the input goes to and refuses it if what changed since the agent's last
    /// output clashes with it. The read is this call's newest picture: the input's target comes from
    /// it, and the output names what changed before the input ran.
    private func look(
        _ focus: SessionState.Focus, _ run: inout Progress, for kind: InputKind?, by actor: ChangeActor
    ) async throws {
        let refusal = SessionError.appChanged(app: focus.app.name, why: actor == .app ? .unseen : .byPerson)
        // After this call's own input to the app, its changes are mixed with the person's.
        guard let kind, run.windowsBefore[focus.app.pid] == nil, let window = focus.window,
            let saw = run.agentSaw[window]
        else { throw refusal }
        let started = clock.now()
        defer { run.trace.add("look", since: started, now: clock.now()) }
        let now: Revision
        do {
            now = try await read(window, app: focus.app, &run)
        } catch EngineError.refused(.windowGone) {
            throw refusal
        }
        let focused = kind == .keyboard ? StateText.focusedElement(in: now, focus: await mac.focus(window)) : nil
        if let why = ChangeCheck.clash(kind, by: actor, saw: saw, now: now, focused: focused) {
            throw SessionError.appChanged(app: focus.app.name, why: why)
        }
        run.looked[focus.destination] = started
        run.freshRead = now
        run.external[focus.app.pid] = ExternalChange(
            app: focus.app.name, actor: actor, changes: ChangeCheck.changes(now, since: saw))
    }

    /// Waits while the user is active, by `YieldRule`, for at most what is left of the shell's cap.
    /// Returns the user's input when it is news to the agent, so the input looks first.
    private func waitForUser(
        in focus: SessionState.Focus, lastOutput: ContinuousClock.Instant?, looked: ContinuousClock.Instant?,
        _ run: inout Progress,
        lastInput: () async -> UserInput?
    ) async throws -> UserInput? {
        let app = focus.app.name
        let cap = min(Timing.userWaitCap(for: shell) - run.waited, deadline.remaining - Timing.lineReserve)
        let rule = YieldRule(cap: max(.zero, cap))
        let started = clock.now()
        defer { run.trace.add("yield", since: started, now: clock.now()) }
        var waiting = false
        var asked: Ask?
        while true {
            let activity = await lastInput()
            let decision = rule.decide(
                app: app, lastInput: activity, lastOutput: lastOutput, looked: looked, waitStarted: started,
                now: clock.now())
            let inWindow = await holdsWindow(focus, activity)
            switch decision {
            case .waitUntil, .refuse(.userActing):
                if !waiting, inWindow, let window = focus.window {
                    await sessions.yieldedToPerson(session, window: window)
                }
                if run.canAsk, asked == nil, inWindow, let window = focus.window {
                    asked = await personInWindow(window, focus)
                }
            default: break
            }
            // Keep it ends the wait at once; Carry on lets the input through once the person is quiet.
            if let id = asked?.id, let now = await sessions.ask(id), now.phase == .declined {
                await sessions.heard(id)
                throw AskError.declined(now)
            }
            if case .waitUntil = decision {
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
                continue
            }
            run.waited += clock.now() - started
            if waiting { await sessions.waiting(session, in: nil) }
            if case .refuse(let error) = decision {
                if case .userActing = error, let window = focus.window, inWindow, run.canAsk {
                    throw PersonInWindow(window)
                }
                throw error
            }
            if let id = asked?.id {
                // They let the window go without answering: the ask is over.
                await sessions.finish(id, .personLeft, at: clock.now())
                await sessions.heard(id)
            }
            if case .look(let input) = decision { return input }
            return nil
        }
    }

    /// Records what changed by itself in an app between the agent's last output and the call's
    /// first input to it, from the read an observed input makes anyway. The output says it with the
    /// state, so new messages or a finished page load are not taken for the input's effect.
    func noteChangesByTheApp(_ before: Revision, _ focus: SessionState.Focus, _ run: inout Progress) {
        let pid = focus.app.pid
        guard run.external[pid] == nil, run.windowsBefore[pid] == nil, let saw = run.agentSaw[before.window] else {
            return
        }
        run.external[pid] = ExternalChange(
            app: focus.app.name, actor: .app, changes: ChangeCheck.changes(before, since: saw))
    }

    /// Input can arrive during cursor startup or while reading the keyboard. Recheck with no
    /// wait here: any earlier keyboard snapshot and pointer target would be stale after waiting.
    func checkForNewUserInput(_ focus: SessionState.Focus, _ run: Progress, input: EngineInput) async throws {
        let now = clock.now()
        let activity = await userHoldingInput(
            focus, wholeApp: input.requiresWholeApp, keyboard: input.usesAppKeyboard)
        let decision = YieldRule(cap: .zero).decide(
            app: focus.app.name, lastInput: activity,
            lastOutput: lastOutput(focus, run, wholeApp: input.requiresWholeApp),
            looked: run.looked[focus.destination], waitStarted: now, now: now)
        switch decision {
        case .refuse(let error):
            if case .userActing = error, await holdsWindow(focus, activity), let window = focus.window {
                await sessions.yieldedToPerson(session, window: window)
                guard run.canAsk else { throw error }
                _ = await personInWindow(window, focus)
                throw PersonInWindow(window)
            }
            throw error
        // The target is fixed by now: new input is checked by the next command's look.
        case .look: throw SessionError.appChanged(app: focus.app.name, why: .byPerson)
        case .act, .waitUntil: return
        }
    }

    /// Whether the person holds the session's window itself, as opposed to the app's keyboard turn
    /// after they gave the window back with Carry on (that waits for them to leave the app, with
    /// no second ask).
    private func holdsWindow(_ focus: SessionState.Focus, _ activity: UserInput?) async -> Bool {
        guard let window = focus.window, activity?.window == window.number else { return false }
        guard let given = await sessions.handedBack(window) else { return true }
        return (lastUserInput(focus)?.at ?? given) > given
    }

    /// The person is in the window this session holds: the tile asks them whether the agent may
    /// carry on (one ask, joined by every later wait in the same window).
    private func personInWindow(_ window: Window, _ focus: SessionState.Focus) async -> Ask {
        await sessions.openAsk(session, reason: .yourWindow, app: focus.app, window: window, at: clock.now())
    }

    private func lastOutput(
        _ focus: SessionState.Focus, _ run: Progress, wholeApp: Bool
    ) -> ContinuousClock.Instant? {
        if !wholeApp, mac.lastUserInputInWindow != nil, let window = focus.window, window.pid == focus.app.pid {
            return run.state.lastWindowOutput[window]
        }
        return run.state.lastOutput[focus.app.pid]
    }

    /// While the person stays in a window they touched, a quiet pause can mean reading.
    /// Keyboard and menu input always waits if the app itself is still in front.
    private func userHoldingInput(
        _ focus: SessionState.Focus, wholeApp: Bool, keyboard: Bool
    ) async -> UserInput? {
        let current = lastUserInput(focus, wholeApp: wholeApp)
        guard mac.frontmostApp() == focus.app.pid else { return current }
        let readsKeyboard = wholeApp || keyboard
        if let window = focus.window, await mac.focusedWindow(focus.app.pid) == window.number {
            // Carry on gave this window back: until the person uses it again, only keys and menus
            // wait for them.
            if !readsKeyboard, let given = await sessions.handedBack(window), (current?.at ?? given) <= given {
                return current
            }
            return UserInput(at: clock.now(), typing: readsKeyboard || current?.typing == true, window: window.number)
        }
        if readsKeyboard {
            return UserInput(at: clock.now(), typing: true)
        }
        return current
    }

    /// Unknown activity remains app-wide. A window drawn by a separate process also considers
    /// the app that owns its modal context.
    func lastUserInput(_ focus: SessionState.Focus, wholeApp: Bool = false) -> UserInput? {
        if !wholeApp, let window = focus.window, window.pid == focus.app.pid,
            let scoped = mac.lastUserInputInWindow
        {
            return scoped(window)
        }
        let inputs =
            [mac.lastUserInput(focus.app.pid)]
            + (focus.pid == focus.app.pid ? [] : [mac.lastUserInput(focus.pid)])
        return inputs.compactMap { $0 }.max { $0.at < $1.at }
    }

    /// Whether the person is at the Mac: their last input as the activity tap attributes it (never
    /// an agent's or another tool's posted events), else the hardware idle time.
    func presence() -> Presence {
        let idle = lastUserInputAnywhereIdle() ?? mac.personIdle()
        return Presence.of(screen: mac.macState().screen, idle: idle)
    }

    private func lastUserInputAnywhereIdle() -> Duration? {
        mac.lastUserInputAnywhere().map { clock.now() - $0.at }
    }
}

/// The person kept using the window the session holds for the whole wait.
struct PersonInWindow: Error, Equatable {
    let window: Window

    init(_ window: Window) {
        self.window = window
    }
}

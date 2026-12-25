// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Wire

/// The agent's side of the ask loop. A command that needs the person (an input only the app in
/// front takes, text into a password field) opens an ask instead of failing for good, and ends with
/// `waiting_for_person`. `computer wait` then waits for the person's answer without holding the
/// session, and prints what changed once they are done. `computer ask` opens one by the agent's
/// own choice and waits the same way.
extension Call {
    /// A call of one `wait` or `ask` line.
    func runWaiting(_ line: BatchLine) async -> RunReply {
        do {
            let id: String?
            var limit = Timing.userWaitCap(for: shell)
            switch line.command {
            case .ask(let reason, let untilGone, let words):
                id = try await raise(reason, untilGone: untilGone, says: words).id
            case .wait(let ask, let seconds):
                id = ask
                if let seconds { limit = .seconds(seconds) }
            default:
                id = nil
            }
            let ask = try await awaitPerson(id, for: limit)
            return await finished(ask, line: line)
        } catch {
            let problem =
                await stoppedMeanwhile(error)
                ? SessionError.stopped.problem
                : Self.problem(for: error, line: nil, app: nil, presence: presence())
            return RunReply(output: "", ran: [], problem: problem)
        }
    }

    /// `computer ask`: an ask for the current window, done once `untilGone` is gone when given.
    private func raise(_ reason: AskReason, untilGone: ElementID?, says: String) async throws -> Ask {
        let state = try await sessions.checkOut(session, agent: agent, at: clock.now())
        let place: (App, Window?, Ask.Gone?)
        do {
            place = try Self.place(of: untilGone, in: state)
        } catch {
            await sessions.checkIn(session, state: state, at: clock.now())
            throw error
        }
        await sessions.checkIn(session, state: state, at: clock.now())
        return await sessions.openAsk(
            session, reason: reason, app: place.0, window: place.1, untilGone: place.2, says: says, at: clock.now())
    }

    /// The app and window an agent's ask is about: the element's, when it names one, else the
    /// current window.
    private static func place(of untilGone: ElementID?, in state: SessionState) throws -> (App, Window?, Ask.Gone?) {
        guard let current = state.current else { throw CallError.appNotChosen }
        var window = current.window
        var gone: Ask.Gone?
        if let id = untilGone {
            guard id.rawValue < state.ids.nextValue else { throw CallError.elementUnknown(id: id) }
            guard let (owner, node) = state.element(id) else {
                throw CallError.elementGone(id: id, app: current.app.name, line: nil)
            }
            window = owner
            gone = Ask.Gone(id: id, identity: node.element.identity, lineage: state.revisions[owner]?.lineage)
        }
        return (window.flatMap { state.apps[$0.pid] } ?? current.app, window, gone)
    }

    /// Waits until the ask is answered and done, for at most `limit` (the shell's wait cap, or the
    /// agent's `--for`) and what is left of the call. Throws `AskError` for every other ending,
    /// `stillWaiting` when the time ran out first.
    func awaitPerson(_ id: String?, for limit: Duration) async throws -> Ask {
        var watch = DoneWatch()
        let started = clock.now()
        while true {
            let now = clock.now()
            guard let ask = try await sessions.waitOn(id, for: session, agent: agent, at: now) else {
                throw AskError.unknown(id: id)
            }
            switch ask.phase {
            case .done:
                await sessions.heard(ask.id)
                return ask
            case .declined:
                await sessions.heard(ask.id)
                throw AskError.declined(ask)
            case .expired:
                await sessions.heard(ask.id)
                throw AskError.expired(ask)
            case .personsTurn(let since):
                if let how = await doneSignal(ask, turn: since, &watch) {
                    await sessions.finish(ask.id, how, at: clock.now())
                    continue
                }
            case .waiting:
                // The person may do it without pressing the ask's button: only the signals that
                // need no turn, and the element looked for less often.
                if let how = await doneSignal(ask, turn: nil, &watch) {
                    await sessions.finish(ask.id, how, at: clock.now())
                    continue
                }
            }
            guard connected(), now - started < limit, deadline.remaining > Timing.lineReserve + Timing.askPoll else {
                throw AskError.stillWaiting(ask, waited: now - ask.openedAt)
            }
            try await clock.sleep(Timing.askPoll)
        }
    }

    /// What a waiting call has seen of the person during their turn.
    struct DoneWatch {
        var used = false
        var awaySince: ContinuousClock.Instant?
        var lastLook: ContinuousClock.Instant?
    }

    /// Whether the person is done with an ask, from what never shows what they typed: the window
    /// closed, the element the ask named has gone, and, during their turn (`turn` is when it
    /// began), the page moved on after a sign-in or a CAPTCHA, or they used the window and went
    /// back to other work. A sign-in is never done by their leaving: they may be fetching the
    /// password from another app. The element is looked for only once secure input is off and
    /// they have been quiet in the window for a moment, never while they type.
    private func doneSignal(
        _ ask: Ask, turn: ContinuousClock.Instant?, _ watch: inout DoneWatch
    ) async -> Ask.Done? {
        if ask.reason == .firstOpen {
            return await mac.unapprovedLaunchPath(ask.app) == nil ? .appCanOpen : nil
        }
        guard let window = ask.window else { return nil }
        if mac.windowExists(window) == false { return .windowClosed }
        let now = clock.now()
        if ask.reason == .yourWindow {
            // Done once they have been out of that window (another window or app) for a moment.
            let focused = await mac.focusedWindow(ask.app.pid)
            let inWindow = mac.frontmostApp() == ask.app.pid && focused == window.number
            guard !inWindow else {
                watch.awaySince = nil
                return nil
            }
            let away = watch.awaySince ?? now
            watch.awaySince = away
            return now - away >= Timing.askLeftFor ? .personLeft : nil
        }
        let input = lastUserInput(SessionState.Focus(app: ask.app, window: window))
        if let turn {
            if let input, input.at >= turn { watch.used = true }
            if [.signIn, .captcha].contains(ask.reason),
                let title = await mac.windows(ask.app.pid).titles[window.number], !title.isEmpty,
                title != window.title
            {
                return .windowChanged
            }
            if !ask.reason.isPrivate, watch.used, let front = await mac.keyboard.now().front,
                front != ask.app.pid, front != window.pid
            {
                let away = watch.awaySince ?? now
                watch.awaySince = away
                if now - away >= Timing.askLeftFor { return .personLeft }
            } else {
                watch.awaySince = nil
            }
        }
        let every = turn == nil ? Timing.askLookWhileWaiting : Timing.askLookEvery
        guard let gone = ask.untilGone, let identity = gone.identity, mac.macState().secureInput == .off,
            input.map({ now - $0.at >= Timing.askQuietBeforeLook }) ?? true,
            watch.lastLook.map({ now - $0 >= every }) ?? true,
            let engineSession = await sessions.engineSession(of: session)
        else { return nil }
        watch.lastLook = now
        do {
            // Front Desk's own look: never shown to the agent, and never a picture.
            let read = try await engine.read(window, session: engineSession, maxChildren: nil, deadline: engineDeadline)
            guard read.complete, read.lineage == gone.lineage else { return nil }
            return Self.contains(read.roots, identity) ? nil : .elementGone
        } catch .refused(.windowGone) {
            return .windowClosed
        } catch {
            Log.sessions.info("Could not look for an ask's element: \(String(describing: error), privacy: .private)")
            return nil
        }
    }

    private static func contains(_ elements: [Element], _ identity: ElementIdentity) -> Bool {
        elements.contains { $0.identity == identity || contains($0.children, identity) }
    }

    /// The ask is done: say how, then what changed in its window since the agent last saw it.
    private func finished(_ ask: Ask, line: BatchLine) async -> RunReply {
        let state: SessionState
        do {
            state = try await sessions.checkOut(session, agent: agent, at: clock.now())
        } catch {
            return RunReply(output: "", ran: [], problem: error.problem)
        }
        var run = Progress(state: state)
        if let window = ask.window {
            run.state.current = SessionState.Focus(app: run.state.apps[ask.app.pid] ?? ask.app, window: window)
            run.printState = true
        }
        let (output, problem) = await render(&run, failed: nil)
        await sessions.checkIn(session, state: run.state, at: clock.now())
        let text = [Self.doneText(ask, at: clock.now()), output].filter { !$0.isEmpty }.joined(separator: "\n")
        return RunReply(output: text, ran: [line.text], problem: problem)
    }

    static func doneText(_ ask: Ask, at now: ContinuousClock.Instant) -> String {
        let took = "ask \(ask.id), \(AskError.seconds(now - ask.openedAt)) s"
        switch ask.reason {
        case .signIn, .payment:
            let what = ask.reason == .signIn ? "signing in to \(ask.app.name)" : "the payment details"
            return "The person finished \(what) (\(took)). \(Product.name) did not look while they typed."
        case .firstOpen:
            return
                "The person answered the first-open request for \(ask.app.name) (\(took)). Run your `computer app` command again."
        case .front:
            return "The person finished the step in \(ask.app.name) (\(took)). Your command did not run again: "
                + "check the state below before you go on."
        case .captcha, .step:
            return "The person finished the step in \(ask.app.name) (\(took))."
        case .yourWindow:
            let how =
                if case .done(.personSaidDone, _) = ask.phase { "gave the window back" } else { "left the window" }
            return "The person \(how) (\(took)). What they changed is below; carry on from it."
        }
    }

    /// A refusal that only the person can get past becomes an ask: the app must be in front, or
    /// the command would type into a password field, or macOS may ask for first-open approval.
    func askedIfNeeded(_ error: any Error, _ command: Command?, line: Int?, _ run: inout Progress) async -> any Error {
        if case CallError.appNeedsOpen(let app) = error {
            let ask = await sessions.openAsk(
                session, reason: .firstOpen, app: app, window: nil, untilGone: nil, at: clock.now())
            return AskError.asked(ask, because: .firstOpen(line: line))
        }
        let need: AskError.Need
        switch error {
        case CallError.needsFront, EngineError.refused(.needsForeground), EngineError.refused(.notReachable):
            // A background thumbnail can refuse one command while accepting another
            // route to the same result. Let the agent try an element or menu first.
            if let focus = run.state.current, let window = focus.window,
                await mac.pointsMiss(window) == .stageStrip
            {
                return CallError.needsFront(app: focus.app.name, line: line)
            }
            need = .front(line: line)
        case PasswordField.write(let id):
            need = .secureField(id: id, line: line)
        case let person as PersonInWindow:
            guard let focus = run.state.current else { return error }
            let ask = await sessions.openAsk(
                session, reason: .yourWindow, app: focus.app, window: person.window, at: clock.now())
            return AskError.asked(ask, because: .yourWindow(line: line))
        default:
            return error
        }
        guard let focus = run.state.current else { return error }
        var gone: Ask.Gone?
        if case .secureField(let id, _) = need, let (window, node) = run.state.element(id) {
            gone = Ask.Gone(id: id, identity: node.element.identity, lineage: run.state.revisions[window]?.lineage)
        }
        let reason: AskReason = Self.isSecure(need) ? .signIn : .front
        let ask = await sessions.openAsk(
            session, reason: reason, app: focus.app, window: focus.window, untilGone: gone,
            step: reason == .front ? command.map { Self.stepWords($0, run.state) } : nil, at: clock.now())
        return AskError.asked(ask, because: need)
    }

    private static func isSecure(_ need: AskError.Need) -> Bool {
        if case .secureField = need { return true }
        return false
    }

    /// What the agent was about to do, in the person's words. Never the text it would have typed.
    static func stepWords(_ command: Command, _ state: SessionState) -> String {
        switch command {
        case .click(.element(let id), _):
            let label = state.element(id).flatMap { node in
                [node.element.element.title, node.element.element.description, node.element.element.placeholder]
                    .compactMap { $0 }.first { !$0.isEmpty }
            }
            return label.map { "click “\(ElementText.clean($0))”" } ?? "click a control"
        case .click(.point, _): return "click in the window"
        case .key(let chords): return "press " + chords.map(\.description).joined(separator: " ")
        case .type: return "type into the focused field"
        case .paste: return "paste text"
        case .menu(let path):
            if let opener = menuOpener(path) {
                let label = state.element(opener).flatMap { node in
                    [node.element.element.title, node.element.element.description].compactMap { $0 }.first {
                        !$0.isEmpty
                    }
                }
                let item = path.dropFirst().map { "“\(ElementText.clean($0))”" }.joined(separator: " > ")
                return "choose \(item)" + (label.map { " in “\(ElementText.clean($0))”" } ?? String())
            }
            return "choose " + path.joined(separator: " > ")
        case .set: return "fill in a field"
        case .select: return "select text"
        case .action(_, let name): return "use “\(name)”"
        case .scroll: return "scroll"
        case .drag: return "drag in the window"
        case .app, .apps, .window, .state, .find, .screenshot, .wait, .ask: return "go on"
        }
    }

    /// Text for a password field never comes from an agent: the command is refused before anything
    /// is sent, and the person is asked to sign in instead.
    func refusePasswordField(_ command: Command, keyboardTarget: ElementID?, _ run: Progress) throws {
        let target: ElementID?
        switch command {
        case .set(let id, _): target = id
        case .type, .paste: target = keyboardTarget ?? focusedField(run)
        default: return
        }
        guard let id = target, let node = run.state.element(id)?.element, Self.isPasswordField(node.element) else {
            return
        }
        throw PasswordField.write(id)
    }

    /// The focused element of the current window as the agent last saw it.
    private func focusedField(_ run: Progress) -> ElementID? {
        guard let window = run.state.current?.window, let revision = run.state.revisions[window] else { return nil }
        return revision.lines.first { revision.element($0.id)?.element.focused == true }?.id
    }

    static func isPasswordField(_ element: Element) -> Bool {
        element.subrole == "AXSecureTextField" || element.role == "AXSecureTextField"
    }

    /// Every read and picture of a window waits while the person handles a sign-in in it: their
    /// password, card number or one-time code is theirs alone.
    func checkNotHeld(_ window: Window) async throws {
        guard let ask = await sessions.holdingAsk(window) else { return }
        if ask.session == session { throw AskError.stillWaiting(ask, waited: clock.now() - ask.openedAt) }
        throw AskError.held(ask)
    }
}

/// The command would write text into a password field.
enum PasswordField: Error, Equatable {
    case write(ElementID)
}

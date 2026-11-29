// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Wire

extension Call {
    /// What the call prints: the reads' text, then the state of the window used last (the app's
    /// instructions first, the first time), then, after a failed batch line, which lines ran.
    /// When every line ran but the state could not be read, that is the call's Problem: the agent
    /// must not take an empty output for "nothing changed".
    func render(_ run: inout Progress, failed: Problem?) async -> (output: String, problem: Problem?) {
        var parts = run.notes
        var problem = failed
        var printedState = false
        if showsState(run, failed: failed), run.state.current != nil {
            do {
                let observation = failed == nil ? run.finalObservation : nil
                parts.append(
                    try await stateText(&run, exactWindow: failed?.type == .outcomeUnknown, observation: observation))
                printedState = true
            } catch {
                Log.sessions.error(
                    "Could not read the state after a call: \(String(describing: error), privacy: .private)")
                if failed?.type == .outcomeUnknown, case EngineError.refused(let refusal) = error {
                    let app = run.state.current.map { ElementText.clean($0.app.name) } ?? "The app"
                    switch refusal {
                    case .windowGone: parts.append("The window used for the action is closed.")
                    case .appGone: parts.append("\(app) is no longer running.")
                    default: break
                    }
                }
                if failed == nil {
                    if case EngineError.refused(.appGone) = error,
                        let focus = run.state.current, run.lastMenu == focus.app.pid
                    {
                        problem = Self.quitAfterMenu(focus.app)
                    } else if await stoppedMeanwhile(error), run.acted {
                        problem = SessionError.stoppedAfterRunning.problem
                    } else {
                        problem = self.problem(for: error, line: nil, app: run.state.current?.app.name)
                    }
                }
            }
        }
        if let failed, lines.count > 1, !run.ran.isEmpty, run.ran.count < lines.count {
            let stopped = lines[run.ran.count].text
            let result = failed.effect == .unknown ? "may have run" : "did not run"
            parts.append(
                "Line \(run.ran.count + 1) (\(stopped)) \(result) [\(failed.type.rawValue)]. The lines before it ran:\n"
                    + run.ran.map { "  \($0)" }.joined(separator: "\n"))
        }
        if let cutOff = run.state.cutOff {
            run.state.cutOff = nil
            parts.insert(
                "Your last command (\(cutOff)) was cut off and may have run. "
                    + (printedState
                        ? "Check the state below before you repeat it."
                        : "Run `computer state` and check before you repeat it."),
                at: 0)
        }
        return (parts.joined(separator: "\n\n"), problem)
    }

    /// A failure shows the state when something ran, or when the agent needs it to decide again.
    private func showsState(_ run: Progress, failed: Problem?) -> Bool {
        guard let failed else { return run.printState }
        let needsState: Set<ProblemType> = [
            .elementGone, .elementCovered, .outcomeUnknown, .deadlineReached, .appChanged,
        ]
        return run.acted || needsState.contains(failed.type)
    }

    /// The current window as a full tree or what changed, with the focus or selection. `commit`
    /// false is code's `{emit: false}`: the text is returned but the agent has not seen it, so the
    /// baseline, the seen IDs and the instructions given stay as they were.
    ///
    /// The state is the app's: the window used last while it is open, else the app's front window,
    /// else a line saying the app has no window open. Each of these is a true picture of the app,
    /// so each one counts as the agent's last output of it: a refusal that promised the state
    /// always prints one, and the next command runs.
    func stateText(
        _ run: inout Progress, commit: Bool = true, exactWindow: Bool = false,
        observation: (at: ContinuousClock.Instant, focus: FocusReading)? = nil
    ) async throws -> String {
        guard let current = run.state.current else { return "" }
        let readStarted = observation?.at ?? clock.now()
        let focus: SessionState.Focus
        let revision: Revision?
        if observation != nil {
            focus = current
            revision = current.window.flatMap { run.state.revisions[$0] }
        } else {
            (focus, revision) = try await look(&run, exactWindow: exactWindow)
        }
        // The agent now sees the app as it was when the read began; the user's input after that is
        // still news to it.
        if commit {
            run.state.lastOutput[focus.app.pid] = readStarted
            run.state.released.remove(focus.app.pid)
        }
        var parts = [takeInstructions(focus.app, &run, commit: commit)].compactMap { $0 }
        if let note = run.external[focus.app.pid]?.text { parts.append(note) }
        if commit { run.external[focus.app.pid] = nil }
        guard let revision else {
            let text =
                if run.opening.contains(focus.app.pid) {
                    StateText.opening(app: focus.app.name)
                } else if run.windowlessInput.contains(focus.app.pid) {
                    StateText.noWindowYet(app: focus.app.name)
                } else {
                    StateText.noWindow(app: focus.app.name)
                }
            parts.append(text)
            return parts.joined(separator: "\n")
        }
        var started = clock.now()
        if await mac.isHidden(focus.app.pid) { parts.append(StateText.hidden(app: focus.app.name)) }
        let window = revision.window
        if await mac.pointsMiss(window) == .stageStrip { parts.insert(CallError.stageStripNotice, at: 0) }
        let baseline = run.state.baselines[window]
        let view = WindowText(revision)
        let diff = baseline.flatMap {
            run.printFull ? nil : StateText.diff(revision, since: $0, seen: run.state.seen, view: view)
        }
        // A fresh window needs a whole view. An explicit full state bypasses the preview.
        let showEveryChild = run.repeatInstructions
        let overflow = showEveryChild ? [] : view.overflowText(since: diff == nil ? nil : baseline?.more)
        var body: [String]
        if let diff {
            body = diff.isEmpty && !overflow.isEmpty ? [StateText.header(revision)] : [diff.text(for: revision)]
        } else {
            let lines = showEveryChild ? revision.lines : view.lines
            body = [StateText.header(revision)] + StateText.full(lines)
        }
        body = cut(body, revision, overflow: overflow)
        run.trace.add("render", since: started, now: clock.now())
        started = clock.now()
        let selection: FocusReading
        if let observation {
            selection = observation.focus
        } else {
            selection = exactWindow ? .none : await mac.focus(window)
        }
        if let trailer = StateText.trailer(revision, focus: selection) {
            body.append(trailer)
        }
        run.trace.add("focus", since: started, now: clock.now())
        parts.append(body.joined(separator: "\n"))
        if commit {
            run.state.lastWindowOutput[window] = readStarted
            run.state.baselines[window] = StateText.Baseline(
                revision, focused: StateText.focusedElement(in: revision, focus: selection), view: view)
            run.state.seen.formUnion(showEveryChild ? revision.lines.map(\.id) : view.lines.map(\.id))
        }
        if run.screenshotWithState {
            let shot = try await screenshot(focus, &run)
            parts.append(Self.screenshotLine(shot, window, focus.app))
        }
        return parts.joined(separator: "\n")
    }

    func takeInstructions(_ app: App, _ run: inout Progress, commit: Bool = true) -> String? {
        guard let id = app.bundleID, !run.state.instructed.contains(id) || run.repeatInstructions,
            let block = instructions.block(for: id)
        else { return nil }
        if commit { run.state.instructed.insert(id) }
        return block
    }

    func verifyOpenedWindow(
        _ pid: Int32, _ number: Int, after sentAt: ContinuousClock.Instant, focus: SessionState.Focus,
        _ run: inout Progress
    ) async throws {
        run.acted = true
        guard pid == focus.app.pid, pid == focus.pid, number != focus.window?.number,
            run.windowsBefore[pid]?.contains(number) == false
        else { throw EngineError.deliveryUnconfirmed }
        do {
            let started = clock.now()
            let limit = min(deadline, Deadline(fromNow: Timing.ambiguousObservation))
            let listed = try await AppFinder(engine: engine, mac: mac).windows(of: pid, deadline: limit)
            guard let window = listed.first(where: { $0.onScreen && $0.window.number == number })?.window
            else { throw EngineError.deliveryUnconfirmed }
            let result = try await read(window, app: focus.app, &run, by: limit)
            let selection = await mac.focus(window)
            // A person working in a sibling window could have opened the reported window.
            guard result.window == window, lastUserInput(focus, wholeApp: true).map({ $0.at >= sentAt }) != true else {
                throw EngineError.deliveryUnconfirmed
            }
            run.state.current = SessionState.Focus(app: focus.app, window: result.window)
            run.finalObservation = (started, selection)
        } catch {
            if await stoppedMeanwhile(error) { throw SessionError.stoppedAfterRunning }
            throw EngineError.deliveryUnconfirmed
        }
    }

    static func quitAfterMenu(_ app: App) -> Problem {
        Problem(.appQuit, detail: "\(ElementText.clean(app.name)) quit after the menu action.", effect: .applied)
    }

    /// The current app's window, read, and where the session's focus now is. An action may have
    /// opened a window or a sheet, or closed its window: the output shows where it went. Without
    /// an action, the window used last may have closed since (the user closed it): the app's front
    /// window stands for it, and with none open there is nothing to read.
    func look(
        _ run: inout Progress, exactWindow: Bool
    ) async throws -> (SessionState.Focus, Revision?) {
        guard var focus = run.state.current else { throw CallError.appNotChosen }
        let finder = AppFinder(engine: engine, mac: mac)
        let staysInWindow = if exactWindow { true } else { await sessions.sharesApp(focus.app, for: session) }
        if !staysInWindow, run.acted || focus.window == nil {
            let finding = clock.now()
            let before = run.windowsBefore[focus.app.pid]
            // With only the already-resolved window on screen, there's no visible
            // sibling to follow. The exact AX read below still handles closure.
            // Resolve everything when a different window appears, even a sheet.
            if !Self.isOnlyVisibleWindow(focus, before: before, mac: mac) {
                let shown = try await finder.window(
                    after: focus.window, opened: before, of: focus.app, deadline: deadline)
                focus = moved(focus, to: shown, &run)
            }
            run.trace.add("windows-after", since: finding, now: clock.now())
        }
        // A dialog that blocks the app is what a person sees of it, wherever it opened from: an
        // earlier action, the app itself between calls, or the user.
        if !exactWindow, let dialog = await mac.modalWindow(focus.app.pid), dialog != focus.window?.number,
            let shown = try await finder.appWindows(of: focus.app.pid, deadline: deadline).all
                .first(where: { $0.window.number == dialog })
        {
            focus = moved(focus, to: shown.window, &run)
        }
        if focus.window == nil, !exactWindow, run.windowlessInput.contains(focus.app.pid) {
            focus = moved(focus, to: try await newWindow(of: focus.app, finder), &run)
        }
        guard let window = focus.window else { return (focus, nil) }
        let readLimit =
            exactWindow
            ? Deadline(fromNow: min(Timing.ambiguousObservation, deadline.remaining - Timing.lineReserve))
            : deadline
        guard readLimit.remaining > .zero else { throw EngineError.appUnavailable }
        // These reads can prove that input reached a target found outside the preview.
        let maxChildren = run.acted || run.repeatInstructions ? nil : Limits.childPreview
        do {
            let revision = try await read(window, app: focus.app, &run, by: readLimit, maxChildren: maxChildren)
            return (moved(focus, to: revision.window, &run), revision)
        } catch EngineError.refused(.windowGone) {
            if mac.windowExists(window) != false {
                throw EngineError.appUnavailable
            }
            if staysInWindow {
                throw EngineError.refused(.windowGone)
            }
            if await sessions.sharesApp(focus.app, for: session) {
                throw EngineError.refused(.windowGone)
            }
            focus = moved(focus, to: try await finder.frontWindow(of: focus.app, deadline: deadline), &run)
            guard let front = focus.window else { return (focus, nil) }
            return (focus, try await read(front, app: focus.app, &run, maxChildren: maxChildren))
        }
    }

    /// The window an input to a windowless app opened, once the app lists it: New answers before
    /// the document's window is on screen.
    private func newWindow(of app: App, _ finder: AppFinder) async throws -> Window? {
        let started = clock.now()
        while true {
            if let window = try await finder.frontWindow(of: app, deadline: deadline) { return window }
            guard clock.now() - started < Timing.newWindow, deadline.remaining > Timing.launchReserve else {
                return nil
            }
            try await clock.sleep(Timing.launchPoll)
        }
    }

    private static func isOnlyVisibleWindow(_ focus: SessionState.Focus, before: Set<Int>?, mac: MacAccess) -> Bool {
        guard let window = focus.window, window.pid == focus.app.pid, before == [window.number] else {
            return false
        }
        return mac.onScreenWindows(focus.app.pid) == [window.number]
    }

    private func moved(_ focus: SessionState.Focus, to window: Window?, _ run: inout Progress) -> SessionState.Focus {
        let moved = SessionState.Focus(app: focus.app, window: window)
        run.state.current = moved
        return moved
    }

    /// Keeps an output inside about 5,000 tokens: lines up to the budget, then where the whole tree is.
    private func cut(_ body: [String], _ revision: Revision, overflow: [String]) -> [String] {
        // Put list counts next to the window heading so a clipped reply still tells the agent
        // where to search, even when the first list consumes the remaining text budget.
        var lines = Array(body.prefix(1)) + overflow
        lines.append(contentsOf: body.dropFirst())
        let total = lines.reduce(0) { $0 + $1.count + 1 }
        guard total > Limits.outputCharacters else { return lines }
        var kept: [String] = []
        var size = 0
        for line in lines {
            guard size + line.count + 1 <= Limits.outputCharacters - Self.cutNoteRoom else { break }
            kept.append(line)
            size += line.count + 1
        }
        let whole = ([StateText.header(revision)] + StateText.full(revision)).joined(separator: "\n")
        let place =
            files.save(whole, stem: "tree").map { "The read is saved in \($0)" } ?? "The rest could not be saved"
        let printed = max(0, kept.count - 1 - overflow.count)
        kept.append(
            "Printed \(StateText.count(printed)) of \(StateText.count(revision.lines.count)) lines. \(place); use "
                + "computer find <words> to see the elements you need.")
        return kept
    }

    /// Room kept for the note that ends a cut output.
    private static let cutNoteRoom = 400
}

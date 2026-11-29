// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Wire

extension Call {
    /// What the call prints: the reads' text, then the state of the window used last (the app's
    /// instructions first, the first time), then, after a failed batch line, which lines ran.
    /// When every line ran but the state could not be read, that is the call's Problem: the agent
    /// must not take an empty output for "nothing changed".
    func render(_ run: inout Progress, failed: Problem?) async -> (output: String, problem: Problem?) {
        guard connected() else { return ("", failed) }
        var parts = run.notes
        var problem = failed
        var printedState = false
        if showsState(run, failed: failed), run.state.current != nil {
            do {
                var observation = failed == nil ? run.finalObservation : nil
                if failed?.type == .outcomeUnknown, let last = run.finalObservation, let focus = run.state.current,
                    lastUserInput(focus).map({ $0.at >= last.at }) != true
                {
                    try await checkTarget(focus)
                    guard await sessions.admits(session, agent: agent, at: clock.now()) else {
                        throw SessionError.stopped
                    }
                    observation = last
                }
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
                    if await stoppedMeanwhile(error), run.acted {
                        problem = SessionError.stoppedAfterRunning.problem
                    } else {
                        problem = Self.problem(for: error, line: nil, app: run.state.current?.app.name)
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

    /// Read the exact window from the press receipt. Another window opening later cannot confirm it.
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
            let selection = await mac.selection(in: window)
            guard result.window == window, lastUserInput(focus).map({ $0.at >= sentAt }) != true else {
                throw EngineError.deliveryUnconfirmed
            }
            run.state.current = SessionState.Focus(app: focus.app, window: result.window)
            run.finalObservation = (started, selection)
        } catch {
            if await stoppedMeanwhile(error) { throw SessionError.stopped }
            throw EngineError.deliveryUnconfirmed
        }
    }

    /// An Import dialog can belong to the sheet or appear in a new browser window.
    func observe(
        _ menu: SheetsMenu, since before: Revision, focus: SessionState.Focus, _ run: inout Progress
    ) async throws -> (SessionState.Focus, Revision?) {
        let page: Revision?
        do {
            page = try await read(before.window, app: focus.app, &run)
        } catch EngineError.refused(.windowGone) where !menu.staysOnPage {
            page = nil
        }
        let original = (SessionState.Focus(app: focus.app, window: page?.window ?? before.window), page)
        guard !menu.staysOnPage, !menu.showsResult(page, since: before) else { return original }
        let limit = min(deadline, Deadline(fromNow: Timing.ambiguousObservation))
        let windows = try await AppFinder(engine: engine, mac: mac).appWindows(of: focus.app.pid, deadline: limit)
        var matchingPicker: Revision?
        for listing in windows.listings
        where listing.onScreen && listing.window != before.window
            && !run.windowsBeforeImport.contains(listing.window.number)
        {
            guard limit.remaining > .zero else { return original }
            do {
                let picker = try await read(listing.window, app: focus.app, &run, by: limit)
                if menu.showsResult(picker, since: before) {
                    guard matchingPicker == nil else { return original }
                    matchingPicker = picker
                }
            } catch EngineError.refused(.windowGone) {
                continue
            }
        }
        guard let matchingPicker else { return original }
        return (SessionState.Focus(app: focus.app, window: matchingPicker.window), matchingPicker)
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
            // A person can take over for sign-in between confirmation and the caller's reply.
            if let window = current.window { try await checkNotHeld(window) }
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
        var parts: [String] = []
        if let bundleID = focus.app.bundleID, let block = instructions.block(for: bundleID),
            !run.state.instructed.contains(bundleID) || run.repeatInstructions
        {
            parts.append(block)
            if commit { run.state.instructed.insert(bundleID) }
        }
        if let note = run.external[focus.app.pid]?.text { parts.append(note) }
        if commit { run.external[focus.app.pid] = nil }
        guard let revision else {
            let opening = run.opening.contains(focus.app.pid)
            parts.append(opening ? StateText.opening(app: focus.app.name) : StateText.noWindow(app: focus.app.name))
            return parts.joined(separator: "\n")
        }
        var started = clock.now()
        if await mac.isHidden(focus.app.pid) { parts.append(StateText.hidden(app: focus.app.name)) }
        let window = revision.window
        let baseline = run.state.baselines[window]
        let diff = baseline.flatMap { run.printFull ? nil : StateText.diff(revision, since: $0, seen: run.state.seen) }
        var body: [String]
        if let diff {
            body = diff.outputLines(for: revision)
        } else {
            body = [StateText.header(revision)] + StateText.full(revision)
        }
        body = cut(body, revision, isDiff: diff != nil)
        run.trace.add("render", since: started, now: clock.now())
        started = clock.now()
        let selection: FocusReading
        if let observation {
            selection = observation.focus
        } else {
            selection = exactWindow ? .none : await mac.selection(in: window)
        }
        if let trailer = StateText.trailer(revision, focus: selection) {
            body.append(trailer)
        }
        run.trace.add("focus", since: started, now: clock.now())
        parts.append(body.joined(separator: "\n"))
        if commit {
            run.state.baselines[window] = StateText.Baseline(
                revision, focused: StateText.focusedElement(in: revision, focus: selection))
            run.state.seen.formUnion(revision.ids)
        }
        if run.screenshotWithState {
            let shot = try await screenshot(focus, &run)
            parts.append(Self.screenshotLine(shot, window, focus.app))
        }
        return parts.joined(separator: "\n")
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
        let before = run.windowsBefore[focus.app.pid]
        if !exactWindow, (run.acted && before != nil) || focus.window == nil {
            let finding = clock.now()
            // Existing siblings cannot be a newly opened result. Resolve ownership and titles
            // when another window appears or the original is no longer visibly present.
            if !Self.onlyKnownWindowsAreVisible(focus, before: before, mac: mac),
                let shown = try await finder.window(
                    after: focus.window, opened: before, of: focus.app, deadline: deadline)
            {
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
        guard let window = focus.window else { return (focus, nil) }
        let readLimit =
            exactWindow
            ? Deadline(fromNow: min(Timing.ambiguousObservation, deadline.remaining - Timing.lineReserve))
            : deadline
        guard readLimit.remaining > .zero else { throw EngineError.appUnavailable }
        do {
            let revision = try await read(window, app: focus.app, &run, by: readLimit)
            return (moved(focus, to: revision.window, &run), revision)
        } catch EngineError.refused(.windowGone) {
            if mac.windowExists(window) != false {
                throw EngineError.appUnavailable
            }
            if exactWindow {
                throw EngineError.refused(.windowGone)
            }
            focus = moved(focus, to: try await finder.frontWindow(of: focus.app, deadline: deadline), &run)
            guard let front = focus.window else { return (focus, nil) }
            return (focus, try await read(front, app: focus.app, &run))
        }
    }

    static func onlyKnownWindowsAreVisible(
        _ focus: SessionState.Focus, before: Set<Int>?, mac: MacAccess
    ) -> Bool {
        guard let window = focus.window, window.pid == focus.app.pid, let before, before.contains(window.number)
        else { return false }
        let visible = mac.onScreenWindows(focus.app.pid)
        return visible.contains(window.number) && visible.isSubset(of: before)
    }

    private func moved(_ focus: SessionState.Focus, to window: Window?, _ run: inout Progress) -> SessionState.Focus {
        let moved = SessionState.Focus(app: focus.app, window: window)
        run.state.current = moved
        return moved
    }

    /// Keeps an output inside about 5,000 tokens: lines up to the budget, then where the whole tree is.
    private func cut(_ body: [String], _ revision: Revision, isDiff: Bool) -> [String] {
        var size = 0
        var keptCount = 0
        for line in body {
            size += line.count + 1
            if size <= Limits.outputCharacters - Self.cutNoteRoom { keptCount += 1 }
            if size > Limits.outputCharacters { break }
        }
        guard size > Limits.outputCharacters else { return body }
        var kept = Array(body.prefix(keptCount))
        let tree = isDiff ? [StateText.header(revision)] + StateText.full(revision) : body
        let treeName = revision.complete ? "The whole tree" : "The partial tree"
        let place =
            files.save(tree.joined(separator: "\n"), stem: "tree").map { "\(treeName) is in \($0)" }
            ?? "The rest could not be saved"
        let printed = max(0, keptCount - 1)
        let total = StateText.count(body.count - 1)
        let unit = isDiff ? "update lines" : "lines"
        kept.append(
            "Printed \(StateText.count(printed)) of \(total) \(unit). \(place); use "
                + "computer find <words> to see the elements you need.")
        return kept
    }

    /// Room kept for the note that ends a cut output.
    private static let cutNoteRoom = 400
}

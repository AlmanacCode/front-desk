// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
public import Wire

/// What a `computer js` call has done so far, beside what any call tracks.
struct ScriptProgress: Sendable {
    /// What the code and its calls printed, in order.
    var printed: [String] = []
    /// A title-bound handle cannot follow a sibling, even after a menu action.
    var boundWindow: Window?
    /// Last complete read in this evaluation only. Consumed by the very next operation.
    var lastRead: (window: Window, at: ContinuousClock.Instant)?
    var images: [ScriptImage] = []
    var imageBytes = 0
    /// Reading another document in the same process cannot consume a pending observation.
    /// App-wide handles still follow the app when a command opens a new window.
    typealias Observation = (focus: SessionState.Focus, bound: Window?)
    var acted: [Observation] = []
    /// The actions that ran, in command form.
    var actions: [Action] = []
    /// An app a failed call left in a state the agent must see (an element gone, the app changed).
    var failedFocus: Observation?
    /// When each app's state was printed during the call, by pid. It counts as the agent's output
    /// only once the call returns: the model sees nothing before then, so the user's input after
    /// the previous call still makes the code's next action on that app refuse.
    var shown: [Int32: ContinuousClock.Instant] = [:]

    struct Action: Sendable {
        let line: String
        let app: String
        /// Stop, a deadline or a crash interrupted it: it may or may not have happened.
        var outcomeUnknown = false
    }
}

/// How a runner's evaluation came back to the host.
public enum ScriptOutcome: Sendable, Equatable {
    case finished(ScriptEnding)
    /// The runner had to be ended before the code finished.
    case ended(ScriptReset)
    /// No runner could be started.
    case notStarted
}

extension Call {
    /// Opens a `js` call: the session's state, after the Stop check. A second call of the same
    /// session (a Claude subagent's) waits here until this one closes.
    public func open() async -> Result<Progress, Problem> {
        do {
            return .success(
                Progress(state: try await sessions.checkOut(session, agent: agent, at: clock.now()), canAsk: false))
        } catch {
            return .failure(error.problem)
        }
    }

    /// One call from code. It passes the checks a batch line passes (Stop, the deadline, the screen,
    /// then whatever the command itself checks) and runs as that command does; only what it prints
    /// and returns differ.
    public func serve(_ request: ScriptCall, _ run: inout Progress) async -> ScriptAnswer {
        let command: Command? =
            switch request.operation {
            case .command(let command, _), .targeted(let command, _): command
            default: nil
            }
        run.script.boundWindow = nil
        let previous = run.script.lastRead
        run.script.lastRead = nil
        run.finalObservation = nil
        run.trace = CallTrace()
        run.started = clock.now()
        var failure: Problem?
        let printedBefore = run.script.printed.count
        defer {
            if Log.timingEnabled {
                logTiming(
                    run, what: "js." + (command.map(Self.verb) ?? "read"),
                    output: run.script.printed.dropFirst(printedBefore).joined(separator: "\n"), problem: failure)
            }
        }
        guard await sessions.admits(session, agent: agent, at: clock.now()) else {
            failure = SessionError.stopped.problem
            return .failed(problem: SessionError.stopped.problem)
        }
        // An agent whose shell gave up reads nothing more; acting on would only surprise it.
        if deadline.remaining < Timing.lineReserve || !connected() {
            let what =
                command.map {
                    $0.acts ? "its \(Self.ordinal(run.script.actions.count + 1)) action (\($0.line))" : "`\($0.line)`"
                } ?? "its next call"
            let problem =
                deadline.remaining == .zero && sleepTiming.slept
                ? Problem.interruptedBySleep() : ScriptError.deadlineReached(shell: shell, before: what)
            failure = problem
            return .failed(problem: problem)
        }
        do {
            try mac.macState().checkScreen()
            if let app = request.app {
                try await focus(on: app, &run)
                // A bound app must never send an element action to another app's window.
                let id: ElementID? =
                    switch (request.operation, command) {
                    case (.targeted(_, let id), _), (_, .click(.element(let id), _)), (_, .set(let id, _)),
                        (_, .scroll(.element(let id), _, _)), (_, .select(let id, _, _)), (_, .action(let id, _)):
                        id
                    case (_, .menu(let path)): Self.menuOpener(path)
                    default: nil
                    }
                if let id, let window = run.state.issuedIn[id],
                    window.pid != app.pid || (app.windowNumber != nil && window.number != app.windowNumber)
                {
                    throw CallError.elementUnknown(id: id)
                }
            }
            if case .click(.element(let id), let click) = command, click == Click(),
                let previous, let window = run.state.current?.window, previous.window == window,
                let revision = run.state.revisions[window], revision.element(id)?.element.role == "AXButton",
                revision.webAreas.isEmpty
            {
                run.script.lastRead = previous
            }
            let result = try await answer(request.operation, &run)
            if case .elements = request.operation, let window = run.state.current?.window {
                run.script.lastRead = (window, clock.now())
            } else if case .click = command, run.finalObservation != nil, let window = run.state.current?.window {
                run.script.lastRead = (window, clock.now())
            } else {
                run.script.lastRead = nil
            }
            return result
        } catch {
            run.script.lastRead = nil
            let problem =
                await stoppedMeanwhile(error)
                ? SessionError.stopped.problem
                : problem(for: error, line: nil, app: run.state.current?.app.name, presence: presence())
            if let command, command.acts, problem.effect == .unknown, let app = run.state.current?.app.name {
                run.script.actions.append(ScriptProgress.Action(line: command.line, app: app, outcomeUnknown: true))
            }
            if problem.type == .outcomeUnknown {
                await sessions.note(.mayNotHaveRun, app: run.state.current?.app.name, session: session)
            }
            if Self.showsStateAfter.contains(problem.type), let focus = run.state.current {
                run.script.failedFocus = (focus, run.script.boundWindow)
            }
            failure = problem
            return .failed(problem: problem)
        }
    }

    /// Hands the session's state back unchanged, for a call that printed nothing (`js --reset`).
    public func handBack(_ run: inout Progress) async {
        await sessions.checkIn(session, state: run.state, at: clock.now())
    }

    /// Text the code printed with `console.log`.
    public func console(_ text: String, _ run: inout Progress) {
        run.script.printed.append(text)
    }

    /// Ends the call: what the code printed and its value, then what changed in each app it acted on
    /// since that app's state was last printed, then, if it failed, where and after which actions.
    /// Hands the session's state back.
    public func close(_ run: inout Progress, outcome: ScriptOutcome, note: String?) async -> RunReply {
        let ran = !run.script.actions.isEmpty
        var problem: Problem?
        var stoppedAt: (line: Int?, source: String?) = (nil, nil)
        var value: JSONValue?
        var valueText: String?
        var reset = false
        switch outcome {
        case .finished(let ending):
            value = ending.value
            valueText = ending.valueText
            if let failure = ending.failure {
                stoppedAt = (failure.line, failure.source)
                switch failure.cause {
                case .problem(let thrown): problem = thrown
                case .thrown(let description): problem = ScriptError.thrown(description, line: failure.line, ran: ran)
                case .syntax(let message): problem = ScriptError.syntax(message, line: failure.line)
                case .unsettled: problem = ScriptError.unsettled(ran: ran)
                }
            }
        case .ended(let why):
            problem = ScriptError.ended(why, ran: ran)
            reset = true
        case .notStarted:
            problem = ScriptError.notStarted
        }
        var focuses = run.script.acted
        let failedFocus = run.script.failedFocus
        if let problem, Self.showsStateAfter.contains(problem.type), let failedFocus {
            focuses.removeAll { $0.focus.app.pid == failedFocus.focus.app.pid && $0.bound == failedFocus.bound }
            focuses.append(failedFocus)
        }
        var tail: [String] = []
        for (focus, bound) in focuses {
            run.script.boundWindow = bound
            run.state.current = focus
            do {
                if let bound, !run.state.scriptWindows.contains(bound) { throw CallError.documentClosed }
                let exact = problem?.type == .outcomeUnknown && focus == failedFocus?.focus
                tail.append(try await printState(&run, full: false, exactWindow: exact))
            } catch CallError.documentClosed {
                // Only an implicit observation can report closure. Explicit reads on a stale
                // handle still fail, and any previous action failure remains in force.
                if let bound {
                    tail.append(
                        "Window \"\(ElementText.clean(bound.title))\" in \(ElementText.clean(focus.app.name)) is closed."
                    )
                }
            } catch {
                Log.sessions.error(
                    "Could not read the state after code: \(String(describing: error), privacy: .private)")
                if problem == nil {
                    problem =
                        await stoppedMeanwhile(error)
                        ? SessionError.stoppedAfterRunning.problem
                        : Self.problem(for: error, line: nil, app: focus.app.name)
                }
            }
        }
        if let failed = problem, outcome != .notStarted {
            tail.append(failureText(at: stoppedAt, reset: reset, actions: run.script.actions))
            problem = finishScript(failed, line: stoppedAt.line, actions: run.script.actions)
        }
        // The call is over: what it printed is now the agent's last output of each app.
        for (pid, shown) in run.script.shown {
            run.state.lastOutput[pid] = shown
            run.state.released.remove(pid)
        }
        var notes = [note].compactMap { $0 }
        if let cutOff = run.state.cutOff {
            run.state.cutOff = nil
            notes.insert(
                "Your last command (\(cutOff)) was cut off and may have run. Check the state your code prints, or "
                    + "run `computer state`, before you repeat it.", at: 0)
        }
        var printed = run.script.printed
        if let valueText { printed.append(valueText) }
        let output = fit(notes: notes, printed: printed, tail: tail)
        await sessions.checkIn(session, state: run.state, at: clock.now())
        return RunReply(
            output: output, ran: run.script.actions.map(\.line), screenshot: run.screenshot, problem: problem,
            value: value, images: run.script.images.isEmpty ? nil : run.script.images)
    }

    /// Problems whose output shows the app's state, so the agent can decide again from it.
    private static let showsStateAfter: Set<ProblemType> = [
        .elementGone, .elementCovered, .appChanged, .outcomeUnknown, .deadlineReached, .menuNotFound,
    ]

    /// An app handle follows the last window in its process. A document handle always
    /// returns to the exact window previously selected, even if its title has changed.
    private func focus(on app: ScriptApp, _ run: inout Progress) async throws {
        guard let known = run.state.lastFocus[app.pid], known.app.name == app.name,
            known.app.bundleID ?? ScriptElement.absent == app.bundleId
        else { throw CallError.appNotChosen }
        var focus = known
        if let number = app.windowNumber {
            let key = Window(pid: app.pid, number: number, title: nil)
            guard let index = run.state.scriptWindows.firstIndex(of: key) else { throw CallError.documentClosed }
            let window = run.state.revisions[key]?.window ?? run.state.scriptWindows[index]
            run.script.boundWindow = window
            focus = SessionState.Focus(app: known.app, window: window)
        }
        try await checkTarget(focus)
        run.state.current = focus
    }

    private func answer(_ operation: ScriptOperation, _ run: inout Progress) async throws -> ScriptAnswer {
        switch operation {
        case .command(let command, let emit):
            return try await answer(command, emit: emit, &run)
        case .capture(let emit):
            return try await capture(&run, emit: emit)
        case .targeted(let command, let id):
            return try await answer(command, emit: true, &run, keyboardTarget: id)
        case .apps:
            return .done(value: .apps(apps: try await appInfos()), printed: false)
        case .waitFor(let words):
            return try await waitForElements(words, &run)
        case .find(let words):
            let focus = try currentFocus(run)
            let revision = try await read(try focus.openWindow(), app: focus.app, &run)
            let found = StateText.matching(words, in: revision)
            run.state.seen.formUnion(found.map(\.id))
            return .done(value: .elements(elements: Self.elements(found, in: revision)), printed: false)
        case .elements:
            let focus = try currentFocus(run)
            let revision = try await read(try focus.openWindow(), app: focus.app, &run)
            run.state.seen.formUnion(revision.ids)
            return .done(value: .elements(elements: Self.elements(revision.lines, in: revision)), printed: false)
        case .windows:
            // Every window, untitled ones as "": code counts and compares them. A sheet is part of
            // its window, as in `apps`.
            let focus = try currentFocus(run)
            let titles = try await AppFinder(engine: engine, mac: mac).windows(
                of: focus.app.pid, deadline: engineDeadline
            ).map { PrivateText.redact($0.window.title) }
            return .done(value: .titles(titles: titles), printed: false)
        case .end:
            let released = try await sessions.end(session, agent: agent, at: clock.now()).map(\.name)
            run.script.acted.removeAll()
            run.script.printed.append(Sessions.releaseText(released))
            return .done(value: .none, printed: true)
        case .pdf(let options): return try await processPDF(options, &run)
        case .browser:
            return .failed(
                problem: Problem(.appNotFound, detail: "Browser control is unavailable in this host instance."))
        }
    }

    /// Observe only. Never repeat the action that triggered the transition or mark a
    /// read inside the script as output the agent has already seen.
    private func waitForElements(_ words: String, _ run: inout Progress) async throws -> ScriptAnswer {
        let end = clock.now() + Timing.controlWait
        var delay = Timing.launchInitialPoll
        while true {
            guard connected(), deadline.remaining > Timing.lineReserve else {
                return .failed(problem: ScriptError.deadlineReached(shell: shell, before: "the next window read"))
            }
            guard await sessions.admits(session, agent: agent, at: clock.now()) else { throw SessionError.stopped }
            try mac.macState().checkScreen()
            let (_, revision) = try await look(&run, exactWindow: false)
            if let revision {
                let found = StateText.matching(words, in: revision)
                if !found.isEmpty {
                    run.state.seen.formUnion(found.map(\.id))
                    return .done(value: .elements(elements: Self.elements(found, in: revision)), printed: false)
                }
            }
            let remaining = end - clock.now()
            guard remaining > .zero else { return .done(value: .elements(elements: []), printed: false) }
            try await clock.sleep(min(delay, remaining))
            delay = min(delay * 2, Timing.launchPoll)
        }
    }

    private func answer(
        _ command: Command, emit: Bool, _ run: inout Progress, keyboardTarget: ElementID? = nil
    ) async throws -> ScriptAnswer {
        switch command {
        case .app:
            try await note(perform(command, line: nil, &run, boundToProcess: true), &run)
            let focus = try currentFocus(run)
            if emit {
                run.script.printed.append(contentsOf: run.notes)
                run.script.printed.append(try await printState(&run, full: true))
            }
            run.notes = []
            if let window = run.script.boundWindow { run.state.scriptWindows.update(with: window) }
            let app = ScriptApp(
                pid: focus.app.pid, name: focus.app.name, bundleId: focus.app.bundleID ?? ScriptElement.absent,
                windowNumber: run.script.boundWindow?.number)
            return .done(value: .app(app: app), printed: false)
        case .window:
            // A script's app handle stays bound to the process it was created for.
            try await note(perform(command, line: nil, &run, boundToProcess: true), &run)
            let focus = try currentFocus(run)
            let window = try focus.openWindow()
            run.script.boundWindow = window
            let text = try await printState(
                &run, full: focus.window.map { run.state.baselines[$0] == nil } ?? true, commit: emit)
            if emit { run.script.printed.append(text) }
            run.state.scriptWindows.update(with: window)
            return .done(value: .json(value: .number(Double(window.number)), text: text), printed: emit)
        case .state(let full, let screenshot):
            _ = try currentFocus(run)
            let text = try await printState(
                &run, full: full, instructionsAgain: full, screenshot: screenshot, commit: emit)
            if emit { run.script.printed.append(text) }
            return .done(value: .text(text: text), printed: emit)
        case .screenshot(let file):
            guard file == nil else {
                return .failed(
                    problem: Problem(.invalidCommand, detail: "Use app.screenshot() to save a picture of the window."))
            }
            let focus = try currentFocus(run)
            let shot = try await screenshot(focus, &run)
            if emit { run.script.printed.append(Self.screenshotLine(shot, try focus.openWindow(), focus.app)) }
            return .done(value: .screenshot(file: shot), printed: emit)
        case .find, .apps:
            try await note(perform(command, line: nil, &run), &run)
            let text = run.notes.joined(separator: "\n\n")
            run.notes = []
            if emit { run.script.printed.append(text) }
            return .done(value: .text(text: text), printed: emit)
        case .click, .set, .type, .paste, .key, .scroll, .drag, .select, .action, .menu:
            try await note(act(command, line: nil, &run, keyboardTarget: keyboardTarget), &run)
            // What the action's check found ("No visible change yet after clicking “×”") is printed
            // where it happened, before the state that follows the code.
            run.script.printed.append(contentsOf: run.notes)
            run.notes = []
            guard let focus = run.state.current else { return .done(value: .none, printed: false) }
            run.script.actions.append(ScriptProgress.Action(line: command.line, app: focus.app.name))
            let bound = run.script.boundWindow
            if let index = run.script.acted.firstIndex(where: { $0.focus.app.pid == focus.app.pid && $0.bound == bound }
            ) {
                run.script.acted[index] = (focus, bound)
            } else {
                run.script.acted.append((focus, bound))
            }
            return .done(value: .none, printed: false)
        case .wait, .ask:
            throw CallError.standsAlone(verb: Self.verb(command))
        }
    }

    /// Keep the base64 output comfortably below the socket's line limit, even with state text.
    private func capture(_ run: inout Progress, emit: Bool) async throws -> ScriptAnswer {
        let limit = WireCoding.maximumLineBytes / 2
        let remaining = emit ? limit - run.script.imageBytes : limit
        let focus = try currentFocus(run)
        let shot = try await screenshot(focus, &run)
        await sessions.note(.screenshot, app: focus.app.name, session: session)
        let file = try FileHandle(forReadingFrom: URL(filePath: shot.path))
        defer {
            do { try file.close() } catch {
                Log.sessions.error("Could not close a screenshot: \(error, privacy: .private)")
            }
        }
        let bytes = try file.read(upToCount: remaining / 4 * 3 + 1) ?? Data()
        let jpeg = bytes.base64EncodedString()
        if emit, let problem = appendImage(ScriptImage(file: shot, jpeg: jpeg), &run) {
            return .failed(problem: problem)
        }
        guard !jpeg.isEmpty, jpeg.utf8.count <= remaining else { return .failed(problem: Self.imageLimit) }
        return .done(value: .image(jpeg: jpeg), printed: emit)
    }

    private static let imageLimit = Problem(
        .invalidCommand, detail: "Screenshot output is full. Take fewer screenshots per call.")

    /// Native and browser observations share one socket budget.
    public func appendImage(_ image: ScriptImage, _ run: inout Progress) -> Problem? {
        let size = image.jpeg.utf8.count
        guard size > 0, size <= WireCoding.maximumLineBytes / 2 - run.script.imageBytes else { return Self.imageLimit }
        if let notice = image.file.notice { run.script.printed.append(notice) }
        run.script.imageBytes += size
        run.script.images.append(image)
        return nil
    }

    /// The current app's state as `state` prints it. After an action in that app the app's front
    /// window is shown, as after a command; otherwise the window code chose. Printing it (`commit`)
    /// means the agent has seen it, so it is not printed again after the code.
    private func printState(
        _ run: inout Progress, full: Bool, instructionsAgain: Bool = false, screenshot: Bool = false,
        commit: Bool = true, exactWindow: Bool = false
    ) async throws -> String {
        let pid = run.state.current?.app.pid
        let bound = run.script.boundWindow
        run.acted = run.script.acted.contains { $0.focus.app.pid == pid && $0.bound == bound }
        run.printFull = full
        run.repeatInstructions = instructionsAgain
        run.screenshotWithState = screenshot
        defer {
            run.printFull = false
            run.repeatInstructions = false
            run.screenshotWithState = false
        }
        let held = pid.map { (run.state.lastOutput[$0], run.state.released.contains($0)) }
        let text = try await stateText(&run, commit: commit, exactWindow: exactWindow)
        if commit, let pid, let held {
            run.script.acted.removeAll { $0.focus.app.pid == pid && $0.bound == bound }
            run.script.shown[pid] = run.state.lastOutput[pid]
            run.state.lastOutput[pid] = held.0
            if held.1 { run.state.released.insert(pid) }
        }
        return text
    }

    /// Tells Recently what a call from code did, as a command line's step tells it.
    private func note(_ step: RecentStep?, _ run: inout Progress) async {
        guard let step else { return }
        await sessions.note(step, app: run.state.current?.app.name, session: session)
    }

    private func appInfos() async throws -> [ScriptAppInfo] {
        var infos: [ScriptAppInfo] = []
        let finder = AppFinder(engine: engine, mac: mac)
        for app in try await finder.catalog(deadline: engineDeadline) {
            let protected = await sessions.isProtected(app)
            let windows =
                app.isRunning && !protected
                ? try await finder.windows(of: app.pid, deadline: engineDeadline)
                    .map { PrivateText.redact($0.window.title) } : []
            infos.append(
                ScriptAppInfo(
                    name: app.name, bundleId: app.bundleID ?? ScriptElement.absent, running: app.isRunning,
                    pid: app.isRunning ? app.pid : nil,
                    windows: windows,
                    protected: protected))
        }
        return infos
    }

    /// Elements as code sees them: their fields, and their line as state text prints it.
    static func elements(_ lines: [Revision.Line], in revision: Revision) -> [ScriptElement] {
        var byID: [ElementID: Element] = [:]
        func collect(_ nodes: [Revision.Rendered]) {
            for node in nodes {
                byID[node.id] = node.element
                collect(node.children)
            }
        }
        collect(revision.roots)
        return lines.compactMap { line in
            guard let element = byID[line.id] else { return nil }
            return ScriptElement(
                id: line.id.rawValue, role: ElementText.roleWord(element),
                title: element.title.map(PrivateText.redact) ?? ScriptElement.absent,
                description: element.description.map(PrivateText.redact) ?? ScriptElement.absent,
                value: element.value.map(PrivateText.redact) ?? ScriptElement.absent,
                placeholder: element.placeholder.map(PrivateText.redact) ?? ScriptElement.absent,
                help: element.help.map(PrivateText.redact) ?? ScriptElement.absent,
                settable: element.settable == true,
                states: ElementText.states(element), actions: ElementText.secondaryActions(element),
                parent: line.parent?.rawValue, depth: line.depth, line: line.text, identifier: element.identifier)
        }
    }

    /// Where the code stopped and which actions ran before it, in command form, so the agent knows
    /// what to run again.
    private func failureText(
        at place: (line: Int?, source: String?), reset: Bool, actions: [ScriptProgress.Action]
    ) -> String {
        var text = "Your code stopped"
        if let line = place.line {
            text += " at line \(line)"
            if let source = place.source { text += ", \(source)," }
        }
        text += " with the error below."
        let apps = Set(actions.map(\.app))
        if actions.isEmpty {
            text += " No action ran before it."
        } else if apps.count == 1, let app = apps.first {
            text += " Before it, these actions ran in \(app):"
        } else {
            text += " Before it, these actions ran:"
        }
        for action in actions {
            var line = "  \(action.line)"
            if apps.count > 1 { line += "   in \(action.app)" }
            if action.outcomeUnknown { line += "   outcome unknown: it may have run" }
            text += "\n" + line
        }
        return text + "\n" + (reset ? "Your JavaScript variables were reset." : "Your variables are kept.")
    }

    /// What a failure adds for the agent: where the code stopped, and whether any action ran.
    private func finishScript(_ problem: Problem, line: Int?, actions: [ScriptProgress.Action]) -> Problem {
        let effect: Problem.Effect = problem.effect == .none && !actions.isEmpty ? .partial : problem.effect
        var context = problem.context
        if let line { context["line"] = .number(Double(line)) }
        context["ran"] = .array(actions.map { .string($0.line) })
        return Problem(
            problem.type, detail: problem.detail, effect: effect, category: problem.category, context: context,
            instance: problem.instance)
    }

    /// Keeps the output inside the same budget as any other: what the code printed is cut first,
    /// and saved whole, because the state after it and the failure matter most.
    private func fit(notes: [String], printed: [String], tail: [String]) -> String {
        let fixed = (notes + tail).reduce(0) { $0 + $1.count + 2 }
        var code = printed.joined(separator: "\n")
        let room = max(0, Limits.outputCharacters - fixed - Self.cutRoom)
        if code.count > room {
            var kept = String(code.prefix(room))
            if let newline = kept.lastIndex(of: "\n") { kept = String(kept[..<newline]) }
            let place =
                files.save(code, stem: "output").map { "All of it is in \($0)." } ?? "The rest could not be saved."
            code =
                kept + (kept.isEmpty ? "" : "\n") + "Your code printed \(StateText.count(code.count)) characters; "
                + "the first \(StateText.count(kept.count)) are above. \(place)"
        }
        return (notes + (code.isEmpty ? [] : [code]) + tail).joined(separator: "\n\n")
    }

    /// Room kept for the line that ends cut output.
    private static let cutRoom = 300

    /// `1st`, `2nd`, `3rd`, `4th`, `11th`.
    static func ordinal(_ number: Int) -> String {
        let suffix: String
        switch (number % 10, number % 100) {
        case (_, 11...13): suffix = "th"
        case (1, _): suffix = "st"
        case (2, _): suffix = "nd"
        case (3, _): suffix = "rd"
        default: suffix = "th"
        }
        return "\(number)\(suffix)"
    }
}

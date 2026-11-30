// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
public import Wire

/// One agent-visible call: a single command, a batch, or a `computer js` evaluation. A batch runs
/// its lines in order, each as its own engine call, and stops at the first that fails; lines before
/// it ran and are not undone. It prints once, at the end: what the reads asked for, then what
/// changed in the window used last. Code mode serves each call from code through the same
/// commands (`Call+Script.swift`).
public struct Call: Sendable {
    public let session: SessionKey
    public let agent: Agent
    public let shell: AgentShell
    public let deadline: Deadline
    public let lines: [BatchLine]
    let engine: any Engine
    let sessions: Sessions
    let mac: MacAccess
    let instructions: AppInstructions
    public let files: SessionFiles
    let clock: CallClock
    let sleepTiming = SleepTiming()
    /// Whether the agent is still waiting for the answer; when its shell has given up, the
    /// remaining lines do not run, and code mode ends code that keeps running without it.
    public let connected: @Sendable () -> Bool

    public init(
        session: SessionKey, agent: Agent, request: RunRequest, engine: any Engine, sessions: Sessions,
        mac: MacAccess, instructions: AppInstructions, files: SessionFiles, clock: CallClock = .continuous,
        connected: @escaping @Sendable () -> Bool = { true }
    ) {
        self.init(
            session: session, agent: agent, shell: request.shell, deadline: request.deadline, lines: request.lines,
            engine: engine, sessions: sessions, mac: mac, instructions: instructions, files: files, clock: clock,
            connected: connected)
    }

    /// A call whose commands arrive one at a time: code mode's.
    public init(
        session: SessionKey, agent: Agent, shell: AgentShell, deadline: Deadline, lines: [BatchLine] = [],
        engine: any Engine, sessions: Sessions, mac: MacAccess, instructions: AppInstructions, files: SessionFiles,
        clock: CallClock = .continuous, connected: @escaping @Sendable () -> Bool = { true }
    ) {
        self.session = session
        self.agent = agent
        self.shell = shell
        self.deadline = deadline
        self.lines = lines
        self.engine = engine
        self.sessions = sessions
        self.mac = mac
        self.instructions = instructions
        self.files = files
        self.clock = clock
        self.connected = connected
    }

    public func run() async -> RunReply {
        if lines.count == 1, lines[0].command.waitsForPerson { return await runWaiting(lines[0]) }
        let started = clock.now()
        let state: SessionState
        do {
            state = try await sessions.checkOut(session, agent: agent, at: clock.now())
        } catch {
            return RunReply(output: "", ran: [], problem: error.problem)
        }
        var run = Progress(state: state)
        run.started = started
        run.trace.add("checkout", since: started, now: clock.now())
        let failed = await runLines(&run)
        let (output, problem) = await render(&run, failed: failed)
        await sessions.checkIn(session, state: run.state, at: clock.now())
        if Log.timingEnabled {
            logTiming(
                run, what: lines.map { Self.verb($0.command) }.joined(separator: ","), output: output, problem: problem)
        }
        return RunReply(
            output: output, ran: run.ran, screenshot: run.screenshot,
            problem: problem.map { finish($0, ran: run.ran.count) },
            exports: run.exports.isEmpty ? nil : run.exports)
    }

    /// What a call has done so far. Public so the host can hold it between the calls of one piece
    /// of code; only `Call` reads or changes it.
    public struct Progress: Sendable {
        var state: SessionState
        var ran: [String] = []
        /// Text the reads printed, in order: `apps`, `find`, `screenshot`.
        var notes: [String] = []
        /// Whether the call ends with the state of the current window, and in full.
        var printState = false
        var explicitState = false
        var appSelectionPending = false
        var printFull = false
        /// `state --full`: the app's instructions again, for an agent whose context was summarised.
        var repeatInstructions = false
        var screenshotWithState = false
        var acted = false
        /// Apps this call opened that had not drawn a window yet when it looked.
        var opening: Set<Int32> = []
        /// Apps this call sent input to while they had no window open: a New command's window may
        /// still be on its way when the output looks.
        var windowlessInput: Set<Int32> = []
        /// A final observed action already read the settled window the reply would read again.
        var finalObservation: (at: ContinuousClock.Instant, focus: FocusReading)?
        var screenshot: ScreenshotFile?
        var lastMenu: Int32?
        var exports: [ScreenshotFile] = []
        /// How long this call has waited for the user so far; the shell's cap covers the whole call.
        var waited: Duration = .zero
        /// Each app's window numbers just before the call's first input to it, so the output can
        /// follow a window or sheet the call opened.
        var windowsBefore: [Int32: Set<Int>] = [:]
        var script = ScriptProgress()
        /// Where this call's time went, for the `timing` log.
        var trace = CallTrace()
        /// When the call began, for its total in the `timing` log.
        var started: ContinuousClock.Instant?
        /// What the agent had seen of each window when the call began: its last output. Code mode
        /// prints states while it runs, but the model reads none of them until the call returns.
        let agentSaw: [Window: StateText.Baseline]
        /// When this call looked at each app, by pid, because it had changed since the agent's
        /// last output; the user's input before then is accounted for.
        var looked: [Destination: ContinuousClock.Instant] = [:]
        /// The read that look made, which the input that follows uses as its "before".
        var freshRead: Revision?
        /// What changed in each app before the call's first input to it, said with its state.
        var external: [Int32: ExternalChange] = [:]

        init(state: SessionState) {
            self.state = state
            agentSaw = state.baselines
        }
    }

    private func runLines(_ run: inout Progress) async -> Problem? {
        for (index, line) in lines.enumerated() {
            let number = lines.count > 1 ? index + 1 : nil
            if index > 0 {
                guard await sessions.admits(session, agent: agent, at: clock.now()) else {
                    return SessionError.stopped.problem
                }
            }
            let remaining = deadline.remaining
            if remaining == .zero, sleepTiming.slept { return .interruptedBySleep() }
            // An agent whose shell gave up reads nothing more; acting on would only surprise it.
            if index > 0, remaining < Timing.lineReserve || !connected() {
                return CallError.deadlineReached(shell: shell, ran: index, total: lines.count).problem
            }
            do {
                try mac.macState().checkScreen()
                let step = try await perform(line.command, line: number, &run)
                run.ran.append(line.text)
                if let step { await sessions.note(step, app: run.state.current?.app.name, session: session) }
            } catch {
                let error = await askedIfNeeded(error, line.command, line: number, &run)
                let problem =
                    await stoppedMeanwhile(error)
                    ? SessionError.stopped.problem
                    : problem(for: error, line: number, app: run.state.current?.app.name, presence: presence())
                if problem.type == .outcomeUnknown {
                    await sessions.note(.mayNotHaveRun, app: run.state.current?.app.name, session: session)
                }
                return problem
            }
        }
        return nil
    }

    /// One command, and what Recently says it did. Reads record what to print; actions reach the app.
    func perform(
        _ command: Command, line: Int?, _ run: inout Progress, boundToProcess: Bool = false
    ) async throws -> RecentStep? {
        let finder = AppFinder(engine: engine, mac: mac)
        run.finalObservation = nil
        run.lastMenu = nil
        switch command {
        case .app(let name):
            let finding = clock.now()
            // Checked before the app is opened: an app agents are kept out of is not even launched.
            let (app, launched, selected) = try await finder.app(
                named: name, deadline: deadline,
                canRead: { [sessions] in await !sessions.isProtected($0) },
                vet: { [sessions, session, agent, clock] found in
                    try await sessions.check(found, for: session)
                    guard await sessions.admits(session, agent: agent, at: clock.now()) else {
                        throw SessionError.stopped
                    }
                })
            run.trace.add("app-lookup", since: finding, now: clock.now())
            let picking = clock.now()
            var window = selected
            if window == nil { window = try await finder.frontWindow(of: app, deadline: deadline) }
            if launched { run.notes.append("Opened \(ElementText.clean(app.name)) (PID \(app.pid)).") }
            if window == nil, launched {
                window = try await firstWindow(of: app, finder)
                if window == nil { run.opening.insert(app.pid) }
            }
            run.trace.add("window-selection", since: picking, now: clock.now())
            try await sessions.acquire(
                app, window: window, observing: window != nil, for: session, agent: agent, at: clock.now())
            run.state.apps[app.pid] = app
            run.state.current = SessionState.Focus(app: app, window: window)
            run.printState = true
            run.printFull = true
            run.appSelectionPending = true
        case .open(let url):
            let opening = clock.now()
            // Chrome is checked before anything is asked of it: a kept-out Chrome opens nothing.
            let (app, number) = try await mac.openPage(url) { [sessions, session, agent, clock] chrome in
                try await sessions.check(chrome, for: session)
                guard await sessions.admits(session, agent: agent, at: clock.now()) else { throw SessionError.stopped }
            }
            run.trace.add("page-open", since: opening, now: clock.now())
            let windows = try await finder.appWindows(of: app.pid, deadline: deadline)
            guard let window = windows.all.first(where: { $0.window.number == number })?.window else {
                throw CallError.pageWindowMissing
            }
            run.notes.append("Opened the page in a new \(ElementText.clean(app.name)) window, behind the user's app.")
            try await sessions.acquire(
                app, window: window, observing: true, for: session, agent: agent, at: clock.now())
            run.state.apps[app.pid] = app
            run.state.current = SessionState.Focus(app: app, window: window)
            run.printState = true
            run.printFull = true
            run.appSelectionPending = true
        case .apps:
            run.notes.append(try await appsList())
            return nil
        case .window(let title):
            let current = try currentFocus(run)
            try await checkTarget(current)
            let (app, window) = try await finder.window(
                titled: title, of: current.app, deadline: deadline, acrossProcesses: !boundToProcess
            ) {
                [sessions] in await !sessions.isProtected($0)
            }
            try await sessions.acquire(app, window: window, for: session, agent: agent, at: clock.now())
            run.state.apps[app.pid] = app
            run.state.current = SessionState.Focus(app: app, window: window)
            run.appSelectionPending = true
            run.printState = true
            run.printFull = run.printFull || run.state.baselines[window] == nil
        case .state(let full, let screenshot):
            _ = try currentFocus(run)
            run.printState = true
            run.explicitState = true
            run.printFull = run.printFull || full
            run.repeatInstructions = run.repeatInstructions || full
            run.screenshotWithState = run.screenshotWithState || screenshot
        case .find(let words):
            let current = try currentFocus(run)
            let revision = try await read(try current.openWindow(), app: current.app, &run)
            if run.appSelectionPending, !run.explicitState, !run.acted {
                run.printState = false
                run.printFull = false
                if let instruction = takeInstructions(current.app, &run) { run.notes.append(instruction) }
            }
            let found = StateText.find(words, in: revision, limit: Limits.findMatches)
            run.state.seen.formUnion(found.shown)
            run.notes.append(found.text)
        case .screenshot(let file):
            let current = try currentFocus(run)
            let shot = try await screenshot(current, &run)
            if file != nil { run.exports.append(shot) }
            run.notes.append(Self.screenshotLine(shot, try current.openWindow(), current.app))
            return .screenshot
        case .wait, .ask:
            throw CallError.standsAlone(verb: Self.verb(command))
        default:
            let step = try await act(command, line: line, &run)
            if case .menu = command { run.lastMenu = run.state.current?.app.pid }
            run.acted = true
            run.printState = true
            return step
        }
        return .read
    }

    /// The first window of an app this call opened. LaunchServices answers before most apps have
    /// drawn one, and "no window open" would send the agent to File > New for a second one.
    private func firstWindow(of app: App, _ finder: AppFinder) async throws -> Window? {
        let started = clock.now()
        while clock.now() - started < Timing.launchWindow, deadline.remaining > Timing.launchReserve {
            try await clock.sleep(Timing.launchPoll)
            if let window = try await finder.frontWindow(of: app, deadline: deadline) { return window }
        }
        return nil
    }

    func currentFocus(_ run: Progress) throws -> SessionState.Focus {
        guard let current = run.state.current else { throw CallError.appNotChosen }
        return current
    }

    /// Reads a window and stores the revision; the baseline does not move.
    func read(
        _ window: Window, app: App, _ run: inout Progress, by limit: Deadline? = nil, maxChildren: Int? = nil
    ) async throws -> Revision {
        try await checkTarget(SessionState.Focus(app: app, window: window))
        try await checkNotHeld(window)
        let tag = await label(&run)
        guard await sessions.admits(session, agent: agent, at: clock.now()) else { throw SessionError.stopped }
        let readStarted = clock.now()
        let readDeadline = min(engineDeadline, limit ?? deadline)
        let read = try await engine.read(window, nameTag: tag, maxChildren: maxChildren, deadline: readDeadline)
        run.trace.add("read", since: readStarted, now: clock.now())
        let revision = Revision(read, previous: run.state.revisions[window], ids: &run.state.ids, cut: cutValue)
        run.state.store(revision)
        return revision
    }

    /// The selected app and the actual window owner can differ for remote panels.
    func checkTarget(_ focus: SessionState.Focus) async throws {
        try await sessions.check(focus.app, for: session)
        for pid in Set([focus.app.pid, focus.pid]) {
            if let owner = await mac.runningApp(pid) {
                try await sessions.check(owner, for: session)
            }
        }
    }

    func nameTag(_ run: Progress) -> String {
        run.state.nameTag ?? agent.name
    }

    /// The name tag for an engine call. After a release the engine refuses calls that carry the
    /// ended tag, so the cursor is started again first.
    func label(_ run: inout Progress) async -> String {
        let tag = nameTag(run)
        guard run.state.cursorEnded else { return tag }
        do {
            try await engine.startCursor(nameTag: tag, deadline: engineDeadline)
            run.state.cursorEnded = false
            run.state.cursorShown = true
        } catch {
            Log.engine.error("The agent cursor did not start again: \(String(describing: error), privacy: .private)")
        }
        return tag
    }

    /// Whether the engine refused because the user stopped this agent while the call was on its way:
    /// Stop ends the agent's cursor session, and the engine refuses every later call that carries
    /// it. The agent must hear `user_stopped`, not that something failed.
    func stoppedMeanwhile(_ error: any Error) async -> Bool {
        if error as? SessionError == .stopped { return true }
        if case EngineError.cancelled = error {
            return !(await sessions.admits(session, agent: agent, at: clock.now()))
        }
        guard case EngineError.refused(.sessionEnded) = error else { return false }
        return !(await sessions.admits(session, agent: agent, at: clock.now()))
    }

    /// One `timing` line for the call: its total, its parts, and how big its output was.
    func logTiming(_ run: Progress, what: String, output: String, problem: Problem?) {
        guard Log.timingEnabled, let started = run.started else { return }
        let total = CallTrace.milliseconds(clock.now() - started)
        let tokens = (output.utf8.count + 3) / 4
        let outcome = problem.map { $0.type.rawValue } ?? "ok"
        Log.timing.info(
            "call \(what, privacy: .public) \(outcome, privacy: .public): total \(total, privacy: .public) ms; \(run.trace.text, privacy: .public); output \(output.utf8.count, privacy: .public) bytes ≈ \(tokens, privacy: .public) tokens"
        )
    }

    /// A command's first word, the only part of it the log may show: the rest can be the user's text.
    static func verb(_ command: Command) -> String {
        command.line.split(separator: " ").first.map(String.init) ?? "?"
    }

    /// The deadline for one engine call: the call's, or sooner.
    var engineDeadline: Deadline {
        min(deadline, Deadline(fromNow: Timing.engineCall))
    }

    private func cutValue(_ value: String) -> String {
        guard value.count > Limits.valueCharacters else { return value }
        let kept = String(value.prefix(Limits.valueCharacters))
        let rest = StateText.count(value.count - Limits.valueCharacters)
        let place = files.save(value, stem: "value").map { "whole value in \($0)" } ?? "the rest could not be saved"
        return "\(kept)…[+\(rest) characters; \(place)]"
    }

    func screenshot(
        _ focus: SessionState.Focus, _ run: inout Progress
    ) async throws -> ScreenshotFile {
        if await mac.screenProblem() != nil { throw CallError.screenAccessOff }
        let window = try focus.openWindow()
        try await checkTarget(focus)
        try await checkNotHeld(window)
        guard !PrivateText.containsSecret(window.title) else { throw CallError.screenshotTitleRedacted }
        let inStrip = await mac.pointsMiss(window) == .stageStrip
        do {
            try files.prepare()
        } catch  where DiskSpace.exhausted(error) {
            throw Problem.diskFull()
        }
        let tag = await label(&run)
        guard await sessions.admits(session, agent: agent, at: clock.now()) else { throw SessionError.stopped }
        let capture: ScreenshotFile
        do {
            capture = try await engine.screenshot(
                window, nameTag: tag, file: files.newFile("shot", extension: "jpg"),
                longestSide: Self.longestSide(Self.frame(of: window, in: run.state)), deadline: engineDeadline)
        } catch .refused(.screenAccessOff) {
            throw CallError.screenAccessOff
        } catch .refused(.other) where files.tooFullForScreenshot {
            throw Problem.diskFull()
        }
        let strip = if inStrip { true } else { await mac.pointsMiss(window) == .stageStrip }
        let shot = ScreenshotFile(
            path: capture.path, width: capture.width, height: capture.height,
            notice: strip ? Self.stripScreenshotNotice : nil)
        run.screenshot = shot
        return shot
    }

    /// The window's frame as its own element reports it. The window server's frame can be a
    /// thumbnail's (Stage Manager shows windows of apps in the background that way).
    static func frame(of window: Window, in state: SessionState) -> Rect {
        state.revisions[window]?.roots.first?.element.frame ?? window.frame
            ?? Rect(x: 0, y: 0, width: 1_600, height: 1_000)
    }

    /// The longest side, in pixels, that keeps a screenshot within 2048 × 768 at the window's
    /// shape, measured in points so a Retina display does not double it.
    static func longestSide(_ frame: Rect) -> Int {
        let long = max(frame.width, frame.height)
        let short = max(1, min(frame.width, frame.height))
        let limit = min(
            Double(Limits.screenshotLongestSide), long, Double(Limits.screenshotShortestSide) * long / short)
        return max(1, Int(limit.rounded(.down)))
    }

    private static let stripScreenshotNotice =
        CallError.stageStripNotice
        + " The saved image shows the window contents at capture size."

    static func screenshotLine(_ shot: ScreenshotFile, _ window: Window, _ app: App) -> String {
        (shot.notice.map { $0 + "\n" } ?? String())
            + "Saved image of \"\(ElementText.clean(window.title))\" in \(ElementText.clean(app.name)): "
            + "\(shot.path) (\(shot.width)×\(shot.height) pixels)."
    }

    func appsList() async throws -> String {
        let finder = AppFinder(engine: engine, mac: mac)
        let apps = try await finder.catalog(deadline: engineDeadline)
        var running: [String] = []
        for app in apps where app.isRunning {
            let name = await label(app)
            if await sessions.isProtected(app) {
                running.append("  \(name) — PID \(app.pid)")
                continue
            }
            do {
                let windows = try await finder.windows(of: app.pid, deadline: engineDeadline)
                let titles = windows.map(\.window.title).filter { !$0.isEmpty }
                let listed =
                    titles.isEmpty
                    ? String() : ": " + titles.map { "\"\(ElementText.clean($0))\"" }.joined(separator: ", ")
                let count = windows.count == 1 ? "1 window" : "\(windows.count) windows"
                running.append("  \(name) — PID \(app.pid), \(count)\(listed)")
            } catch EngineError.refused(.appGone) {
                continue
            }
        }
        var installed: [String] = []
        for app in apps where !app.isRunning && !apps.contains(where: { $0.isRunning && finder.same(app, $0) }) {
            installed.append("  \(await label(app))")
        }
        return (["Running:"] + running + ["Installed:"] + installed).joined(separator: "\n")
    }

    /// `TextEdit (com.apple.TextEdit)`, and `(protected)` after an app agents are kept out of, so the
    /// agent learns before it tries.
    private func label(_ app: App) async -> String {
        let protected = await sessions.isProtected(app) ? " (protected)" : ""
        var hidden = ""
        if app.isRunning, await mac.isHidden(app.pid) { hidden = " (hidden)" }
        guard let bundleID = app.bundleID else { return ElementText.clean(app.name) + protected + hidden }
        return "\(ElementText.clean(app.name)) (\(ElementText.clean(bundleID)))\(protected)\(hidden)"
    }

    /// Adds what the agent needs to act on a failure: the lines that ran, and whether any did.
    private func finish(_ problem: Problem, ran: Int) -> Problem {
        guard lines.count > 1 else { return problem }
        let effect: Problem.Effect = problem.effect == .none && ran > 0 ? .partial : problem.effect
        var context = problem.context
        context["line"] = .number(Double(ran + 1))
        context["ran"] = .array(lines.prefix(ran).map { .string($0.text) })
        return Problem(
            problem.type, detail: problem.detail, effect: effect, category: problem.category, context: context,
            instance: problem.instance)
    }

    func problem(for error: any Error, line: Int?, app: String?, presence: Presence = .here) -> Problem {
        let problem = Self.problem(for: error, line: line, app: app, presence: presence)
        if sleepTiming.slept, [.appNotResponding, .outcomeUnknown, .deadlineReached].contains(problem.type) {
            return .interruptedBySleep(effect: problem.effect)
        }
        return problem
    }

    static func problem(for error: any Error, line: Int?, app: String?, presence: Presence = .here) -> Problem {
        switch error {
        case let problem as Problem: return problem
        case let error as CallError: return error.problem
        case let error as SessionError: return error.problem
        case let error as InputError: return error.problem
        case let error as KeyboardError: return error.problem
        case let error as AskError: return error.problem(presence: presence)
        case let error as EngineError: return engineProblem(error, line: line, app: app)
        default:
            Log.sessions.error("A call failed: \(error, privacy: .private)")
            return Problem(
                .internalError,
                detail: "Front Desk hit an internal error, so this command may not have finished. Run "
                    + "`computer state` before you continue.", effect: .unknown)
        }
    }

    private static func engineProblem(_ error: EngineError, line: Int?, app: String?) -> Problem {
        let app = app ?? "The app"
        switch error {
        case .refused(.appGone): return CallError.appQuit(app: app).problem
        case .refused(.windowGone): return CallError.windowNotOpen(app: app).problem
        case .refused(.windowRequired): return CallError.inputNeedsWindow(app: app).problem
        case .refused(.needsForeground), .refused(.notReachable):
            return CallError.needsFront(app: app, line: line).problem
        case .refused(.notShown): return CallError.appHidden(app: app, line: line).problem
        case .refused(.appNotFound): return CallError.appNotFound(name: app).problem
        case .timedOut, .crashed, .cancelled:
            return Problem(
                .outcomeUnknown,
                detail: "\(app) stopped responding while \(line.map { "line \($0)" } ?? "your command") ran, so it "
                    + "may or may not have happened. Run `computer state` and check before you repeat it.",
                effect: .unknown)
        default: return error.problem
        }
    }
}

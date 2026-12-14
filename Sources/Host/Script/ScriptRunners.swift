// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import Foundation
import Wire

/// Code mode's runners, one per session that uses `computer js`, and the limits on each. A runner
/// is started on its session's first `js` call and kept, so variables survive between calls; it is
/// ended when its code runs away (past the deadline without calling, over 1 GiB, or on after a
/// Stop), when the agent forgets its variables, and when the session goes idle. The session's next
/// `js` output then says why its variables are gone.
///
/// The runner reaches the Mac only through `Call.serve`, so every call from code passes the same
/// Stop, yield, protected-app and deadline checks as a command line.
actor ScriptRunners {
    private let executable: URL
    private let stops: StopSwitch
    private let browser: BrowserDesk?
    private var runners: [SessionKey: Entry] = [:]
    /// Why each session's variables went away, until its next `js` call says so.
    private var resets: [SessionKey: ScriptReset] = [:]
    /// Sessions whose variables lived in the previous run of the host, by their cache folder's name.
    private var restarted: Set<String>

    private struct Entry {
        let runner: Runner
        var lastUsed: ContinuousClock.Instant
    }

    /// The file in a session's cache folder that says the session has JavaScript variables, so a
    /// restarted host can tell the agent they are gone.
    static let marker = "variables"

    init(executable: URL, stops: StopSwitch, restarted: Set<String> = [], browser: BrowserDesk? = nil) {
        self.executable = executable
        self.stops = stops
        self.restarted = restarted
        self.browser = browser
    }

    /// Runs `code` in the session's runner and renders the whole `js` output.
    func evaluate(_ code: String, call: Call) async -> RunReply {
        var run: Call.Progress
        switch await call.open() {
        case .success(let progress): run = progress
        case .failure(let problem): return RunReply(output: "", ran: [], problem: problem)
        }
        let session = call.session
        var note = resets.removeValue(forKey: session)?.note
        if restarted.remove(call.files.folder.lastPathComponent) != nil, runners[session] == nil {
            note = note ?? ScriptReset.restarted.note
        }
        guard let runner = runner(for: session, files: call.files) else {
            return await call.close(&run, outcome: .notStarted, note: note)
        }
        runners[session]?.lastUsed = .now
        let (outcome, ended) = await converse(runner, code: code, call: call, &run)
        if let ended {
            await runner.end()
            if runners[session]?.runner === runner { runners[session] = nil }
            // The agent hears why in this output, unless it cannot see it: the code had finished, or
            // nobody reads this answer. Then the next `js` output says it.
            if case .finished = outcome { resets[session] = ended }
            if ended == .cutOff { resets[session] = ended }
            Log.script.notice("Ended a session's code: \(String(describing: ended), privacy: .public)")
        } else {
            runners[session]?.lastUsed = .now
        }
        return await call.close(&run, outcome: outcome, note: note)
    }

    /// `computer js --reset`. Waits for a running `js` call of the session to finish first.
    func forget(call: Call) async -> Result<ForgetReply, Problem> {
        var run: Call.Progress
        switch await call.open() {
        case .success(let progress): run = progress
        case .failure(let problem): return .failure(problem)
        }
        if let entry = runners.removeValue(forKey: call.session) { await entry.runner.end() }
        resets[call.session] = nil
        restarted.remove(call.files.folder.lastPathComponent)
        Self.unmark(call.files)
        await call.handBack(&run)
        return .success(
            ForgetReply(output: "Forgot your JavaScript variables. Apps, windows and element IDs stay as they are."))
    }

    /// Ends the runners of sessions idle for as long as a session record lives.
    func sweep(at now: ContinuousClock.Instant) async {
        for (session, entry) in runners where now - entry.lastUsed >= Timing.sessionRecord {
            runners[session] = nil
            resets[session] = .idle
            await entry.runner.end()
        }
    }

    private func runner(for session: SessionKey, files: SessionFiles) -> Runner? {
        if let entry = runners[session] { return entry.runner }
        do {
            let runner = try Runner(executable: executable)
            runners[session] = Entry(runner: runner, lastUsed: .now)
            Self.mark(files)
            return runner
        } catch {
            Log.script.error("Could not start code mode: \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    /// Sends the code and serves the runner's calls until it finishes. Beside it, a watch ends the
    /// runner if its code runs away; the reason comes back as `ended`, also when the code finished
    /// in the same moment, so a dead runner is never kept.
    private func converse(
        _ runner: Runner, code: String, call: Call, _ run: inout Call.Progress
    ) async -> (ScriptOutcome, ended: ScriptReset?) {
        guard await runner.send(.evaluate(code: code)) else { return (.ended(.crashed), .crashed) }
        let stops = stops
        return await withTaskGroup(of: ScriptReset?.self) { group in
            group.addTask { await Self.watch(runner, call: call, stops: stops) }
            var finished: ScriptEnding?
            exchange: while let line = await runner.next() {
                switch line {
                case .call(let request):
                    let answer: ScriptAnswer
                    if case .browser(let action, let emit, let profileKey) = request.operation, let browser {
                        let reply = await browser.run(
                            action, session: call.session, agent: call.agent, deadline: call.deadline, emit: emit,
                            profileKey: profileKey)
                        run.recordBrowserAction(action, problem: reply.problem)
                        if let problem = reply.problem {
                            answer = .failed(problem: problem)
                        } else if emit, let image = reply.image, let problem = call.appendImage(image, &run) {
                            answer = .failed(problem: problem)
                        } else {
                            if emit && !reply.output.isEmpty { call.console(reply.output, &run) }
                            answer = .done(
                                value: .json(value: reply.data ?? .null, text: reply.output),
                                printed: emit && !reply.output.isEmpty)
                        }
                    } else {
                        answer = await call.serve(request, &run)
                    }
                    guard await runner.send(.answer(answer: answer)) else { break exchange }
                case .console(let text):
                    call.console(text, &run)
                case .finished(let ending):
                    finished = ending
                    break exchange
                }
            }
            group.cancelAll()
            let killed = await group.next() ?? nil
            if let finished { return (.finished(finished), killed) }
            let reason = killed ?? .crashed
            return (.ended(reason), reason)
        }
    }

    /// Runs beside the code until cancelled. Returns why it ended the runner, if it did.
    private static func watch(_ runner: Runner, call: Call, stops: StopSwitch) async -> ScriptReset? {
        var stoppedAt: ContinuousClock.Instant?
        var cutOffAt: ContinuousClock.Instant?
        while true {
            do {
                try await Task.sleep(for: Timing.scriptWatch)
            } catch {
                return nil
            }
            let now = ContinuousClock.now
            if stoppedAt == nil,
                stops.marks.contains(where: { $0.session == call.session || $0.agent == call.agent.process })
            {
                stoppedAt = now
            }
            if cutOffAt == nil, !call.connected() { cutOffAt = now }
            // Only code that is itself running is ended; while the host serves a call, that call
            // keeps its own deadline and Stop checks.
            guard let running = await runner.runningFor(at: now) else { continue }
            if let stoppedAt, now - stoppedAt >= Timing.scriptStopGrace {
                await runner.kill()
                return .stopped
            }
            // Nobody reads this call's answer any more; its next call would refuse anyway.
            if let cutOffAt, now - cutOffAt >= Timing.scriptStopGrace {
                await runner.kill()
                return .cutOff
            }
            if call.deadline.remaining <= Timing.scriptReplyMargin {
                await runner.kill()
                return .timeLimit(seconds: max(1, Int(running.timeInterval.rounded())))
            }
            if await runner.memory() > Limits.scriptMemoryBytes {
                await runner.kill()
                return .memory
            }
        }
    }

    private static func mark(_ files: SessionFiles) {
        do {
            try files.prepare()
            try Data().write(to: files.folder.appending(path: marker))
        } catch {
            Log.script.error("Could not mark a session as having variables: \(error, privacy: .public)")
        }
    }

    private static func unmark(_ files: SessionFiles) {
        do {
            try FileManager.default.removeItem(at: files.folder.appending(path: marker))
        } catch CocoaError.fileNoSuchFile {
            return
        } catch {
            Log.script.error("Could not clear a session's variables mark: \(error, privacy: .public)")
        }
    }
}

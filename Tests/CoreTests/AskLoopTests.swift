// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
import Testing
import Wire

@testable import Core

/// The agent's side of the ask loop, end to end through `Call`: a step that needs the person
/// returns `waiting_for_person` with an ask; `wait` waits for them and then prints what changed;
/// Not now, an unanswered ask and an unknown one each end it with their own type; and nobody
/// reads a window while the person signs in there. Every wait runs on a clock moved by hand.
struct AskLoopTests {
    private let agent = Agent(name: "Codex", process: ProcessIdentity(pid: 100, startMicroseconds: 1))
    private let session = SessionKey("codex:a")
    private let other = SessionKey("claude:b")
    private let clock = ManualClock()

    private func sessions() -> Sessions {
        Sessions(stops: StopSwitch(file: nil, now: clock.now), protection: ProtectedApps(ownBundleIDs: []))
    }

    private func run(
        _ text: String, _ command: Command, engine: ScriptedEngine, sessions: Sessions, mac: MacAccess? = nil,
        as key: SessionKey? = nil, shell: AgentShell = .codex
    ) async -> RunReply {
        let key = key ?? session
        // The window server knows the window unless a test closes it.
        var mac = mac ?? FakeUser(clock: clock).mac
        mac.windowExists = { _ in true }
        return await Call(
            session: key, agent: agent,
            request: RunRequest(
                session: key, shell: shell, deadline: Deadline(fromNow: .seconds(600)),
                lines: [BatchLine(text: text, command: command)]),
            engine: engine, sessions: sessions, mac: mac,
            instructions: AppInstructions(texts: [:]),
            files: SessionFiles(folder: FileManager.default.temporaryDirectory.appending(path: "cu-tests-\(UUID())")),
            clock: clock.clock
        ).run()
    }

    /// The ID on the password field's line of a printed tree.
    private static func fieldID(_ output: String) -> ElementID? {
        let line = output.split(separator: "\n").first { $0.contains("secure text field") }
        let word = line?.split(whereSeparator: { $0 == " " || $0 == "\t" }).first.map(String.init)
        return word.flatMap(Int.init).map(ElementID.init)
    }

    private func askID(_ reply: RunReply) -> String? {
        if case .string(let id)? = reply.problem?.context["ask"] { return id }
        return nil
    }

    // MARK - Front Desk asks for the agent

    @Test(arguments: [EngineError.Refusal.needsForeground, .notReachable])
    func backgroundReadRetriesReturnTheRefusalWithoutOpeningAnAsk(_ refusal: EngineError.Refusal) async throws {
        let engine = ScriptedEngine()
        let sessions = sessions()
        _ = await run("app Notes", .app(name: "Notes"), engine: engine, sessions: sessions)
        await engine.refusingReads(refusal)
        for _ in 0..<2 {
            let reply = await run("find Done", .find(words: "Done"), engine: engine, sessions: sessions)
            #expect(reply.problem?.type == .needsFront)
            #expect(askID(reply) == nil)
            let pending = try await sessions.waitOn(nil, for: session, agent: agent, at: clock.now)
            #expect(pending == nil)
        }
    }

    @Test func listedWindowThatCodeCannotReadDoesNotInterruptThePerson() async throws {
        let engine = ScriptedEngine()
        let sessions = sessions()
        var mac = FakeUser(clock: clock).mac
        mac.windowExists = { _ in true }
        let call = Call(
            session: session, agent: agent, shell: .codex, deadline: Deadline(fromNow: Timing.engineCall),
            engine: engine, sessions: sessions, mac: mac, instructions: AppInstructions(texts: [:]),
            files: SessionFiles(folder: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)),
            clock: clock.clock)
        var progress = try await call.open().get()
        let selected = await call.serve(
            .init(app: nil, operation: .command(command: .app(name: "Notes"), emit: false)),
            &progress)
        guard case .done(value: .app(let app), _) = selected else {
            Issue.record("Could not bind the fixture app")
            return
        }
        await engine.refusingReads(.notReachable)
        let windows = await call.serve(.init(app: app, operation: .windows), &progress)
        #expect(windows == .done(value: .titles(titles: ["Notes"]), printed: false))
        let reads: [ScriptOperation] = [
            .command(command: .window(title: "Notes"), emit: false),
            .command(command: .state(full: true, screenshot: false), emit: true),
            .find(words: "Done"), .elements,
        ]
        for read in reads {
            let reply = await call.serve(.init(app: app, operation: read), &progress)
            guard case .failed(let problem) = reply else {
                Issue.record("Expected a refused read")
                continue
            }
            #expect(problem.type == .needsFront)
        }
        _ = await call.close(&progress, outcome: .finished(ScriptEnding()), note: nil)
        #expect(try await sessions.waitOn(nil, for: session, agent: agent, at: clock.now) == nil)
    }

    @Test func anInputOnlyTheFrontTakesAsksThePersonAndJoinsOnRetry() async throws {
        let engine = ScriptedEngine()
        let sessions = sessions()
        _ = await run("app Notes", .app(name: "Notes"), engine: engine, sessions: sessions)
        await engine.refusingBackground(.needsForeground)
        let first = await run(
            "key super+t", .key(chords: [KeyChord(modifiers: [.command], key: .character("t"))]), engine: engine,
            sessions: sessions)
        let problem = try #require(first.problem)
        #expect(problem.type == .waitingForPerson)
        #expect(problem.exitStatus == 75)
        #expect(problem.effect == .none)
        #expect(problem.context["reason"] == .string("front"))
        let id = try #require(askID(first))
        #expect(problem.detail.contains("Run `computer wait \(id)`"))
        let ask = try #require(await sessions.ask(id))
        #expect(ask.step == "press command+t")
        let again = await run(
            "key super+t", .key(chords: [KeyChord(modifiers: [.command], key: .character("t"))]), engine: engine,
            sessions: sessions)
        #expect(askID(again) == id, "running the command again must not ask twice")
    }

    /// At night an agent waited 300 s in 8 s polls for a person who was asleep. When the Mac has
    /// been idle (or is locked), the ask stays open but the agent is told not to wait on it.
    @Test func anAskSaysWhenThePersonIsAway() async throws {
        let engine = ScriptedEngine()
        let sessions = sessions()
        var mac = FakeUser(clock: clock).mac
        mac.personIdle = { .seconds(1_800) }
        _ = await run("app Notes", .app(name: "Notes"), engine: engine, sessions: sessions)
        await engine.refusingBackground(.needsForeground)
        let key = Command.key(chords: [KeyChord(key: .named(.return))])
        let asked = await run("key Return", key, engine: engine, sessions: sessions, mac: mac)
        let problem = try #require(asked.problem)
        #expect(problem.type == .waitingForPerson)
        #expect(problem.detail.contains("has not used the Mac for 30 minutes"))
        #expect(!problem.detail.contains("Keep your turn open"))
        #expect(problem.context["person"] == .string("away"))
        let id = try #require(askID(asked))
        let waited = await run("wait \(id)", .wait(ask: id, seconds: nil), engine: engine, sessions: sessions, mac: mac)
        #expect(waited.problem?.type == .waitingForPerson)
        #expect(waited.problem?.detail.contains("Don't wait on it now") == true)
        #expect(waited.problem?.detail.contains("don't end your turn") == false)
        #expect(await sessions.ask(id) != nil, "the ask stays open for the person")
    }

    @Test func presenceIsLockedBeforeIdleAndAwayOnlyAfterTwoMinutes() {
        #expect(Presence.of(screen: .locked, idle: .seconds(1)) == .locked)
        #expect(Presence.of(screen: .unlocked, idle: .seconds(119)) == .here)
        #expect(Presence.of(screen: .unlocked, idle: nil) == .here)
        #expect(Presence.of(screen: .unlocked, idle: .seconds(120)) == .away(idle: .seconds(120)))
        let locked = Presence.locked.sentence(ask: "a1") ?? ""
        #expect(locked.contains("screen is locked"))
        #expect(locked.contains("computer wait a1 --for 30s"))
    }

    @Test func anAskForAPersonAtTheMacStillSaysToWait() async throws {
        let engine = ScriptedEngine()
        let sessions = sessions()
        var mac = FakeUser(clock: clock).mac
        mac.personIdle = { .seconds(20) }
        _ = await run("app Notes", .app(name: "Notes"), engine: engine, sessions: sessions)
        await engine.refusingBackground(.needsForeground)
        let asked = await run(
            "key Return", .key(chords: [KeyChord(key: .named(.return))]), engine: engine, sessions: sessions, mac: mac)
        #expect(asked.problem?.detail.contains("Keep your turn open") == true)
        #expect(asked.problem?.context["person"] == nil)
    }

    @Test func firstOpenAsksWithoutStartingOrSelectingTheAppAndWaitsForApproval() async throws {
        let engine = ScriptedEngine()
        let app = App(pid: App.notRunning, name: "Download", bundleID: "test.download", path: "/tmp/Download.app")
        await engine.adding([app])
        let sessions = sessions()
        var mac = FakeUser(clock: clock).mac
        mac.unapprovedLaunchPath = { $0.path }
        let command = Command.app(name: "Download")
        let reply = await run("app Download", command, engine: engine, sessions: sessions, mac: mac)
        let id = try #require(askID(reply))
        #expect(reply.problem?.type == .waitingForPerson)
        #expect(reply.problem?.effect == Problem.Effect.none)
        #expect(reply.problem?.context["reason"] == .string("first-open"))
        let ask = try #require(await sessions.ask(id))
        #expect(ask.window == nil)
        #expect(ask.app == app)
        #expect(await engine.launched.isEmpty)

        mac.unapprovedLaunchPath = { _ in nil }
        let waited = await run(
            "wait", .wait(ask: id, seconds: nil), engine: engine, sessions: sessions, mac: mac)
        #expect(waited.problem == nil)
        #expect(waited.output.contains("Run your `computer app` command again."))
        #expect(await engine.launched.isEmpty)
    }

    @Test func waitReturnsStillWaitingAtTheShellsCap() async throws {
        let engine = ScriptedEngine()
        let sessions = sessions()
        _ = await run("app Notes", .app(name: "Notes"), engine: engine, sessions: sessions)
        await engine.refusingBackground(.needsForeground)
        let asked = await run(
            "key Return", .key(chords: [KeyChord(key: .named(.return))]), engine: engine, sessions: sessions)
        let id = try #require(askID(asked))
        let started = clock.now
        let waited = await run("wait \(id)", .wait(ask: id, seconds: nil), engine: engine, sessions: sessions)
        #expect(waited.problem?.type == .waitingForPerson)
        #expect(waited.problem?.detail.hasPrefix("Still waiting for the person (ask \(id), 8 s)") == true)
        #expect(clock.now - started >= Timing.userWaitCap(for: .codex))
        #expect(clock.now - started < Timing.userWaitCap(for: .codex) + .seconds(1))
    }

    @Test func waitReturnsTheChangesOnceThePersonIsDone() async throws {
        let engine = ScriptedEngine()
        let sessions = sessions()
        _ = await run("app Notes", .app(name: "Notes"), engine: engine, sessions: sessions)
        await engine.refusingBackground(.needsForeground)
        let asked = await run("menu File > New", .menu(path: ["File", "New"]), engine: engine, sessions: sessions)
        let id = try #require(askID(asked))
        await sessions.personsTurn(id, at: clock.now)
        await engine.refusingBackground(nil)
        // The person does the step: the note changes.
        _ = try await engine.perform(
            .setValue(ElementLocator("body"), "Milk, eggs"), to: .app(7), nameTag: "x",
            deadline: Deadline(fromNow: .seconds(5)))
        await sessions.finish(id, .personSaidDone, at: clock.now)
        let waited = await run("wait", .wait(ask: nil, seconds: nil), engine: engine, sessions: sessions)
        #expect(waited.problem == nil)
        #expect(waited.output.hasPrefix("The person finished the step in Notes (ask \(id)"))
        #expect(waited.output.contains("Your command did not run again"))
        #expect(waited.output.contains("Milk, eggs"))
        // Heard: the next wait finds no ask.
        let after = await run("wait", .wait(ask: nil, seconds: nil), engine: engine, sessions: sessions)
        #expect(after.problem?.type == .askExpired)
    }

    @Test func notNowEndsTheWaitWithDeclined() async throws {
        let engine = ScriptedEngine()
        let sessions = sessions()
        _ = await run("app Notes", .app(name: "Notes"), engine: engine, sessions: sessions)
        await engine.refusingBackground(.needsForeground)
        let id = try #require(askID(await run("type x", .type(text: "x"), engine: engine, sessions: sessions)))
        await sessions.decline(id, at: clock.now)
        let waited = await run("wait \(id)", .wait(ask: id, seconds: nil), engine: engine, sessions: sessions)
        #expect(waited.problem?.type == .declinedByPerson)
        #expect(waited.problem?.exitStatus == 77)
    }

    @Test func anAskNobodyWaitedOnExpires() async throws {
        let engine = ScriptedEngine()
        let sessions = sessions()
        _ = await run("app Notes", .app(name: "Notes"), engine: engine, sessions: sessions)
        await engine.refusingBackground(.needsForeground)
        let id = try #require(askID(await run("type x", .type(text: "x"), engine: engine, sessions: sessions)))
        clock.advance(Timing.askAbandoned)
        await sessions.sweep(at: clock.now)
        let waited = await run("wait \(id)", .wait(ask: id, seconds: nil), engine: engine, sessions: sessions)
        #expect(waited.problem?.type == .askExpired)
        #expect(waited.problem?.exitStatus == 69)
        let unknown = await run("wait a000", .wait(ask: "a000", seconds: nil), engine: engine, sessions: sessions)
        #expect(unknown.problem?.type == .askExpired)
        #expect(unknown.problem?.detail.contains("Front Desk may have restarted") == true)
    }

    // MARK - Password fields

    @Test func textIntoAPasswordFieldAsksForASignInAndNothingIsSent() async throws {
        let engine = ScriptedEngine()
        await engine.showingPassword(true)
        let sessions = sessions()
        let opened = await run("app Notes", .app(name: "Notes"), engine: engine, sessions: sessions)
        let id = try #require(Self.fieldID(opened.output))
        let reply = await run("set \(id) hunter2", .set(id: id, text: "hunter2"), engine: engine, sessions: sessions)
        let problem = try #require(reply.problem)
        #expect(problem.type == .waitingForPerson)
        #expect(problem.context["reason"] == .string("sign-in"))
        #expect(problem.detail.contains("password field, which you never type into"))
        #expect(await engine.inputs.isEmpty)
        let ask = try #require(await sessions.ask(askID(reply) ?? ""))
        #expect(ask.untilGone?.id == id)
    }

    @Test func aSignInIsDoneOnceThePasswordFieldIsGoneAndNobodyReadsItMeanwhile() async throws {
        let engine = ScriptedEngine()
        await engine.showingPassword(true)
        let sessions = sessions()
        let opened = await run("app Notes", .app(name: "Notes"), engine: engine, sessions: sessions)
        let field = try #require(Self.fieldID(opened.output))
        let asked = await run(
            "ask sign-in", .ask(reason: .signIn, untilGone: field, words: "Sign in, please."), engine: engine,
            sessions: sessions)
        let id = try #require(askID(asked))
        #expect(asked.problem?.type == .waitingForPerson, "nobody answered within the cap")
        await sessions.personsTurn(id, at: clock.now)
        // While the person signs in: this agent waits, any other is told the person is there.
        let mine = await run("state", .state(full: false, screenshot: false), engine: engine, sessions: sessions)
        #expect(mine.problem?.type == .waitingForPerson)
        // Another agent, once this one let go of the app (until apps are shared by window).
        _ = try await sessions.end(session, agent: agent, at: clock.now)
        _ = await run("app Notes", .app(name: "Notes"), engine: engine, sessions: sessions, as: other)
        let theirs = await run("screenshot", .screenshot(file: nil), engine: engine, sessions: sessions, as: other)
        #expect(theirs.problem?.type == .userActing)
        let readsBefore = await engine.windowReads
        // The page moves on: the field is gone.
        await engine.showingPassword(false)
        let waited = await run("wait", .wait(ask: nil, seconds: nil), engine: engine, sessions: sessions)
        #expect(waited.problem == nil)
        #expect(waited.output.hasPrefix("The person finished signing in to Notes (ask \(id)"))
        #expect(waited.output.contains("Front Desk did not look while they typed."))
        #expect(waited.output.contains("Removed IDs: \(field)"))
        #expect(await engine.windowReads >= readsBefore)
    }

    @Test func noLookForTheFieldWhileSecureInputIsOnOrThePersonTypes() async throws {
        let engine = ScriptedEngine()
        await engine.showingPassword(true)
        let sessions = sessions()
        let user = FakeUser(clock: clock)
        var mac = user.mac
        // The person is in Notes, signing in.
        let keyboard = FakeKeyboard()
        keyboard.personSwitched(to: 7)
        mac.keyboard = keyboard.keyboard
        let secure = SecureFlag()
        mac.macState = { MacState(screen: .unlocked, secureInput: secure.on ? .on(holder: nil) : .off) }
        let opened = await run("app Notes", .app(name: "Notes"), engine: engine, sessions: sessions, mac: mac)
        let field = try #require(Self.fieldID(opened.output))
        let id = try #require(
            askID(
                await run(
                    "ask sign-in", .ask(reason: .signIn, untilGone: field, words: "Sign in"), engine: engine,
                    sessions: sessions, mac: mac)))
        await sessions.personsTurn(id, at: clock.now)
        await engine.showingPassword(false)
        secure.on = true
        let waiting = await run("wait", .wait(ask: nil, seconds: nil), engine: engine, sessions: sessions, mac: mac)
        #expect(waiting.problem?.type == .waitingForPerson, "secure input on: no look at the window")
        secure.on = false
        // They keep typing (one key every second): still no look.
        user.types(in: 7, at: (0...8).map { clock.now + .seconds($0) })
        let typing = await run("wait", .wait(ask: nil, seconds: nil), engine: engine, sessions: sessions, mac: mac)
        #expect(typing.problem?.type == .waitingForPerson)
        let quiet = await run("wait", .wait(ask: nil, seconds: nil), engine: engine, sessions: sessions, mac: mac)
        #expect(quiet.problem == nil, "quiet for 2 s with secure input off: the field is looked for and gone")
    }

    @Test func thePersonGoingBackToTheirWorkAfterUsingTheWindowIsDone() async throws {
        let engine = ScriptedEngine()
        let sessions = sessions()
        let user = FakeUser(clock: clock)
        _ = await run("app Notes", .app(name: "Notes"), engine: engine, sessions: sessions, mac: user.mac)
        let id = try #require(
            askID(
                await run(
                    "ask step", .ask(reason: .step, untilGone: nil, words: "Pick the photo"), engine: engine,
                    sessions: sessions, mac: user.mac)))
        await sessions.personsTurn(id, at: clock.now)
        user.types(in: 7, at: [clock.now + .seconds(1)])
        // The fake keyboard keeps the person's own app (pid 1) in front: after using Notes they are back there.
        let waited = await run("wait", .wait(ask: nil, seconds: nil), engine: engine, sessions: sessions, mac: user.mac)
        #expect(waited.problem == nil)
        #expect(waited.output.hasPrefix("The person finished the step in Notes"))
    }

    /// They may be fetching the password from another app: leaving is not done for a sign-in.
    @Test func aSignInIsNotDoneByThePersonLeavingTheWindow() async throws {
        let engine = ScriptedEngine()
        let sessions = sessions()
        let user = FakeUser(clock: clock)
        _ = await run("app Notes", .app(name: "Notes"), engine: engine, sessions: sessions, mac: user.mac)
        let id = try #require(
            askID(
                await run(
                    "ask sign-in", .ask(reason: .signIn, untilGone: nil, words: "Sign in"), engine: engine,
                    sessions: sessions, mac: user.mac)))
        await sessions.personsTurn(id, at: clock.now)
        user.types(in: 7, at: [clock.now + .seconds(1)])
        let waited = await run("wait", .wait(ask: nil, seconds: nil), engine: engine, sessions: sessions, mac: user.mac)
        #expect(waited.problem?.type == .waitingForPerson)
    }

    /// The person may sign in without pressing the ask's button: the field going is enough.
    @Test func aPasswordFieldGoneBeforeThePersonPressedAnythingIsDone() async throws {
        let engine = ScriptedEngine()
        await engine.showingPassword(true)
        let sessions = sessions()
        let opened = await run("app Notes", .app(name: "Notes"), engine: engine, sessions: sessions)
        let field = try #require(Self.fieldID(opened.output))
        let asked = await run("set \(field) x", .set(id: field, text: "x"), engine: engine, sessions: sessions)
        #expect(asked.problem?.type == .waitingForPerson)
        await engine.showingPassword(false)
        let waited = await run("wait", .wait(ask: nil, seconds: nil), engine: engine, sessions: sessions)
        #expect(waited.problem == nil)
        #expect(waited.output.hasPrefix("The person finished signing in to Notes"))
    }

    @Test func theWindowMovingOnToAnotherPageIsDone() async throws {
        let engine = ScriptedEngine()
        let sessions = sessions()
        var mac = FakeUser(clock: clock).mac
        _ = await run("app Notes", .app(name: "Notes"), engine: engine, sessions: sessions, mac: mac)
        let id = try #require(
            askID(
                await run(
                    "ask captcha", .ask(reason: .captcha, untilGone: nil, words: "A puzzle"), engine: engine,
                    sessions: sessions, mac: mac)))
        await sessions.personsTurn(id, at: clock.now)
        mac.windows = { _ in AccessibilityWindows(titles: [70: "Inbox"], windows: [70]) }
        let waited = await run("wait", .wait(ask: nil, seconds: nil), engine: engine, sessions: sessions, mac: mac)
        #expect(waited.problem == nil)
        let ask = await sessions.ask(id)
        #expect(ask == nil, "heard and gone")
    }

    @Test func askNeedsAnAppAndTheBatchKeepsWaitAlone() async {
        let engine = ScriptedEngine()
        let sessions = sessions()
        let reply = await run(
            "ask step", .ask(reason: .step, untilGone: nil, words: "Help"), engine: engine, sessions: sessions)
        #expect(reply.problem?.type == .appNotChosen)
        let batch = await Call(
            session: session, agent: agent,
            request: RunRequest(
                session: session, shell: .codex, deadline: Deadline(fromNow: .seconds(60)),
                lines: [
                    BatchLine(text: "app Notes", command: .app(name: "Notes")),
                    BatchLine(text: "wait", command: .wait(ask: nil, seconds: nil)),
                ]),
            engine: engine, sessions: sessions, mac: FakeUser(clock: clock).mac,
            instructions: AppInstructions(texts: [:]),
            files: SessionFiles(folder: FileManager.default.temporaryDirectory.appending(path: "cu-tests-\(UUID())")),
            clock: clock.clock
        ).run()
        #expect(batch.problem?.type == .invalidCommand)
    }

    @Test func aStopEndsTheWaitWithUserStopped() async throws {
        let engine = ScriptedEngine()
        let stops = StopSwitch(file: nil, now: clock.now)
        let sessions = Sessions(stops: stops, protection: ProtectedApps(ownBundleIDs: []))
        _ = await run("app Notes", .app(name: "Notes"), engine: engine, sessions: sessions)
        await engine.refusingBackground(.needsForeground)
        let id = try #require(askID(await run("type x", .type(text: "x"), engine: engine, sessions: sessions)))
        let marks = [stops.stop(session, at: clock.now)]
        await sessions.stopped(marks, at: clock.now)
        let waited = await run("wait \(id)", .wait(ask: id, seconds: nil), engine: engine, sessions: sessions)
        #expect(waited.problem?.type == .userStopped)
    }
}

/// Secure input, switched by a test.
private final class SecureFlag: @unchecked Sendable {
    var on = false
}

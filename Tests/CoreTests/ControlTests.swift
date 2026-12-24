// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
import Testing
import Wire
import os

@testable import Core

/// Who has control of an app: the user's input makes the agent wait, a stale picture refuses,
/// never in front (D28), kept-out apps, cut-off calls. Every wait runs on a clock
/// moved by hand.
struct ControlTests {
    private let agent = Agent(name: "Claude Code", process: ProcessIdentity(pid: 100, startMicroseconds: 1))
    private let session = SessionKey("claude:a")
    private let clock = ManualClock()
    private let notesPID: Int32 = 7

    private func sessions(_ stops: StopSwitch? = nil, protection: ProtectedApps? = nil) -> Sessions {
        Sessions(
            stops: stops ?? StopSwitch(file: nil, now: clock.now),
            protection: protection ?? ProtectedApps(ownBundleIDs: ["com.example.computer-use"]))
    }

    private func run(
        _ lines: [String: Command], engine: ScriptedEngine, sessions: Sessions, user: FakeUser? = nil,
        shell: AgentShell = .claudeCode, connected: @escaping @Sendable () -> Bool = { true }
    ) async -> RunReply {
        await run(
            lines.map { BatchLine(text: $0.key, command: $0.value) }, engine: engine, sessions: sessions,
            user: user, shell: shell, connected: connected)
    }

    private func run(
        _ lines: [BatchLine], engine: ScriptedEngine, sessions: Sessions, user: FakeUser? = nil,
        shell: AgentShell = .claudeCode, connected: @escaping @Sendable () -> Bool = { true },
        mac override: MacAccess? = nil
    ) async -> RunReply {
        var mac = override ?? (user ?? FakeUser(clock: clock)).mac
        if override == nil { mac.launch = { await engine.open($0) } }
        return await Call(
            session: session, agent: agent,
            request: RunRequest(
                session: session, shell: shell, deadline: Deadline(fromNow: .seconds(600)), lines: lines),
            engine: engine, sessions: sessions, mac: mac,
            instructions: AppInstructions(texts: [:]),
            files: SessionFiles(folder: FileManager.default.temporaryDirectory.appending(path: "cu-tests-\(UUID())")),
            clock: clock.clock, connected: connected
        ).run()
    }

    private func line(_ text: String, _ command: Command) -> BatchLine { BatchLine(text: text, command: command) }
    private var openNotes: [BatchLine] { [line("app Notes", .app(name: "Notes"))] }
    private var typeX: [BatchLine] { [line("type x", .type(text: "x"))] }

    // MARK - waiting for the user

    @Test func anActionWaitsForTheUserToPauseAndNeverOverwritesTheirDraft() async {
        let engine = ScriptedEngine()
        let sessions = sessions()
        let user = FakeUser(clock: clock)
        _ = await run(openNotes, engine: engine, sessions: sessions, user: user)
        clock.advance(.seconds(10))
        // The user typed 2 s ago, into the text area the agent's keys would go to.
        user.types(in: notesPID, at: [clock.now - .seconds(2)])
        await engine.personTyped("Milk, eggs")
        let started = clock.now
        let reply = await run(typeX, engine: engine, sessions: sessions, user: user)
        #expect(reply.problem?.type == .appChanged)
        #expect(
            reply.problem?.detail
                == "The user typed in element 1 in Notes since your last output, so your command did not run and "
                + "their text is kept. The current state is below; ask them before you change it.")
        #expect(clock.now - started >= .seconds(3) && clock.now - started < .seconds(4))
        #expect(reply.output.contains("Value: Milk, eggs"))
        #expect(await engine.inputs.isEmpty)
        // The state was printed, so the agent's picture is current and the next action runs.
        let next = await run(typeX, engine: engine, sessions: sessions, user: user)
        #expect(next.problem == nil)
        #expect(await engine.inputs == [.type("x")])
    }

    /// The person used the app, but not the part the action depends on: it runs, and the output
    /// says what changed before it did.
    @Test func theUsersWorkElsewhereInTheAppNoLongerStopsTheAgent() async {
        let engine = ScriptedEngine()
        let sessions = sessions()
        let user = FakeUser(clock: clock)
        _ = await run(openNotes, engine: engine, sessions: sessions, user: user)
        clock.advance(.seconds(10))
        user.clicks(in: notesPID, at: [clock.now - .seconds(6)])
        await engine.labelChanges(to: "Shopping list")
        let reply = await run(
            [line("click 2", .click(target: .element(id: ElementID(2)), options: Click()))], engine: engine,
            sessions: sessions, user: user)
        #expect(reply.problem == nil)
        #expect(
            reply.output.hasPrefix(
                "The user used Notes after your last output. Before your command ran, element 3 changed."))
        #expect(reply.output.contains("~\t3 text Value: Shopping list"))
        #expect(await engine.inputs == [.clickElement(ElementLocator("done"), Click())])
        // Their typing elsewhere does not hold up keys for the field the agent last saw focused.
        user.clicks(in: notesPID, at: [clock.now])
        clock.advance(.seconds(6))
        await engine.labelChanges(to: "Groceries")
        let typed = await run(typeX, engine: engine, sessions: sessions, user: user)
        #expect(typed.problem == nil)
        #expect(await engine.inputs.last == .type("x"))
    }

    /// Without the person, a change the app made by itself stops nothing, and is not taken for the
    /// agent's own.
    @Test func theAppsOwnChangesAreNamedNotRefused() async {
        let engine = ScriptedEngine()
        let sessions = sessions()
        _ = await run(openNotes, engine: engine, sessions: sessions)
        clock.advance(.seconds(30))
        await engine.labelChanges(to: "Shopping (2)")
        let reply = await run(typeX, engine: engine, sessions: sessions)
        #expect(reply.problem == nil)
        #expect(
            reply.output.hasPrefix("Notes changed after your last output, before your command ran: element 3 changed."))
        #expect(await engine.inputs == [.type("x")])
        // Said once: the next output starts from what the agent has now seen.
        let again = await run(typeX, engine: engine, sessions: sessions)
        #expect(!again.output.contains("before your command ran"))
    }

    /// The person moved the window: a point from the last screenshot would land elsewhere.
    @Test func aPointAfterTheWindowMovedIsNotSent() async {
        let engine = ScriptedEngine()
        let sessions = sessions()
        let user = FakeUser(clock: clock)
        _ = await run(openNotes, engine: engine, sessions: sessions, user: user)
        clock.advance(.seconds(10))
        user.clicks(in: notesPID, at: [clock.now - .seconds(6)])
        await engine.moving(to: Rect(x: 200, y: 100, width: 800, height: 600))
        let reply = await run(
            [line("click 10,10", .click(target: .point(at: ScreenshotPoint(x: 10, y: 10)), options: Click()))],
            engine: engine, sessions: sessions, user: user)
        #expect(reply.problem?.type == .appChanged)
        #expect(reply.problem?.context["reason"] == .string("window_moved"))
        #expect(await engine.inputs.isEmpty)
    }

    /// The person came back while a batch was acting in the app: the rest of its plan may be spoilt.
    @Test func thePersonComingBackMidBatchStopsTheRest() async {
        let engine = ScriptedEngine()
        let sessions = sessions()
        let user = FakeUser(clock: clock)
        _ = await run(openNotes, engine: engine, sessions: sessions, user: user)
        clock.advance(.seconds(10))
        await engine.during { [clock] in user.clicks(in: 7, at: [clock.now]) }
        let reply = await run(
            [
                line("key Return", .key(chords: [KeyChord(modifiers: [], key: .named(.return))])),
                line("type b", .type(text: "b")),
            ],
            engine: engine, sessions: sessions, user: user)
        #expect(reply.ran == ["key Return"])
        #expect(reply.problem?.type == .appChanged)
        #expect(reply.problem?.detail.hasPrefix("The user changed Notes since your last output") == true)
        #expect(await engine.inputs.count == 1)
    }

    @Test func aUserWhoKeepsTypingOutlastsTheCapAndTheAgentIsToldToRunItAgain() async {
        let engine = ScriptedEngine()
        let sessions = sessions()
        let user = FakeUser(clock: clock)
        _ = await run(openNotes, engine: engine, sessions: sessions, user: user, shell: .codex)
        user.types(in: notesPID, at: (0..<40).map { clock.now + .seconds($0) })
        let started = clock.now
        let reply = await run(typeX, engine: engine, sessions: sessions, user: user, shell: .codex)
        #expect(reply.problem?.type == .userActing)
        #expect(
            reply.problem?.detail
                == "The user is typing in Notes, so your command did not run. Run it again, and don't end your turn.")
        #expect(reply.problem?.exitStatus == 75)
        // Codex's shell gives a command 10 s; the wait stops at its 8 s cap.
        #expect(clock.now - started >= .seconds(8) && clock.now - started < .milliseconds(8_500))
        #expect(await engine.inputs.isEmpty)
    }

    @Test func inputTheAgentHasAlreadySeenDoesNotHoldItUp() async {
        let engine = ScriptedEngine()
        let sessions = sessions()
        let user = FakeUser(clock: clock)
        user.types(in: notesPID, at: [clock.now - .seconds(30)])
        _ = await run(openNotes, engine: engine, sessions: sessions, user: user)
        let started = clock.now
        let reply = await run(typeX, engine: engine, sessions: sessions, user: user)
        #expect(reply.problem == nil)
        #expect(clock.now == started)
    }

    @Test func theUsersInputInAnotherAppIsNotWaitedFor() async {
        let engine = ScriptedEngine()
        let sessions = sessions()
        let user = FakeUser(clock: clock)
        _ = await run(openNotes, engine: engine, sessions: sessions, user: user)
        user.types(in: 99, at: [clock.now])
        #expect(await run(typeX, engine: engine, sessions: sessions, user: user).problem == nil)
    }

    @Test func aForegroundSiblingAllowsExactWritesButKeepsItsKeyboard() async {
        let engine = ScriptedEngine()
        let sessions = sessions()
        var mac = MacAccess.calm()
        mac.frontmostApp = { 7 }
        mac.focusedWindow = { _ in 71 }
        let input = UserInput(at: clock.now, typing: true, window: 71)
        mac.lastUserInput = { _ in input }
        mac.lastUserInputInWindow = { window in window.number == input.window ? input : nil }
        _ = await run(openNotes, engine: engine, sessions: sessions, mac: mac)

        let set = [line("set 1 Milk", .set(id: ElementID(1), text: "Milk"))]
        #expect(await run(set, engine: engine, sessions: sessions, mac: mac).problem == nil)
        let blocked = await run(typeX, engine: engine, sessions: sessions, shell: .codex, mac: mac)
        #expect(blocked.problem?.type == .userActing)
        #expect(await engine.inputs == [.setValue(ElementLocator("body"), "Milk")])

        mac.focusedWindow = { _ in 70 }
        let sameWindow = await run(set, engine: engine, sessions: sessions, shell: .codex, mac: mac)
        // In the agent's own window the person is asked: Carry on or Keep it.
        #expect(sameWindow.problem?.type == .waitingForPerson)
        #expect(sameWindow.problem?.context["reason"] == .string("your-window"))
        #expect(await engine.inputs.count == 1)

        let alpha = Window(pid: notesPID, number: 70, title: nil)
        let beta = Window(pid: notesPID, number: 71, title: nil)
        #expect(await sessions.holder(of: alpha)?.session == session)
        #expect(await sessions.holder(of: beta) == nil)

        var yielded: [WorkingWindow] = []
        var finishedWaits = 0
        for await event in sessions.events {
            if case .yieldedToPerson(let window) = event { yielded.append(window) }
            // Two waits, one on the app keyboard and one on the person in the held window.
            if case .working(let working) = event, working.first?.waitingIn == nil {
                finishedWaits += 1
                if finishedWaits == 3 { break }
            }
        }
        #expect(yielded.map(\.window) == [alpha])
        #expect(yielded.map(\.session) == [session])
    }

    @Test func stopEndsTheWait() async {
        let engine = ScriptedEngine()
        let stops = StopSwitch(file: nil, now: clock.now)
        let sessions = sessions(stops)
        let user = FakeUser(clock: clock)
        _ = await run(openNotes, engine: engine, sessions: sessions, user: user)
        user.types(in: notesPID, at: [clock.now])
        stops.stop(session, at: clock.now)
        let reply = await run(typeX, engine: engine, sessions: sessions, user: user)
        #expect(reply.problem?.type == .userStopped)
        #expect(await engine.inputs.isEmpty)
    }

    @Test func theMenuSaysTheAgentIsWaitingForTheUser() async throws {
        let engine = ScriptedEngine()
        let sessions = sessions()
        let user = FakeUser(clock: clock)
        _ = await run(openNotes, engine: engine, sessions: sessions, user: user)
        user.types(in: notesPID, at: [clock.now])
        _ = await run(typeX, engine: engine, sessions: sessions, user: user)
        var waiting: [String?] = []
        var steps: [RecentStep] = []
        for await event in sessions.events {
            if case .working(let working) = event { waiting.append(working.first?.waitingIn) }
            if case .happened(let entry) = event { steps.append(entry.step) }
            if waiting.count == 3 { break }
        }
        #expect(waiting == [nil, "Notes", nil])
        #expect(steps.contains(.waited))
    }

    // MARK - the fresh look after a release

    /// "the first action after a long pause is refused": after the idle release the action reads
    /// the window and runs, unless something it depends on changed.
    @Test func theFirstActionAfterTheIdleReleaseLooksThenRuns() async {
        let engine = ScriptedEngine()
        let sessions = sessions()
        _ = await run(openNotes, engine: engine, sessions: sessions)
        clock.advance(.seconds(61))
        await sessions.sweep(at: clock.now)
        #expect(await sessions.working.isEmpty)
        let reply = await run(typeX, engine: engine, sessions: sessions)
        #expect(reply.problem == nil)
        #expect(await engine.inputs == [.type("x")])
        #expect(await sessions.working.count == 1)
    }

    @Test func endThenActLooksFirstToo() async throws {
        let engine = ScriptedEngine()
        let sessions = sessions()
        _ = await run(openNotes, engine: engine, sessions: sessions)
        _ = try await sessions.end(session, agent: agent, at: clock.now)
        await engine.labelChanges(to: "Shopping (1)")
        let reply = await run(typeX, engine: engine, sessions: sessions)
        #expect(reply.problem == nil)
        #expect(
            reply.output.hasPrefix("Notes changed after your last output, before your command ran: element 3 changed."))
        // A read is never refused.
        _ = try await sessions.end(session, agent: agent, at: clock.now)
        #expect(await run(openNotes, engine: engine, sessions: sessions).problem == nil)
        #expect(await run(typeX, engine: engine, sessions: sessions).problem == nil)
    }

    @Test func afterAReleaseTheSessionReadsAgain() async throws {
        let engine = ScriptedEngine()
        let sessions = sessions()
        _ = await run(openNotes, engine: engine, sessions: sessions)
        _ = await run(typeX, engine: engine, sessions: sessions)
        _ = try await sessions.end(session, agent: agent, at: clock.now)
        // What the host does when it hears the release.
        for await event in sessions.events {
            guard case .released(let ended) = event else { continue }
            await engine.endCursor(ended)
            break
        }
        let look = await run(openNotes, engine: engine, sessions: sessions)
        #expect(look.problem == nil)
        #expect(look.output.contains("text entry area"))
        #expect(await run(typeX, engine: engine, sessions: sessions).problem == nil)
        #expect(await engine.cursors == ["Claude 1", "Claude 1"])
    }

    @Test func aSessionInTheMiddleOfACallIsNotReleased() async throws {
        let sessions = sessions()
        let notes = App(pid: notesPID, name: "Notes")
        try await sessions.acquire(notes, for: session, agent: agent, at: clock.now)
        _ = try await sessions.checkOut(session, agent: agent, at: clock.now)
        await sessions.sweep(at: clock.now + .seconds(90))
        #expect(await sessions.working.count == 1)
    }

    @Test func anAgentThatExitedLetsGoAtOnce() async throws {
        let agent = agent
        let sessions = Sessions(
            stops: StopSwitch(file: nil, now: clock.now), protection: ProtectedApps(ownBundleIDs: []),
            alive: { $0 != agent.process })
        try await sessions.acquire(App(pid: notesPID, name: "Notes"), for: session, agent: agent, at: clock.now)
        await sessions.sweep(at: clock.now + .seconds(1))
        #expect(await sessions.working.isEmpty)
    }

    // MARK - never in front (D28)

    /// "whatever is running is taking over what I was working on": an input the app takes only in
    /// front is refused with `needs_front`, sent once in the background and never again in front.
    /// Front Desk never brings the app forward itself: the person is asked, and nothing is sent.
    @Test func anInputOnlyTheFrontTakesAsksThePersonAndNothingComesForward() async {
        let engine = ScriptedEngine()
        let sessions = sessions()
        _ = await run(openNotes, engine: engine, sessions: sessions)
        await engine.refusingBackground(.needsForeground)
        let reply = await run(
            [line("key super+s", .key(chords: [KeyChord(modifiers: [.command], key: .character("s"))]))],
            engine: engine, sessions: sessions)
        #expect(reply.problem?.type == .waitingForPerson)
        #expect(reply.problem?.exitStatus == 75)
        #expect(reply.problem?.detail.contains("This needs Notes in front") == true)
        #expect(await sessions.ask("a7f3")?.reason == .front)
        #expect(!reply.output.contains("forward briefly"))
        #expect(await engine.inputs.isEmpty)
    }

    @Test func aScriptCanRecoverFromARefusedShortcutWithoutAskingForTheSameEdit() async throws {
        let engine = ScriptedEngine()
        let sessions = sessions()
        _ = await run(openNotes, engine: engine, sessions: sessions)
        await engine.refusingBackground(.needsForeground)
        let call = Call(
            session: session, agent: agent, shell: .other, deadline: Deadline(fromNow: .seconds(30)),
            engine: engine, sessions: sessions, mac: FakeUser(clock: clock).mac,
            instructions: AppInstructions(texts: [:]),
            files: SessionFiles(folder: FileManager.default.temporaryDirectory), clock: clock.clock)
        var progress = try await call.open().get()
        let key = Command.key(chords: [KeyChord(modifiers: [.command], key: .character("s"))])
        let result = await call.serve(ScriptCall(app: nil, operation: .command(command: key, emit: true)), &progress)
        await call.handBack(&progress)
        guard case .failed(let problem) = result else {
            Issue.record("A background-only shortcut was delivered")
            return
        }
        #expect(problem.type == .needsFront)
        #expect(problem.effect == .none)
        #expect(try await sessions.waitOn(nil, for: session, agent: agent, at: clock.now) == nil)
        #expect(await engine.inputs.isEmpty)
    }

    /// The person typing elsewhere is no reason to wait: nothing will come forward to take their keys.
    @Test func theUsersTypingElsewhereNeverHoldsABackgroundInputUp() async {
        let engine = ScriptedEngine()
        let sessions = sessions()
        let user = FakeUser(clock: clock)
        _ = await run(openNotes, engine: engine, sessions: sessions, user: user)
        user.types(in: 1, at: (0..<40).map { clock.now + .seconds($0) })
        let started = clock.now
        let reply = await run(typeX, engine: engine, sessions: sessions, user: user)
        #expect(reply.problem == nil)
        #expect(clock.now - started < .seconds(1))
        #expect(await engine.inputs == [.type("x")])
    }

    @Test func aWindowThatCannotBeReachedIsNotForced() async {
        let engine = ScriptedEngine()
        let sessions = sessions()
        _ = await run(openNotes, engine: engine, sessions: sessions)
        await engine.refusingBackground(.notReachable)
        let reply = await run(typeX, engine: engine, sessions: sessions)
        #expect(reply.problem?.type == .waitingForPerson)
        #expect(await engine.inputs.isEmpty)
    }

    @Test func anInputThatMayHaveRunIsNeverSentAgain() async {
        let engine = ScriptedEngine()
        let sessions = sessions()
        _ = await run(openNotes, engine: engine, sessions: sessions)
        await engine.failing(at: 0, with: .timedOut)
        let reply = await run(typeX, engine: engine, sessions: sessions)
        #expect(reply.problem?.type == .outcomeUnknown)
        #expect(await engine.inputs == [.type("x")])
    }

    @Test func aClickWithAKeyHeldIsRefusedBeforeAnythingIsSent() async {
        let engine = ScriptedEngine()
        let sessions = sessions()
        _ = await run(openNotes, engine: engine, sessions: sessions)
        let click = Click(modifiers: [.command])
        let reply = await run(
            [line("click 2 --with super", .click(target: .element(id: ElementID(2)), options: click))],
            engine: engine, sessions: sessions)
        #expect(reply.problem?.type == .waitingForPerson)
        #expect(await engine.inputs.isEmpty)
    }

    // MARK - apps agents are kept out of

    @Test func aKeptOutAppIsRefusedBeforeItOpensAndMarkedInApps() async {
        let engine = ScriptedEngine()
        let sessions = sessions()
        let reply = await run(
            [line("app Keychain Access", .app(name: "Keychain Access"))], engine: engine, sessions: sessions)
        #expect(reply.problem?.type == .appProtected)
        #expect(
            reply.problem?.detail
                == "Agents are not allowed to use Keychain Access, so nothing ran. Leave this step blocked.")
        #expect(reply.problem?.exitStatus == 64)
        #expect(await engine.launched.isEmpty)
        let apps = await run([line("apps", .apps)], engine: engine, sessions: sessions)
        #expect(apps.output.contains("  Keychain Access (com.apple.keychainaccess) (protected)"))
        #expect(apps.output.contains("  Notes (com.apple.Notes) — PID 7, 1 window: \"Notes\""))
    }

    @Test func theUserCanLetAgentsIntoADefaultApp() async {
        let engine = ScriptedEngine()
        var protection = ProtectedApps(ownBundleIDs: [])
        protection.allow("keychain-access")
        let sessions = sessions(protection: protection)
        _ = await run([line("app Keychain Access", .app(name: "Keychain Access"))], engine: engine, sessions: sessions)
        #expect(await engine.launched.map(\.name) == ["Keychain Access"])
    }

    @Test func keepingAnAppOutAppliesToASessionAlreadyInIt() async {
        let engine = ScriptedEngine()
        let sessions = sessions()
        _ = await run(openNotes, engine: engine, sessions: sessions)
        var protection = ProtectedApps(ownBundleIDs: [])
        protection.add(ProtectedApps.ChosenApp(bundleID: "com.apple.Notes", name: "Notes"))
        await sessions.protect(protection)
        #expect(await run(typeX, engine: engine, sessions: sessions).problem?.type == .appProtected)
        #expect(await engine.inputs.isEmpty)
    }

    // MARK - calls cut off before the agent read the answer

    @Test func theNextOutputSaysTheLastCommandWasCutOff() async {
        let engine = ScriptedEngine()
        let sessions = sessions()
        _ = await run(openNotes, engine: engine, sessions: sessions)
        await sessions.cutOff(session, command: "click 12")
        let reply = await run(typeX, engine: engine, sessions: sessions)
        #expect(
            reply.output.hasPrefix(
                "Your last command (click 12 in Notes) was cut off and may have run. Check the state below before "
                    + "you repeat it."))
        // The agent never read the cut-off call's output, so it sees the whole tree, not a diff.
        #expect(reply.output.contains("Window \"Notes\" in Notes.\n0 standard window"))
        #expect(reply.problem?.type == .appChanged)
        #expect(await engine.inputs.isEmpty)
        let after = await run(typeX, engine: engine, sessions: sessions)
        #expect(after.problem == nil)
        #expect(!after.output.contains("cut off"))
    }

    @Test func anAgentWhoseShellGaveUpGetsNoMoreLines() async {
        let engine = ScriptedEngine()
        let sessions = sessions()
        _ = await run(openNotes, engine: engine, sessions: sessions)
        let reply = await run(
            [line("type a", .type(text: "a")), line("type b", .type(text: "b"))], engine: engine,
            sessions: sessions, connected: { false })
        #expect(reply.ran == ["type a"])
        #expect(await engine.inputs == [.type("a")])
    }

    // MARK - element IDs across a restart

    @Test func elementIDsCarryOnAfterARestart() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "cu-ids-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let engine = ScriptedEngine()
        let before = Sessions(
            stops: StopSwitch(file: nil, now: clock.now), protection: ProtectedApps(ownBundleIDs: []),
            savedIDs: SavedElementIDs(file: file))
        let first = await run(openNotes, engine: engine, sessions: before)
        #expect(first.output.contains("0 standard window"))
        let after = Sessions(
            stops: StopSwitch(file: nil, now: clock.now), protection: ProtectedApps(ownBundleIDs: []),
            savedIDs: SavedElementIDs(file: file))
        let again = await run(openNotes, engine: ScriptedEngine(), sessions: after)
        #expect(again.output.contains("4 standard window"))
        #expect(!again.output.contains("\n0 "))
        // A day later the conversation is long over.
        #expect(SavedElementIDs(file: file, now: Date().addingTimeInterval(90_000)).next(for: session) == 0)
    }
}

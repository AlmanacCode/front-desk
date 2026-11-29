// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
import Testing
import Wire
import os

@testable import Core

/// The person walks into the window an agent holds. The agent's input waits, and the tile asks
/// them: Carry on gives the window back, Keep it makes it theirs, and leaving it ends the ask.
struct YourWindowAskTests {
    private let agent = Agent(name: "Codex", process: ProcessIdentity(pid: 100, startMicroseconds: 1))
    private let session = SessionKey("codex:a")
    private let clock = ManualClock()
    private let notes = Window(pid: 7, number: 70, title: "Notes", frame: nil)

    /// Where the person is: the app in front, its focused window, and their last input in it.
    final class Person: Sendable {
        private struct State {
            var front: Int32? = 7
            var focused: Int? = 70
            var lastInput: UserInput?
        }
        private let state = OSAllocatedUnfairLock(initialState: State())
        func types(at instant: ContinuousClock.Instant) {
            state.withLock { $0.lastInput = UserInput(at: instant, typing: true, window: 70) }
        }
        func leaves() { state.withLock { $0.front = 1 } }

        func mac() -> MacAccess {
            var mac = MacAccess.calm()
            mac.windowExists = { _ in true }
            mac.frontmostApp = { [self] in state.withLock { $0.front } }
            mac.focusedWindow = { [self] _ in state.withLock { $0.focused } }
            mac.lastUserInput = { [self] _ in state.withLock { $0.lastInput } }
            mac.lastUserInputInWindow = { [self] window in
                state.withLock { $0.lastInput.flatMap { $0.window == window.number ? $0 : nil } }
            }
            return mac
        }
    }

    private func run(
        _ text: String, _ command: Command, engine: ScriptedEngine, sessions: Sessions, person: Person
    ) async -> RunReply {
        await Call(
            session: session, agent: agent,
            request: RunRequest(
                session: session, shell: .codex, deadline: Deadline(fromNow: .seconds(600)),
                lines: [BatchLine(text: text, command: command)]),
            engine: engine, sessions: sessions, mac: person.mac(), instructions: AppInstructions(texts: [:]),
            files: SessionFiles(folder: FileManager.default.temporaryDirectory.appending(path: "cu-tests-\(UUID())")),
            clock: clock.clock
        ).run()
    }

    private func setMilk(_ engine: ScriptedEngine, _ sessions: Sessions, _ person: Person) async -> RunReply {
        await run(
            "set 1 Milk", .set(id: ElementID(1), text: "Milk"), engine: engine, sessions: sessions, person: person)
    }

    private func askID(_ reply: RunReply) -> String? {
        if case .string(let id)? = reply.problem?.context["ask"] { return id }
        return nil
    }

    /// The agent opens Notes before the person walks in.
    private func opened(_ engine: ScriptedEngine, _ sessions: Sessions) async -> Person {
        let away = Person()
        away.leaves()
        _ = await run("app Notes", .app(name: "Notes"), engine: engine, sessions: sessions, person: away)
        return Person()
    }

    @Test func thePersonInTheAgentsWindowIsAskedAndNothingRuns() async throws {
        let engine = ScriptedEngine()
        let sessions = Sessions(
            stops: StopSwitch(file: nil, now: clock.now), protection: ProtectedApps(ownBundleIDs: []))
        let person = await opened(engine, sessions)
        let reply = await setMilk(engine, sessions, person)
        let problem = try #require(reply.problem)
        #expect(problem.type == .waitingForPerson)
        #expect(problem.context["reason"] == .string("your-window"))
        #expect(problem.detail.contains("the window you hold"))
        #expect(await engine.inputs.isEmpty)
        let ask = try #require(await sessions.ask(askID(reply) ?? ""))
        #expect(ask.primary == "Carry on")
        #expect(ask.secondary == "Keep it")
        #expect(ask.headline == "Codex 1 is waiting for you")
        // Running it again joins the same ask.
        #expect(askID(await setMilk(engine, sessions, person)) == ask.id)
    }

    @Test func carryOnGivesTheWindowBackForItsOwnInputButKeysStillWait() async throws {
        let engine = ScriptedEngine()
        let sessions = Sessions(
            stops: StopSwitch(file: nil, now: clock.now), protection: ProtectedApps(ownBundleIDs: []))
        let person = await opened(engine, sessions)
        let id = try #require(askID(await setMilk(engine, sessions, person)))
        await sessions.carryOn(id, at: clock.now)
        let waited = await run(
            "wait", .wait(ask: nil, seconds: nil), engine: engine, sessions: sessions, person: person)
        #expect(waited.problem == nil)
        #expect(waited.output.hasPrefix("The person gave the window back (ask \(id)"))
        // The person still looks at the window: a write in it runs, keys wait for them to leave the app.
        #expect(await setMilk(engine, sessions, person).problem == nil)
        #expect(await engine.inputs == [.setValue(ElementLocator("body"), "Milk")])
        let keys = await run("type x", .type(text: "x"), engine: engine, sessions: sessions, person: person)
        #expect(keys.problem?.type == .userActing, "no second ask right after Carry on")
        // Their own next input in the window takes it back.
        person.types(at: clock.now)
        let again = await setMilk(engine, sessions, person)
        #expect(again.problem?.type == .waitingForPerson)
    }

    @Test func keepItEndsTheHoldAndTheAgentMustUseAnotherWindow() async throws {
        let engine = ScriptedEngine()
        let sessions = Sessions(
            stops: StopSwitch(file: nil, now: clock.now), protection: ProtectedApps(ownBundleIDs: []))
        let person = await opened(engine, sessions)
        let id = try #require(askID(await setMilk(engine, sessions, person)))
        await sessions.keep(id, at: clock.now)
        let waited = await run(
            "wait", .wait(ask: nil, seconds: nil), engine: engine, sessions: sessions, person: person)
        #expect(waited.problem?.type == .declinedByPerson)
        #expect(waited.problem?.detail.contains("your hold on it ended") == true)
        #expect(await sessions.holder(of: notes) == nil)
        person.leaves()
        let retry = await setMilk(engine, sessions, person)
        #expect(retry.problem?.type == .windowInUse)
        #expect(retry.problem?.detail.hasPrefix("The person is using the window “Notes”") == true)
        // Reading it is still fine.
        let read = await run("app Notes", .app(name: "Notes"), engine: engine, sessions: sessions, person: person)
        #expect(read.problem == nil)
        #expect(await engine.inputs.isEmpty)
    }

    @Test func leavingTheWindowEndsTheAskAndTheWaitShowsWhatChanged() async throws {
        let engine = ScriptedEngine()
        let sessions = Sessions(
            stops: StopSwitch(file: nil, now: clock.now), protection: ProtectedApps(ownBundleIDs: []))
        let person = await opened(engine, sessions)
        let id = try #require(askID(await setMilk(engine, sessions, person)))
        person.leaves()
        let waited = await run(
            "wait", .wait(ask: nil, seconds: nil), engine: engine, sessions: sessions, person: person)
        #expect(waited.problem == nil)
        #expect(waited.output.hasPrefix("The person left the window (ask \(id)"))
    }

    @Test func keepItWhileTheCommandWaitsEndsItAtOnce() async throws {
        let engine = ScriptedEngine()
        let sessions = Sessions(
            stops: StopSwitch(file: nil, now: clock.now), protection: ProtectedApps(ownBundleIDs: []))
        let person = await opened(engine, sessions)
        let clock = self.clock
        // The person answers Keep it on the tile while the command is still waiting for them.
        let answering = CallClock(
            now: { clock.now },
            sleep: { duration in
                clock.advance(duration)
                if let id = await sessions.asks.open.first?.id { await sessions.keep(id, at: clock.now) }
            })
        let started = clock.now
        let reply = await Call(
            session: session, agent: agent,
            request: RunRequest(
                session: session, shell: .claudeCode, deadline: Deadline(fromNow: .seconds(600)),
                lines: [BatchLine(text: "set 1 Milk", command: .set(id: ElementID(1), text: "Milk"))]),
            engine: engine, sessions: sessions, mac: person.mac(), instructions: AppInstructions(texts: [:]),
            files: SessionFiles(folder: FileManager.default.temporaryDirectory.appending(path: "cu-tests-\(UUID())")),
            clock: answering
        ).run()
        #expect(reply.problem?.type == .declinedByPerson)
        #expect(clock.now - started < .seconds(1), "not the whole 100 s cap")
        #expect(await engine.inputs.isEmpty)
    }

    @Test func keepItAnsweredBeforeTheNextCommandRefusesItQuickly() async throws {
        let engine = ScriptedEngine()
        let sessions = Sessions(
            stops: StopSwitch(file: nil, now: clock.now), protection: ProtectedApps(ownBundleIDs: []))
        let person = await opened(engine, sessions)
        // The first wait opens the ask; the person answers Keep it before the agent runs again.
        let id = try #require(askID(await setMilk(engine, sessions, person)))
        await sessions.keep(id, at: clock.now)
        let started = clock.now
        let reply = await setMilk(engine, sessions, person)
        #expect(reply.problem?.type == .windowInUse)
        #expect(clock.now - started < .seconds(1))
    }
}

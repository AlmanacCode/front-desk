// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
import Testing
import Wire
import os

@testable import Core

/// An app that quit or crashed is gone, not open with no window: the agent hears `app_quit` and
/// opens it again with `app`. Live on macOS 14.6, a fixture killed mid-session answered "has no
/// open window. Open one from its menu bar with File > New" to every later command.
struct AppQuitTests {
    private let agent = Agent(name: "Codex", process: ProcessIdentity(pid: 100, startMicroseconds: 1))
    private let session = SessionKey("codex:a")
    private let clock = ManualClock()

    private func sessions(_ savedIDs: SavedElementIDs = SavedElementIDs(file: nil)) -> Sessions {
        Sessions(
            stops: StopSwitch(file: nil, now: clock.now), protection: ProtectedApps(ownBundleIDs: []),
            savedIDs: savedIDs)
    }

    private func run(_ lines: [BatchLine], _ engine: ScriptedEngine, _ sessions: Sessions) async -> RunReply {
        await Call(
            session: session, agent: agent,
            request: RunRequest(
                session: session, shell: .codex, deadline: Deadline(fromNow: .seconds(600)), lines: lines),
            engine: engine, sessions: sessions, mac: FakeUser(clock: clock).mac,
            instructions: AppInstructions(texts: [:]),
            files: SessionFiles(folder: FileManager.default.temporaryDirectory.appending(path: "cu-tests-\(UUID())")),
            clock: clock.clock
        ).run()
    }

    private let openNotes = [BatchLine(text: "app Notes", command: .app(name: "Notes"))]
    private let clickDone = [
        BatchLine(text: "click 2", command: .click(target: .element(id: ElementID(2)), options: Click()))
    ]

    @Test func theStateOfAnAppThatQuitSaysSoAndNeverOffersItsMenu() async {
        let engine = ScriptedEngine()
        let sessions = sessions()
        _ = await run(openNotes, engine, sessions)
        await engine.quitting()
        let state = await run(
            [BatchLine(text: "state", command: .state(full: false, screenshot: false))], engine, sessions)
        #expect(state.problem?.type == .appQuit)
        #expect(state.problem?.detail.contains("computer app Notes") == true)
        #expect(!state.output.contains("has no open window"))
        let click = await run(clickDone, engine, sessions)
        #expect(click.problem?.type == .appQuit)
        #expect(click.problem?.effect == Problem.Effect.none)
        #expect(await engine.inputs.isEmpty)
    }

    @Test func aSuccessfulMenuQuitReportsThatItRan() async {
        let engine = ScriptedEngine()
        let sessions = sessions()
        _ = await run(openNotes, engine, sessions)
        await engine.quittingDuringNextInput()
        let quit = await run(
            [BatchLine(text: "menu Notes > Quit Notes", command: .menu(path: ["Notes", "Quit Notes"]))],
            engine, sessions)
        #expect(quit.problem?.type == .appQuit)
        #expect(quit.problem?.effect == .applied)
        #expect(quit.ran == ["menu Notes > Quit Notes"])
        #expect(!quit.output.contains("has no open window"))
    }

    @Test func anActionThatMayHaveRunBeforeTheAppQuitSaysBoth() async {
        let engine = ScriptedEngine()
        let sessions = sessions()
        _ = await run(openNotes, engine, sessions)
        await engine.failing(at: 0, with: .deliveryUnconfirmed)
        await engine.quittingDuringNextInput()
        let click = await run(clickDone, engine, sessions)
        #expect(click.problem?.type == .outcomeUnknown)
        #expect(click.output.contains("Notes is no longer running."))
    }

    @Test func anIDFromBeforeARestartIsNamedAsForgottenAndNothingRuns() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "cu-ids-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let engine = ScriptedEngine()
        _ = await run(openNotes, engine, sessions(SavedElementIDs(file: file)))
        // Front Desk restarted: a new record, whose IDs carry on from the saved number.
        let restarted = sessions(SavedElementIDs(file: file))
        let click = await run(clickDone, engine, restarted)
        #expect(click.problem?.type == .elementGone)
        #expect(click.problem?.detail.contains("Front Desk no longer has") == true)
        #expect(click.problem?.detail.contains("computer app <name>") == true)
        #expect(await engine.inputs.isEmpty)
    }

    @Test func aSessionLetsGoOfAnAppThatQuitAtTheNextSweep() async throws {
        let running = OSAllocatedUnfairLock(initialState: true)
        let sessions = Sessions(
            stops: StopSwitch(file: nil, now: clock.now), protection: ProtectedApps(ownBundleIDs: []),
            running: { pid in pid != 7 || running.withLock { $0 } })
        let notes = App(pid: 7, name: "Notes")
        let mail = App(pid: 8, name: "Mail")
        try await sessions.acquire(notes, for: session, agent: agent, at: clock.now)
        try await sessions.acquire(mail, for: session, agent: agent, at: clock.now)
        await sessions.sweep(at: clock.now + .seconds(1))
        #expect(await sessions.working.first?.apps == ["Notes", "Mail"])
        running.withLock { $0 = false }
        await sessions.sweep(at: clock.now + .seconds(2))
        #expect(await sessions.working.first?.apps == ["Mail"])
        // A later command that still names it does not take it again.
        try await sessions.acquire(notes, for: session, agent: agent, at: clock.now + .seconds(3))
        #expect(await sessions.working.first?.apps == ["Mail"])
    }
}

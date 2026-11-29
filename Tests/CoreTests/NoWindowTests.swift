// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
import Testing
import Wire

@testable import Core

/// An app whose window closed, or that has none open, is still the agent's app. Its state says so,
/// that look counts as the agent's last output, and its menu bar and menu shortcuts still take
/// input, so the agent can open a window. In a live demo the user closed the TextEdit window a
/// session used: every later command answered `app_changed` with "the current state is below",
/// printed no state, and refused again, forever.
struct NoWindowTests {
    private let agent = Agent(name: "Codex", process: ProcessIdentity(pid: 100, startMicroseconds: 1))
    private let session = SessionKey("codex:a")
    private let clock = ManualClock()
    private let notesPID: Int32 = 7
    private let newNote = KeyChord(modifiers: [.command], key: .character("n"))
    private var untitled: Window {
        Window(pid: 7, number: 72, title: "Untitled", frame: Rect(x: 0, y: 0, width: 600, height: 400))
    }

    private func sessions() -> Sessions {
        Sessions(stops: StopSwitch(file: nil, now: clock.now), protection: ProtectedApps(ownBundleIDs: []))
    }

    private func run(
        _ text: String, _ command: Command, _ engine: ScriptedEngine, _ sessions: Sessions, _ user: FakeUser
    )
        async -> RunReply
    {
        await Call(
            session: session, agent: agent,
            request: RunRequest(
                session: session, shell: .codex, deadline: Deadline(fromNow: .seconds(600)),
                lines: [BatchLine(text: text, command: command)]),
            engine: engine, sessions: sessions, mac: user.mac, instructions: AppInstructions(texts: [:]),
            files: SessionFiles(folder: FileManager.default.temporaryDirectory.appending(path: "cu-tests-\(UUID())")),
            clock: clock.clock
        ).run()
    }

    @Test func aRefusalAfterTheUserClosedTheWindowPrintsTheAppWithoutOneAndTheNextCommandRuns() async {
        let engine = ScriptedEngine()
        let sessions = sessions()
        let user = FakeUser(clock: clock)
        _ = await run("app Notes", .app(name: "Notes"), engine, sessions, user)
        clock.advance(.seconds(10))
        // The user closed the window: a click in Notes after the agent's last output.
        user.types(in: notesPID, at: [clock.now - .seconds(6)])
        await engine.closingMain()
        let refused = await run("key super+n", .key(chords: [newNote]), engine, sessions, user)
        #expect(refused.problem?.type == .appChanged)
        #expect(refused.output.contains("Notes has no open window"))
        #expect(refused.output.contains("computer menu File > New"))
        #expect(await engine.inputs.isEmpty)
        // That look was the agent's output: the same command now runs, to the app itself.
        await engine.opening(WindowListing(window: untitled, zIndex: 2, onScreen: true))
        let opened = await run("key super+n", .key(chords: [newNote]), engine, sessions, user)
        #expect(opened.problem == nil)
        #expect(await engine.destinations == [.app(notesPID)])
        #expect(opened.output.contains("Window \"Untitled\" in Notes."))
        let typed = await run("type Milk", .type(text: "Milk"), engine, sessions, user)
        #expect(typed.problem == nil)
        #expect(await engine.destinations.last == .window(untitled))
    }

    @Test func afterEndAWindowlessAppIsLookedAtOnceThenItsMenuRuns() async throws {
        let engine = ScriptedEngine()
        let sessions = sessions()
        let user = FakeUser(clock: clock)
        _ = await run("app Notes", .app(name: "Notes"), engine, sessions, user)
        await engine.closingMain()
        _ = try await sessions.end(session, agent: agent, at: clock.now)
        let menu = Command.menu(path: ["File", "New Note"])
        let refused = await run("menu File > New Note", menu, engine, sessions, user)
        #expect(refused.problem?.type == .appChanged)
        #expect(refused.problem?.detail.hasPrefix("Notes may have changed") == true)
        #expect(refused.output.contains("Notes has no open window"))
        let ran = await run("menu File > New Note", menu, engine, sessions, user)
        #expect(ran.problem == nil)
        #expect(await engine.inputs == [.menu(["File", "New Note"])])
        #expect(await engine.destinations == [.app(notesPID)])
    }

    @Test func choosingAnAppWithNoWindowOpenSucceedsAndSaysSo() async {
        let engine = ScriptedEngine()
        await engine.closingMain()
        let user = FakeUser(clock: clock)
        let reply = await run("app Notes", .app(name: "Notes"), engine, sessions(), user)
        #expect(reply.problem == nil)
        #expect(reply.output == StateText.noWindow(app: "Notes"))
    }

    @Test func whatNeedsAWindowIsRefusedWithNothingSentAndTheStateIsShown() async {
        let engine = ScriptedEngine()
        await engine.closingMain()
        let sessions = sessions()
        let user = FakeUser(clock: clock)
        _ = await run("app Notes", .app(name: "Notes"), engine, sessions, user)
        for (text, command) in [
            ("type Milk", Command.type(text: "Milk")),
            ("key Return", .key(chords: [KeyChord(key: .named(.return))])),
        ] {
            let reply = await run(text, command, engine, sessions, user)
            #expect(reply.problem?.type == .windowNotOpen)
            #expect(reply.problem?.detail.contains("computer menu File > New") == true)
        }
        let state = await run("state", .state(full: false, screenshot: false), engine, sessions, user)
        #expect(state.problem == nil)
        #expect(state.output.contains("Notes has no open window"))
        #expect(await engine.inputs.isEmpty)
    }

    @Test func aWindowThatClosedWithoutAnActionIsFollowedToTheAppsFrontWindow() async {
        let engine = ScriptedEngine()
        let sessions = sessions()
        let user = FakeUser(clock: clock)
        await engine.listingAlso([WindowListing(window: untitled, zIndex: 0, onScreen: true)])
        _ = await run("app Notes", .app(name: "Notes"), engine, sessions, user)
        await engine.closingMain()
        let state = await run("state", .state(full: false, screenshot: false), engine, sessions, user)
        #expect(state.problem == nil)
        #expect(state.output.contains("Window \"Untitled\" in Notes."))
        let typed = await run("type Milk", .type(text: "Milk"), engine, sessions, user)
        #expect(typed.problem == nil)
        #expect(await engine.destinations == [.window(untitled)])
    }

    /// TextEdit with no window open: File > New made "Untitled" while the engine's report of the
    /// press failed ("may have executed"), and the window showed a moment later. The agent heard
    /// "nothing ran" and "has no open window", and ran New again. Now it sees the window.
    @Test func aNewCommandInAWindowlessAppShowsTheWindowItOpened() async {
        let engine = ScriptedEngine()
        let sessions = sessions()
        let user = FakeUser(clock: clock)
        await engine.closingMain()
        _ = await run("app Notes", .app(name: "Notes"), engine, sessions, user)
        await engine.listingAlso([WindowListing(window: untitled, zIndex: 2, onScreen: true)])
        await engine.drawingFirstWindow(afterReads: await engine.windowReads + 3)
        await engine.failing(at: 0, with: .effectUnverified)
        let reply = await run("menu File > New Note", .menu(path: ["File", "New Note"]), engine, sessions, user)
        #expect(reply.problem == nil)
        #expect(reply.ran == ["menu File > New Note"])
        #expect(reply.output.contains("Window \"Untitled\" in Notes."))
        #expect(!reply.output.contains("has no open window"))
    }

    @Test func noWindowYetAfterInputNeverTellsTheAgentToOpenOne() async {
        let engine = ScriptedEngine()
        let sessions = sessions()
        let user = FakeUser(clock: clock)
        await engine.closingMain()
        _ = await run("app Notes", .app(name: "Notes"), engine, sessions, user)
        let started = clock.now
        let reply = await run("key super+n", .key(chords: [newNote]), engine, sessions, user)
        #expect(reply.problem == nil)
        #expect(reply.output.contains("shows no window yet after your input"))
        #expect(!reply.output.contains("Open one from its menu bar"))
        #expect(clock.now - started >= Timing.newWindow)
    }

    @Test func aShortcutTheEngineCannotSendWithoutAWindowSaysToUseTheMenu() async {
        let engine = ScriptedEngine()
        let sessions = sessions()
        let user = FakeUser(clock: clock)
        await engine.closingMain()
        _ = await run("app Notes", .app(name: "Notes"), engine, sessions, user)
        for refusal in [EngineError.Refusal.windowRequired, .needsForeground] {
            await engine.refusingBackground(refusal)
            let reply = await run("key super+n", .key(chords: [newNote]), engine, sessions, user)
            #expect(reply.problem?.type == .windowNotOpen, "never an ask for the person: \(refusal)")
            #expect(reply.problem?.detail.contains("computer menu File > New") == true)
            #expect(reply.problem?.detail.contains("super+n") == false)
        }
    }

    /// The window closed with nobody's input (a script, the app itself): the session still pointed
    /// at it, so ⌘N went to a closed window and came back as a question for the person.
    @Test func aShortcutAfterTheWindowClosedUnseenGoesToTheApp() async {
        let engine = ScriptedEngine()
        let sessions = sessions()
        let user = FakeUser(clock: clock)
        _ = await run("app Notes", .app(name: "Notes"), engine, sessions, user)
        await engine.closingMain()
        await engine.opening(WindowListing(window: untitled, zIndex: 2, onScreen: true))
        let reply = await run("key super+n", .key(chords: [newNote]), engine, sessions, user)
        #expect(reply.problem == nil)
        #expect(await engine.destinations == [.app(notesPID)])
        #expect(reply.output.contains("Window \"Untitled\" in Notes."))
    }
}

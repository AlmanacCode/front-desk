// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
import Testing
import Wire

@testable import Core

/// A hidden app (⌘H, or opened hidden) keeps its windows: the agent lists them, reads them and
/// acts on their elements through Accessibility. Nothing an agent does shows the app: showing it
/// changes the user's screen, so typing, keys, menus, pixel input are
/// refused with a sentence that says why and what works instead.
struct HiddenAppTests {
    private let agent = Agent(name: "Codex", process: ProcessIdentity(pid: 100, startMicroseconds: 1))
    private let session = SessionKey("codex:hidden")

    private func hiddenMac() -> MacAccess {
        var mac = MacAccess.calm()
        mac.isHidden = { $0 == 7 }
        return mac
    }

    private func run(
        _ text: String, _ command: Command, _ engine: ScriptedEngine, _ sessions: Sessions
    ) async
        -> RunReply
    {
        await Call(
            session: session, agent: agent,
            request: RunRequest(
                session: session, shell: .codex, deadline: Deadline(fromNow: .seconds(30)),
                lines: [BatchLine(text: text, command: command)]),
            engine: engine, sessions: sessions, mac: hiddenMac(), instructions: AppInstructions(texts: [:]),
            files: SessionFiles(folder: FileManager.default.temporaryDirectory.appending(path: "cu-tests-\(UUID())"))
        ).run()
    }

    private func started() async -> (ScriptedEngine, Sessions, RunReply) {
        let engine = ScriptedEngine()
        await engine.listingMainOffScreen()
        let sessions = Sessions(stops: StopSwitch(file: nil, now: .now), protection: ProtectedApps(ownBundleIDs: []))
        let opened = await run("app Notes", .app(name: "Notes"), engine, sessions)
        return (engine, sessions, opened)
    }

    @Test func aHiddenAppsWindowIsChosenAndReadAndTheStateSaysItIsHidden() async {
        let (_, _, opened) = await started()
        #expect(opened.problem == nil)
        #expect(opened.output.contains(StateText.hidden(app: "Notes")))
        #expect(opened.output.contains("Window \"Notes\" in Notes."))
        #expect(opened.output.contains("text entry area"))
    }

    @Test func elementActionsRunInPlace() async {
        let (engine, sessions, _) = await started()
        let set = await run("set 1 Eggs", .set(id: ElementID(1), text: "Eggs"), engine, sessions)
        #expect(set.problem == nil)
        let click = await run("click 2", .click(target: .element(id: ElementID(2)), options: Click()), engine, sessions)
        #expect(click.problem == nil)
        #expect(await engine.inputs.count == 2)
    }

    @Test func whatWouldShowTheAppIsRefusedWithNothingSent() async {
        let (engine, sessions, _) = await started()
        let refused: [(String, Command)] = [
            ("type Milk", .type(text: "Milk")),
            ("paste Milk", .paste(text: "Milk")),
            ("key super+n", .key(chords: [KeyChord(modifiers: [.command], key: .character("n"))])),
            ("menu File > New Note", .menu(path: ["File", "New Note"])),
        ]
        for (text, command) in refused {
            let reply = await run(text, command, engine, sessions)
            #expect(reply.problem?.type == .windowNotVisible, "\(text)")
            #expect(reply.problem?.detail.hasPrefix("Notes is hidden or its window is minimised") == true)
        }
        #expect(await engine.inputs.isEmpty)
    }

    @Test func anElementActionTheAppTakesOnlyInFrontIsNotShownForIt() async {
        let (engine, sessions, _) = await started()
        await engine.refusingBackground(.needsForeground)
        let reply = await run("click 2", .click(target: .element(id: ElementID(2)), options: Click()), engine, sessions)
        #expect(reply.problem?.type == .windowNotVisible)
    }

    @Test func theEnginesHiddenRefusalSaysTheSame() async {
        let (engine, sessions, _) = await started()
        await engine.refusingBackground(.notShown)
        let reply = await run(
            "scroll 1 down", .scroll(target: .element(id: ElementID(1)), direction: .down, pages: 1), engine, sessions)
        #expect(reply.problem?.type == .windowNotVisible)
        #expect(reply.problem?.detail.contains("Use element IDs") == true)
    }

    @Test func appsMarksAHiddenApp() async {
        let (engine, sessions, _) = await started()
        let reply = await run("apps", .apps, engine, sessions)
        #expect(reply.output.contains("Notes (com.apple.Notes) (hidden) — PID 7, 1 window: \"Notes\""))
        // Only a running app can be hidden.
        #expect(!reply.output.contains("Keychain Access (com.apple.keychainaccess) (hidden)"))
    }
}

// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
import Testing
import Wire
import os

@testable import Core

/// An app-modal dialog blocks every other window of its app. Live on macOS 14.6, an alert a fixture
/// opened between two calls stayed out of every output ("No changes"), and a click behind it was
/// dropped by AppKit and answered `outcome_unknown`.
struct DialogTests {
    private let agent = Agent(name: "Codex", process: ProcessIdentity(pid: 100, startMicroseconds: 1))
    private let session = SessionKey("codex:a")
    private let clock = ManualClock()
    private let alert = Window(pid: 7, number: 75, title: "", frame: Rect(x: 100, y: 100, width: 420, height: 180))

    private func run(
        _ text: String, _ command: Command, _ engine: ScriptedEngine, _ sessions: Sessions,
        modal: OSAllocatedUnfairLock<Int?>
    ) async -> RunReply {
        var mac = FakeUser(clock: clock).mac
        mac.modalWindow = { _ in modal.withLock { $0 } }
        return await Call(
            session: session, agent: agent,
            request: RunRequest(
                session: session, shell: .codex, deadline: Deadline(fromNow: .seconds(600)),
                lines: [BatchLine(text: text, command: command)]),
            engine: engine, sessions: sessions, mac: mac, instructions: AppInstructions(texts: [:]),
            files: SessionFiles(folder: FileManager.default.temporaryDirectory.appending(path: "cu-tests-\(UUID())")),
            clock: clock.clock
        ).run()
    }

    @Test func aDialogThatOpenedBetweenCallsIsTheStateAndBlocksItsOtherWindows() async {
        let engine = ScriptedEngine()
        let sessions = Sessions(
            stops: StopSwitch(file: nil, now: clock.now), protection: ProtectedApps(ownBundleIDs: []))
        let modal = OSAllocatedUnfairLock<Int?>(initialState: nil)
        _ = await run("app Notes", .app(name: "Notes"), engine, sessions, modal: modal)
        // The app opens an alert on its own.
        await engine.listingAlso([WindowListing(window: alert, zIndex: 2, onScreen: true)])
        modal.withLock { $0 = 75 }
        let click = await run(
            "click 2", .click(target: .element(id: ElementID(2)), options: Click()), engine, sessions, modal: modal)
        #expect(click.problem?.type == .elementCovered)
        #expect(click.problem?.detail.hasPrefix("Notes shows a dialog that blocks its other windows") == true)
        #expect(await engine.inputs.isEmpty)
        #expect(click.output.contains("standard window"))
        #expect(!click.output.contains("Done"))
        // Answered: the next state is the app's own window again.
        modal.withLock { $0 = nil }
        await engine.listingAlso([])
        let state = await run("state", .state(full: false, screenshot: false), engine, sessions, modal: modal)
        #expect(state.problem == nil)
        #expect(state.output.contains("window \"Notes\""))
    }
}

// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
import Testing
import Wire

@testable import Core

/// LaunchServices answers before most apps have drawn a window. Live on macOS 14.6, `app` on a
/// fixture that drew its window 4 s after launch answered "has no open window. Open one with File >
/// New", which would have had the agent open a second document.
struct LaunchTests {
    private let agent = Agent(name: "Codex", process: ProcessIdentity(pid: 100, startMicroseconds: 1))
    private let session = SessionKey("codex:a")
    private let clock = ManualClock()
    private let clockApp = App(
        pid: App.notRunning, name: "Clock", bundleID: "com.apple.clock", path: "/System/Applications/Clock.app")

    private func run(_ name: String, _ engine: ScriptedEngine) async -> RunReply {
        var mac = FakeUser(clock: clock).mac
        mac.launch = { await engine.open($0) }
        return await Call(
            session: session, agent: agent,
            request: RunRequest(
                session: session, shell: .codex, deadline: Deadline(fromNow: .seconds(600)),
                lines: [BatchLine(text: "app \(name)", command: .app(name: name))]),
            engine: engine,
            sessions: Sessions(
                stops: StopSwitch(file: nil, now: clock.now), protection: ProtectedApps(ownBundleIDs: [])),
            mac: mac, instructions: AppInstructions(texts: [:]),
            files: SessionFiles(folder: FileManager.default.temporaryDirectory.appending(path: "cu-tests-\(UUID())")),
            clock: clock.clock
        ).run()
    }

    @Test func anAppJustOpenedIsShownOnceItDrawsItsFirstWindow() async {
        let engine = ScriptedEngine()
        await engine.adding([clockApp])
        await engine.drawingFirstWindow(afterReads: 3)
        let started = clock.now
        let reply = await run("Clock", engine)
        #expect(reply.problem == nil)
        #expect(await engine.launched.count == 1)
        #expect(reply.output.contains("Opened Notes (PID 7)."))
        #expect(reply.output.contains("standard window"))
        #expect(clock.now - started < Timing.launchWindow)
    }

    @Test func anAppThatDrawsNoWindowInTimeIsStillOpeningNotWindowless() async {
        let engine = ScriptedEngine()
        await engine.adding([clockApp])
        await engine.drawingFirstWindow(afterReads: 1_000)
        let started = clock.now
        let reply = await run("Clock", engine)
        #expect(reply.problem == nil)
        #expect(reply.output.contains("just opened and has no window yet"))
        #expect(clock.now - started >= Timing.launchWindow)
    }

    @Test func aRunningAppWithNoWindowIsAnsweredAtOnce() async {
        let engine = ScriptedEngine()
        await engine.drawingFirstWindow(afterReads: 1_000)
        let started = clock.now
        let reply = await run("Notes", engine)
        #expect(await engine.launched.isEmpty)
        #expect(reply.output.contains("Notes has no open window"))
        #expect(clock.now == started)
    }
}

// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
import Testing
import Wire

@testable import Core

/// A window in Stage Manager's strip is read and acted on in place by its elements and keys; a
/// point in its screenshot is refused before anything is sent, since the strip shows it elsewhere.
struct StageStripTests {
    private let agent = Agent(name: "Codex", process: ProcessIdentity(pid: 100, startMicroseconds: 1))
    private let session = SessionKey("codex:strip")

    private func run(
        _ text: String, _ command: Command, _ engine: ScriptedEngine, _ sessions: Sessions, placement: PointsMiss
    ) async
        -> RunReply
    {
        var mac = MacAccess.calm()
        mac.pointsMiss = { $0.number == 70 ? placement : nil }
        return await Call(
            session: session, agent: agent,
            request: RunRequest(
                session: session, shell: .codex, deadline: Deadline(fromNow: .seconds(30)),
                lines: [BatchLine(text: text, command: command)]),
            engine: engine, sessions: sessions, mac: mac, instructions: AppInstructions(texts: [:]),
            files: SessionFiles(folder: FileManager.default.temporaryDirectory.appending(path: "cu-tests-\(UUID())"))
        ).run()
    }

    @Test(arguments: [PointsMiss.stageStrip, .minimized, .notOnScreen, .unresolved])
    func pixelInputToADisplacedWindowIsRefusedWithNothingSent(placement: PointsMiss) async {
        let engine = ScriptedEngine()
        let sessions = Sessions(stops: StopSwitch(file: nil, now: .now), protection: ProtectedApps(ownBundleIDs: []))
        _ = await run("app Notes", .app(name: "Notes"), engine, sessions, placement: placement)
        let point = ScreenshotPoint(x: 40, y: 40)
        for (text, command) in [
            ("click 40,40", Command.click(target: .point(at: point), options: Click())),
            ("scroll 40,40 down", .scroll(target: .point(at: point), direction: .down, pages: 1)),
            ("drag 40,40 50,50", .drag(from: point, to: ScreenshotPoint(x: 50, y: 50))),
        ] {
            let reply = await run(text, command, engine, sessions, placement: placement)
            #expect(reply.problem?.type == .needsFront, "\(text)")
            #expect(reply.problem?.effect == Problem.Effect.none)
            let detail =
                switch placement {
                case .stageStrip: "Stage Manager"
                case .minimized: "minimised"
                case .notOnScreen: "outside the visible desktop"
                case .unresolved: "could not verify"
                }
            #expect(reply.problem?.detail.contains(detail) == true)
        }
        #expect(await engine.inputs.isEmpty)
        if placement == .stageStrip {
            let typed = await run("type hi", .type(text: "hi"), engine, sessions, placement: placement)
            #expect(typed.problem == nil)
            #expect(await engine.inputs == [.type("hi")])
        }
    }
}

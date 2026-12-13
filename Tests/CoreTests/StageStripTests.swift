// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
import Testing
import Wire

@testable import Core

/// A window in Stage Manager's strip is read and acted on in place by its elements; a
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

    @Test func anExactAccessibilityTitleCanSelectASmallThumbnail() async throws {
        let engine = ScriptedEngine()
        let small = Window(
            pid: 7, number: 74, title: "Small", frame: Rect(x: 0, y: 0, width: 34, height: 25))
        await engine.listingAlso([WindowListing(window: small, zIndex: 5, onScreen: true)])
        var mac = MacAccess.calm()
        mac.windows = { _ in AccessibilityWindows(titles: [70: "Notes", 74: "Small"], windows: [70, 74]) }
        let finder = AppFinder(engine: engine, mac: mac)
        let deadline = Deadline(fromNow: .seconds(5))
        #expect(try await finder.windows(of: 7, deadline: deadline).map(\.window.number) == [70])
        #expect(try await finder.window(titled: "Small", of: engine.notes, deadline: deadline).window == small)
    }

    @Test func aMinimizedClickUsesOnlyTheAdvertisedAccessibilityPress() async {
        let engine = ScriptedEngine()
        let sessions = Sessions(stops: StopSwitch(file: nil, now: .now), protection: ProtectedApps(ownBundleIDs: []))
        _ = await run("app Notes", .app(name: "Notes"), engine, sessions, placement: .minimized)
        let click = Command.click(target: .element(id: ElementID(2)), options: Click())
        let refused = await run("click 2", click, engine, sessions, placement: .minimized)
        #expect(refused.problem?.type == .windowNotVisible)
        #expect(await engine.inputs.isEmpty)
        await engine.advertisePress()
        #expect(await run("click 2", click, engine, sessions, placement: .minimized).problem == nil)
        #expect(await engine.inputs == [.press(ElementLocator("done"), action: "AXPress")])
    }

    @Test(arguments: [PointsMiss.stageStrip, .minimized, .notOnScreen, .unresolved])
    func pixelInputToADisplacedWindowIsRefusedWithNothingSent(placement: PointsMiss) async {
        let engine = ScriptedEngine()
        let sessions = Sessions(stops: StopSwitch(file: nil, now: .now), protection: ProtectedApps(ownBundleIDs: []))
        let opened = await run("app Notes", .app(name: "Notes"), engine, sessions, placement: placement)
        if placement == .stageStrip {
            #expect(opened.output.hasPrefix("Stage Manager shows this window as a thumbnail"))
            let shot = await run("screenshot", .screenshot(file: nil), engine, sessions, placement: placement)
            #expect(shot.output.hasPrefix("Stage Manager shows this window as a thumbnail"))
            #expect(shot.screenshot?.notice?.contains("at capture size") == true)
        }
        let point = ScreenshotPoint(x: 40, y: 40)
        for (text, command) in [
            ("click 40,40", Command.click(target: .point(at: point), options: Click())),
            ("scroll 40,40 down", .scroll(target: .point(at: point), direction: .down, pages: 1)),
            ("drag 40,40 50,50", .drag(from: point, to: ScreenshotPoint(x: 50, y: 50))),
        ] {
            let reply = await run(text, command, engine, sessions, placement: placement)
            let expected: ProblemType = placement == .stageStrip ? .windowInStageManagerStrip : .needsFront
            #expect(reply.problem?.type == expected, "\(text)")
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
            let key = await run(
                "key Escape", .key(chords: [KeyChord(key: .named(.escape))]), engine, sessions,
                placement: placement)
            #expect(typed.problem?.type == .windowInStageManagerStrip)
            #expect(key.problem?.type == .windowInStageManagerStrip)
            #expect(await engine.inputs.isEmpty)
            let pasted = await run("paste hi", .paste(text: "hi"), engine, sessions, placement: placement)
            #expect(pasted.problem == nil)
            #expect(await engine.inputs == [.insert("hi")])
            let save = KeyChord(modifiers: [.command], key: .character("s"))
            let saved = await run("key super+s", .key(chords: [save]), engine, sessions, placement: placement)
            #expect(saved.problem == nil)
            #expect(await engine.inputs.last == .key(save))
            await engine.refusingInserts()
            let refused = await run("paste more", .paste(text: "more"), engine, sessions, placement: placement)
            #expect(refused.problem?.type == .windowInStageManagerStrip)
            #expect(await engine.inputs.last != .type("more"))
            await engine.refusingBackground(.needsForeground)
            let unavailable = await run("key super+s", .key(chords: [save]), engine, sessions, placement: placement)
            #expect(unavailable.problem?.type == .needsFront)
            #expect(unavailable.problem?.effect == Problem.Effect.none)
        }
    }
}

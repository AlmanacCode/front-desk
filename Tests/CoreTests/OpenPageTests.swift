// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
import Testing
import Wire

@testable import Core

/// `open <url>`: Front Desk's Chrome extension opens the page in a new window that does not take the
/// focus, and that window becomes the agent's. The scripted engine's Notes stands in for Chrome.
struct OpenPageTests {
    private let agent = Agent(name: "Codex", process: ProcessIdentity(pid: 100, startMicroseconds: 1))
    private let session = SessionKey("codex:a")
    private let clock = ManualClock()

    private actor Asked {
        var urls: [String] = []
        func add(_ url: String) { urls.append(url) }
    }

    private func run(
        _ url: String, _ engine: ScriptedEngine, protection: ProtectedApps = ProtectedApps(ownBundleIDs: []),
        openPage: @escaping @Sendable (String, @Sendable (App) async throws -> Void) async throws -> (
            app: App, window: Int
        )
    ) async -> RunReply {
        var mac = FakeUser(clock: clock).mac
        mac.openPage = openPage
        return await Call(
            session: session, agent: agent,
            request: RunRequest(
                session: session, shell: .codex, deadline: Deadline(fromNow: .seconds(600)),
                lines: [BatchLine(text: "open \(url)", command: .open(url: url))]),
            engine: engine,
            sessions: Sessions(stops: StopSwitch(file: nil, now: clock.now), protection: protection),
            mac: mac, instructions: AppInstructions(texts: [:]),
            files: SessionFiles(folder: FileManager.default.temporaryDirectory.appending(path: "cu-tests-\(UUID())")),
            clock: clock.clock
        ).run()
    }

    @Test func thePageOpensInAWindowThatBecomesTheAgents() async {
        let engine = ScriptedEngine()
        let asked = Asked()
        let reply = await run("https://example.com", engine) { url, vet in
            try await vet(engine.notes)
            await asked.add(url)
            return (engine.notes, engine.window.number)
        }
        #expect(reply.problem == nil)
        #expect(await asked.urls == ["https://example.com"])
        #expect(reply.output.contains("Opened the page in a new Notes window, behind the user's app."))
        #expect(reply.output.contains("standard window"))
    }

    @Test func withoutTheExtensionNothingOpens() async {
        let reply = await run("https://example.com", ScriptedEngine()) { _, _ in throw CallError.chromeExtensionMissing
        }
        #expect(reply.problem?.type == .browserExtensionMissing)
        #expect(reply.problem?.exitStatus == 77)
        #expect(reply.problem?.effect == Problem.Effect.none)
    }

    @Test func aKeptOutBrowserIsNeverAsked() async {
        let engine = ScriptedEngine()
        let asked = Asked()
        var protection = ProtectedApps(ownBundleIDs: [])
        protection.add(ProtectedApps.ChosenApp(bundleID: "com.apple.Notes", name: "Notes"))
        let reply = await run("https://example.com", engine, protection: protection) { url, vet in
            try await vet(engine.notes)
            await asked.add(url)
            return (engine.notes, engine.window.number)
        }
        #expect(reply.problem?.type == .appProtected)
        #expect(await asked.urls.isEmpty)
    }

    @Test func aWindowThatDoesNotAppearSaysThePageOpened() async {
        let engine = ScriptedEngine()
        let reply = await run("https://example.com", engine) { _, vet in
            try await vet(engine.notes)
            return (engine.notes, 999)
        }
        #expect(reply.problem?.type == .windowNotVisible)
        #expect(reply.problem?.effect == .applied)
    }

    @Test func anUnansweredOrderMayHaveRun() async {
        let reply = await run("https://example.com", ScriptedEngine()) { _, _ in throw CallError.pageUnanswered }
        #expect(reply.problem?.type == .outcomeUnknown)
        #expect(reply.problem?.effect == .unknown)
    }
}

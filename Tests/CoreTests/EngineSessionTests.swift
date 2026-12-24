// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
import Testing
import Wire

@testable import Core

/// The engine refuses an ended session until its cursor starts again, so no later work may carry
/// one, however long the agent was away and whichever conversation wears its name now.
@Suite(.timeLimit(.minutes(1)))
struct EngineSessionTests {
    private let agent = Agent(name: "Antigravity", process: ProcessIdentity(pid: 100, startMicroseconds: 1))
    private let first = SessionKey("t3:first")
    private let second = SessionKey("t3:second")
    private let clock = ManualClock()
    private let engine = ScriptedEngine()
    private let sessions: Sessions

    init() {
        sessions = Sessions(stops: StopSwitch(file: nil, now: clock.now), protection: ProtectedApps(ownBundleIDs: []))
    }

    private func run(_ session: SessionKey, _ commands: Command...) async -> RunReply {
        await Call(
            session: session, agent: agent,
            request: RunRequest(
                session: session, shell: .other, deadline: Deadline(fromNow: .seconds(30)),
                lines: commands.map { BatchLine(text: $0.line, command: $0) }),
            engine: engine, sessions: sessions, mac: .calm(), instructions: AppInstructions(texts: [:]),
            files: SessionFiles(folder: FileManager.default.temporaryDirectory.appending(path: "cu-\(UUID())")),
            clock: clock.clock
        ).run()
    }

    /// The host hears the next release and ends that session in the engine.
    private func hostEndsReleased() async {
        for await event in sessions.events {
            guard case .released(let session) = event else { continue }
            return await engine.endCursor(session)
        }
    }

    /// The first conversation works in Notes, then says `computer end`.
    private func firstWorksAndEnds() async throws {
        #expect(await run(first, .app(name: "Notes"), .type(text: "a")).problem == nil)
        #expect(await sessions.working.map(\.nameTag) == ["Antigravity 1"])
        #expect(try await sessions.end(first, agent: agent, at: clock.now).map(\.name) == ["Notes"])
        await hostEndsReleased()
    }

    /// Time passes with the host's sweeps running.
    private func away(_ durations: Duration...) async {
        for duration in durations {
            clock.advance(duration)
            await sessions.sweep(at: clock.now)
        }
    }

    @Test func theSameConversationWorksAgainAfterFiveMinutes() async throws {
        try await firstWorksAndEnds()
        await away(.seconds(300))
        #expect(await run(first, .app(name: "Notes"), .type(text: "b")).problem == nil)
        #expect(await sessions.working.map(\.nameTag) == ["Antigravity 1"])
    }

    /// Its record is forgotten after 30 minutes; its name is kept for a day.
    @Test func theSameConversationWorksAgainAfter31Minutes() async throws {
        try await firstWorksAndEnds()
        await away(.seconds(1_860))
        #expect(await run(first, .app(name: "Notes"), .type(text: "b")).problem == nil)
        #expect(await sessions.working.map(\.nameTag) == ["Antigravity 1"])
    }

    @Test func aNewConversationWorksAfter31Minutes() async throws {
        try await firstWorksAndEnds()
        await away(.seconds(1_860))
        #expect(await run(second, .app(name: "Notes"), .type(text: "b")).problem == nil)
        #expect(await sessions.working.map(\.nameTag) == ["Antigravity 2"])
    }

    /// The name is free again after a day, so the new conversation wears the ended one's.
    @Test func aNewConversationWorksTwoDaysLaterUnderTheSameName() async throws {
        try await firstWorksAndEnds()
        await away(.seconds(1_860), .seconds(172_800))
        #expect(await run(second, .app(name: "Notes"), .type(text: "b")).problem == nil)
        #expect(await sessions.working.map(\.nameTag) == ["Antigravity 1"])
    }

    /// The host ends a session in its own time: the agent may be back at work by then.
    @Test func anEndThatArrivesLateLeavesTheNextWorkAlone() async throws {
        #expect(await run(first, .app(name: "Notes"), .type(text: "a")).problem == nil)
        _ = try await sessions.end(first, agent: agent, at: clock.now)
        #expect(await run(first, .app(name: "Notes"), .type(text: "b")).problem == nil)
        await hostEndsReleased()
        #expect(await run(first, .app(name: "Notes"), .type(text: "c")).problem == nil)
    }

    /// Reading alone gives the engine a session too, with the screenshots pixel input needs.
    @Test func workThatOnlyReadEndsItsSessionOnceAndTheNextIsAnother() async throws {
        #expect(await run(first, .app(name: "Notes")).problem == nil)
        let used = try #require(await sessions.engineSession(of: first))
        _ = try await sessions.end(first, agent: agent, at: clock.now)
        _ = try await sessions.end(first, agent: agent, at: clock.now)
        let next = try #require(await sessions.engineSession(of: first))
        #expect(next != used && next.nameTag == used.nameTag)

        await sessions.note(.read, app: nil, session: first)
        var ended: [EngineSession] = []
        for await event in sessions.events {
            if case .released(let session) = event { ended.append(session) }
            if case .happened(let entry) = event, entry.app == nil { break }
        }
        #expect(ended == [used])
    }

    @Test func endLetsAnotherConversationTakeTheWindowAtOnce() async throws {
        try await firstWorksAndEnds()
        #expect(await sessions.working.isEmpty)
        #expect(await sessions.holder(of: engine.window) == nil)
        #expect(await run(second, .app(name: "Notes"), .type(text: "b")).problem == nil)
        #expect(await sessions.holder(of: engine.window)?.session == second)
        #expect(await run(first, .app(name: "Notes"), .type(text: "c")).problem?.type == .windowInUse)
    }
}

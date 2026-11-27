// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Computer Use contributors

import Core
import Testing
import Wire

/// Subagents of one conversation share its session key, each in its own process: they share IDs and
/// windows, while each keeps its own current app and lets go only of what it used.
struct SharedSessionTests {
    private let start = ContinuousClock.Instant.now
    private let lead = Agent(name: "Claude Code", process: ProcessIdentity(pid: 100, startMicroseconds: 1))
    private let helper = Agent(name: "Claude Code", process: ProcessIdentity(pid: 101, startMicroseconds: 2))
    private let mail = App(pid: 501, name: "Mail")
    private let notes = App(pid: 502, name: "Notes")
    private let thread = SessionKey("claude:shared")

    /// Runs one call of `agent` that chooses `app` (or keeps what it has) and returns its current app.
    private func call(
        _ sessions: Sessions, _ agent: Agent, choosing app: App? = nil, at seconds: Int
    ) async throws -> String? {
        let now = start + .seconds(seconds)
        var state = try await sessions.checkOut(thread, agent: agent, at: now)
        if let app {
            try await sessions.acquire(app, for: thread, agent: agent, at: now)
            state.current = SessionState.Focus(
                app: app, window: Window(pid: app.pid, number: Int(app.pid), title: app.name))
            _ = state.ids.next()
        }
        await sessions.checkIn(thread, state: state, at: now)
        return state.current?.app.name
    }

    @Test func eachProcessKeepsItsOwnCurrentApp() async throws {
        let sessions = Sessions(stops: StopSwitch(file: nil, now: start), protection: ProtectedApps(ownBundleIDs: []))
        #expect(try await call(sessions, lead, choosing: mail, at: 0) == "Mail")
        #expect(try await call(sessions, helper, at: 1) == nil, "a second live process does not inherit Mail")
        #expect(try await call(sessions, helper, choosing: notes, at: 2) == "Notes")
        #expect(try await call(sessions, lead, at: 3) == "Mail", "the helper's choice does not redirect the lead")
        #expect(try await call(sessions, helper, at: 4) == "Notes")
    }

    @Test func idsStaySessionWide() async throws {
        let sessions = Sessions(stops: StopSwitch(file: nil, now: start), protection: ProtectedApps(ownBundleIDs: []))
        _ = try await call(sessions, lead, choosing: mail, at: 0)
        _ = try await call(sessions, helper, choosing: notes, at: 1)
        let state = try await sessions.checkOut(thread, agent: lead, at: start + .seconds(2))
        #expect(state.ids.nextValue == 2, "both processes numbered from one counter")
        await sessions.checkIn(thread, state: state, at: start + .seconds(2))
    }

    @Test func endLetsGoOnlyOfWhatNoOtherProcessUses() async throws {
        let sessions = Sessions(stops: StopSwitch(file: nil, now: start), protection: ProtectedApps(ownBundleIDs: []))
        _ = try await call(sessions, lead, choosing: mail, at: 0)
        _ = try await call(sessions, helper, choosing: mail, at: 1)
        _ = try await call(sessions, helper, choosing: notes, at: 2)
        #expect(try await sessions.end(thread, agent: helper, at: start + .seconds(3)) == [notes])
        #expect(await sessions.working.first?.apps == ["Mail"], "the lead is still using Mail")
        #expect(try await call(sessions, lead, at: 4) == "Mail")
        #expect(try await sessions.end(thread, agent: lead, at: start + .seconds(5)) == [mail])
        #expect(await sessions.working.isEmpty)
    }

    @Test func aRestartedAgentTakesOverTheCurrentAppOfTheOneThatExited() async throws {
        let exited = lead.process
        let sessions = Sessions(
            stops: StopSwitch(file: nil, now: start), protection: ProtectedApps(ownBundleIDs: []),
            alive: { $0 != exited })
        _ = try await call(sessions, lead, choosing: mail, at: 0)
        #expect(try await call(sessions, helper, at: 1) == "Mail")
    }

    @Test func theSweepLetsGoOfAnExitedProcessesAppsOnly() async throws {
        let exited = helper.process
        let sessions = Sessions(
            stops: StopSwitch(file: nil, now: start), protection: ProtectedApps(ownBundleIDs: []),
            alive: { $0 != exited })
        _ = try await call(sessions, lead, choosing: mail, at: 0)
        _ = try await call(sessions, helper, choosing: notes, at: 1)
        await sessions.sweep(at: start + .seconds(2))
        #expect(await sessions.working.first?.apps == ["Mail"])
    }
}
